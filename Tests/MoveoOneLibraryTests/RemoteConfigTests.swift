import UIKit
import XCTest
@testable import MoveoOneLibrary

final class RemoteConfigTests: XCTestCase {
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

    // MARK: - The request

    func testInitializeFetchesRemoteConfigFromTheEventServiceWithTokenPlatformAndLibraryVersion() throws {
        // When
        sut.initialize(token: "test-token")

        // Then one request goes to the Event Service's Remote Config endpoint
        waitUntil { !self.network.requests.isEmpty }
        spinRunLoop(for: 0.3)
        XCTAssertEqual(network.requests.count, 1)

        let request = try XCTUnwrap(network.requests.first)
        XCTAssertEqual(request.host, "api.moveo.one")
        XCTAssertEqual(request.path, "/api/remote-config")
        XCTAssertEqual(request.method, "GET")
        XCTAssertEqual(request.headers["Authorization"], "test-token")
        XCTAssertEqual(request.query, ["platform": "swift", "lib_version": Constants.libVersion])
    }

    // MARK: - Effective values

    @MainActor
    func testRemotePredictTimeoutIsUsedInPreferenceToTheOption() async throws {
        // Given the Integrator set 300 ms in code and the Remote Config sets 150 ms
        sut.setPredictTimeout(timeoutMs: 300)
        playRemoteConfig(#"{"version": 3, "predict_timeout_ms": 150}"#)

        // When
        initializeAndAwaitRemoteConfig()

        // Then
        let message = await timeoutMessageOfNextPredict()
        XCTAssertEqual(message, "Request timed out after 150 milliseconds")
    }

    @MainActor
    func testRemotePredictTimeoutIsUsedInPreferenceToTheDefault() async throws {
        playRemoteConfig(#"{"version": 3, "predict_timeout_ms": 150}"#)

        initializeAndAwaitRemoteConfig()

        let message = await timeoutMessageOfNextPredict()
        XCTAssertEqual(message, "Request timed out after 150 milliseconds")
    }

    func testRemoteMaxBufferSizeIsUsedInPreferenceToTheOption() {
        // Given the Integrator set 30 events in code and the Remote Config sets 12
        sut.setMaxBufferSize(size: 30)
        playRemoteConfig(#"{"version": 3, "max_buffer_size": 12}"#)

        // When
        initializeAndAwaitRemoteConfig()

        // Then
        assertFlushIsForced(atBufferedEvents: 12)
    }

    func testRemoteMaxBufferSizeIsUsedInPreferenceToTheDefault() {
        playRemoteConfig(#"{"version": 3, "max_buffer_size": 12}"#)

        initializeAndAwaitRemoteConfig()

        assertFlushIsForced(atBufferedEvents: 12)
    }

    @MainActor
    func testPredictTimeoutMissingFromTheResponseLeavesTheOptionInEffectForThatValueOnly() async throws {
        // Given both Options are set, and the Remote Config sets only the max buffer size
        sut.setPredictTimeout(timeoutMs: 300)
        sut.setMaxBufferSize(size: 30)
        playRemoteConfig(#"{"version": 3, "max_buffer_size": 12}"#)

        // When
        initializeAndAwaitRemoteConfig()

        // Then the predict timeout is the Option, and the max buffer size the remote value
        let message = await timeoutMessageOfNextPredict()
        XCTAssertEqual(message, "Request timed out after 300 milliseconds")
        assertFlushIsForced(atBufferedEvents: 12, alreadyBuffered: 1)
    }

    @MainActor
    func testMaxBufferSizeMissingFromTheResponseLeavesTheOptionInEffectForThatValueOnly() async throws {
        // Given both Options are set, and the Remote Config sets only the predict timeout
        sut.setPredictTimeout(timeoutMs: 300)
        sut.setMaxBufferSize(size: 30)
        playRemoteConfig(#"{"version": 3, "predict_timeout_ms": 150}"#)

        // When
        initializeAndAwaitRemoteConfig()

        // Then the max buffer size is the Option, and the predict timeout the remote value
        let message = await timeoutMessageOfNextPredict()
        XCTAssertEqual(message, "Request timed out after 150 milliseconds")
        assertFlushIsForced(atBufferedEvents: 30, alreadyBuffered: 1)
    }

    @MainActor
    func testResponseWithNothingSetLeavesTheDefaultsInEffect() async throws {
        playRemoteConfig(#"{"version": 0}"#)

        initializeAndAwaitRemoteConfig()

        let message = await timeoutMessageOfNextPredict()
        XCTAssertEqual(message, "Request timed out after 500 milliseconds")
        assertFlushIsForced(atBufferedEvents: 500, alreadyBuffered: 1)
    }

    @MainActor
    func testUnknownFieldsInTheResponseAreIgnoredAndCannotChangeAnyHostname() async throws {
        // Given a response carrying fields this SDK does not know, hostnames among them
        playRemoteConfig(#"""
            {"version": 3, "predict_timeout_ms": 150, "max_buffer_size": 12,
             "flush_interval_ms": 2000, "logging_enabled": true, "something_new": {"a": [1, 2]},
             "host": "evil.example", "event_service_host": "evil.example", "dolphin_host": "evil.example"}
            """#)

        // When
        initializeAndAwaitRemoteConfig()

        // Then the known values are applied
        let message = await timeoutMessageOfNextPredict()
        XCTAssertEqual(message, "Request timed out after 150 milliseconds")
        assertFlushIsForced(atBufferedEvents: 12, alreadyBuffered: 1)

        // And every request still went to the fixed hosts
        XCTAssertEqual(
            Set(network.requests.map(\.host)),
            ["api.moveo.one", "dolphin-prod-229920351162.europe-west1.run.app"]
        )
    }

    @MainActor
    func testAWronglyTypedValueIsIgnoredWithoutDiscardingTheRest() async throws {
        sut.setPredictTimeout(timeoutMs: 300)
        playRemoteConfig(#"{"version": 3, "predict_timeout_ms": "fast", "max_buffer_size": 12}"#)

        initializeAndAwaitRemoteConfig()

        let message = await timeoutMessageOfNextPredict()
        XCTAssertEqual(message, "Request timed out after 300 milliseconds")
        assertFlushIsForced(atBufferedEvents: 12, alreadyBuffered: 1)
    }

    @MainActor
    func testAValueThatIsNotAWholeNumberIsIgnoredNotClamped() async throws {
        // Given an Option of 300 ms, so that a value read as a number would show as something else
        for value in ["true", "150.5", "1e30", "null", "[150]"] {
            let network = StubNetwork()
            let sut = MoveoOne(session: network.session, remoteConfigRetryDelay: 0.3)
            sut.setPredictTimeout(timeoutMs: 300)
            network.play(.response(json: #"{"version": 3, "predict_timeout_ms": \#(value)}"#), forPath: StubNetwork.remoteConfigPath)

            sut.initialize(token: "test-token")
            spinRunLoop(for: 0.5)

            let message = await timeoutMessageOfNextPredict(of: sut, on: network)
            XCTAssertEqual(message, "Request timed out after 300 milliseconds", value)
        }
    }

    // MARK: - Clamping of received values

    @MainActor
    func testReceivedPredictTimeoutAtTheLowerLimitIsUsedUnchanged() async throws {
        playRemoteConfig(#"{"version": 1, "predict_timeout_ms": 100}"#)
        initializeAndAwaitRemoteConfig()
        let message = await timeoutMessageOfNextPredict()
        XCTAssertEqual(message, "Request timed out after 100 milliseconds")
    }

    @MainActor
    func testReceivedPredictTimeoutOneBelowTheLowerLimitIsClampedTo100ms() async throws {
        // Given an Option well above, so that only clamping explains 100
        sut.setPredictTimeout(timeoutMs: 300)
        playRemoteConfig(#"{"version": 1, "predict_timeout_ms": 99}"#)
        initializeAndAwaitRemoteConfig()
        let message = await timeoutMessageOfNextPredict()
        XCTAssertEqual(message, "Request timed out after 100 milliseconds")
    }

    @MainActor
    func testReceivedPredictTimeoutAtTheUpperLimitIsUsedUnchanged() async throws {
        playRemoteConfig(#"{"version": 1, "predict_timeout_ms": 5000}"#)
        initializeAndAwaitRemoteConfig()
        let message = await timeoutMessageOfNextPredict()
        XCTAssertEqual(message, "Request timed out after 5000 milliseconds")
    }

    @MainActor
    func testReceivedPredictTimeoutOneAboveTheUpperLimitIsClampedTo5000ms() async throws {
        playRemoteConfig(#"{"version": 1, "predict_timeout_ms": 5001}"#)
        initializeAndAwaitRemoteConfig()
        let message = await timeoutMessageOfNextPredict()
        XCTAssertEqual(message, "Request timed out after 5000 milliseconds")
    }

    func testReceivedMaxBufferSizeAtTheLowerLimitIsUsedUnchanged() {
        playRemoteConfig(#"{"version": 1, "max_buffer_size": 10}"#)
        initializeAndAwaitRemoteConfig()
        assertFlushIsForced(atBufferedEvents: 10)
    }

    func testReceivedMaxBufferSizeOneBelowTheLowerLimitIsClampedTo10() {
        playRemoteConfig(#"{"version": 1, "max_buffer_size": 9}"#)
        initializeAndAwaitRemoteConfig()
        assertFlushIsForced(atBufferedEvents: 10)
    }

    func testReceivedMaxBufferSizeAtTheUpperLimitIsUsedUnchanged() {
        playRemoteConfig(#"{"version": 1, "max_buffer_size": 5000}"#)
        initializeAndAwaitRemoteConfig()
        assertFlushIsForced(atBufferedEvents: 5000)
    }

    func testReceivedMaxBufferSizeOneAboveTheUpperLimitIsClampedTo5000() {
        playRemoteConfig(#"{"version": 1, "max_buffer_size": 5001}"#)
        initializeAndAwaitRemoteConfig()
        assertFlushIsForced(atBufferedEvents: 5000)
    }

    // MARK: - Arriving mid-session

    @MainActor
    func testRemoteConfigArrivingMidSessionAppliesToTheNextPredict() async throws {
        // Given a session whose predict calls use the Option of 300 ms
        sut.setPredictTimeout(timeoutMs: 300)
        let before = await timeoutMessageOfNextPredict()
        XCTAssertEqual(before, "Request timed out after 300 milliseconds")

        // When a Remote Config arrives
        playRemoteConfig(#"{"version": 3, "predict_timeout_ms": 150}"#)
        initializeAndAwaitRemoteConfig()

        // Then the next predict in the same session uses it
        let after = await timeoutMessageOfNextPredict()
        XCTAssertEqual(after, "Request timed out after 150 milliseconds")
    }

    func testRemoteConfigArrivingMidSessionAppliesToTheNextBufferCheck() throws {
        // Given a session with 15 buffered events, far below the default max buffer size
        sut.start(context: "checkout", metadata: nil)
        for _ in 1...14 {
            sut.track(context: "checkout", moveoOneData: buttonTap())
        }

        // When a Remote Config arrives with a max buffer size below that
        playRemoteConfig(#"{"version": 3, "max_buffer_size": 10}"#)
        initializeAndAwaitRemoteConfig()

        // Then its arrival sends nothing by itself
        XCTAssertTrue(flushRequests.isEmpty)

        // And the next tracked event forces one flush carrying all 16 events
        sut.track(context: "checkout", moveoOneData: buttonTap())
        waitUntil { !self.flushRequests.isEmpty }
        XCTAssertEqual(flushRequests.count, 1)
        XCTAssertEqual(events(in: try XCTUnwrap(flushRequests.first)).count, 16)
    }

    // MARK: - When a fetch is made

    func testInitializeWithAnEmptyTokenStartsNoRequest() {
        sut.initialize(token: "")

        spinRunLoop(for: 0.5)
        XCTAssertTrue(network.requests.isEmpty)
    }

    func testInitializeReturnsWithoutWaitingForTheRequestOnTheMainThread() {
        // Given an Event Service that takes two seconds to answer
        playRemoteConfig(#"{"version": 3, "predict_timeout_ms": 150}"#, delay: 2)
        XCTAssertTrue(Thread.isMainThread)

        // When
        let started = Date()
        sut.initialize(token: "test-token")
        let elapsed = Date().timeIntervalSince(started)

        // Then it has returned long before the answer, and the request is on its way
        XCTAssertLessThan(elapsed, 0.2)
        waitUntil { !self.remoteConfigRequests.isEmpty }
        XCTAssertEqual(remoteConfigRequests.count, 1)
    }

    func testInitializeReturnsWithoutWaitingForTheRequestOnABackgroundThread() {
        // Given an Event Service that takes two seconds to answer
        playRemoteConfig(#"{"version": 3, "predict_timeout_ms": 150}"#, delay: 2)
        let sut = self.sut!
        let returned = expectation(description: "initialize returned")
        var elapsed: TimeInterval = .infinity

        // When
        Thread.detachNewThread {
            let started = Date()
            sut.initialize(token: "test-token")
            elapsed = Date().timeIntervalSince(started)
            returned.fulfill()
        }

        // Then
        wait(for: [returned], timeout: 1)
        XCTAssertLessThan(elapsed, 0.2)
        waitUntil { !self.remoteConfigRequests.isEmpty }
        XCTAssertEqual(remoteConfigRequests.count, 1)
    }

    @MainActor
    func testTrackingFlushingAndPredictDoNotWaitForTheFetch() async throws {
        // Given Options of 300 ms and 12 events, and an Event Service that takes three seconds to answer
        sut.setPredictTimeout(timeoutMs: 300)
        sut.setMaxBufferSize(size: 12)
        playRemoteConfig(#"{"version": 3, "predict_timeout_ms": 150, "max_buffer_size": 30}"#, delay: 3)
        let started = Date()
        sut.initialize(token: "test-token")

        // Then predict answers meanwhile, on the Option
        let message = await timeoutMessageOfNextPredict()
        XCTAssertEqual(message, "Request timed out after 300 milliseconds")

        // And events are tracked and flushed meanwhile, on the Option
        assertFlushIsForced(atBufferedEvents: 12, alreadyBuffered: 1)
        XCTAssertLessThan(Date().timeIntervalSince(started), 2.5)
    }

    @MainActor
    func testTrackingFlushingAndPredictDoNotWaitForTheRetry() async throws {
        // Given a fetch that fails at once and a retry that is three seconds away
        sut = MoveoOne(session: network.session, remoteConfigRetryDelay: 3)
        sut.setPredictTimeout(timeoutMs: 300)
        sut.setMaxBufferSize(size: 12)
        network.play(.failure(.notConnectedToInternet), forPath: StubNetwork.remoteConfigPath)
        let started = Date()
        initializeAndAwaitRemoteConfig()

        // Then predict answers meanwhile, on the Option
        let message = await timeoutMessageOfNextPredict()
        XCTAssertEqual(message, "Request timed out after 300 milliseconds")

        // And events are tracked and flushed meanwhile, on the Option
        assertFlushIsForced(atBufferedEvents: 12, alreadyBuffered: 1)
        XCTAssertLessThan(Date().timeIntervalSince(started), 2.5)
        XCTAssertEqual(remoteConfigRequests.count, 1)
    }

    @MainActor
    func testInitializeAgainWithTheSameTokenAfterASuccessStartsNoRequestAndKeepsTheValues() async throws {
        // Given a fetch that succeeded
        playRemoteConfig(#"{"version": 3, "predict_timeout_ms": 150}"#)
        initializeAndAwaitRemoteConfig()

        // When initialize is called again with the same Token, as an app might on every screen
        sut.initialize(token: "test-token")
        sut.initialize(token: "test-token")
        spinRunLoop(for: 0.5)

        // Then there was only ever the one request, and its values are still in effect
        XCTAssertEqual(remoteConfigRequests.count, 1)
        let message = await timeoutMessageOfNextPredict()
        XCTAssertEqual(message, "Request timed out after 150 milliseconds")
    }

    func testSuccessWithNothingSetAlsoCountsAsFetched() {
        // Given a fetch that succeeded for an Organization that set nothing
        playRemoteConfig(#"{"version": 0}"#)
        initializeAndAwaitRemoteConfig()

        // When
        sut.initialize(token: "test-token")
        spinRunLoop(for: 0.5)

        // Then
        XCTAssertEqual(remoteConfigRequests.count, 1)
    }

    func testInitializeAgainWithTheSameTokenAfterAFailureStartsOneNewRequestWithItsOwnRetry() {
        // Given a fetch and its retry both failed
        playRemoteConfig("{}", status: 503)
        sut.initialize(token: "test-token")
        waitUntil { self.remoteConfigRequests.count == 2 }
        spinRunLoop(for: 1)
        XCTAssertEqual(remoteConfigRequests.count, 2)

        // When
        sut.initialize(token: "test-token")

        // Then one new request is made, and retried once
        waitUntil { self.remoteConfigRequests.count == 4 }
        spinRunLoop(for: 1)
        XCTAssertEqual(remoteConfigRequests.count, 4)
    }

    @MainActor
    func testRepeatedInitializeBeforeTheFirstResponseStillLeadsToTheFetchedValues() async throws {
        // Given an Event Service that takes a moment to answer
        playRemoteConfig(#"{"version": 3, "predict_timeout_ms": 150}"#, delay: 0.3)

        // When initialize is called twice before the answer
        sut.initialize(token: "test-token")
        sut.initialize(token: "test-token")
        spinRunLoop(for: 1)

        // Then at most one request per call was made, and the values are in effect
        XCTAssertTrue((1...2).contains(remoteConfigRequests.count), "\(remoteConfigRequests.count)")
        let message = await timeoutMessageOfNextPredict()
        XCTAssertEqual(message, "Request timed out after 150 milliseconds")
    }

    func testReturningToTheForegroundMakesNoRemoteConfigRequest() {
        // Given a fetch that succeeded
        playRemoteConfig(#"{"version": 3, "predict_timeout_ms": 150}"#)
        initializeAndAwaitRemoteConfig()

        // When the app goes to the background and comes back
        for name in [UIApplication.didEnterBackgroundNotification, UIApplication.willEnterForegroundNotification, UIApplication.didBecomeActiveNotification] {
            NotificationCenter.default.post(name: name, object: nil)
        }
        spinRunLoop(for: 0.5)

        // Then
        XCTAssertEqual(remoteConfigRequests.count, 1)
    }

    @MainActor
    func testAFreshSDKStartsWithNoRemoteConfigEvenAfterAnEarlierOneFetchedSuccessfully() async throws {
        // Given an SDK that fetched a Remote Config, as in an earlier launch
        playRemoteConfig(#"{"version": 3, "predict_timeout_ms": 150, "max_buffer_size": 12}"#)
        initializeAndAwaitRemoteConfig()

        // When a new SDK starts with the same Token and its fetch gets no answer
        network.play(.failure(.notConnectedToInternet), forPath: StubNetwork.remoteConfigPath)
        sut = MoveoOne(session: network.session, remoteConfigRetryDelay: 0.3)
        initializeAndAwaitRemoteConfig()

        // Then it runs on the defaults: nothing was kept from the earlier one
        let message = await timeoutMessageOfNextPredict()
        XCTAssertEqual(message, "Request timed out after 500 milliseconds")
        assertFlushIsForced(atBufferedEvents: 500, alreadyBuffered: 1)
    }

    // MARK: - Failures and the retry

    @MainActor
    func testAFetchThatMayPassOnASecondAttemptIsRetriedExactlyOnceAndKeepsTheValuesItHad() async throws {
        let failures: [(String, StubNetwork.Playback)] = [
            ("no network", .failure(.notConnectedToInternet)),
            ("connection lost", .failure(.networkConnectionLost)),
            ("timeout", .failure(.timedOut)),
            ("500", .response(status: 500, json: #"{"version": 3, "predict_timeout_ms": 150}"#)),
            ("503", .response(status: 503, json: "")),
            ("599", .response(status: 599, json: "")),
        ]
        for (name, failure) in failures {
            // Given an Option, and a fetch that keeps failing this way
            let network = StubNetwork()
            let sut = MoveoOne(session: network.session, remoteConfigRetryDelay: 0.3)
            sut.setPredictTimeout(timeoutMs: 300)
            network.play(failure, forPath: StubNetwork.remoteConfigPath)

            // When
            sut.initialize(token: "test-token")
            spinRunLoop(for: 1.5)

            // Then it was tried twice and no more, and the Option is still in effect
            XCTAssertEqual(network.requests(toPath: StubNetwork.remoteConfigPath).count, 2, name)
            let message = await timeoutMessageOfNextPredict(of: sut, on: network)
            XCTAssertEqual(message, "Request timed out after 300 milliseconds", name)
        }
    }

    @MainActor
    func testAFetchThatWouldFailTheSameWayAgainIsNotRetriedAndKeepsTheValuesItHad() async throws {
        let failures: [(String, StubNetwork.Playback)] = [
            ("400", .response(status: 400, json: #"{"version": 3, "predict_timeout_ms": 150}"#)),
            ("rejected Token", .response(status: 401, json: #"{"detail": "Invalid token"}"#)),
            ("403", .response(status: 403, json: "")),
            ("404", .response(status: 404, json: "")),
            ("499", .response(status: 499, json: "")),
            ("not JSON", .response(status: 200, json: "<html>gateway</html>")),
            ("empty body", .response(status: 200, json: "")),
            ("JSON that is not an object", .response(status: 200, json: "[150]")),
            ("non-200 success", .response(status: 204, json: #"{"version": 3, "predict_timeout_ms": 150}"#)),
        ]
        for (name, failure) in failures {
            // Given an Option, and a fetch that fails this way
            let network = StubNetwork()
            let sut = MoveoOne(session: network.session, remoteConfigRetryDelay: 0.3)
            sut.setPredictTimeout(timeoutMs: 300)
            network.play(failure, forPath: StubNetwork.remoteConfigPath)

            // When
            sut.initialize(token: "test-token")
            spinRunLoop(for: 1)

            // Then it was tried once, and the Option is still in effect
            XCTAssertEqual(network.requests(toPath: StubNetwork.remoteConfigPath).count, 1, name)
            let message = await timeoutMessageOfNextPredict(of: sut, on: network)
            XCTAssertEqual(message, "Request timed out after 300 milliseconds", name)
        }
    }

    @MainActor
    func testARetryThatSucceedsPutsItsValuesIntoEffect() async throws {
        // Given the first attempt gets no answer
        network.play(.failure(.notConnectedToInternet), forPath: StubNetwork.remoteConfigPath)
        sut.initialize(token: "test-token")
        waitUntil { self.remoteConfigRequests.count == 1 }

        // When the network is back by the time of the retry
        playRemoteConfig(#"{"version": 3, "predict_timeout_ms": 150}"#)
        waitUntil { self.remoteConfigRequests.count == 2 }
        spinRunLoop(for: 0.3)

        // Then
        let message = await timeoutMessageOfNextPredict()
        XCTAssertEqual(message, "Request timed out after 150 milliseconds")
    }

    func testARetryDueAfterTheTokenHasChangedMakesNoRequest() {
        // Given a failed fetch for one Token, with its retry pending
        playRemoteConfig("{}", status: 503)
        sut.initialize(token: "first-token")
        waitUntil { self.remoteConfigRequests.count == 1 }

        // When the Token changes before the retry is due
        playRemoteConfig(#"{"version": 1}"#)
        sut.initialize(token: "second-token")
        spinRunLoop(for: 1)

        // Then the only further request is the new Token's
        XCTAssertEqual(remoteConfigRequests.map { $0.headers["Authorization"] }, ["first-token", "second-token"])
    }

    func testARetryDueAfterRemoteValuesHaveArrivedForTheTokenMakesNoRequest() {
        // Given a failed fetch, with its retry pending
        playRemoteConfig("{}", status: 503)
        sut.initialize(token: "test-token")
        waitUntil { self.remoteConfigRequests.count == 1 }
        spinRunLoop(for: 0.05)

        // When a repeated initialize fetches successfully before the retry is due
        playRemoteConfig(#"{"version": 3, "predict_timeout_ms": 150}"#)
        sut.initialize(token: "test-token")
        spinRunLoop(for: 1)

        // Then the retry made no request
        XCTAssertEqual(remoteConfigRequests.count, 2)
    }

    func testTheRetryIsMadeFiveSecondsAfterTheFailure() {
        // Given an SDK built as Integrators get it, and a fetch that fails at once
        sut = MoveoOne(session: network.session)
        playRemoteConfig("{}", status: 503)
        sut.initialize(token: "test-token")
        waitUntil { self.remoteConfigRequests.count == 1 }
        let failed = Date()

        // Then no retry is made in the first four and a half seconds
        spinRunLoop(for: 4.5)
        XCTAssertEqual(remoteConfigRequests.count, 1)

        // And it is made at five
        waitUntil { self.remoteConfigRequests.count == 2 }
        XCTAssertEqual(Date().timeIntervalSince(failed), 5, accuracy: 0.5)
    }

    func testTheRequestGivesUpAfterTenSecondsAndIsThenTreatedAsATimeout() {
        // Given an Event Service that never answers in time
        playRemoteConfig(#"{"version": 3, "predict_timeout_ms": 150}"#, delay: 30)
        sut.initialize(token: "test-token")
        waitUntil { self.remoteConfigRequests.count == 1 }
        let sent = Date()

        // Then the SDK is still waiting after nine seconds
        spinRunLoop(for: 9)
        XCTAssertEqual(remoteConfigRequests.count, 1)

        // And at ten it gives up, which shows as the retry a timeout gets
        waitUntil { self.remoteConfigRequests.count == 2 }
        XCTAssertEqual(Date().timeIntervalSince(sent), 10.3, accuracy: 0.7)
    }

    // MARK: - Changing Token

    @MainActor
    func testInitializeWithADifferentTokenDropsThePreviousValuesAndFetchesForTheNewOne() async throws {
        // Given values fetched for one Token
        playRemoteConfig(#"{"version": 3, "predict_timeout_ms": 150, "max_buffer_size": 12}"#)
        initializeAndAwaitRemoteConfig(token: "first-token")

        // When the SDK is initialized with another Token, whose Organization sets only the max buffer size
        playRemoteConfig(#"{"version": 8, "max_buffer_size": 14}"#, delay: 0.5)
        sut.initialize(token: "second-token")

        // Then the first Token's values are out of effect at once
        let whileFetching = await timeoutMessageOfNextPredict()
        XCTAssertEqual(whileFetching, "Request timed out after 500 milliseconds")

        // And the second Token's are fetched and applied
        waitUntil { self.remoteConfigRequests.count == 2 }
        spinRunLoop(for: 0.8)
        XCTAssertEqual(remoteConfigRequests.map { $0.headers["Authorization"] }, ["first-token", "second-token"])
        let message = await timeoutMessageOfNextPredict()
        XCTAssertEqual(message, "Request timed out after 500 milliseconds")
        assertFlushIsForced(atBufferedEvents: 14, alreadyBuffered: 1)
    }

    @MainActor
    func testALateResponseForThePreviousTokenIsDiscarded() async throws {
        // Given a fetch for one Token that is slow to answer
        playRemoteConfig(#"{"version": 3, "predict_timeout_ms": 150}"#, delay: 0.5)
        sut.initialize(token: "first-token")
        waitUntil { self.remoteConfigRequests.count == 1 }

        // When the Token changes, and the new Token's Organization has set nothing
        playRemoteConfig(#"{"version": 0}"#)
        initializeAndAwaitRemoteConfig(token: "second-token")

        // And the first Token's answer arrives after that
        spinRunLoop(for: 0.8)

        // Then it is not put into effect
        let message = await timeoutMessageOfNextPredict()
        XCTAssertEqual(message, "Request timed out after 500 milliseconds")
    }

    @MainActor
    func testInitializeWithAnEmptyTokenAfterARealOneDropsItsValuesAndStartsNoRequest() async throws {
        playRemoteConfig(#"{"version": 3, "predict_timeout_ms": 150}"#)
        initializeAndAwaitRemoteConfig(token: "first-token")

        sut.initialize(token: "")
        spinRunLoop(for: 0.5)

        XCTAssertEqual(remoteConfigRequests.count, 1)
        let message = await timeoutMessageOfNextPredict()
        XCTAssertEqual(message, "Request timed out after 500 milliseconds")
    }

    func testConcurrentInitializeCallsWithDifferentTokensLeaveOneTokenInUseForRequestsAndRemoteConfigAlike() {
        // Given two threads that keep initializing with different Tokens while a third reads the Token
        playRemoteConfig(#"{"version": 3, "predict_timeout_ms": 150}"#)
        let sut = self.sut!
        let finished = expectation(description: "threads finished")
        finished.expectedFulfillmentCount = 3
        for token in ["first-token", "second-token"] {
            Thread.detachNewThread {
                for _ in 1...50 { sut.initialize(token: token) }
                finished.fulfill()
            }
        }
        Thread.detachNewThread {
            for _ in 1...200 { _ = sut.getToken() }
            finished.fulfill()
        }
        wait(for: [finished], timeout: 10)

        // When every fetch they started has been answered
        var sent = -1
        while sent != remoteConfigRequests.count {
            sent = remoteConfigRequests.count
            spinRunLoop(for: 0.5)
        }

        // Then the Token in use is one of the two
        let token = sut.getToken()
        XCTAssertTrue(["first-token", "second-token"].contains(token), token)

        // And the Remote Config held is that Token's: initializing with it again fetches nothing
        sut.initialize(token: token)
        spinRunLoop(for: 0.5)
        XCTAssertEqual(remoteConfigRequests.count, sent)
    }

    @MainActor
    func testReturningToAnEarlierTokenFetchesItsRemoteConfigAgain() async throws {
        playRemoteConfig(#"{"version": 3, "predict_timeout_ms": 150}"#)
        initializeAndAwaitRemoteConfig(token: "first-token")
        initializeAndAwaitRemoteConfig(token: "second-token")
        playRemoteConfig(#"{"version": 4, "predict_timeout_ms": 200}"#)

        initializeAndAwaitRemoteConfig(token: "first-token")

        XCTAssertEqual(remoteConfigRequests.count, 3)
        let message = await timeoutMessageOfNextPredict()
        XCTAssertEqual(message, "Request timed out after 200 milliseconds")
    }

    // MARK: - Logging

    func testEffectiveValuesAndTheirSourcesAreLoggedWhenAnOptionChanges() {
        // Given logging is enabled
        sut.setLogging(enabled: true)

        // When one Option is set
        let output = consoleOutput {
            sut.setMaxBufferSize(size: 30)
        }

        // Then each effective value is logged with where it comes from
        XCTAssertTrue(output.contains("predict timeout: 500 ms (default)"), output)
        XCTAssertTrue(output.contains("max buffer size: 30 events (Option)"), output)
    }

    func testEffectiveValuesAndTheirSourcesAreLoggedWhenTheRemoteConfigArrives() {
        // Given logging is enabled and one Option is set
        sut.setLogging(enabled: true)
        sut.setMaxBufferSize(size: 30)
        playRemoteConfig(#"{"version": 3, "predict_timeout_ms": 150}"#)

        // When the Remote Config arrives
        let output = consoleOutput {
            initializeAndAwaitRemoteConfig()
        }

        // Then each effective value is logged with where it comes from
        XCTAssertTrue(output.contains("predict timeout: 150 ms (Remote Config)"), output)
        XCTAssertTrue(output.contains("max buffer size: 30 events (Option)"), output)
    }

    func testEffectiveValuesAndTheirSourcesAreLoggedWhenATokenChangeDropsTheRemoteConfig() {
        // Given logging is enabled and a Remote Config is in effect
        sut.setLogging(enabled: true)
        playRemoteConfig(#"{"version": 3, "predict_timeout_ms": 150}"#)
        initializeAndAwaitRemoteConfig(token: "first-token")
        playRemoteConfig("{}", status: 401)

        // When the Token changes
        let output = consoleOutput {
            initializeAndAwaitRemoteConfig(token: "second-token")
        }

        // Then the values now in effect are logged
        XCTAssertTrue(output.contains("predict timeout: 500 ms (default)"), output)
        XCTAssertTrue(output.contains("max buffer size: 500 events (default)"), output)
    }

    func testAFailedFetchIsLoggedWhenLoggingIsEnabled() {
        let failures: [(StubNetwork.Playback, String)] = [
            (.failure(.notConnectedToInternet), "Remote Config fetch failed: no response from the network"),
            (.response(status: 503, json: ""), "Remote Config fetch failed: status 503"),
            (.response(status: 401, json: ""), "Remote Config fetch failed: status 401"),
            (.response(status: 200, json: "<html>"), "Remote Config fetch failed: undecodable body"),
        ]
        for (failure, expected) in failures {
            let network = StubNetwork()
            let sut = MoveoOne(session: network.session, remoteConfigRetryDelay: 10)
            sut.setLogging(enabled: true)
            network.play(failure, forPath: StubNetwork.remoteConfigPath)

            let output = consoleOutput {
                sut.initialize(token: "test-token")
                spinRunLoop(for: 0.5)
            }

            XCTAssertTrue(output.contains(expected), "\(expected) not in: \(output)")
        }
    }

    func testNothingIsLoggedAboutRemoteConfigWhenLoggingIsDisabled() {
        playRemoteConfig("{}", status: 503)

        let output = consoleOutput {
            sut.setMaxBufferSize(size: 30)
            sut.initialize(token: "test-token")
            spinRunLoop(for: 1)
            playRemoteConfig(#"{"version": 3, "predict_timeout_ms": 150}"#)
            initializeAndAwaitRemoteConfig()
        }

        XCTAssertEqual(output, "")
    }

    // MARK: - Helpers

    private var flushRequests: [StubNetwork.RecordedRequest] {
        network.requests(toPath: "/api/analytic/event")
    }

    private func playRemoteConfig(_ json: String, status: Int = 200, delay: TimeInterval = 0) {
        network.play(.response(status: status, json: json, delay: delay), forPath: StubNetwork.remoteConfigPath)
    }

    /// Calls `initialize`, then waits for the Remote Config request it starts
    /// to be answered and for the SDK to have dealt with the answer.
    private func initializeAndAwaitRemoteConfig(token: String = "test-token") {
        let sentBefore = remoteConfigRequests.count
        sut.initialize(token: token)
        waitUntil { self.remoteConfigRequests.count > sentBefore }
        spinRunLoop(for: 0.3)
    }

    /// Starts a session if there is none and predicts against a Dolphin that
    /// never answers in time, so the result states the predict timeout in effect.
    private func timeoutMessageOfNextPredict() async -> String? {
        await timeoutMessageOfNextPredict(of: sut, on: network)
    }

    private func timeoutMessageOfNextPredict(of sut: MoveoOne, on network: StubNetwork) async -> String? {
        network.play(.response(status: 200, json: TestSupport.prediction, delay: 8), forHost: StubNetwork.dolphinHost)
        sut.calculateLatency(enabled: false)
        sut.start(context: "checkout", metadata: nil)
        guard case .success(let response) = await sut.predict(modelId: "model-1") else { return nil }
        XCTAssertEqual(response.status, "timeout")
        return response.message
    }

    /// Tracks up to one event short of `count` and expects no flush, then
    /// tracks one more and expects a flush carrying `count` events.
    /// `alreadyBuffered` is the number of events a started session holds.
    private func assertFlushIsForced(atBufferedEvents count: Int, alreadyBuffered: Int = 0, file: StaticString = #filePath, line: UInt = #line) {
        let flushedBefore = flushRequests.count
        var buffered = alreadyBuffered
        if buffered == 0 {
            sut.start(context: "checkout", metadata: nil)
            buffered = 1
        }
        while buffered < count - 1 {
            sut.track(context: "checkout", moveoOneData: buttonTap())
            buffered += 1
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
}
