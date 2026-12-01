import XCTest
@testable import MoveoOneLibrary

/// What each prediction latency report records about the call it reports on:
/// the predict timeout that call used and the Remote Config version in effect.
final class LatencyReportTests: XCTestCase {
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

    // MARK: - Predict timeout

    @MainActor
    func testReportRecordsTheDefaultPredictTimeoutWhenNothingSetsIt() async throws {
        // When
        try await predictSuccessfully()

        // Then
        let latencyData = try latencyDataOfTheOneReport()
        XCTAssertEqual(latencyData["predict_timeout_ms"] as? String, "500")
    }

    @MainActor
    func testReportRecordsThePredictTimeoutSetInCode() async throws {
        // Given
        sut.setPredictTimeout(timeoutMs: 300)

        // When
        try await predictSuccessfully()

        // Then
        let latencyData = try latencyDataOfTheOneReport()
        XCTAssertEqual(latencyData["predict_timeout_ms"] as? String, "300")
    }

    @MainActor
    func testReportRecordsTheRemotePredictTimeoutInPreferenceToTheOneSetInCode() async throws {
        // Given the Integrator set 300 ms in code and the Remote Config sets 150 ms
        sut.setPredictTimeout(timeoutMs: 300)
        playRemoteConfig(#"{"version": 3, "predict_timeout_ms": 150}"#)
        initializeAndAwaitRemoteConfig()

        // When
        try await predictSuccessfully()

        // Then
        let latencyData = try latencyDataOfTheOneReport()
        XCTAssertEqual(latencyData["predict_timeout_ms"] as? String, "150")
        XCTAssertEqual(latencyData["remote_config_version"] as? String, "3")
    }

    @MainActor
    func testReportRecordsAReceivedPredictTimeoutAsClampedNotAsReceived() async throws {
        // Given a Remote Config whose predict timeout is above the allowed 5000 ms
        playRemoteConfig(#"{"version": 3, "predict_timeout_ms": 60000}"#)
        initializeAndAwaitRemoteConfig()

        // When
        try await predictSuccessfully()

        // Then the report states the timeout the call really had
        let latencyData = try latencyDataOfTheOneReport()
        XCTAssertEqual(latencyData["predict_timeout_ms"] as? String, "5000")
    }

    // MARK: - Remote Config version

    @MainActor
    func testReportRecordsTheVersionOfTheRemoteConfigInEffect() async throws {
        // Given a fetched Remote Config at version 7
        playRemoteConfig(#"{"version": 7}"#)
        initializeAndAwaitRemoteConfig()

        // When
        try await predictSuccessfully()

        // Then
        let latencyData = try latencyDataOfTheOneReport()
        XCTAssertEqual(latencyData["remote_config_version"] as? String, "7")
    }

    @MainActor
    func testReportRecordsVersion0WhenInitializeWasNeverCalled() async throws {
        try await predictSuccessfully()

        let latencyData = try latencyDataOfTheOneReport()
        XCTAssertEqual(latencyData["remote_config_version"] as? String, "0")
    }

    @MainActor
    func testReportRecordsVersion0WhileTheFetchHasNotReturned() async throws {
        // Given a Remote Config that is slow to arrive
        playRemoteConfig(#"{"version": 7}"#, delay: 4)
        sut.initialize(token: "test-token")

        // When
        try await predictSuccessfully()

        // Then
        let latencyData = try latencyDataOfTheOneReport()
        XCTAssertEqual(latencyData["remote_config_version"] as? String, "0")
    }

    @MainActor
    func testReportRecordsVersion0AfterAFetchThatFailed() async throws {
        // Given a fetch refused in a way that is not retried
        network.play(.response(status: 401, json: "{}"), forPath: StubNetwork.remoteConfigPath)
        initializeAndAwaitRemoteConfig()

        // When
        try await predictSuccessfully()

        // Then
        let latencyData = try latencyDataOfTheOneReport()
        XCTAssertEqual(latencyData["remote_config_version"] as? String, "0")
    }

    @MainActor
    func testReportRecordsVersion0OnceATokenChangeHasDroppedTheRemoteConfig() async throws {
        // Given a fetched Remote Config, then a different Token whose own is slow to arrive
        playRemoteConfig(#"{"version": 7}"#)
        initializeAndAwaitRemoteConfig()
        playRemoteConfig(#"{"version": 9}"#, delay: 4)
        sut.initialize(token: "other-token")

        // When
        try await predictSuccessfully()

        // Then
        let latencyData = try latencyDataOfTheOneReport()
        XCTAssertEqual(latencyData["remote_config_version"] as? String, "0")
    }

    // MARK: - What the call used

    @MainActor
    func testReportAfterATimedOutPredictionCarriesTheTimeoutAndTheVersion() async throws {
        // Given a Remote Config with a 150 ms predict timeout, and a Dolphin that takes two seconds
        playRemoteConfig(#"{"version": 3, "predict_timeout_ms": 150}"#)
        initializeAndAwaitRemoteConfig()
        network.play(.response(status: 200, json: TestSupport.prediction, delay: 2), forPath: "/api/models/model-1/predict")
        sut.start(context: "checkout", metadata: nil)

        // When
        let response = try await sut.predict(modelId: "model-1").get()
        XCTAssertEqual(response.status, "timeout")

        // Then
        let latencyData = try latencyDataOfTheOneReport()
        XCTAssertEqual(latencyData["predict_timeout_ms"] as? String, "150")
        XCTAssertEqual(latencyData["remote_config_version"] as? String, "3")
    }

    @MainActor
    func testARemoteConfigArrivingDuringAPredictionDoesNotChangeWhatItsReportRecords() async throws {
        // Given 300 ms set in code, a Remote Config that arrives 100 ms into
        // the prediction, and a Dolphin that takes two seconds
        sut.setPredictTimeout(timeoutMs: 300)
        playRemoteConfig(#"{"version": 3, "predict_timeout_ms": 150}"#, delay: 0.1)
        network.play(.response(status: 200, json: TestSupport.prediction, delay: 2), forPath: "/api/models/model-1/predict")
        sut.start(context: "checkout", metadata: nil)
        sut.initialize(token: "test-token")

        // When the prediction times out after the 300 ms it started with
        let response = try await sut.predict(modelId: "model-1").get()
        XCTAssertEqual(response.message, "Request timed out after 300 milliseconds")

        // Then its report records that timeout and the version in effect when it started
        let latencyData = try latencyDataOfTheOneReport()
        XCTAssertEqual(latencyData["predict_timeout_ms"] as? String, "300")
        XCTAssertEqual(latencyData["remote_config_version"] as? String, "0")
    }

    @MainActor
    func testTheRestOfTheReportIsAsItWasAndTheLatencyDataHoldsOnlyTheTwoValues() async throws {
        // When
        try await predictSuccessfully()

        // Then
        _ = try latencyDataOfTheOneReport()
        let body = try XCTUnwrap(latencyReports.first).jsonBody
        XCTAssertEqual(
            Set(body.keys),
            ["model_id", "session_id", "client", "total_execution_time_ms", "latency_data"]
        )
        XCTAssertEqual(body["model_id"] as? String, "model-1")
        XCTAssertEqual(body["client"] as? String, "swift")
        XCTAssertEqual(
            body["latency_data"] as? [String: String],
            ["predict_timeout_ms": "500", "remote_config_version": "0"]
        )
    }

    // MARK: - Latency tracking off

    @MainActor
    func testWithLatencyTrackingOffInCodeNothingTheSDKSendsRecordsTheTwoValues() async throws {
        // Given
        sut.calculateLatency(enabled: false)
        playRemoteConfig(#"{"version": 3, "predict_timeout_ms": 150}"#)
        initializeAndAwaitRemoteConfig()

        // When
        try await predictSuccessfully()

        // Then
        spinRunLoop(for: 0.5)
        XCTAssertTrue(latencyReports.isEmpty)
        assertNoRequestRecordsTheTwoValues()
    }

    @MainActor
    func testWithLatencyTrackingOffRemotelyNothingTheSDKSendsRecordsTheTwoValues() async throws {
        // Given
        playRemoteConfig(#"{"version": 3, "predict_timeout_ms": 150, "latency_tracking_enabled": false}"#)
        initializeAndAwaitRemoteConfig()

        // When
        try await predictSuccessfully()

        // Then
        spinRunLoop(for: 0.5)
        XCTAssertTrue(latencyReports.isEmpty)
        assertNoRequestRecordsTheTwoValues()
    }

    // MARK: - Session start

    @MainActor
    func testTheSessionStartEventRecordsNeitherValue() async throws {
        // Given a fetched Remote Config, and a flush interval of one second
        sut.setFlushInterval(interval: 1)
        playRemoteConfig(#"{"version": 3, "predict_timeout_ms": 150}"#)
        initializeAndAwaitRemoteConfig()

        // When a session starts and its start event is flushed
        sut.start(context: "checkout", metadata: ["plan": "pro"])

        // Then that event carries what the Integrator gave and the library version, nothing more
        waitUntil { !self.network.requests(toPath: "/api/analytic/event").isEmpty }
        let flush = try XCTUnwrap(network.requests(toPath: "/api/analytic/event").first)
        let sessionStart = try XCTUnwrap(events(in: flush).first)
        XCTAssertEqual(sessionStart["type"] as? String, "start_session")
        XCTAssertEqual(sessionStart["meta"] as? [String: String], ["plan": "pro", "libVersion": Constants.libVersion])
        XCTAssertEqual(sessionStart["prop"] as? [String: String], [:])
        XCTAssertEqual(Set(sessionStart.keys), ["c", "type", "t", "prop", "meta", "sId"])
    }

    // MARK: - Helpers

    /// Expects neither key to appear anywhere in anything sent so far.
    private func assertNoRequestRecordsTheTwoValues(file: StaticString = #filePath, line: UInt = #line) {
        for request in network.requests {
            let sent = request.url.absoluteString + String(decoding: request.body, as: UTF8.self)
            XCTAssertFalse(sent.contains("predict_timeout_ms"), "\(request.path)", file: file, line: line)
            XCTAssertFalse(sent.contains("remote_config_version"), "\(request.path)", file: file, line: line)
        }
    }

    private var latencyReports: [StubNetwork.RecordedRequest] {
        network.requests(toPath: "/api/prediction-latency")
    }

    /// Waits for a prediction latency report and returns its free-form
    /// latency data, expecting exactly one report to have been sent.
    private func latencyDataOfTheOneReport(file: StaticString = #filePath, line: UInt = #line) throws -> [String: Any] {
        waitUntil { !self.latencyReports.isEmpty }
        spinRunLoop(for: 0.2)
        XCTAssertEqual(latencyReports.count, 1, file: file, line: line)
        let report = try XCTUnwrap(latencyReports.first, file: file, line: line)
        return try XCTUnwrap(report.jsonBody["latency_data"] as? [String: Any], file: file, line: line)
    }

    /// Starts a session and predicts against a Dolphin that answers at once.
    private func predictSuccessfully() async throws {
        network.play(.response(status: 200, json: TestSupport.prediction), forHost: StubNetwork.dolphinHost)
        sut.start(context: "checkout", metadata: nil)
        let response = try await sut.predict(modelId: "model-1").get()
        XCTAssertEqual(response.status, "success")
    }

    private func playRemoteConfig(_ json: String, delay: TimeInterval = 0) {
        network.play(.response(status: 200, json: json, delay: delay), forPath: StubNetwork.remoteConfigPath)
    }

    /// Calls `initialize`, then waits for the Remote Config request it starts
    /// to be answered and for the SDK to have dealt with the answer.
    private func initializeAndAwaitRemoteConfig() {
        let sentBefore = network.requests(toPath: StubNetwork.remoteConfigPath).count
        sut.initialize(token: "test-token")
        waitUntil { self.network.requests(toPath: StubNetwork.remoteConfigPath).count > sentBefore }
        spinRunLoop(for: 0.3)
    }
}
