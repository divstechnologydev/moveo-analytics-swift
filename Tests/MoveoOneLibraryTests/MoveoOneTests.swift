import XCTest
@testable import MoveoOneLibrary

final class MoveoOneTests: XCTestCase {
    private var network: StubNetwork!
    private var sut: MoveoOne!

    override func setUp() {
        super.setUp()
        network = StubNetwork()
        sut = MoveoOne(session: network.session)
        sut.initialize(token: "test-token")
    }

    override func tearDown() {
        sut = nil
        network = nil
        super.tearDown()
    }

    // MARK: - Flushing

    func testTrackingEventsUpToMaxBufferSizeFlushesToEventService() throws {
        // Given a started session, which buffers one start_session event
        sut.start(context: "checkout", metadata: nil)

        // When tracking brings the buffer to the max buffer size of 500
        for _ in 1...499 {
            sut.track(context: "checkout", moveoOneData: buttonTap())
        }

        // Then one flush request reaches the Event Service, carrying all 500 events
        waitUntil { !self.network.requests.isEmpty }
        XCTAssertEqual(network.requests.count, 1)

        let request = try XCTUnwrap(network.requests.first)
        XCTAssertEqual(request.host, StubNetwork.eventServiceHost)
        XCTAssertEqual(request.path, "/api/analytic/event")
        XCTAssertEqual(request.method, "POST")
        XCTAssertEqual(request.headers["Authorization"], "test-token")
        XCTAssertEqual(events(in: request).count, 500)
    }

    func testEventsBelowMaxBufferSizeAreFlushedAfterTheFlushInterval() throws {
        // Given a flush interval of one second
        sut.setFlushInterval(interval: 1)

        // When a session buffers three events, far below the max buffer size
        sut.start(context: "checkout", metadata: nil)
        sut.track(context: "checkout", moveoOneData: buttonTap())
        sut.track(context: "checkout", moveoOneData: buttonTap())

        // Then nothing is sent while the interval is still running
        spinRunLoop(for: 0.5)
        XCTAssertTrue(network.requests.isEmpty)

        // And once it has passed, one flush request carries all three events
        waitUntil { !self.network.requests.isEmpty }
        XCTAssertEqual(network.requests.count, 1)

        let request = try XCTUnwrap(network.requests.first)
        XCTAssertEqual(request.host, StubNetwork.eventServiceHost)
        XCTAssertEqual(request.path, "/api/analytic/event")
        XCTAssertEqual(
            events(in: request).map { $0["type"] as? String },
            ["start_session", "track", "track"]
        )
    }

    // MARK: - Predict

    func testPredictBeforeStartReturnsNotInitializedWithoutAnyNetworkRequest() async throws {
        // When predicting on an SDK that was never started
        let result = await sut.predict(modelId: "model-1")

        // Then the result is the not-initialized response, and nothing was sent
        let response = try result.get()
        XCTAssertFalse(response.success)
        XCTAssertEqual(response.status, "not_initialized")
        XCTAssertEqual(
            response.message,
            "MoveoOne must be started before using predict method. Call start() first."
        )
        XCTAssertTrue(network.requests.isEmpty)
    }

    func testPredictReturnsTimeoutWhenTheResponseDoesNotArriveInTime() async throws {
        // Given Dolphin takes two seconds to answer, well past the 400 ms predict timeout
        network.play(.response(status: 200, json: Self.prediction, delay: 2), forHost: StubNetwork.dolphinHost)
        sut.calculateLatency(enabled: false)
        sut.start(context: "checkout", metadata: nil)

        // When
        let result = await sut.predict(modelId: "model-1")

        // Then the result is the timeout response
        let response = try result.get()
        XCTAssertFalse(response.success)
        XCTAssertEqual(response.status, "timeout")
        XCTAssertEqual(response.message, "Request timed out after 400 milliseconds")
        XCTAssertEqual(
            network.requests(toHost: StubNetwork.dolphinHost).map(\.path),
            ["/api/models/model-1/predict"]
        )
    }

    func testPredictReturnsThePredictionDolphinAnswersWith() async throws {
        // Given
        network.play(.response(status: 200, json: Self.prediction), forHost: StubNetwork.dolphinHost)
        sut.calculateLatency(enabled: false)
        sut.start(context: "checkout", metadata: nil)

        // When
        let result = await sut.predict(modelId: "model-1")

        // Then
        let response = try result.get()
        XCTAssertTrue(response.success)
        XCTAssertEqual(response.status, "success")
        XCTAssertEqual(response.prediction_probability, 0.87)
        XCTAssertEqual(response.prediction_binary, true)
    }

    func testPredictReturnsNetworkErrorWhenTheRequestFails() async throws {
        // Given the device is offline
        network.play(.failure(.notConnectedToInternet), forHost: StubNetwork.dolphinHost)
        sut.calculateLatency(enabled: false)
        sut.start(context: "checkout", metadata: nil)

        // When
        let result = await sut.predict(modelId: "model-1")

        // Then
        let response = try result.get()
        XCTAssertFalse(response.success)
        XCTAssertEqual(response.status, "network_error")
        XCTAssertEqual(response.message, "Network error - please check your connection")
    }

    // MARK: - Helpers

    private static let prediction = #"{"prediction_probability": 0.87, "prediction_binary": true}"#

    private func buttonTap() -> MoveoOneData {
        MoveoOneData(semanticGroup: "cart", id: "pay-button", type: .button, action: .tap, value: "Pay")
    }

    private func events(in request: StubNetwork.RecordedRequest) -> [[String: Any]] {
        request.jsonBody["events"] as? [[String: Any]] ?? []
    }

    /// Spins the main run loop, so timers and network callbacks fire, until
    /// `condition` holds or `timeout` passes.
    private func waitUntil(timeout: TimeInterval = 5, _ condition: () -> Bool) {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition() && Date() < deadline {
            RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(0.01))
        }
    }

    private func spinRunLoop(for duration: TimeInterval) {
        waitUntil(timeout: duration) { false }
    }
}
