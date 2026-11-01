import Observation

enum BusinessTab: CaseIterable, Hashable, Sendable {
    case sales, today, cash, history, business
}

/// A stable owner shared by the tab binding and the retained screen models.
/// Selecting a tab never grants access; each screen still checks its own context.
@MainActor
@Observable
final class BusinessTabSelection {
    private(set) var availableTabs: [BusinessTab]
    private(set) var selectedTab: BusinessTab
    private(set) var isPresented = true

    init(availableTabs: [BusinessTab]) {
        let tabs = Self.ordered(availableTabs)
        self.availableTabs = tabs
        self.selectedTab = tabs[0]
    }

    func select(_ tab: BusinessTab) {
        guard availableTabs.contains(tab) else { return }
        selectedTab = tab
    }

    func updateAvailableTabs(_ tabs: [BusinessTab]) {
        availableTabs = Self.ordered(tabs)
        if !availableTabs.contains(selectedTab) {
            selectedTab = availableTabs[0]
        }
    }

    func homeAppeared() { isPresented = true }
    func homeDisappeared() { isPresented = false }

    func isActive(_ tab: BusinessTab) -> Bool {
        isPresented && selectedTab == tab && availableTabs.contains(tab)
    }

    private static func ordered(_ tabs: [BusinessTab]) -> [BusinessTab] {
        BusinessTab.allCases.filter { $0 == .business || tabs.contains($0) }
    }
}
