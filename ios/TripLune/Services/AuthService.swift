import AuthenticationServices
import Foundation
import Observation

/// Account connection with the TripLune backend. The app is fully usable signed out (local trips, documents,
/// itinerary, offline); signing in enables AI research, sync, collaboration and import.
@Observable
final class AuthService {
    static let shared = AuthService()
    private(set) var isWorking = false
    private(set) var lastError: String?

    var isSignedIn: Bool { APIClient.shared.isSignedIn }

    /// Sign in with Apple: the identity token is verified by the backend against Apple's keys.
    func handleApple(result: Result<ASAuthorization, Error>) async -> Bool {
        switch result {
        case .failure(let error):
            if (error as? ASAuthorizationError)?.code != .canceled { lastError = error.localizedDescription }
            return false
        case .success(let auth):
            guard let cred = auth.credential as? ASAuthorizationAppleIDCredential,
                  let tokenData = cred.identityToken, let token = String(data: tokenData, encoding: .utf8) else {
                lastError = String(localized: "Apple didn't return an identity token.")
                return false
            }
            let name = [cred.fullName?.givenName, cred.fullName?.familyName].compactMap { $0 }.joined(separator: " ")
            return await exchange(path: "/v1/auth/apple", body: [
                "identity_token": .string(token), "full_name": name.isEmpty ? .null : .string(name),
                "email": cred.email.map(JSON.string) ?? .null,
            ])
        }
    }

    /// Development sign-in (only accepted by non-production servers).
    func devSignIn(handle: String, name: String) async -> Bool {
        await exchange(path: "/v1/auth/dev", body: ["handle": .string(handle), "display_name": .string(name)])
    }

    private func exchange(path: String, body: [String: JSON]) async -> Bool {
        isWorking = true
        defer { isWorking = false }
        do {
            let pair: TokenPair = try await APIClient.shared.perform("POST", path, body: JSON.object(body).data, authorized: false)
            APIClient.shared.store(pair)
            lastError = nil
            return true
        } catch {
            lastError = error.localizedDescription
            return false
        }
    }

    func signOut() async {
        await APIClient.shared.signOut()
        SyncEngine.shared.resetCursor()
    }

    /// Push the local traveller profile to the server so AI planning can use it.
    func pushProfile(_ p: TravelerProfile) async {
        guard isSignedIn else { return }
        let body: JSON = .object([
            "home_city": p.homeCity.map(JSON.string) ?? .null,
            "home_airports": .array(p.homeAirports.map(JSON.string)),
            "language": .string(p.language), "currency": .string(p.currency),
            "budget_style": p.budgetStyle.map(JSON.string) ?? .null,
            "accommodation": .array(p.accommodation.map(JSON.string)), "transport": .array(p.transport.map(JSON.string)),
            "trip_types": .array(p.tripTypes.map(JSON.string)), "interests": .array(p.interests.map(JSON.string)),
            "avoid": .array(p.avoid.map(JSON.string)), "pace": .string(p.paceRaw),
            "flight_prefs": .object(["direct_only": .bool(p.directFlightsOnly),
                                     "times": .array(p.preferredDepartureTimes.map(JSON.string)),
                                     "baggage": p.baggage.map(JSON.string) ?? .null]),
            "dietary": .array(p.dietary.map(JSON.string)), "accessibility": .array(p.accessibility.map(JSON.string)),
            "companions": .array(p.companions.map { .object(["name": .string($0.name), "is_child": .bool($0.isChild)]) }),
        ])
        _ = try? await APIClient.shared.perform("PUT", "/v1/me/profile", body: body.data) as JSON
        _ = try? await APIClient.shared.perform("PATCH", "/v1/me", body: JSON.object([
            "display_name": .string(p.displayName.isEmpty ? "Traveller" : p.displayName), "currency": .string(p.currency),
            "locale": .string(p.language),
        ]).data) as JSON
    }
}
