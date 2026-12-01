import Foundation

/// The values an Organization holds in Moveo One, as fetched from the Event
/// Service. A value that is not set is `nil`. Held in memory only.
struct RemoteConfig {

    /// How long a fetch may take before it counts as a timeout, in seconds.
    static let fetchTimeout: TimeInterval = 10

    var version = 0
    var predictTimeoutMs: Int?
    var maxBufferSize: Int?

    /// Reads a response body. Unknown fields are ignored, and so is a known
    /// field that is not a whole number. `nil` when the body is not a JSON object.
    init?(responseBody: Data) {
        guard let fields = (try? JSONSerialization.jsonObject(with: responseBody)) as? [String: Any] else {
            return nil
        }
        version = Self.wholeNumber(fields["version"]) ?? 0
        predictTimeoutMs = Self.wholeNumber(fields["predict_timeout_ms"])
        maxBufferSize = Self.wholeNumber(fields["max_buffer_size"])
    }

    private static func wholeNumber(_ value: Any?) -> Int? {
        // JSON true and false are numbers to Foundation; they are not ours.
        guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() else {
            return nil
        }
        return number as? Int
    }
}

enum RemoteConfigFetchFailure: Error {
    /// No answer from the network, which includes a timeout.
    case noResponse
    /// An answer with a status other than 200.
    case status(Int)
    /// A 200 answer whose body is not a Remote Config.
    case undecodableBody

    /// Whether the same request might succeed a few seconds later. A 4xx
    /// status or an undecodable body would only be given again.
    var mayPassOnRetry: Bool {
        switch self {
        case .noResponse:
            return true
        case .status(let code):
            return (500...599).contains(code)
        case .undecodableBody:
            return false
        }
    }

    var logDescription: String {
        switch self {
        case .noResponse:
            return "no response from the network"
        case .status(let code):
            return "status \(code)"
        case .undecodableBody:
            return "undecodable body"
        }
    }
}
