import Foundation
import Network

/// Resumes a continuation exactly once, from whichever callback fires first (thread-safe).
nonisolated final class OnceContinuation<T: Sendable>: @unchecked Sendable {
    private var continuation: CheckedContinuation<T, Error>?
    private let lock = NSLock()

    init(_ continuation: CheckedContinuation<T, Error>) { self.continuation = continuation }

    func resume(_ result: Result<T, Error>) {
        lock.lock()
        let c = continuation
        continuation = nil
        lock.unlock()
        c?.resume(with: result)
    }

    var isPending: Bool {
        lock.lock(); defer { lock.unlock() }
        return continuation != nil
    }
}

/// Minimal HTTP listener on `127.0.0.1:<ephemeral port>` that receives the OAuth redirect
/// (`/auth/callback?code=…&state=…`) for Sign in with ChatGPT. Only loopback connections are accepted; it answers a
/// single request with a small "you can return to TripLune" page and then hands the query to the app.
nonisolated final class LoopbackServer: @unchecked Sendable {
    static let callbackPath = "/auth/callback"

    private let queue = DispatchQueue(label: "com.alejandronewport.triplune.siwc-loopback")
    private let lock = NSLock()
    private var listener: NWListener?
    private var onCallback: (@Sendable (URLComponents) -> Void)?
    private var delivered = false

    /// Starts listening and returns the port. Throws if the listener can't bind.
    func start(onCallback: @escaping @Sendable (URLComponents) -> Void) async throws -> UInt16 {
        lock.withLock { self.onCallback = onCallback }
        let params = NWParameters.tcp
        params.requiredInterfaceType = .loopback
        params.requiredLocalEndpoint = NWEndpoint.hostPort(host: .ipv4(.loopback), port: .any)
        params.allowLocalEndpointReuse = true
        let listener = try NWListener(using: params)
        lock.withLock { self.listener = listener }
        return try await withCheckedThrowingContinuation { (cont: CheckedContinuation<UInt16, Error>) in
            let once = OnceContinuation(cont)
            listener.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    if let port = listener.port?.rawValue, port != 0 {
                        once.resume(.success(port))
                    } else {
                        once.resume(.failure(URLError(.cannotConnectToHost)))
                    }
                case .failed(let error):
                    once.resume(.failure(error))
                case .cancelled:
                    once.resume(.failure(CancellationError()))
                default:
                    break
                }
            }
            listener.newConnectionHandler = { [weak self] connection in self?.handle(connection) }
            listener.start(queue: queue)
        }
    }

    func stop() {
        lock.lock()
        let l = listener
        listener = nil
        onCallback = nil
        lock.unlock()
        l?.cancel()
    }

    private func handle(_ connection: NWConnection) {
        connection.start(queue: queue)
        connection.receive(minimumIncompleteLength: 1, maximumLength: 64 * 1024) { [weak self] data, _, _, _ in
            guard let self else { connection.cancel(); return }
            let head = data.flatMap { String(data: $0, encoding: .utf8) } ?? ""
            if let components = Self.parseCallback(requestHead: head) {
                Self.respond(connection, status: "200 OK", body: Self.successPage)
                self.lock.lock()
                let first = !self.delivered
                self.delivered = true
                let callback = self.onCallback
                self.lock.unlock()
                if first { callback?(components) }
            } else {
                Self.respond(connection, status: "404 Not Found", body: "<html><body>Not found</body></html>")
            }
        }
    }

    private static func respond(_ connection: NWConnection, status: String, body: String) {
        let bytes = Data(body.utf8)
        let head = "HTTP/1.1 \(status)\r\nContent-Type: text/html; charset=utf-8\r\nContent-Length: \(bytes.count)\r\n"
            + "Cache-Control: no-store\r\nConnection: close\r\n\r\n"
        connection.send(content: Data(head.utf8) + bytes, completion: .contentProcessed { _ in connection.cancel() })
    }

    /// Parses `GET /auth/callback?code=…&state=… HTTP/1.1` into URL components (nil for any other request).
    static func parseCallback(requestHead: String) -> URLComponents? {
        guard let line = requestHead.split(whereSeparator: { $0 == "\r" || $0 == "\n" }).first else { return nil }
        let parts = line.split(separator: " ")
        guard parts.count >= 2, parts[0] == "GET" else { return nil }
        guard let comps = URLComponents(string: "http://127.0.0.1" + parts[1]), comps.path == callbackPath else { return nil }
        return comps
    }

    private static let successPage = """
    <!doctype html><html><head><meta name="viewport" content="width=device-width,initial-scale=1"><title>TripLune</title>
    <style>body{font:17px -apple-system,system-ui;margin:0;display:grid;place-items:center;height:100vh;background:#16123a;color:#fff;text-align:center}
    h1{font:700 26px ui-rounded,-apple-system}p{opacity:.8}</style></head>
    <body><div><h1>You're connected</h1><p>Return to TripLune to keep planning.</p></div></body></html>
    """
}
