import AuthenticationServices
import Foundation
import Observation
import UIKit

/// "Sign in with ChatGPT" — ChatGPT plan usage for open-source / local apps (experimental Preview).
///
/// Implements OpenAI's dynamic OAuth 2.0 + PKCE flow exactly as documented (docs/OPENAI_INTEGRATION_RESEARCH.md §1.4):
/// a persistent opaque `ext_agent_host_id` (urn:uuid) per installation, first authorisation with
/// `client_id=dynamic_agent_client` + `agent_name_hint`, the issued `oaiapp_…` client id kept for re-authorisation, a
/// loopback redirect `http://127.0.0.1:<port>/auth/callback` served by an in-app listener while the login page is shown
/// in `ASWebAuthenticationSession`, a form-encoded token exchange with the same `resource`, ID-token verification
/// (JWKS signature, issuer, audience, expiry, nonce) and the `chatgpt.tokens.use.direct` scope check. Tokens live only in
/// the Keychain (this device); refreshes are serialised; disconnecting revokes the refresh token.
///
/// TripLune never sees or asks for the user's ChatGPT password — it's typed on OpenAI's own page.
@Observable
final class ChatGPTAuth {
    static let shared = ChatGPTAuth()

    static let issuer = "https://auth.openai.com"
    static let authorizeURL = URL(string: "https://auth.openai.com/api/accounts/authorize")!
    static let tokenURL = URL(string: "https://auth.openai.com/api/accounts/oauth/token")!
    static let revokeURL = URL(string: "https://auth.openai.com/api/accounts/oauth/revoke")!
    static let jwksURL = URL(string: "https://auth.openai.com/.well-known/jwks.json")!
    static let resource = "https://api.openai.com/v1"
    static let scope = "openid profile email offline_access resource.invoke chatgpt.tokens.use.direct"
    static let planScope = "chatgpt.tokens.use.direct"
    static let dynamicClientID = "dynamic_agent_client"
    static let manageUsageURL = URL(string: "https://chatgpt.com/settings/usage")!

    enum AuthError: LocalizedError {
        case cancelled, denied, stateMismatch, missingCode, clientMismatch, invalidGrant, server(String), noPlanScope, notConnected

        var errorDescription: String? {
            switch self {
            case .cancelled: String(localized: "Sign-in was cancelled.")
            case .denied: String(localized: "You didn't allow TripLune to use your ChatGPT plan.")
            case .stateMismatch: String(localized: "The sign-in response didn't match this attempt. Please try again.")
            case .missingCode: String(localized: "OpenAI didn't return an authorisation code.")
            case .clientMismatch: String(localized: "OpenAI returned a different app registration. Please try again.")
            case .invalidGrant: String(localized: "The sign-in code expired. Please try again.")
            case .server(let m): m
            case .noPlanScope: String(localized: "You're signed in, but ChatGPT plan usage wasn't granted for this app.")
            case .notConnected: String(localized: "Sign in with ChatGPT to use your plan.")
            }
        }
    }

    private(set) var hasTokens: Bool
    private(set) var planUsageAllowed: Bool
    private(set) var isWorking = false
    private(set) var lastError: String?
    private(set) var accountEmail: String?
    private(set) var accountName: String?
    /// Model slug chosen by the user (from `GET /v1/models`); nil = automatic.
    var preferredModel: String? {
        didSet { UserDefaults.standard.set(preferredModel, forKey: "siwc.model") }
    }
    private(set) var availableModels: [(slug: String, name: String)] = []

    private var refreshTask: Task<String, Error>?
    private var webSession: ASWebAuthenticationSession?
    private let anchor = AuthAnchorProvider()
    private let http: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 30
        c.httpCookieStorage = nil
        c.urlCache = nil
        return URLSession(configuration: c)
    }()

    init() {
        hasTokens = Keychain.get(.siwcRefreshToken) != nil
        planUsageAllowed = UserDefaults.standard.object(forKey: "siwc.planUsage") as? Bool ?? true
        accountEmail = UserDefaults.standard.string(forKey: "siwc.email")
        accountName = UserDefaults.standard.string(forKey: "siwc.name")
        preferredModel = UserDefaults.standard.string(forKey: "siwc.model")
    }

    var isConnected: Bool { hasTokens && planUsageAllowed }

    /// Opaque per-installation host id, generated before the first sign-in and kept across sign-outs.
    var hostID: String {
        if let existing = Keychain.get(.siwcHostID) { return existing }
        let id = "urn:uuid:" + UUID().uuidString.lowercased()
        Keychain.set(id, for: .siwcHostID)
        return id
    }

    // MARK: Sign in

    func connect() async {
        guard !isWorking else { return }
        isWorking = true
        lastError = nil
        defer { isWorking = false }
        do {
            try await authorize()
        } catch AuthError.cancelled {
            // User closed the sheet: nothing to report.
        } catch {
            lastError = error.localizedDescription
        }
    }

    private func authorize() async throws {
        let storedClient = Keychain.get(.siwcClientID)
        let clientID = storedClient ?? Self.dynamicClientID
        let verifier = JWT.randomURLSafe(bytes: 48)
        let state = JWT.randomURLSafe()
        let nonce = JWT.randomURLSafe()

        let server = LoopbackServer()
        defer { server.stop() }
        let callback: URLComponents = try await withCheckedThrowingContinuation { (cont: CheckedContinuation<URLComponents, Error>) in
            let once = OnceContinuation(cont)
            Task { @MainActor in
                do {
                    let port = try await server.start { comps in once.resume(.success(comps)) }
                    let redirect = "http://127.0.0.1:\(port)\(LoopbackServer.callbackPath)"
                    self.pendingRedirect = redirect
                    var comps = URLComponents(url: Self.authorizeURL, resolvingAgainstBaseURL: false)!
                    var items: [URLQueryItem] = [
                        .init(name: "client_id", value: clientID),
                        .init(name: "response_type", value: "code"),
                        .init(name: "redirect_uri", value: redirect),
                        .init(name: "scope", value: Self.scope),
                        .init(name: "resource", value: Self.resource),
                        .init(name: "state", value: state),
                        .init(name: "nonce", value: nonce),
                        .init(name: "code_challenge", value: JWT.codeChallenge(for: verifier)),
                        .init(name: "code_challenge_method", value: "S256"),
                        .init(name: "ext_agent_host_id", value: self.hostID),
                    ]
                    if storedClient == nil {
                        items.append(.init(name: "agent_name_hint", value: "TripLune"))
                    } else if let idToken = Keychain.get(.siwcIDToken) {
                        items.append(.init(name: "id_token_hint", value: idToken))
                    }
                    comps.percentEncodedQueryItems = items.map {
                        URLQueryItem(name: $0.name, value: $0.value?.addingPercentEncoding(withAllowedCharacters: Self.queryAllowed))
                    }
                    let session = Self.makeWebSession(url: comps.url!) { error in
                        // The sheet closed before the loopback received the code (user cancelled or an error).
                        once.resume(.failure(error.map { ($0 as? ASWebAuthenticationSessionError)?.code == .canceledLogin ? AuthError.cancelled : $0 }
                                             ?? AuthError.cancelled))
                    }
                    session.presentationContextProvider = self.anchor
                    session.prefersEphemeralWebBrowserSession = false
                    self.webSession = session
                    if !session.start() { once.resume(.failure(AuthError.server(String(localized: "Couldn't open the sign-in page.")))) }
                } catch {
                    once.resume(.failure(error))
                }
            }
        }
        webSession?.cancel()  // the code arrived: close the login sheet
        webSession = nil
        guard let redirect = pendingRedirect else { throw AuthError.missingCode }
        pendingRedirect = nil

        let query = Dictionary((callback.queryItems ?? []).map { ($0.name, $0.value ?? "") }, uniquingKeysWith: { a, _ in a })
        if let error = query["error"] {
            throw error == "access_denied" ? AuthError.denied : AuthError.server(query["error_description"] ?? error)
        }
        guard query["state"] == state else { throw AuthError.stateMismatch }
        guard let code = query["code"], !code.isEmpty else { throw AuthError.missingCode }
        let issuedClient: String
        if let returned = query["client_id"], !returned.isEmpty {
            if let storedClient, storedClient != returned { throw AuthError.clientMismatch }
            issuedClient = returned
        } else if let storedClient {
            issuedClient = storedClient
        } else {
            throw AuthError.clientMismatch  // a first registration must return the issued client id
        }

        let tokens = try await tokenRequest([
            "grant_type": "authorization_code", "client_id": issuedClient, "code": code, "code_verifier": verifier,
            "redirect_uri": redirect, "resource": Self.resource,
        ])
        guard let access = tokens["access_token"]?.string, let refresh = tokens["refresh_token"]?.string else {
            throw AuthError.server(String(localized: "OpenAI didn't return tokens."))
        }
        var claims: JSON = .null
        if let idToken = tokens["id_token"]?.string {
            let jwks = try await fetchJSON(Self.jwksURL)
            claims = try JWT.verifyIDToken(idToken, jwks: jwks, issuer: Self.issuer, clientID: issuedClient, nonce: nonce)
            Keychain.set(idToken, for: .siwcIDToken)
        }
        Keychain.set(issuedClient, for: .siwcClientID)
        store(access: access, refresh: refresh, expiresIn: tokens["expires_in"]?.number)
        let granted = (tokens["scope"]?.string ?? query["scope"] ?? "").split(whereSeparator: { $0 == " " || $0 == "+" }).map(String.init)
        setPlanUsage(granted.contains(Self.planScope))
        accountEmail = claims["email"]?.string
        accountName = claims["name"]?.string
        UserDefaults.standard.set(accountEmail, forKey: "siwc.email")
        UserDefaults.standard.set(accountName, forKey: "siwc.name")
        if !planUsageAllowed { throw AuthError.noPlanScope }
        await loadModels()
    }

    private var pendingRedirect: String?

    nonisolated private static let queryAllowed: CharacterSet = {
        var s = CharacterSet.urlQueryAllowed
        s.remove(charactersIn: "+&=:/?#")
        return s
    }()

    /// Built outside the main actor so the completion handler isn't main-actor isolated (it may be called on any queue).
    nonisolated private static func makeWebSession(url: URL, onEnd: @escaping @Sendable (Error?) -> Void) -> ASWebAuthenticationSession {
        ASWebAuthenticationSession(url: url, callback: .customScheme("triplune")) { _, error in onEnd(error) }
    }

    // MARK: Tokens

    /// A valid access token, refreshing it (once, serialised) when it is about to expire.
    func accessToken(forceRefresh: Bool = false) async throws -> String {
        guard hasTokens else { throw AuthError.notConnected }
        if !forceRefresh, let token = Keychain.get(.siwcAccessToken),
           let exp = Keychain.get(.siwcExpiry).flatMap(Double.init), Date(timeIntervalSince1970: exp) > .now.addingTimeInterval(90) {
            return token
        }
        if let refreshTask { return try await refreshTask.value }
        let task = Task<String, Error> { try await self.performRefresh() }
        refreshTask = task
        defer { refreshTask = nil }
        return try await task.value
    }

    private func performRefresh() async throws -> String {
        guard let refresh = Keychain.get(.siwcRefreshToken), let client = Keychain.get(.siwcClientID) else {
            throw AuthError.notConnected
        }
        do {
            // Per the docs: omit `scope` on refresh; always keep the newest (rotated) refresh token.
            let tokens = try await tokenRequest(["grant_type": "refresh_token", "client_id": client, "refresh_token": refresh,
                                                 "resource": Self.resource])
            guard let access = tokens["access_token"]?.string else { throw AuthError.server(String(localized: "OpenAI didn't return a token.")) }
            store(access: access, refresh: tokens["refresh_token"]?.string ?? refresh, expiresIn: tokens["expires_in"]?.number)
            if let id = tokens["id_token"]?.string { Keychain.set(id, for: .siwcIDToken) }
            return access
        } catch AuthError.invalidGrant {
            clearTokens()
            lastError = String(localized: "Your ChatGPT session ended. Sign in again to keep using your plan.")
            throw AuthError.notConnected
        }
    }

    private func store(access: String, refresh: String, expiresIn: Double?) {
        Keychain.set(access, for: .siwcAccessToken)
        Keychain.set(refresh, for: .siwcRefreshToken)
        Keychain.set(String(Date.now.addingTimeInterval(expiresIn ?? 3600).timeIntervalSince1970), for: .siwcExpiry)
        hasTokens = true
    }

    private func setPlanUsage(_ allowed: Bool) {
        planUsageAllowed = allowed
        UserDefaults.standard.set(allowed, forKey: "siwc.planUsage")
    }

    private func clearTokens() {
        Keychain.wipe([.siwcAccessToken, .siwcRefreshToken, .siwcExpiry])
        hasTokens = false
    }

    /// The access token was rejected by the Responses API (e.g. the user disconnected the app in ChatGPT settings).
    func markRejected() {
        clearTokens()
        lastError = String(localized: "ChatGPT no longer accepts this connection. Sign in again to keep using your plan.")
    }

    // MARK: Disconnect

    /// Revokes the refresh token at OpenAI (retrying on network/5xx errors) and removes tokens from this device.
    /// The issued client id and host id are kept so the next sign-in re-authorises the same registration.
    func disconnect() async {
        isWorking = true
        defer { isWorking = false }
        if let refresh = Keychain.get(.siwcRefreshToken), let client = Keychain.get(.siwcClientID) {
            for attempt in 0..<3 {
                var req = URLRequest(url: Self.revokeURL)
                req.httpMethod = "POST"
                req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
                req.httpBody = Self.formBody(["token": refresh, "token_type_hint": "refresh_token", "client_id": client])
                if let (_, resp) = try? await http.data(for: req), let status = (resp as? HTTPURLResponse)?.statusCode, status < 500 {
                    break
                }
                try? await Task.sleep(for: .seconds(Double(attempt + 1) * 1.5))
            }
        }
        clearTokens()
        Keychain.wipe([.siwcIDToken])
        accountEmail = nil
        accountName = nil
        UserDefaults.standard.removeObject(forKey: "siwc.email")
        UserDefaults.standard.removeObject(forKey: "siwc.name")
        setPlanUsage(true)
        lastError = nil
        if AIModeStore.current == "siwc" { AIModeStore.current = "none" }
    }

    // MARK: Models

    /// Models available to this ChatGPT account (`GET /v1/models`; shows `display_name`, sends `slug`).
    func loadModels() async {
        guard let token = try? await accessToken() else { return }
        var req = URLRequest(url: URL(string: "\(Self.resource)/models")!)
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        guard let (data, resp) = try? await http.data(for: req), (resp as? HTTPURLResponse)?.statusCode == 200,
              let json = try? JSONDecoder().decode(JSON.self, from: data) else { return }
        let list = json["models"]?.array ?? json["data"]?.array ?? []
        availableModels = list.compactMap { m in
            if let vis = m["visibility"]?.string, vis != "list" { return nil }
            guard let slug = m["slug"]?.string ?? m["id"]?.string else { return nil }
            return (slug, m["display_name"]?.string ?? slug)
        }
    }

    /// Model to use: the user's pick, else a documented default available to the account.
    var model: String {
        if let preferredModel, !preferredModel.isEmpty { return preferredModel }
        let slugs = availableModels.map(\.slug)
        for candidate in ["gpt-6.2-sol", "gpt-6.1-sol", "gpt-6-luna"] where slugs.contains(candidate) { return candidate }
        return slugs.first ?? "gpt-6.1-sol"
    }

    // MARK: HTTP

    private func tokenRequest(_ fields: [String: String]) async throws -> JSON {
        var req = URLRequest(url: Self.tokenURL)
        req.httpMethod = "POST"
        req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        req.httpBody = Self.formBody(fields)
        let (data, resp): (Data, URLResponse)
        do {
            (data, resp) = try await http.data(for: req)
        } catch {
            throw AuthError.server(String(localized: "Couldn't reach OpenAI. Check your connection and try again."))
        }
        let status = (resp as? HTTPURLResponse)?.statusCode ?? 0
        let json = (try? JSONDecoder().decode(JSON.self, from: data)) ?? .null
        guard (200..<300).contains(status) else {
            let code = json["error"]?.string ?? json["error"]?["code"]?.string ?? ""
            let terminal: Set<String> = ["invalid_grant", "invalid_refresh_token", "token_expired", "refresh_token_expired",
                                         "refresh_token_invalidated", "refresh_token_reused"]
            if terminal.contains(code) { throw AuthError.invalidGrant }
            let message = json["error_description"]?.string ?? json["error"]?["message"]?.string ?? json["detail"]?.string
            throw AuthError.server(message ?? String(localized: "OpenAI sign-in failed (\(status))."))
        }
        return json
    }

    private func fetchJSON(_ url: URL) async throws -> JSON {
        let (data, _) = try await http.data(from: url)
        return try JSONDecoder().decode(JSON.self, from: data)
    }

    nonisolated static func formBody(_ fields: [String: String]) -> Data {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        let body = fields.sorted { $0.key < $1.key }.map { k, v in
            "\(k.addingPercentEncoding(withAllowedCharacters: allowed) ?? k)=\(v.addingPercentEncoding(withAllowedCharacters: allowed) ?? v)"
        }.joined(separator: "&")
        return Data(body.utf8)
    }
}

/// Presents the OpenAI login page over the app's key window.
final class AuthAnchorProvider: NSObject, ASWebAuthenticationPresentationContextProviding {
    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let scene = scenes.first { $0.activationState == .foregroundActive } ?? scenes.first
        if let window = scene?.keyWindow ?? scene?.windows.first { return window }
        return ASPresentationAnchor(windowScene: scene!)
    }
}
