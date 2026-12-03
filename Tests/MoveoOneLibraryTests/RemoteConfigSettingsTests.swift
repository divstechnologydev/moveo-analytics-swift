import XCTest
@testable import MoveoOneLibrary

/// The three settings an Integrator could always set in code (flush interval,
/// logging, latency tracking) obeying the Remote Config.
final class RemoteConfigSettingsTests: XCTestCase {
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

    // MARK: - Flush interval

    func testRemoteFlushIntervalIsUsedInPreferenceToTheOptionAndNeedNotBeWholeSeconds() {
        // Given the Integrator set 60 seconds in code and the Remote Config sets 1500 ms
        sut.setFlushInterval(interval: 60)
        playRemoteConfig(#"{"version": 3, "flush_interval_ms": 1500}"#)
        initializeAndAwaitRemoteConfig()

        // When a session buffers events
        startSessionAndTrackOneEvent()

        // Then nothing is sent after one second, and the flush comes at a second and a half
        assertOneFlushComes(noSoonerThan: 1.2)
    }

    func testRemoteFlushIntervalIsUsedInPreferenceToTheDefault() {
        // Given nothing set in code, so the default of 10 seconds, and a Remote Config of one second
        playRemoteConfig(#"{"version": 3, "flush_interval_ms": 1000}"#)
        initializeAndAwaitRemoteConfig()

        // When
        startSessionAndTrackOneEvent()

        // Then
        assertOneFlushComes(noSoonerThan: 0.5)
    }

    func testFlushIntervalMissingFromTheResponseLeavesTheOptionInEffect() {
        // Given the Integrator set one second in code, and a Remote Config that sets other values
        sut.setFlushInterval(interval: 1)
        playRemoteConfig(#"{"version": 3, "max_buffer_size": 12, "logging_enabled": false, "latency_tracking_enabled": false}"#)
        initializeAndAwaitRemoteConfig()

        // When
        startSessionAndTrackOneEvent()

        // Then the flush comes after the one second set in code
        assertOneFlushComes(noSoonerThan: 0.5)
    }

    func testFlushIntervalFollowsTheOptionUntilTheFetchReturns() {
        // Given one second set in code, and a Remote Config of 60 seconds that is slow to arrive
        sut.setFlushInterval(interval: 1)
        playRemoteConfig(#"{"version": 3, "flush_interval_ms": 60000}"#, delay: 4)
        sut.initialize(token: "test-token")

        // When
        startSessionAndTrackOneEvent()

        // Then
        waitUntil(timeout: 2) { !self.flushRequests.isEmpty }
        XCTAssertEqual(flushRequests.count, 1)
    }

    func testRemoteFlushIntervalArrivingMidSessionAppliesFromTheNextTimeTheTimerIsScheduled() {
        // Given a flush timer running for the two seconds set in code
        sut.setFlushInterval(interval: 2)
        startSessionAndTrackOneEvent()

        // When a Remote Config of 60 seconds arrives
        playRemoteConfig(#"{"version": 3, "flush_interval_ms": 60000}"#)
        initializeAndAwaitRemoteConfig()

        // Then the running timer is left to fire at its two seconds
        waitUntil(timeout: 2.5) { !self.flushRequests.isEmpty }
        XCTAssertEqual(flushRequests.count, 1)

        // And the timer the next event schedules runs for the remote 60 seconds
        sut.track(context: "checkout", moveoOneData: buttonTap())
        spinRunLoop(for: 2.5)
        XCTAssertEqual(flushRequests.count, 1)
    }

    func testReceivedFlushIntervalIsClampedToTheAllowedRangeAndEachLimitIsUsedUnchanged() {
        let cases = [
            (received: 1000, applied: "1.0 s"),
            (received: 999, applied: "1.0 s"),
            (received: -5, applied: "1.0 s"),
            (received: 300_000, applied: "300.0 s"),
            (received: 300_001, applied: "300.0 s"),
        ]
        for (received, applied) in cases {
            let output = effectiveValuesLogged(onReceiving: #"{"version": 3, "flush_interval_ms": \#(received)}"#)
            XCTAssertTrue(output.contains("flush interval: \(applied) (Remote Config)"), "\(received): \(output)")
        }
    }

    func testNothingInAResponseCanWidenTheAllowedRangeOfTheFlushInterval() {
        // Given a response that states limits of its own next to a value outside the SDK's
        let output = effectiveValuesLogged(onReceiving: #"""
            {"version": 3, "flush_interval_ms": 900000,
             "flush_interval_ms_max": 900000, "max_flush_interval_ms": 900000,
             "flush_interval_ms_range": [1, 900000], "limits": {"flush_interval_ms": {"min": 1, "max": 900000}}}
            """#)

        // Then the value is clamped to the limit fixed in the SDK
        XCTAssertTrue(output.contains("flush interval: 300.0 s (Remote Config)"), output)
    }

    func testAReceivedFlushIntervalBelowTheLowerLimitFlushesAfterOneSecond() {
        // Given a Remote Config of 100 ms
        playRemoteConfig(#"{"version": 3, "flush_interval_ms": 100}"#)
        initializeAndAwaitRemoteConfig()

        // When
        startSessionAndTrackOneEvent()

        // Then the flush comes after the lower limit of one second
        assertOneFlushComes(noSoonerThan: 0.6)
    }

    func testFlushIntervalSetInCodeIsNotClamped() {
        sut.setLogging(enabled: true)

        // When the Option is set past the upper limit for a received value, and below the lower
        let above = consoleOutput { sut.setFlushInterval(interval: 400) }
        let below = consoleOutput { sut.setFlushInterval(interval: 0) }

        // Then it is in effect as given
        XCTAssertTrue(above.contains("flush interval: 400.0 s (Option)"), above)
        XCTAssertTrue(below.contains("flush interval: 0.0 s (Option)"), below)
    }

    // MARK: - Logging

    func testLoggingTurnedOnRemotelyLogsFromTheMomentTheResponseArrives() {
        // Given logging turned off in code, and a Remote Config that turns it on
        sut.setLogging(enabled: false)
        playRemoteConfig(#"{"version": 3, "logging_enabled": true}"#)

        // When the response arrives
        let onArrival = consoleOutput { initializeAndAwaitRemoteConfig() }

        // Then its arrival is already logged
        XCTAssertTrue(onArrival.contains("Remote Config version 3 received"), onArrival)
        XCTAssertTrue(onArrival.contains("logging: on (Remote Config)"), onArrival)

        // And the SDK logs from then on, as if the Integrator had enabled it
        let afterwards = consoleOutput { sut.setMaxBufferSize(size: 30) }
        XCTAssertTrue(afterwards.contains("max buffer size: 30 events (Option)"), afterwards)
    }

    func testLoggingTurnedOffRemotelyStopsTheLogEvenThoughItIsEnabledInCode() {
        // Given logging enabled in code, which logs until the response arrives
        sut.setLogging(enabled: true)
        let before = consoleOutput { sut.start(context: "checkout", metadata: nil) }
        XCTAssertTrue(before.contains("MoveoOne ->  start"), before)

        // When a Remote Config turns it off
        playRemoteConfig(#"{"version": 3, "logging_enabled": false}"#)
        initializeAndAwaitRemoteConfig()

        // Then nothing more is logged
        let afterwards = consoleOutput {
            sut.track(context: "checkout", moveoOneData: buttonTap())
            sut.setMaxBufferSize(size: 1)
            spinRunLoop(for: 0.3)
        }
        XCTAssertEqual(afterwards, "")
    }

    func testLoggingFollowsTheOptionUntilTheFetchReturns() {
        // Given logging enabled in code, and a Remote Config turning it off that is slow to arrive
        sut.setLogging(enabled: true)
        playRemoteConfig(#"{"version": 3, "logging_enabled": false}"#, delay: 4)
        sut.initialize(token: "test-token")

        // Then the SDK logs meanwhile
        let output = consoleOutput { sut.setMaxBufferSize(size: 30) }
        XCTAssertTrue(output.contains("max buffer size: 30 events (Option)"), output)
    }

    func testLoggingIsOffWhenNeitherTheRemoteConfigNorTheIntegratorSetsIt() {
        playRemoteConfig(#"{"version": 3, "flush_interval_ms": 1000, "latency_tracking_enabled": true}"#)

        let output = consoleOutput {
            initializeAndAwaitRemoteConfig()
            startSessionAndTrackOneEvent()
        }

        XCTAssertEqual(output, "")
    }

    // MARK: - Latency tracking

    @MainActor
    func testLatencyTrackingTurnedOffRemotelySendsNoReportAfterPredict() async throws {
        // Given latency tracking left on in code, and a Remote Config that turns it off
        sut.calculateLatency(enabled: true)
        playRemoteConfig(#"{"version": 3, "latency_tracking_enabled": false}"#)
        initializeAndAwaitRemoteConfig()

        // When
        try await predictSuccessfully()

        // Then no prediction latency report is sent
        spinRunLoop(for: 0.5)
        XCTAssertTrue(latencyReports.isEmpty)
    }

    @MainActor
    func testLatencyTrackingTurnedOnRemotelySendsAReportEvenThoughItIsDisabledInCode() async throws {
        // Given latency tracking disabled in code, and a Remote Config that turns it on
        sut.calculateLatency(enabled: false)
        playRemoteConfig(#"{"version": 3, "latency_tracking_enabled": true}"#)
        initializeAndAwaitRemoteConfig()

        // When
        try await predictSuccessfully()

        // Then one prediction latency report goes to Dolphin
        waitUntil { !self.latencyReports.isEmpty }
        XCTAssertEqual(latencyReports.count, 1)
        XCTAssertEqual(latencyReports.first?.host, StubNetwork.dolphinHost)
    }

    @MainActor
    func testLatencyTrackingMissingFromTheResponseLeavesTheOptionInEffect() async throws {
        // Given latency tracking disabled in code, and a Remote Config that sets other values
        sut.calculateLatency(enabled: false)
        playRemoteConfig(#"{"version": 3, "flush_interval_ms": 1000, "logging_enabled": false}"#)
        initializeAndAwaitRemoteConfig()

        // When
        try await predictSuccessfully()

        // Then no report is sent
        spinRunLoop(for: 0.5)
        XCTAssertTrue(latencyReports.isEmpty)
    }

    @MainActor
    func testLatencyTrackingIsOnWhenNeitherTheRemoteConfigNorTheIntegratorSetsIt() async throws {
        playRemoteConfig(#"{"version": 3}"#)
        initializeAndAwaitRemoteConfig()

        try await predictSuccessfully()

        waitUntil { !self.latencyReports.isEmpty }
        XCTAssertEqual(latencyReports.count, 1)
    }

    @MainActor
    func testLatencyTrackingFollowsTheOptionUntilTheFetchReturns() async throws {
        // Given latency tracking disabled in code, and a Remote Config turning it on that is slow to arrive
        sut.calculateLatency(enabled: false)
        playRemoteConfig(#"{"version": 3, "latency_tracking_enabled": true}"#, delay: 4)
        sut.initialize(token: "test-token")

        // When
        try await predictSuccessfully()

        // Then no report is sent
        spinRunLoop(for: 0.5)
        XCTAssertTrue(latencyReports.isEmpty)
    }

    // MARK: - Each setting on its own

    func testEachOfTheThreeSettingsTakesTheRemoteValueTheOptionOrTheDefaultIndependently() {
        // Remote value for one setting, with Options set for all three
        let allOptions = Self.flushIntervalAndLatencyTrackingOptions
        var output = effectiveValuesLogged(onReceiving: #"{"version": 3, "flush_interval_ms": 2500}"#, configure: allOptions)
        XCTAssertTrue(output.contains("flush interval: 2.5 s (Remote Config)"), output)
        XCTAssertTrue(output.contains("logging: on (Option)"), output)
        XCTAssertTrue(output.contains("latency tracking: off (Option)"), output)

        output = effectiveValuesLogged(onReceiving: #"{"version": 3, "logging_enabled": true}"#, configure: allOptions)
        XCTAssertTrue(output.contains("flush interval: 60.0 s (Option)"), output)
        XCTAssertTrue(output.contains("logging: on (Remote Config)"), output)
        XCTAssertTrue(output.contains("latency tracking: off (Option)"), output)

        output = effectiveValuesLogged(onReceiving: #"{"version": 3, "latency_tracking_enabled": true}"#, configure: allOptions)
        XCTAssertTrue(output.contains("flush interval: 60.0 s (Option)"), output)
        XCTAssertTrue(output.contains("logging: on (Option)"), output)
        XCTAssertTrue(output.contains("latency tracking: on (Remote Config)"), output)

        // Remote value for one setting, with no Option set for the other two
        output = effectiveValuesLogged(onReceiving: #"{"version": 3, "logging_enabled": true}"#, loggingInCode: false)
        XCTAssertTrue(output.contains("flush interval: 10.0 s (default)"), output)
        XCTAssertTrue(output.contains("logging: on (Remote Config)"), output)
        XCTAssertTrue(output.contains("latency tracking: on (default)"), output)
    }

    // MARK: - Wrongly typed values

    func testAWronglyTypedValueIsIgnoredForThatSettingWithoutDiscardingTheRest() {
        // Given Options for all three, so that a value wrongly read would show as something else
        let allOptions = Self.flushIntervalAndLatencyTrackingOptions
        let flushIntervalIgnored = "flush interval: 60.0 s (Option)"
        let loggingIgnored = "logging: on (Option)"
        let latencyTrackingIgnored = "latency tracking: off (Option)"
        let cases: [(field: String, value: String, ignored: String)] = [
            ("flush_interval_ms", #""2000""#, flushIntervalIgnored),
            ("flush_interval_ms", "true", flushIntervalIgnored),
            ("flush_interval_ms", "2000.5", flushIntervalIgnored),
            ("flush_interval_ms", "null", flushIntervalIgnored),
            ("flush_interval_ms", "[2000]", flushIntervalIgnored),
            ("logging_enabled", #""false""#, loggingIgnored),
            ("logging_enabled", "0", loggingIgnored),
            ("logging_enabled", "null", loggingIgnored),
            ("latency_tracking_enabled", #""true""#, latencyTrackingIgnored),
            ("latency_tracking_enabled", "1", latencyTrackingIgnored),
            ("latency_tracking_enabled", "null", latencyTrackingIgnored),
        ]
        for (field, value, ignored) in cases {
            // When the field arrives with the wrong type next to a well-typed one
            let output = effectiveValuesLogged(
                onReceiving: #"{"version": 3, "max_buffer_size": 12, "\#(field)": \#(value)}"#,
                configure: allOptions
            )

            // Then the Option stays in effect for it, and the rest of the response is applied
            XCTAssertTrue(output.contains(ignored), "\(field) \(value): \(output)")
            XCTAssertTrue(output.contains("max buffer size: 12 events (Remote Config)"), "\(field) \(value): \(output)")
        }
    }

    // MARK: - Helpers

    private var latencyReports: [StubNetwork.RecordedRequest] {
        network.requests(toPath: "/api/prediction-latency")
    }

    /// Starts a session and predicts against a Dolphin that answers at once.
    private func predictSuccessfully() async throws {
        network.play(.response(status: 200, json: TestSupport.prediction), forHost: StubNetwork.dolphinHost)
        sut.start(context: "checkout", metadata: nil)
        let response = try await sut.predict(modelId: "model-1").get()
        XCTAssertEqual(response.status, "success")
    }

    private var flushRequests: [StubNetwork.RecordedRequest] {
        network.requests(toPath: "/api/analytic/event")
    }

    private var remoteConfigRequests: [StubNetwork.RecordedRequest] {
        network.requests(toPath: StubNetwork.remoteConfigPath)
    }

    private func playRemoteConfig(_ json: String, delay: TimeInterval = 0) {
        network.play(.response(status: 200, json: json, delay: delay), forPath: StubNetwork.remoteConfigPath)
    }

    /// Calls `initialize`, then waits for the Remote Config request it starts
    /// to be answered and for the SDK to have dealt with the answer.
    private func initializeAndAwaitRemoteConfig() {
        let sentBefore = remoteConfigRequests.count
        sut.initialize(token: "test-token")
        waitUntil { self.remoteConfigRequests.count > sentBefore }
        spinRunLoop(for: 0.3)
    }

    /// Expects nothing to be sent for `quiet` seconds from now, and one flush
    /// request within three seconds after that.
    private func assertOneFlushComes(noSoonerThan quiet: TimeInterval, file: StaticString = #filePath, line: UInt = #line) {
        spinRunLoop(for: quiet)
        XCTAssertTrue(flushRequests.isEmpty, "flushed within \(quiet) s", file: file, line: line)
        waitUntil(timeout: 3) { !self.flushRequests.isEmpty }
        XCTAssertEqual(flushRequests.count, 1, file: file, line: line)
    }

    /// Sets the flush interval and latency tracking Options to values other
    /// than their defaults. With logging enabled in code, all three are set.
    private static let flushIntervalAndLatencyTrackingOptions: (MoveoOne) -> Void = {
        $0.setFlushInterval(interval: 60)
        $0.calculateLatency(enabled: false)
    }

    /// Starts a session and tracks one event, which schedules the flush timer.
    private func startSessionAndTrackOneEvent() {
        sut.start(context: "checkout", metadata: nil)
        sut.track(context: "checkout", moveoOneData: buttonTap())
    }

    /// What a fresh SDK, with logging enabled in code unless told otherwise, logs when `json` arrives
    /// as its Remote Config, which includes each effective value and its source.
    private func effectiveValuesLogged(onReceiving json: String, loggingInCode: Bool = true, configure: (MoveoOne) -> Void = { _ in }) -> String {
        let network = StubNetwork()
        let sut = MoveoOne(session: network.session, remoteConfigRetryDelay: 10)
        if loggingInCode {
            sut.setLogging(enabled: true)
        }
        configure(sut)
        network.play(.response(json: json), forPath: StubNetwork.remoteConfigPath)
        return consoleOutput {
            sut.initialize(token: "test-token")
            waitUntil { !network.requests.isEmpty }
            spinRunLoop(for: 0.3)
        }
    }
}
