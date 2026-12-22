import Foundation
import Observation
import TallyCore

/// Where someone is in the main window. It outlives each section's view, so coming back to one finds it as they left it.
@MainActor
@Observable
final class MainNavigation {
    var tab = MainTab.time
    var timeLayout = TimeView.Layout.day
    var selectedEntry: TimeEntryDetail.ID?
    var isAddingEntry = false
    var reports = ReportsView.Options()
    var invoicePath: [DetailRoute] = []
    var invoiceClientID = ""
    var projectsTab = ProjectsView.Tab.projects
    var projectSelection: ProjectsView.Selection?
    var teamTab = TeamView.Tab.people
    var selectedMember: WorkspaceMember.ID?
    var teamPath: [DetailRoute] = []

    /// Clears what belongs to one workspace when someone switches to another.
    func leaveWorkspace() {
        selectedEntry = nil
        reports.clientID = ""
        invoicePath = []
        invoiceClientID = ""
        projectSelection = nil
        selectedMember = nil
        teamPath = []
    }

    /// Opens the day an entry is on and selects it.
    func show(_ entry: TimeEntryDetail, in store: AppStore) {
        if let date = DateFormatting.parseYMD(entry.entry.entryDate) {
            store.selectDate(date)
        }
        timeLayout = .day
        selectedEntry = entry.id
        tab = .time
    }
}

/// An invoice someone has started but not created. It's saved as they go, so nothing is lost when they switch sections or quit.
struct InvoiceDraft: Codable, Equatable {
    var clientID = ""
    var from = Date()
    var to = Date()
    var grouping = GroupingMode.task
    var rounding = RoundingMode.none
    var taxBps: Int64?
    var includeNotes = false
    var message = ""

    init(client: Client?) {
        let today = Calendar.current.startOfDay(for: Date())
        let month = Calendar.current.dateInterval(of: .month, for: today)?.start ?? today
        clientID = client?.id ?? ""
        rounding = client?.defaultRounding ?? .none
        from = Calendar.current.date(byAdding: .month, value: -1, to: month) ?? today
        to = today
    }

    private static func key(_ workspace: Workspace) -> String {
        "invoiceDraft.\(workspace.id)"
    }

    static func saved(for workspace: Workspace) -> InvoiceDraft? {
        UserDefaults.standard.data(forKey: key(workspace)).flatMap { try? JSONDecoder().decode(InvoiceDraft.self, from: $0) }
    }

    func save(for workspace: Workspace) {
        UserDefaults.standard.set(try? JSONEncoder().encode(self), forKey: Self.key(workspace))
    }

    static func discard(for workspace: Workspace) {
        UserDefaults.standard.removeObject(forKey: key(workspace))
    }
}
