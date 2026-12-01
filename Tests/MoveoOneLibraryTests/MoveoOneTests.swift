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

    // MARK: - Max buffer size

    func testMaxBufferSizeSetInCodeDecidesWhenAFlushIsForced() throws {
        // Given a max buffer size of 20 events
        sut.setMaxBufferSize(size: 20)
        sut.start(context: "checkout", metadata: nil)

        // When tracking brings the buffer to 19 events
        for _ in 1...18 {
            sut.track(context: "checkout", moveoOneData: buttonTap())
        }

        // Then nothing is sent yet
        spinRunLoop(for: 0.3)
        XCTAssertTrue(network.requests.isEmpty)

        // And the 20th event forces one flush carrying all 20
        sut.track(context: "checkout", moveoOneData: buttonTap())
        waitUntil { !self.network.requests.isEmpty }
        XCTAssertEqual(network.requests.count, 1)
        XCTAssertEqual(events(in: try XCTUnwrap(network.requests.first)).count, 20)
    }

    func testLoweringMaxBufferSizeBelowTheBufferedEventsFlushesOnTheNextTrackedEvent() throws {
        // Given 30 buffered events, far below the default max buffer size
        sut.start(context: "checkout", metadata: nil)
        for _ in 1...29 {
            sut.track(context: "checkout", moveoOneData: buttonTap())
        }

        // When the max buffer size is lowered below that
        sut.setMaxBufferSize(size: 20)

        // Then lowering it sends nothing by itself
        spinRunLoop(for: 0.3)
        XCTAssertTrue(network.requests.isEmpty)

        // And the next tracked event forces one flush carrying all 31 events
        sut.track(context: "checkout", moveoOneData: buttonTap())
        waitUntil { !self.network.requests.isEmpty }
        XCTAssertEqual(network.requests.count, 1)
        XCTAssertEqual(events(in: try XCTUnwrap(network.requests.first)).count, 31)
    }

    func testMaxBufferSizeBelowTheAllowedRangeIsClampedTo10() throws {
        // Given a max buffer size below the lower limit of 10
        sut.setMaxBufferSize(size: 1)
        sut.start(context: "checkout", metadata: nil)

        // When tracking brings the buffer to 9 events
        for _ in 1...8 {
            sut.track(context: "checkout", moveoOneData: buttonTap())
        }

        // Then nothing is sent yet
        spinRunLoop(for: 0.3)
        XCTAssertTrue(network.requests.isEmpty)

        // And the 10th event forces one flush carrying all 10
        sut.track(context: "checkout", moveoOneData: buttonTap())
        waitUntil { !self.network.requests.isEmpty }
        XCTAssertEqual(network.requests.count, 1)
        XCTAssertEqual(events(in: try XCTUnwrap(network.requests.first)).count, 10)
    }

    func testMaxBufferSizeAboveTheAllowedRangeIsClampedTo5000() throws {
        // Given a max buffer size above the upper limit of 5000
        sut.setMaxBufferSize(size: 100_000)
        sut.start(context: "checkout", metadata: nil)

        // When tracking brings the buffer to 4999 events
        for _ in 1...4998 {
            sut.track(context: "checkout", moveoOneData: buttonTap())
        }

        // Then nothing is sent yet
        spinRunLoop(for: 0.3)
        XCTAssertTrue(network.requests.isEmpty)

        // And the 5000th event forces one flush carrying all 5000
        sut.track(context: "checkout", moveoOneData: buttonTap())
        waitUntil { !self.network.requests.isEmpty }
        XCTAssertEqual(network.requests.count, 1)
        XCTAssertEqual(events(in: try XCTUnwrap(network.requests.first)).count, 5000)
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
        // Given Dolphin takes two seconds to answer, well past the default 500 ms predict timeout
        network.play(.response(status: 200, json: Self.prediction, delay: 2), forHost: StubNetwork.dolphinHost)
        sut.calculateLatency(enabled: false)
        sut.start(context: "checkout", metadata: nil)

        // When
        let result = await sut.predict(modelId: "model-1")

        // Then the result is the timeout response
        let response = try result.get()
        XCTAssertFalse(response.success)
        XCTAssertEqual(response.status, "timeout")
        XCTAssertEqual(response.message, "Request timed out after 500 milliseconds")
        XCTAssertEqual(
            network.requests(toHost: StubNetwork.dolphinHost).map(\.path),
            ["/api/models/model-1/predict"]
        )
    }

    func testPredictWithNoTimeoutSetWaitsLongerThanTheFormer400msDefault() async throws {
        // Given Dolphin answers after 430 ms: past the former 400 ms default, within today's 500 ms
        network.play(.response(status: 200, json: Self.prediction, delay: 0.43), forHost: StubNetwork.dolphinHost)
        sut.calculateLatency(enabled: false)
        sut.start(context: "checkout", metadata: nil)

        // When
        let response = try await sut.predict(modelId: "model-1").get()

        // Then the answer arrives in time
        XCTAssertTrue(response.success)
        XCTAssertEqual(response.status, "success")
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

    // MARK: - Predict timeout

    func testPredictTimeoutSetInCodeAppliesToTheNextPredict() async throws {
        // Given Dolphin takes one second to answer, past the default predict timeout
        network.play(.response(status: 200, json: Self.prediction, delay: 1), forHost: StubNetwork.dolphinHost)
        sut.calculateLatency(enabled: false)
        sut.start(context: "checkout", metadata: nil)

        // When the predict timeout is raised to two seconds
        sut.setPredictTimeout(timeoutMs: 2000)

        // Then the next predict waits for the answer
        let waited = try await sut.predict(modelId: "model-1").get()
        XCTAssertTrue(waited.success)
        XCTAssertEqual(waited.status, "success")
        XCTAssertEqual(waited.prediction_probability, 0.87)

        // And when it is lowered to 200 ms in the same session
        sut.setPredictTimeout(timeoutMs: 200)

        // Then the next predict times out, and says which timeout applied
        let timedOut = try await sut.predict(modelId: "model-1").get()
        XCTAssertFalse(timedOut.success)
        XCTAssertEqual(timedOut.status, "timeout")
        XCTAssertEqual(timedOut.message, "Request timed out after 200 milliseconds")
        XCTAssertNil(timedOut.prediction_probability)
        XCTAssertNil(timedOut.prediction_binary)
    }

    func testPredictReadsAWholePredictTimeoutWhileAnotherThreadKeepsChangingIt() async throws {
        // Given Dolphin never answers in time
        network.play(.response(status: 200, json: Self.prediction, delay: 2), forHost: StubNetwork.dolphinHost)
        sut.calculateLatency(enabled: false)
        sut.start(context: "checkout", metadata: nil)
        sut.setPredictTimeout(timeoutMs: 100)

        // And another thread keeps switching the predict timeout between 100 and 150 ms
        let sut = try XCTUnwrap(self.sut)
        let stop = DispatchSemaphore(value: 0)
        Thread.detachNewThread {
            var next = 150
            while stop.wait(timeout: .now()) == .timedOut {
                sut.setPredictTimeout(timeoutMs: next)
                next = next == 150 ? 100 : 150
            }
        }

        // When predicting repeatedly meanwhile
        var messages: [String?] = []
        for _ in 1...5 {
            messages.append(try await sut.predict(modelId: "model-1").get().message)
        }
        stop.signal()

        // Then every call used one of the two values that were set
        let allowed: Set<String?> = [
            "Request timed out after 100 milliseconds",
            "Request timed out after 150 milliseconds",
        ]
        XCTAssertEqual(messages.count, 5)
        XCTAssertTrue(messages.allSatisfy(allowed.contains), "\(messages)")
    }

    func testPredictTimeoutBelowTheAllowedRangeIsClampedTo100ms() async throws {
        // Given a predict timeout below the lower limit of 100 ms
        network.play(.response(status: 200, json: Self.prediction, delay: 1), forHost: StubNetwork.dolphinHost)
        sut.calculateLatency(enabled: false)
        sut.start(context: "checkout", metadata: nil)
        sut.setPredictTimeout(timeoutMs: 5)

        // When
        let response = try await sut.predict(modelId: "model-1").get()

        // Then the timeout that applied is the lower limit
        XCTAssertEqual(response.status, "timeout")
        XCTAssertEqual(response.message, "Request timed out after 100 milliseconds")
    }

    func testPredictTimeoutAboveTheAllowedRangeIsClampedTo5000ms() async throws {
        // Given a predict timeout above the upper limit of 5000 ms, and a Dolphin that takes longer still
        network.play(.response(status: 200, json: Self.prediction, delay: 8), forHost: StubNetwork.dolphinHost)
        sut.calculateLatency(enabled: false)
        sut.start(context: "checkout", metadata: nil)
        sut.setPredictTimeout(timeoutMs: 60_000)

        // When
        let response = try await sut.predict(modelId: "model-1").get()

        // Then the timeout that applied is the upper limit
        XCTAssertEqual(response.status, "timeout")
        XCTAssertEqual(response.message, "Request timed out after 5000 milliseconds")
    }

    // MARK: - Clamping is logged

    func testClampedOptionsAreLoggedWithTheRequestedAndAppliedValuesWhenLoggingIsEnabled() {
        // Given logging is enabled
        sut.setLogging(enabled: true)

        // When both Options are set outside their allowed ranges
        let output = consoleOutput {
            sut.setPredictTimeout(timeoutMs: 60_000)
            sut.setMaxBufferSize(size: 1)
        }

        // Then each gets a log line stating the requested and the applied value
        let lines = output.split(separator: "\n").map(String.init)
        XCTAssertEqual(lines.count, 2)
        XCTAssertTrue(lines.contains { $0.contains("predict timeout") && $0.contains("requested 60000 ms") && $0.contains("applied 5000 ms") }, output)
        XCTAssertTrue(lines.contains { $0.contains("max buffer size") && $0.contains("requested 1 events") && $0.contains("applied 10 events") }, output)
    }

    func testOptionsWithinTheAllowedRangeAreNotLoggedAsClamped() {
        // Given logging is enabled
        sut.setLogging(enabled: true)

        // When both Options are set to the limits of their allowed ranges
        let output = consoleOutput {
            sut.setPredictTimeout(timeoutMs: 100)
            sut.setPredictTimeout(timeoutMs: 5000)
            sut.setMaxBufferSize(size: 10)
            sut.setMaxBufferSize(size: 5000)
        }

        // Then nothing is logged
        XCTAssertEqual(output, "")
    }

    func testClampedOptionsAreNotLoggedWhenLoggingIsDisabled() {
        // When both Options are set outside their allowed ranges with logging left off
        let output = consoleOutput {
            sut.setPredictTimeout(timeoutMs: 60_000)
            sut.setMaxBufferSize(size: 1)
        }

        // Then nothing is logged
        XCTAssertEqual(output, "")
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

    /// Runs `body` and returns what it printed to the console, which is where
    /// the SDK's log goes. Only for short output: nothing drains the pipe
    /// while `body` runs.
    private func consoleOutput(_ body: () -> Void) -> String {
        let pipe = Pipe()
        fflush(stdout)
        let console = dup(STDOUT_FILENO)
        dup2(pipe.fileHandleForWriting.fileDescriptor, STDOUT_FILENO)

        body()

        fflush(stdout)
        dup2(console, STDOUT_FILENO)
        close(console)
        pipe.fileHandleForWriting.closeFile()
        return String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
    }
}
