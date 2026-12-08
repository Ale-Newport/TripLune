import Foundation
import Observation
import SwiftUI

enum AppTab: Hashable {
    case home, explore, trips, assistant, profile
}

/// Cross-screen navigation state and deep links (widgets, notifications, invites, shared trips).
@Observable
final class AppState {
    var tab: AppTab = .home
    var tripPath = NavigationPath()
    var openTripID: UUID?
    var assistantPrompt: String?
    var assistantTripID: UUID?
    var pendingInviteToken: String?
    var toast: Toast?

    struct Toast: Identifiable, Equatable {
        let id = UUID()
        let text: String
        var symbol: String = "checkmark.circle.fill"
        var isError = false
    }

    func show(_ text: String, symbol: String = "checkmark.circle.fill", error: Bool = false) {
        toast = Toast(text: text, symbol: symbol, isError: error)
    }

    func openTrip(_ id: UUID) {
        tab = .trips
        openTripID = id
    }

    func ask(_ prompt: String, tripID: UUID? = nil) {
        assistantPrompt = prompt
        assistantTripID = tripID
        tab = .assistant
    }

    /// triplune://trip/<uuid>, triplune://invite/<token>, triplune://assistant?q=...
    func handle(url: URL) {
        guard url.scheme == "triplune" else { return }
        let parts = url.pathComponents.filter { $0 != "/" }
        switch url.host {
        case "trip":
            if let first = parts.first, let id = UUID(uuidString: first) { openTrip(id) }
        case "invite":
            pendingInviteToken = parts.first
            tab = .trips
        case "assistant":
            let q = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "q" }?.value
            ask(q ?? "")
        case "today":
            tab = .home
        default:
            break
        }
    }
}
