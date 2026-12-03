import Foundation

/// The one place that decides which value is in effect: the Remote Config
/// value if one is set, otherwise the Option the Integrator set in code,
/// otherwise the built-in default. It also holds the Token, so that the Token
/// sent on requests and the Token whose Remote Config is in effect are one
/// value and cannot disagree. Safe to read while another thread changes it.
final class EffectiveValues: @unchecked Sendable {

    static let defaultPredictTimeoutMs = 500
    static let defaultMaxBufferSize = 500
    static let defaultFlushIntervalSeconds = 10
    static let defaultLoggingEnabled = false
    static let defaultLatencyTrackingEnabled = true

    /// The allowed ranges. They are fixed here on purpose: nothing read at
    /// run time can widen them. The first two apply to Options and to values
    /// received in a Remote Config alike.
    static let predictTimeoutMsRange = 100...5000
    static let maxBufferSizeRange = 10...5000
    /// For a received value only: the flush interval Option is not clamped.
    static let flushIntervalMsRange = 1000...300_000

    private struct Options {
        var predictTimeoutMs: Int?
        var maxBufferSize: Int?
        /// In whole seconds, as the Integrator gave it.
        var flushIntervalSeconds: Int?
        var loggingEnabled: Bool?
        var latencyTrackingEnabled: Bool?
    }

    private struct State {
        var options = Options()
        /// The Token in use: sent on every request, and the one whose Remote
        /// Config is in use or awaited.
        var token = ""
        /// Whether the Integrator left Remote Config on. While it is off no
        /// Remote Config is fetched, held or put into effect.
        var remoteConfigEnabled = true
        /// The Remote Config fetched for `token` in this launch, already
        /// clamped. `nil` until a fetch succeeds and whenever Remote Config
        /// is off, which reads as version 0 with nothing set.
        var remoteConfig: RemoteConfig?
    }

    private let lock = NSLock()
    private var state = State()

    /// The Token in use, as last given to `use(token:remoteConfigEnabled:)`.
    var token: String {
        read { $0.token }
    }

    private static func predictTimeoutMs(in state: State) -> Int {
        state.remoteConfig?.predictTimeoutMs ?? state.options.predictTimeoutMs ?? defaultPredictTimeoutMs
    }

    /// What one `predict` call runs under: its predict timeout and the
    /// version of the Remote Config in effect, 0 when none has been fetched.
    /// Both are taken at the same moment, so a Remote Config arriving
    /// meanwhile cannot leave the timeout of one beside the version of
    /// another.
    var valuesForOnePredict: (timeoutMs: Int, remoteConfigVersion: Int) {
        read { (Self.predictTimeoutMs(in: $0), $0.remoteConfig?.version ?? 0) }
    }

    var maxBufferSize: Int {
        read { $0.remoteConfig?.maxBufferSize ?? $0.options.maxBufferSize } ?? Self.defaultMaxBufferSize
    }

    /// The flush interval in seconds. The Remote Config holds it in
    /// milliseconds and the Option in whole seconds; this is either, as the
    /// length of time the flush timer is scheduled for.
    var flushInterval: TimeInterval {
        read { Self.flushInterval(in: $0) }
    }

    private static func flushInterval(in state: State) -> TimeInterval {
        if let remoteMs = state.remoteConfig?.flushIntervalMs {
            return TimeInterval(remoteMs) / 1000
        }
        return TimeInterval(state.options.flushIntervalSeconds ?? defaultFlushIntervalSeconds)
    }

    var loggingEnabled: Bool {
        read { Self.loggingEnabled(in: $0) }
    }

    var latencyTrackingEnabled: Bool {
        read { Self.latencyTrackingEnabled(in: $0) }
    }

    private static func loggingEnabled(in state: State) -> Bool {
        state.remoteConfig?.loggingEnabled ?? state.options.loggingEnabled ?? defaultLoggingEnabled
    }

    private static func latencyTrackingEnabled(in state: State) -> Bool {
        state.remoteConfig?.latencyTrackingEnabled ?? state.options.latencyTrackingEnabled ?? defaultLatencyTrackingEnabled
    }

    /// One line per effective value, stating the value and where it comes
    /// from, all taken at the same moment.
    var logDescription: [String] {
        read { state in
            func source(remote: Any?, option: Any?) -> String {
                remote != nil ? "Remote Config" : option != nil ? "Option" : "default"
            }
            let remote = state.remoteConfig
            let options = state.options
            let predictTimeoutMs = Self.predictTimeoutMs(in: state)
            let maxBufferSize = remote?.maxBufferSize ?? options.maxBufferSize ?? Self.defaultMaxBufferSize
            let loggingEnabled = Self.loggingEnabled(in: state)
            let latencyTrackingEnabled = Self.latencyTrackingEnabled(in: state)
            return [
                "predict timeout: \(predictTimeoutMs) ms (\(source(remote: remote?.predictTimeoutMs, option: options.predictTimeoutMs)))",
                "max buffer size: \(maxBufferSize) events (\(source(remote: remote?.maxBufferSize, option: options.maxBufferSize)))",
                "flush interval: \(Self.flushInterval(in: state)) s (\(source(remote: remote?.flushIntervalMs, option: options.flushIntervalSeconds)))",
                "logging: \(loggingEnabled ? "on" : "off") (\(source(remote: remote?.loggingEnabled, option: options.loggingEnabled)))",
                "latency tracking: \(latencyTrackingEnabled ? "on" : "off") (\(source(remote: remote?.latencyTrackingEnabled, option: options.latencyTrackingEnabled)))",
            ]
        }
    }

    /// Sets the predict timeout Option and returns the value applied, which
    /// differs from `requested` when that was outside the allowed range.
    func setPredictTimeoutOption(ms requested: Int) -> Int {
        let applied = Self.clamp(requested, to: Self.predictTimeoutMsRange)
        write { $0.options.predictTimeoutMs = applied }
        return applied
    }

    /// Sets the max buffer size Option and returns the value applied, which
    /// differs from `requested` when that was outside the allowed range.
    func setMaxBufferSizeOption(events requested: Int) -> Int {
        let applied = Self.clamp(requested, to: Self.maxBufferSizeRange)
        write { $0.options.maxBufferSize = applied }
        return applied
    }

    /// Sets the flush interval Option, in whole seconds. It is not clamped.
    func setFlushIntervalOption(seconds: Int) {
        write { $0.options.flushIntervalSeconds = seconds }
    }

    func setLoggingOption(enabled: Bool) {
        write { $0.options.loggingEnabled = enabled }
    }

    func setLatencyTrackingOption(enabled: Bool) {
        write { $0.options.latencyTrackingEnabled = enabled }
    }

    // MARK: - Remote Config

    /// Makes `token` the Token in use and turns Remote Config on or off. A
    /// Remote Config that was fetched for another Token, or that is held as
    /// Remote Config is turned off, is dropped in the same step; returns
    /// whether one was.
    func use(token: String, remoteConfigEnabled: Bool) -> Bool {
        write { state in
            let keepsRemoteConfig = remoteConfigEnabled && state.token == token
            state.token = token
            state.remoteConfigEnabled = remoteConfigEnabled
            guard !keepsRemoteConfig, state.remoteConfig != nil else { return false }
            state.remoteConfig = nil
            return true
        }
    }

    /// Whether a fetch for `token` is still worth making: Remote Config is
    /// on, `token` is the Token in use, and no Remote Config has been fetched
    /// for it in this launch.
    func awaitsRemoteConfig(forToken token: String) -> Bool {
        read { $0.remoteConfigEnabled && $0.token == token && $0.remoteConfig == nil }
    }

    /// Puts a fetched Remote Config into effect as a whole, its values clamped
    /// to the allowed ranges. One fetched for a Token no longer in use, or
    /// arriving after Remote Config was turned off, is discarded; returns
    /// whether it was applied.
    func apply(_ remoteConfig: RemoteConfig, fetchedForToken token: String) -> Bool {
        var clamped = remoteConfig
        clamped.predictTimeoutMs = remoteConfig.predictTimeoutMs.map { Self.clamp($0, to: Self.predictTimeoutMsRange) }
        clamped.maxBufferSize = remoteConfig.maxBufferSize.map { Self.clamp($0, to: Self.maxBufferSizeRange) }
        clamped.flushIntervalMs = remoteConfig.flushIntervalMs.map { Self.clamp($0, to: Self.flushIntervalMsRange) }
        return write { state in
            guard state.remoteConfigEnabled, state.token == token else { return false }
            state.remoteConfig = clamped
            return true
        }
    }

    private static func clamp(_ value: Int, to range: ClosedRange<Int>) -> Int {
        min(max(value, range.lowerBound), range.upperBound)
    }

    private func read<T>(_ body: (State) -> T) -> T {
        lock.lock(); defer { lock.unlock() }
        return body(state)
    }

    private func write<T>(_ body: (inout State) -> T) -> T {
        lock.lock(); defer { lock.unlock() }
        return body(&state)
    }
}
