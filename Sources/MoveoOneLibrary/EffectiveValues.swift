import Foundation

/// The one place that decides which value is in effect: the
/// Option the Integrator set in code if there is one, otherwise the built-in
/// default. Safe to read while another thread changes it.
final class EffectiveValues: @unchecked Sendable {

    static let defaultPredictTimeoutMs = 500
    static let defaultMaxBufferSize = 500

    /// The allowed ranges. They are fixed here on purpose: nothing read at
    /// run time can widen them.
    static let predictTimeoutMsRange = 100...5000
    static let maxBufferSizeRange = 10...5000

    private struct Options {
        var predictTimeoutMs: Int?
        var maxBufferSize: Int?
    }

    private let lock = NSLock()
    private var options = Options()

    var predictTimeoutMs: Int {
        read { $0.predictTimeoutMs } ?? Self.defaultPredictTimeoutMs
    }

    var maxBufferSize: Int {
        read { $0.maxBufferSize } ?? Self.defaultMaxBufferSize
    }

    /// Sets the predict timeout Option and returns the value applied, which
    /// differs from `requested` when that was outside the allowed range.
    func setPredictTimeoutOption(ms requested: Int) -> Int {
        let applied = Self.clamp(requested, to: Self.predictTimeoutMsRange)
        write { $0.predictTimeoutMs = applied }
        return applied
    }

    /// Sets the max buffer size Option and returns the value applied, which
    /// differs from `requested` when that was outside the allowed range.
    func setMaxBufferSizeOption(events requested: Int) -> Int {
        let applied = Self.clamp(requested, to: Self.maxBufferSizeRange)
        write { $0.maxBufferSize = applied }
        return applied
    }

    private static func clamp(_ value: Int, to range: ClosedRange<Int>) -> Int {
        min(max(value, range.lowerBound), range.upperBound)
    }

    private func read<T>(_ body: (Options) -> T) -> T {
        lock.lock(); defer { lock.unlock() }
        return body(options)
    }

    private func write(_ body: (inout Options) -> Void) {
        lock.lock(); defer { lock.unlock() }
        body(&options)
    }
}
