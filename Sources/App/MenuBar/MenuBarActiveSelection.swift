import Observation

/// Tracks the user's explicit provider selection for the menu bar in the
/// current session. Starts as `nil` (showing the default "AI" wordmark) and
/// updates whenever the user selects a provider in the popover or Settings →
/// Menu Bar, or returns to the All (概览) view.
@MainActor
@Observable
final class MenuBarActiveSelection {
    static let shared = MenuBarActiveSelection()

    var selectedProviderId: String?

    func select(providerId: String) {
        selectedProviderId = providerId
    }

    func selectDefault() {
        selectedProviderId = nil
    }
}
