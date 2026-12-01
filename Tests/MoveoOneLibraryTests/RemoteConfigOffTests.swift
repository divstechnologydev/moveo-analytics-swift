import XCTest
@testable import MoveoOneLibrary

/// An Integrator can turn Remote Config off when initializing the SDK.
final class RemoteConfigOffTests: XCTestCase {
    private var network: StubNetwork!
    private var sut: MoveoOne!

    override func setUp() {
        super.setUp()
        network = StubNetwork()
        sut = MoveoOne(session: network.session, remoteConfigRetryDelay: 0.3)
    }

    override func tearDown() {
        sut = nil
        network = nil
        super.tearDown()
    }

    // MARK: - On unless turned off

    func testInitializeReferredToByItsFullNameStillTakesOnlyTheTokenAndFetchesRemoteConfig() {
        // Given code that passes the method as a function value, as it could before the on/off form existed
        let initialize: (String) -> Void = sut.initialize(token:)
        let unbound: (MoveoOne) -> (String) -> Void = MoveoOne.initialize(token:)

        // When
        initialize("test-token")
        waitUntil { self.remoteConfigRequests.count == 1 }
        unbound(sut)("other-token")

        // Then each call fetched the Remote Config of its Token
        waitUntil { self.remoteConfigRequests.count == 2 }
        XCTAssertEqual(remoteConfigRequests.map { $0.headers["Authorization"] }, ["test-token", "other-token"])
    }

    func testInitializeWithRemoteConfigOnFetchesAsInitializeWithOnlyTheTokenDoes() {
        sut.initialize(token: "test-token", remoteConfigEnabled: true)

        waitUntil { self.remoteConfigRequests.count == 1 }
        spinRunLoop(for: 0.3)
        XCTAssertEqual(remoteConfigRequests.count, 1)
    }

    // MARK: - No request

    func testInitializeWithRemoteConfigOffMakesNoRequestToTheRemoteConfigEndpoint() {
        // Given an Event Service that would answer with a Remote Config
        playRemoteConfig(#"{"version": 3, "predict_timeout_ms": 150}"#)

        // When
        sut.initialize(token: "test-token", remoteConfigEnabled: false)

        // Then
        spinRunLoop(for: 0.8)
        XCTAssertTrue(network.requests.isEmpty)
        XCTAssertEqual(sut.getToken(), "test-token")
    }

    // MARK: - Options and defaults only

    @MainActor
    func testWithRemoteConfigOffEachOfTheFiveSettingsComesFromItsOption() async throws {
        // Given an Option for every setting, and a Remote Config that sets each one differently
        sut.setPredictTimeout(timeoutMs: 300)
        sut.setMaxBufferSize(size: 12)
        sut.setFlushInterval(interval: 1)
        sut.setLogging(enabled: true)
        sut.calculateLatency(enabled: false)
        playRemoteConfig(#"""
            {"version": 3, "predict_timeout_ms": 150, "max_buffer_size": 30, "flush_interval_ms": 60000,
             "logging_enabled": false, "latency_tracking_enabled": true}
            """#)

        // When
        let output = consoleOutput {
            sut.initialize(token: "test-token", remoteConfigEnabled: false)
            spinRunLoop(for: 0.5)
        }

        // Then logging follows the Option
        XCTAssertFalse(output.isEmpty)

        // And the flush interval: the session start is flushed after one second
        sut.start(context: "checkout", metadata: nil)
        let started = Date()
        waitUntil(timeout: 4) { !self.flushRequests.isEmpty }
        XCTAssertFalse(flushRequests.isEmpty)
        XCTAssertGreaterThan(Date().timeIntervalSince(started), 0.8)

        // And latency tracking: no report follows a prediction
        network.play(.response(status: 200, json: TestSupport.prediction), forHost: StubNetwork.dolphinHost)
        _ = await sut.predict(modelId: "model-1")
        spinRunLoop(for: 0.5)
        XCTAssertTrue(latencyReports.isEmpty)

        // And the predict timeout and the max buffer size
        let message = await timeoutMessageOfNextPredict()
        XCTAssertEqual(message, "Request timed out after 300 milliseconds")
        assertFlushIsForced(atBufferedEvents: 12, alreadyBuffered: 0)
        XCTAssertTrue(remoteConfigRequests.isEmpty)
    }

    func testWithRemoteConfigOffEachSettingWithNoOptionComesFromItsDefault() {
        // Given only logging is set in code, and a Remote Config setting all five is in effect
        sut.setLogging(enabled: true)
        playRemoteConfig(#"""
            {"version": 3, "predict_timeout_ms": 150, "max_buffer_size": 30, "flush_interval_ms": 60000,
             "logging_enabled": true, "latency_tracking_enabled": false}
            """#)
        initializeAndAwaitRemoteConfig()

        // When Remote Config is turned off
        let output = consoleOutput {
            sut.initialize(token: "test-token", remoteConfigEnabled: false)
        }

        // Then the values logged as in effect are the Option and the built-in defaults
        XCTAssertTrue(output.contains("predict timeout: 500 ms (default)"), output)
        XCTAssertTrue(output.contains("max buffer size: 500 events (default)"), output)
        XCTAssertTrue(output.contains("flush interval: 10.0 s (default)"), output)
        XCTAssertTrue(output.contains("logging: on (Option)"), output)
        XCTAssertTrue(output.contains("latency tracking: on (default)"), output)
    }

    // MARK: - Events and predictions

    @MainActor
    func testWithRemoteConfigOffEventsAndPredictionsAreSentWithTheToken() async throws {
        // Given
        sut.setMaxBufferSize(size: 10)
        network.play(.response(status: 200, json: TestSupport.prediction), forHost: StubNetwork.dolphinHost)
        sut.initialize(token: "test-token", remoteConfigEnabled: false)

        // When a session predicts and tracks up to the max buffer size
        sut.start(context: "checkout", metadata: nil)
        let response = try await sut.predict(modelId: "model-1").get()
        for _ in 1...9 {
            sut.track(context: "checkout", moveoOneData: buttonTap())
        }

        // Then the prediction is Dolphin's answer
        XCTAssertEqual(response.status, "success")
        XCTAssertEqual(response.prediction_probability, 0.87)
        let prediction = try XCTUnwrap(network.requests(toHost: StubNetwork.dolphinHost).first)
        XCTAssertEqual(prediction.headers["Authorization"], "test-token")

        // And the events reach the Event Service
        waitUntil { !self.flushRequests.isEmpty }
        let flush = try XCTUnwrap(flushRequests.first)
        XCTAssertEqual(flush.host, StubNetwork.eventServiceHost)
        XCTAssertEqual(flush.headers["Authorization"], "test-token")
        XCTAssertEqual(events(in: flush).count, 10)
        XCTAssertTrue(remoteConfigRequests.isEmpty)
    }

    // MARK: - Remote Config version

    @MainActor
    func testWithRemoteConfigOffTheLatencyReportRecordsVersion0() async throws {
        // Given a Remote Config at version 7 in effect, then Remote Config turned off
        playRemoteConfig(#"{"version": 7, "predict_timeout_ms": 150}"#)
        initializeAndAwaitRemoteConfig()
        sut.initialize(token: "test-token", remoteConfigEnabled: false)

        // When
        network.play(.response(status: 200, json: TestSupport.prediction), forHost: StubNetwork.dolphinHost)
        sut.start(context: "checkout", metadata: nil)
        _ = await sut.predict(modelId: "model-1")

        // Then the report records version 0 and the default predict timeout
        waitUntil { !self.latencyReports.isEmpty }
        let report = try XCTUnwrap(latencyReports.first)
        let latencyData = try XCTUnwrap(report.jsonBody["latency_data"] as? [String: Any])
        XCTAssertEqual(latencyData["remote_config_version"] as? String, "0")
        XCTAssertEqual(latencyData["predict_timeout_ms"] as? String, "500")
    }

    // MARK: - Logging

    func testThatRemoteConfigIsOffIsLoggedWhenLoggingIsEnabled() {
        sut.setLogging(enabled: true)

        let output = consoleOutput {
            sut.initialize(token: "test-token", remoteConfigEnabled: false)
        }

        XCTAssertTrue(output.contains("Remote Config is off"), output)
    }

    func testNothingIsLoggedAboutRemoteConfigBeingOffWhenLoggingIsDisabled() {
        // Given a Remote Config in effect that does not turn logging on
        playRemoteConfig(#"{"version": 3, "predict_timeout_ms": 150}"#)
        initializeAndAwaitRemoteConfig()

        let output = consoleOutput {
            sut.initialize(token: "test-token", remoteConfigEnabled: false)
            spinRunLoop(for: 0.3)
        }

        XCTAssertEqual(output, "")
    }

    func testWithRemoteConfigOnNothingSaysItIsOff() {
        sut.setLogging(enabled: true)

        let output = consoleOutput {
            initializeAndAwaitRemoteConfig()
        }

        XCTAssertFalse(output.contains("Remote Config is off"), output)
    }

    // MARK: - Changing the setting in the same launch

    @MainActor
    func testTurningRemoteConfigOnAfterItWasOffStartsAFetchAndPutsItsValuesIntoEffect() async throws {
        // Given an SDK initialized with Remote Config off
        playRemoteConfig(#"{"version": 3, "predict_timeout_ms": 150}"#)
        sut.initialize(token: "test-token", remoteConfigEnabled: false)
        spinRunLoop(for: 0.3)
        XCTAssertTrue(remoteConfigRequests.isEmpty)

        // When initialize is called again with the same Token and Remote Config on
        initializeAndAwaitRemoteConfig()

        // Then
        XCTAssertEqual(remoteConfigRequests.count, 1)
        let message = await timeoutMessageOfNextPredict()
        XCTAssertEqual(message, "Request timed out after 150 milliseconds")
    }

    func testTurningRemoteConfigOffAndOnAgainFetchesAgain() {
        // Given a Remote Config fetched, then dropped by turning Remote Config off
        initializeAndAwaitRemoteConfig()
        sut.initialize(token: "test-token", remoteConfigEnabled: false)

        // When
        initializeAndAwaitRemoteConfig()

        // Then
        XCTAssertEqual(remoteConfigRequests.count, 2)
    }

    @MainActor
    func testTurningRemoteConfigOffDropsTheRemoteValuesFromUseAtOnce() async throws {
        // Given a Remote Config in effect, over Options of 300 ms and 30 events
        sut.setPredictTimeout(timeoutMs: 300)
        sut.setMaxBufferSize(size: 30)
        playRemoteConfig(#"{"version": 3, "predict_timeout_ms": 150, "max_buffer_size": 12}"#)
        initializeAndAwaitRemoteConfig()

        // When initialize is called again with the same Token and Remote Config off
        sut.initialize(token: "test-token", remoteConfigEnabled: false)

        // Then the Options are in effect again, and nothing more was fetched
        let message = await timeoutMessageOfNextPredict()
        XCTAssertEqual(message, "Request timed out after 300 milliseconds")
        assertFlushIsForced(atBufferedEvents: 30, alreadyBuffered: 1)
        XCTAssertEqual(remoteConfigRequests.count, 1)
    }

    @MainActor
    func testAResponseStillInFlightWhenRemoteConfigIsTurnedOffIsDiscarded() async throws {
        // Given a fetch that is slow to answer
        playRemoteConfig(#"{"version": 3, "predict_timeout_ms": 150}"#, delay: 0.5)
        sut.initialize(token: "test-token")
        waitUntil { self.remoteConfigRequests.count == 1 }

        // When Remote Config is turned off before the answer, which then arrives
        sut.initialize(token: "test-token", remoteConfigEnabled: false)
        spinRunLoop(for: 1)

        // Then it is not put into effect
        let message = await timeoutMessageOfNextPredict()
        XCTAssertEqual(message, "Request timed out after 500 milliseconds")
    }

    @MainActor
    func testChangingTokenAndTurningRemoteConfigOffInOneCallDropsTheValuesAndFetchesNothing() async throws {
        // Given a Remote Config in effect for one Token
        playRemoteConfig(#"{"version": 3, "predict_timeout_ms": 150}"#)
        initializeAndAwaitRemoteConfig(token: "first-token")

        // When
        sut.initialize(token: "second-token", remoteConfigEnabled: false)
        spinRunLoop(for: 0.5)

        // Then
        XCTAssertEqual(sut.getToken(), "second-token")
        XCTAssertEqual(remoteConfigRequests.map { $0.headers["Authorization"] }, ["first-token"])
        let message = await timeoutMessageOfNextPredict()
        XCTAssertEqual(message, "Request timed out after 500 milliseconds")
    }

    func testARetryDueAfterRemoteConfigHasBeenTurnedOffMakesNoRequest() {
        // Given a failed fetch, with its retry pending
        playRemoteConfig("{}", status: 503)
        sut.initialize(token: "test-token")
        waitUntil { self.remoteConfigRequests.count == 1 }

        // When Remote Config is turned off before the retry is due
        sut.initialize(token: "test-token", remoteConfigEnabled: false)
        spinRunLoop(for: 1)

        // Then
        XCTAssertEqual(remoteConfigRequests.count, 1)
    }

    // MARK: - Helpers

    /// Calls `initialize` with Remote Config on, then waits for the request
    /// it starts to be answered and for the SDK to have dealt with the answer.
    private func initializeAndAwaitRemoteConfig(token: String = "test-token") {
        let sentBefore = remoteConfigRequests.count
        sut.initialize(token: token)
        waitUntil { self.remoteConfigRequests.count > sentBefore }
        spinRunLoop(for: 0.3)
    }

    /// Starts a session if there is none and predicts against a Dolphin that
    /// never answers in time, so the result states the predict timeout in effect.
    private func timeoutMessageOfNextPredict() async -> String? {
        network.play(.response(status: 200, json: TestSupport.prediction, delay: 8), forHost: StubNetwork.dolphinHost)
        sut.calculateLatency(enabled: false)
        sut.start(context: "checkout", metadata: nil)
        guard case .success(let response) = await sut.predict(modelId: "model-1") else { return nil }
        XCTAssertEqual(response.status, "timeout")
        return response.message
    }

    private var latencyReports: [StubNetwork.RecordedRequest] {
        network.requests(toPath: "/api/prediction-latency")
    }

    private var flushRequests: [StubNetwork.RecordedRequest] {
        network.requests(toPath: "/api/analytic/event")
    }

    /// In a session already started and holding `alreadyBuffered` events,
    /// tracks up to one event short of `count` and expects no flush, then
    /// tracks one more and expects a flush carrying `count` events.
    private func assertFlushIsForced(atBufferedEvents count: Int, alreadyBuffered: Int, file: StaticString = #filePath, line: UInt = #line) {
        let flushedBefore = flushRequests.count
        for _ in alreadyBuffered..<(count - 1) {
            sut.track(context: "checkout", moveoOneData: buttonTap())
        }
        spinRunLoop(for: 0.3)
        XCTAssertEqual(flushRequests.count, flushedBefore, "flushed before \(count) events were buffered", file: file, line: line)

        sut.track(context: "checkout", moveoOneData: buttonTap())
        waitUntil { self.flushRequests.count > flushedBefore }
        XCTAssertEqual(flushRequests.count, flushedBefore + 1, file: file, line: line)
        XCTAssertEqual(flushRequests.last.map { events(in: $0).count }, count, file: file, line: line)
    }

    private var remoteConfigRequests: [StubNetwork.RecordedRequest] {
        network.requests(toPath: StubNetwork.remoteConfigPath)
    }

    private func playRemoteConfig(_ json: String, status: Int = 200, delay: TimeInterval = 0) {
        network.play(.response(status: status, json: json, delay: delay), forPath: StubNetwork.remoteConfigPath)
    }
}
