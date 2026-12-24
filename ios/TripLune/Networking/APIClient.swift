import Foundation
import Network
import Observation

enum APIError: LocalizedError, Equatable {
    case notConfigured
    case offline
    case unauthorized
    case notFound
    case conflict(String)
    /// The provider didn't answer a booking request: it may or may not exist. Never retried automatically.
    case bookingUnresolved(String)
    case server(Int, String)
    case decoding(String)
    case transport(String)

    var errorDescription: String? {
        switch self {
        case .notConfigured: String(localized: "Connect to a TripLune server in Settings to use online features.")
        case .offline: String(localized: "You're offline. Saved trips, documents and maps still work.")
        case .unauthorized: String(localized: "Your session expired. Please sign in again.")
        case .notFound: String(localized: "Not found.")
        case .conflict(let m): m
        case .bookingUnresolved(let m): m
        case .server(_, let m): m
        case .decoding(let m): String(localized: "Unexpected response from the server (\(m)).")
        case .transport(let m): m
        }
    }
}

/// Tracks connectivity so screens can switch to offline mode instead of failing.
@Observable
final class Connectivity {
    static let shared = Connectivity()
    private(set) var isOnline = true
    private let monitor = NWPathMonitor()

    private init() {
        monitor.pathUpdateHandler = { path in
            let online = path.status == .satisfied
            Task { @MainActor in Connectivity.shared.isOnline = online }
        }
        monitor.start(queue: DispatchQueue(label: "triplune.connectivity"))
    }
}

nonisolated struct TokenPair: Decodable {
    let accessToken: String
    let refreshToken: String
    let userId: String
    let isNew: Bool?

    enum CodingKeys: String, CodingKey {
        case accessToken = "access_token", refreshToken = "refresh_token", userId = "user_id", isNew = "is_new"
    }
}

/// TripLune backend client: bearer auth with automatic refresh-token rotation, JSON in/out, SSE for job progress.
@Observable
final class APIClient {
    static let shared = APIClient()

    var baseURL: URL? {
        didSet { UserDefaults.standard.set(baseURL?.absoluteString, forKey: "apiBaseURL") }
    }
    private(set) var isSignedIn: Bool
    private let session: URLSession
    private var refreshTask: Task<Bool, Never>?

    init() {
        let stored = UserDefaults.standard.string(forKey: "apiBaseURL")
        let bundled = Bundle.main.object(forInfoDictionaryKey: "TripLuneAPIBaseURL") as? String
        baseURL = (stored ?? bundled).flatMap { $0.isEmpty ? nil : URL(string: $0) }
        isSignedIn = Keychain.get(.accessToken) != nil
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 60
        config.waitsForConnectivity = false
        session = URLSession(configuration: config)
    }

    var userID: String? { Keychain.get(.userID) }

    func store(_ pair: TokenPair) {
        Keychain.set(pair.accessToken, for: .accessToken)
        Keychain.set(pair.refreshToken, for: .refreshToken)
        Keychain.set(pair.userId, for: .userID)
        isSignedIn = true
    }

    func signOut() async {
        if let refresh = Keychain.get(.refreshToken) {
            _ = try? await send("POST", "/v1/auth/logout", body: ["refresh_token": refresh], authorized: false) as JSON?
        }
        Keychain.wipe([.accessToken, .refreshToken, .userID])
        isSignedIn = false
    }

    // MARK: Requests

    func request(_ method: String, _ path: String, query: [String: String] = [:], body: Data? = nil,
                 contentType: String = "application/json", authorized: Bool = true) throws -> URLRequest {
        guard let baseURL else { throw APIError.notConfigured }
        var comps = URLComponents(url: baseURL.appendingPathComponent(path), resolvingAgainstBaseURL: false)!
        if !query.isEmpty { comps.queryItems = query.map { URLQueryItem(name: $0.key, value: $0.value) } }
        var req = URLRequest(url: comps.url!)
        req.httpMethod = method
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        if let body {
            req.httpBody = body
            req.setValue(contentType, forHTTPHeaderField: "Content-Type")
        }
        if authorized, let token = Keychain.get(.accessToken) {
            req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        if let lang = Locale.preferredLanguages.first {
            req.setValue(lang, forHTTPHeaderField: "Accept-Language")
        }
        return req
    }

    func send<T: Decodable>(_ method: String, _ path: String, query: [String: String] = [:], body: (any Encodable)? = nil,
                            authorized: Bool = true) async throws -> T {
        let data = try body.map { try JSONEncoder.api.encode(AnyEncodable($0)) }
        return try await perform(method, path, query: query, body: data, authorized: authorized)
    }

    func perform<T: Decodable>(_ method: String, _ path: String, query: [String: String] = [:], body: Data? = nil,
                               contentType: String = "application/json", authorized: Bool = true, retried: Bool = false) async throws -> T {
        if !Connectivity.shared.isOnline { throw APIError.offline }
        let req = try request(method, path, query: query, body: body, contentType: contentType, authorized: authorized)
        let (data, response): (Data, URLResponse)
        do {
            (data, response) = try await session.data(for: req)
        } catch let error as URLError where [.notConnectedToInternet, .networkConnectionLost, .cannotConnectToHost, .timedOut].contains(error.code) {
            throw error.code == .cannotConnectToHost ? APIError.transport(String(localized: "Can't reach the TripLune server.")) : APIError.offline
        } catch {
            throw APIError.transport(error.localizedDescription)
        }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        if status == 401, authorized, !retried, await refresh() {
            return try await perform(method, path, query: query, body: body, contentType: contentType, authorized: authorized, retried: true)
        }
        guard (200..<300).contains(status) else { throw Self.error(status: status, data: data) }
        if T.self == Empty.self { return Empty() as! T }
        if data.isEmpty, let empty = Empty() as? T { return empty }
        do {
            return try JSONDecoder.api.decode(T.self, from: data)
        } catch {
            throw APIError.decoding(String(describing: error).prefix(160).description)
        }
    }

    static func error(status: Int, data: Data) -> APIError {
        let json = try? JSONDecoder().decode(JSON.self, from: data)
        let detail = json?["detail"]
        let message = detail?.string ?? detail?["message"]?.string ?? detail.map { String(describing: $0) }
            ?? String(localized: "Server error \(status)")
        switch status {
        case 401: return .unauthorized
        case 404: return .notFound
        case 409 where ["uncertain", "processing"].contains(detail?["status"]?.string ?? ""): return .bookingUnresolved(message)
        case 409: return .conflict(message)
        default: return .server(status, message)
        }
    }

    /// Rotate the refresh token once, even if many requests hit 401 at the same time.
    private func refresh() async -> Bool {
        if let refreshTask { return await refreshTask.value }
        let task = Task<Bool, Never> { [weak self] in
            guard let self, let token = Keychain.get(.refreshToken) else { return false }
            do {
                let pair: TokenPair = try await self.perform("POST", "/v1/auth/refresh", body: try JSONEncoder().encode(["refresh_token": token]),
                                                             authorized: false, retried: true)
                self.store(pair)
                return true
            } catch {
                Keychain.wipe([.accessToken, .refreshToken])
                self.isSignedIn = false
                return false
            }
        }
        refreshTask = task
        let ok = await task.value
        refreshTask = nil
        return ok
    }

    // MARK: Multipart upload

    func upload<T: Decodable>(_ path: String, fileData: Data, filename: String, mimeType: String,
                              fields: [String: String] = [:]) async throws -> T {
        let boundary = "TripLune-\(UUID().uuidString)"
        var body = Data()
        for (k, v) in fields {
            body.append("--\(boundary)\r\nContent-Disposition: form-data; name=\"\(k)\"\r\n\r\n\(v)\r\n".data(using: .utf8)!)
        }
        body.append("--\(boundary)\r\nContent-Disposition: form-data; name=\"file\"; filename=\"\(filename)\"\r\nContent-Type: \(mimeType)\r\n\r\n".data(using: .utf8)!)
        body.append(fileData)
        body.append("\r\n--\(boundary)--\r\n".data(using: .utf8)!)
        return try await perform("POST", path, body: body, contentType: "multipart/form-data; boundary=\(boundary)")
    }

    // MARK: Server-Sent Events

    struct ServerEvent: Sendable {
        let id: Int?
        let event: String
        let data: JSON
    }

    /// Streams job events; resumes from the last seen id if the connection drops.
    func events(path: String, after: Int = 0) -> AsyncThrowingStream<ServerEvent, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                var last = after
                var attempts = 0
                while !Task.isCancelled {
                    do {
                        var req = try request("GET", path, query: ["after": String(last)])
                        req.setValue("text/event-stream", forHTTPHeaderField: "Accept")
                        req.timeoutInterval = 300
                        let (bytes, response) = try await session.bytes(for: req)
                        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
                        if status == 401, await refresh() { continue }
                        guard status == 200 else { throw APIError.server(status, "Event stream failed") }
                        var event = "message", dataLines: [String] = [], id: Int?
                        for try await line in bytes.lines {
                            if line.hasPrefix("id:") { id = Int(line.dropFirst(3).trimmingCharacters(in: .whitespaces)) }
                            else if line.hasPrefix("event:") { event = line.dropFirst(6).trimmingCharacters(in: .whitespaces) }
                            else if line.hasPrefix("data:") { dataLines.append(String(line.dropFirst(5)).trimmingCharacters(in: .whitespaces)) }
                            else if line.isEmpty || line.hasPrefix(":") {
                                if !dataLines.isEmpty {
                                    let raw = dataLines.joined(separator: "\n")
                                    let json = (try? JSONDecoder().decode(JSON.self, from: Data(raw.utf8))) ?? .string(raw)
                                    if let id { last = id }
                                    continuation.yield(ServerEvent(id: id, event: event, data: json))
                                    if event == "end" { continuation.finish(); return }
                                }
                                event = "message"; dataLines = []; id = nil
                            }
                        }
                        // URLSession's line iterator drops the blank separator before EOF; flush the last event.
                        if !dataLines.isEmpty {
                            let raw = dataLines.joined(separator: "\n")
                            let json = (try? JSONDecoder().decode(JSON.self, from: Data(raw.utf8))) ?? .string(raw)
                            continuation.yield(ServerEvent(id: id, event: event, data: json))
                            if event == "end" { continuation.finish(); return }
                        }
                        attempts = 0
                    } catch {
                        attempts += 1
                        if attempts > 4 || Task.isCancelled { continuation.finish(throwing: error); return }
                        try? await Task.sleep(for: .seconds(Double(attempts) * 1.5))
                    }
                }
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }
}

nonisolated struct Empty: Decodable {}

nonisolated struct AnyEncodable: Encodable {
    let value: any Encodable
    init(_ value: any Encodable) { self.value = value }
    func encode(to encoder: Encoder) throws { try value.encode(to: encoder) }
}
