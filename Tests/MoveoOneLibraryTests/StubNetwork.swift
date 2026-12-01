import Foundation
import ObjectiveC

/// A stand-in for the network. It hands out a `URLSession` whose requests never
/// leave the process: every request is recorded, and answered with whatever
/// playback the test configured for its host.
final class StubNetwork {

    struct RecordedRequest {
        let url: URL
        let method: String
        let headers: [String: String]
        let body: Data

        var host: String { url.host ?? "" }
        var path: String { url.path }

        var query: [String: String] {
            let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
            return Dictionary(items.map { ($0.name, $0.value ?? "") }, uniquingKeysWith: { first, _ in first })
        }

        var jsonBody: [String: Any] {
            (try? JSONSerialization.jsonObject(with: body)) as? [String: Any] ?? [:]
        }
    }

    enum Playback {
        /// An HTTP response, delivered after `delay` seconds.
        case response(status: Int, json: String, delay: TimeInterval)
        /// A transport-level failure, delivered after `delay` seconds.
        case failure(URLError.Code, delay: TimeInterval)

        static func response(status: Int = 200, json: String = "{}") -> Playback {
            .response(status: status, json: json, delay: 0)
        }

        static func failure(_ code: URLError.Code) -> Playback {
            .failure(code, delay: 0)
        }
    }

    static let eventServiceHost = "api.moveo.one"
    static let dolphinHost = "dolphin-prod-229920351162.europe-west1.run.app"
    static let remoteConfigPath = "/api/remote-config"

    /// The session to construct the SDK with.
    let session: URLSession

    private let lock = NSLock()
    private var recorded: [RecordedRequest] = []
    private var playbacks: [String: Playback] = [:]
    private var pathPlaybacks: [String: Playback] = [:]

    init() {
        // URLSession instantiates protocol classes itself, so the only thing a
        // protocol instance knows is its own class. Giving each network its own
        // subclass ties requests to the network that owns the session, and keeps
        // a late request from one test out of the next test's recording.
        let name = "StubURLProtocol_" + UUID().uuidString.replacingOccurrences(of: "-", with: "")
        let protocolClass: AnyClass = objc_allocateClassPair(StubURLProtocol.self, name, 0)!
        objc_registerClassPair(protocolClass)

        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [protocolClass]
        session = URLSession(configuration: configuration)

        StubURLProtocol.register(self, for: protocolClass)
    }

    /// Every request sent so far, in the order it was sent.
    var requests: [RecordedRequest] {
        lock.lock(); defer { lock.unlock() }
        return recorded
    }

    func requests(toHost host: String) -> [RecordedRequest] {
        requests.filter { $0.host == host }
    }

    /// Answers every later request to `host` with `playback`.
    /// Hosts with nothing configured get an empty 200 JSON object.
    func play(_ playback: Playback, forHost host: String) {
        lock.lock(); defer { lock.unlock() }
        playbacks[host] = playback
    }

    /// Answers every later request to `path`, on any host, with `playback`.
    /// Takes precedence over a playback configured for the host.
    func play(_ playback: Playback, forPath path: String) {
        lock.lock(); defer { lock.unlock() }
        pathPlaybacks[path] = playback
    }

    func requests(toPath path: String) -> [RecordedRequest] {
        requests.filter { $0.path == path }
    }

    fileprivate func record(_ request: RecordedRequest) -> Playback {
        lock.lock(); defer { lock.unlock() }
        recorded.append(request)
        return pathPlaybacks[request.path] ?? playbacks[request.host] ?? .response()
    }
}

private class StubURLProtocol: URLProtocol {

    private static let registryLock = NSLock()
    private static var networks: [ObjectIdentifier: StubNetwork] = [:]

    static func register(_ network: StubNetwork, for protocolClass: AnyClass) {
        registryLock.lock(); defer { registryLock.unlock() }
        networks[ObjectIdentifier(protocolClass)] = network
    }

    private var network: StubNetwork? {
        // `type(of:)` reports the Swift class, not the runtime-made subclass.
        guard let protocolClass = object_getClass(self) else { return nil }
        StubURLProtocol.registryLock.lock(); defer { StubURLProtocol.registryLock.unlock() }
        return StubURLProtocol.networks[ObjectIdentifier(protocolClass)]
    }

    private var pendingDelivery: DispatchWorkItem?

    override class func canInit(with request: URLRequest) -> Bool { true }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let network = network, let url = request.url else {
            client?.urlProtocol(self, didFailWithError: URLError(.badURL))
            return
        }

        let playback = network.record(
            StubNetwork.RecordedRequest(
                url: url,
                method: request.httpMethod ?? "GET",
                headers: request.allHTTPHeaderFields ?? [:],
                body: Self.body(of: request)
            )
        )

        let delay: TimeInterval
        let deliver: () -> Void
        switch playback {
        case .response(let status, let json, let responseDelay):
            delay = responseDelay
            deliver = { [weak self] in
                guard let self = self else { return }
                let response = HTTPURLResponse(
                    url: url,
                    statusCode: status,
                    httpVersion: "HTTP/1.1",
                    headerFields: ["Content-Type": "application/json"]
                )!
                self.client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
                self.client?.urlProtocol(self, didLoad: Data(json.utf8))
                self.client?.urlProtocolDidFinishLoading(self)
            }
        case .failure(let code, let failureDelay):
            delay = failureDelay
            deliver = { [weak self] in
                guard let self = self else { return }
                self.client?.urlProtocol(self, didFailWithError: URLError(code))
            }
        }

        let work = DispatchWorkItem(block: deliver)
        pendingDelivery = work
        DispatchQueue.global().asyncAfter(deadline: .now() + delay, execute: work)
    }

    override func stopLoading() {
        pendingDelivery?.cancel()
        pendingDelivery = nil
    }

    /// URLSession hands a protocol the body as a stream, never as `httpBody`.
    private static func body(of request: URLRequest) -> Data {
        if let body = request.httpBody { return body }
        guard let stream = request.httpBodyStream else { return Data() }

        stream.open()
        defer { stream.close() }

        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 16 * 1024)
        while stream.hasBytesAvailable {
            let read = stream.read(&buffer, maxLength: buffer.count)
            if read <= 0 { break }
            data.append(buffer, count: read)
        }
        return data
    }
}
