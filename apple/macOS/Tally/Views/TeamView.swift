import AppKit
import CoreImage.CIFilterBuiltins
import SwiftUI
import TallyCore
import TallyUI

struct TeamView: View {
    enum Tab { case people, approvals }

    @Environment(AppStore.self) private var store
    @Binding var tab: Tab
    @Binding var selection: WorkspaceMember.ID?
    @Binding var path: [DetailRoute]
    @State private var removing: WorkspaceMember?
    @State private var isInviting = false
    @State private var changes = ChangeRunner()

    var body: some View {
        Group {
            if !store.isShared {
                EmptyMessage("Work with a team", message: "This workspace is only on this Mac. Move it to Tally Cloud or your own server to invite people and use your iPhone.") {
                    if let workspace = store.currentWorkspace {
                        PrimaryButton("Move Workspace") { SetupWindowController.shared.show(purpose: .move(workspace)) }
                            .tallyButtons()
                    }
                }
                .navigationTitle("Team")
            } else {
                NavigationStack(path: $path) {
                    Group {
                        if tab == .people {
                            HStack(spacing: 0) {
                                people
                                Divider().overlay(Color.tallySeparator)
                                if let member = selection.flatMap(store.member) {
                                    MemberDetail(member: member, changes: changes).id(member.id)
                                } else {
                                    Color.clear
                                }
                            }
                        } else {
                            approvals
                        }
                    }
                    .background(Color.tallyBackground)
                    .navigationTitle("Team")
                    .toolbar {
                        ToolbarItem(placement: .principal) {
                            Picker("View", selection: $tab) {
                                Text("People").tag(Tab.people)
                                Text("Approvals").tag(Tab.approvals)
                            }
                            .pickerStyle(.segmented)
                        }
                        if tab == .people, let member = selection.flatMap(store.member), !isYou(member) {
                            ToolbarItem {
                                Menu("More", systemImage: "ellipsis") { accessButton(member) }
                                    .menuIndicator(.hidden)
                            }
                        }
                        ToolbarItem(placement: .primaryAction) {
                            PrimaryButton("Invite") { isInviting = true }
                                .disabled(store.isOffline)
                        }
                    }
                    .navigationDestination(for: DetailRoute.self) { route in
                        if case let .week(id) = route, let week = store.timesheetWeeks.first(where: { $0.id == id }) {
                            ReviewWeekView(week: week) { path = [] }
                        }
                    }
                }
            }
        }
        .sheet(isPresented: $isInviting) { InviteSheet() }
        .changeErrors(changes)
        .confirmationDialog("Remove \(removing?.displayName ?? "")?", isPresented: Binding { removing != nil } set: {
            if !$0 {
                removing = nil
            }
        }, presenting: removing) { member in
            Button("Remove", role: .destructive) { setActive(member, false) }
        } message: { _ in
            Text("They’ll lose access right away. Their time stays in your reports.")
        }
        .onAppear { selection = selection ?? store.members.first?.id }
    }

    private func isYou(_ member: WorkspaceMember) -> Bool {
        member.id == store.currentWorkspace?.currentMemberID
    }

    @ViewBuilder
    private func accessButton(_ member: WorkspaceMember) -> some View {
        if member.active {
            Button("Remove…", role: .destructive) { removing = member }
        } else {
            Button("Restore") { setActive(member, true) }
        }
    }

    private func setActive(_ member: WorkspaceMember, _ isActive: Bool) {
        var new = member
        new.active = isActive
        changes.run(store) { [new] in try await $0.save(new) }
    }

    private var people: some View {
        List(store.members, selection: $selection) { member in
            HStack(spacing: 10) {
                Initials(name: member.displayName)
                VStack(alignment: .leading, spacing: 1) {
                    Text(member.displayName).fontWeight(.semibold)
                    Text(member.active ? (member.role == .admin ? "Admin" : "Member") : "Removed")
                        .font(.system(size: 12))
                        .foregroundStyle(Color.tallySecondary)
                }
            }
            .padding(.horizontal, 2)
            .frame(maxWidth: .infinity, minHeight: 56, alignment: .leading)
            .contentShape(Rectangle())
            .listRowInsets(EdgeInsets(top: 0, leading: 8, bottom: 0, trailing: 8))
            .contextMenu {
                if !isYou(member) {
                    accessButton(member)
                }
            }
            .listRowSeparator(.hidden)
            .quietSelection(member.id == selection)
        }
        .listStyle(.inset)
        .scrollContentBackground(.hidden)
        .quietSelections()
        .rowHeight(56)
        .fadeBottom()
        .frame(width: 248)
    }

    @ViewBuilder
    private var approvals: some View {
        if store.currentWorkspace?.approvalsEnabled != true {
            EmptyMessage("Approvals are off", message: "Turn on weekly timesheet approval in Settings to review your team’s time.") {
                Button("Open Settings") { SettingsWindowController.shared.show() }
                    .tallyButtons()
            }
        } else if store.weeksToApprove.isEmpty, store.approvedWeeks.isEmpty {
            EmptyMessage("You’re all caught up", message: "Submitted weeks appear here for you to approve.")
        } else {
            List {
                if !store.weeksToApprove.isEmpty {
                    ListSection("Waiting for approval") { ForEach(store.weeksToApprove) { row($0, action: "Review") } }
                }
                if !store.approvedWeeks.isEmpty {
                    ListSection("Approved") { ForEach(store.approvedWeeks) { row($0, action: "View") } }
                }
            }
            .listStyle(.inset)
            .rowHeight(64)
            .scrollContentBackground(.hidden)
            .fadeBottom()
        }
    }

    private func row(_ week: TimesheetWeek, action: LocalizedStringKey) -> some View {
        let name = store.member(week.memberID)?.displayName ?? ""
        return HStack(spacing: 14) {
            Initials(name: name, size: 36)
            VStack(alignment: .leading, spacing: 2) {
                Text(name).font(.system(size: 14, weight: .semibold))
                Text(WeekRange.title(from: DateFormatting.parseYMD(week.weekStartDate) ?? Date()))
                    .foregroundStyle(Color.tallySecondary)
            }
            Spacer()
            Text(TimeMath.formatHM(minutes: store.minutes(in: week)))
                .font(.system(size: 16, weight: .semibold).monospacedDigit())
            Button(action) { path = [.week(week.id)] }
                .tallyButtons()
        }
        .padding(.horizontal, 2)
        .frame(height: 63)
        .listRowInsets(EdgeInsets(top: 0, leading: 8, bottom: 0, trailing: 8))
    }
}

private struct Initials: View {
    let name: String
    var size: CGFloat = 32

    var body: some View {
        Text(name.split(separator: " ").prefix(2).compactMap(\.first).map(String.init).joined().uppercased())
            .font(.system(size: size * 0.38, weight: .semibold))
            .foregroundStyle(Color.tallySecondary)
            .frame(width: size, height: size)
            .background(Color.tallyFill, in: Circle())
            .accessibilityHidden(true)
    }
}

private struct MemberDetail: View {
    @Environment(AppStore.self) private var store
    let member: WorkspaceMember
    let changes: ChangeRunner
    @State private var isAddingRate = false

    private var isYou: Bool {
        member.id == store.currentWorkspace?.currentMemberID
    }

    private var rates: [MemberCostRate] {
        guard let ws = store.currentWorkspace else { return [] }
        return (try? store.repo.listCostRates(workspaceID: ws.id, memberID: member.id)) ?? []
    }

    private func save(_ edit: (inout WorkspaceMember) -> Void) {
        var new = member
        edit(&new)
        changes.run(store) { try await $0.save(new) }
    }

    var body: some View {
        let rates = rates
        let projectIDs = Set(store.projectMembers.filter { $0.memberID == member.id }.map(\.projectID))
        VStack(spacing: 0) {
            DetailHeader(
                title: member.displayName,
                subtitle: [member.email, "\(store.monthHours { $0.entry.memberID == member.id }) this month"].filter { !$0.isEmpty }.joined(separator: " · ")
            )
            Form {
                FormSection(note: "Members see only their own time and the projects they’re on. They never see rates or invoices.") {
                    SavingField(title: "Name", value: member.displayName) { text in
                        if !text.isEmpty {
                            save { $0.displayName = text }
                        }
                    }
                    if isYou {
                        LabeledContent("Role", value: member.role == .admin ? String(localized: "Admin") : String(localized: "Member"))
                    } else {
                        Picker("Role", selection: Binding { member.role } set: { role in save { $0.role = role } }) {
                            Text("Admin").tag(MemberRole.admin)
                            Text("Member").tag(MemberRole.member)
                        }
                    }
                    SavingMoneyField(title: "Billable rate", cents: member.defaultBillableRateCents, currency: store.currency) { cents in save { $0.defaultBillableRateCents = cents } }
                }
                FormSection("Cost", note: "What you pay for an hour of their time. Reports use it to work out your profit.") {
                    if rates.isEmpty {
                        SavingMoneyField(title: "Cost rate", cents: 0, currency: store.currency) { saveCost($0, from: MemberCostRate.always) }
                    }
                    ForEach(Array(rates.enumerated()), id: \.element.id) { index, rate in
                        SavingMoneyField(title: period(index, in: rates), cents: rate.rateCents, currency: store.currency) { saveCost($0, from: rate.effectiveFrom) }
                    }
                } accessory: {
                    if !rates.isEmpty {
                        Button("Add Cost Rate", systemImage: "plus") { isAddingRate = true }
                            .labelStyle(.iconOnly)
                            .buttonStyle(.borderless)
                            .help("Add a rate that starts on another date")
                    }
                }
                FormSection("Projects") {
                    if member.role == .admin {
                        Text("Admins can track time on every project.").foregroundStyle(Color.tallySecondary)
                    } else if projectIDs.isEmpty {
                        Text("Not on any projects. Open a project to add this person.").foregroundStyle(Color.tallySecondary)
                    } else {
                        ForEach(store.projects.filter { projectIDs.contains($0.id) }) {
                            LabeledContent($0.name, value: store.clientName($0.clientID))
                        }
                    }
                }
            }
            .tallyForm()
            .fadeBottom()
        }
        .sheet(isPresented: $isAddingRate) { NewCostRateSheet(member: member) }
    }

    private func saveCost(_ cents: Int64, from date: String) {
        changes.run(store) { try await $0.addCostRate(memberID: member.id, cents: cents, from: date) }
    }

    private func period(_ index: Int, in rates: [MemberCostRate]) -> String {
        let isFirst = rates[index].effectiveFrom <= MemberCostRate.always
        let start = DateFormatting.long(rates[index].effectiveFrom)
        guard index > 0, let next = DateFormatting.parseYMD(rates[index - 1].effectiveFrom),
              let end = Calendar.current.date(byAdding: .day, value: -1, to: next).map({ DateFormatting.long(DateFormatting.ymd($0)) })
        else {
            return isFirst ? String(localized: "Cost rate") : String(localized: "Since \(start)")
        }
        return isFirst ? String(localized: "Until \(end)") : String(localized: "\(start) to \(end)")
    }
}

private struct NewCostRateSheet: View {
    @Environment(AppStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let member: WorkspaceMember
    @State private var rate: Int64?
    @State private var start = Date()
    @State private var changes = ChangeRunner()

    var body: some View {
        FormSheet(title: "New Cost Rate", action: "Add Rate", isReady: rate != nil, isWorking: changes.isWorking, errorMessage: changes.errorMessage) {
            let cents = rate ?? 0
            let date = DateFormatting.ymd(start)
            changes.run(store, { try await $0.addCostRate(memberID: member.id, cents: cents, from: date) }) { dismiss() }
        } fields: {
            FormSection {
                NumberField(title: "Hourly cost", kind: .money(currency: store.currency), value: $rate)
                DateField(title: "Starting", date: $start)
            }
        }
    }
}

struct InviteSheet: View {
    @Environment(AppStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var role = MemberRole.member
    @State private var link: InviteLink?
    @State private var errorMessage: String?
    @State private var didCopy = false

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Invite to \(store.currentWorkspace?.name ?? "Tally")")
                .font(.system(size: 17, weight: .bold))
                .accessibilityAddTraits(.isHeader)
            Picker("Role", selection: $role) {
                Text("Member").tag(MemberRole.member)
                Text("Admin").tag(MemberRole.admin)
            }
            .fixedSize()
            VStack(spacing: 12) {
                Group {
                    if let link, let code = Self.qrCode(link.url.absoluteString) {
                        Image(nsImage: code)
                            .interpolation(.none)
                            .resizable()
                            .frame(width: 148, height: 148)
                            .accessibilityLabel("QR code with the invite link")
                    } else if let errorMessage {
                        Text(errorMessage)
                            .foregroundStyle(.black)
                            .multilineTextAlignment(.center)
                            .frame(width: 148, height: 148)
                    } else {
                        ProgressView().frame(width: 148, height: 148).environment(\.colorScheme, .light)
                    }
                }
                .padding(14)
                .background(.white, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                Text("Scan with an iPhone, or copy the link.")
                    .foregroundStyle(Color.tallySecondary)
                Button(didCopy ? "Copied" : "Copy Link") {
                    guard let link else { return }
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(link.url.absoluteString, forType: .string)
                    didCopy = true
                }
                .disabled(link == nil)
                Text("This link works once.")
                    .font(.system(size: 11.5))
                    .foregroundStyle(Color.tallySecondary)
            }
            .frame(maxWidth: .infinity)
            HStack {
                Spacer()
                PrimaryButton("Done") { dismiss() }
                    .keyboardShortcut(.defaultAction)
            }
        }
        .tallyButtons()
        .padding(24)
        .frame(width: 420)
        .background(Color.tallyBackground)
        .foregroundStyle(Color.tallyText)
        .task(id: role) { await create() }
    }

    private func create() async {
        link = nil
        errorMessage = nil
        didCopy = false
        guard let ws = store.currentWorkspace, let address = ws.serverURL, let server = URL(string: address), let api = store.apiClientForCurrentWorkspace() else {
            errorMessage = "Sign in to this workspace again to invite people."
            return
        }
        do {
            let invite = try await api.createInvite(workspaceID: ws.id, role: role)
            link = InviteLink(server: server, code: invite.code)
        } catch is CancellationError {
        } catch {
            if !Task.isCancelled {
                errorMessage = error.localizedDescription
            }
        }
    }

    private static func qrCode(_ text: String) -> NSImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(text.utf8)
        guard let output = filter.outputImage, let image = CIContext().createCGImage(output, from: output.extent) else { return nil }
        return NSImage(cgImage: image, size: output.extent.size)
    }
}

struct ReviewWeekView: View {
    @Environment(AppStore.self) private var store
    let week: TimesheetWeek
    let onDone: () -> Void
    @State private var changes = ChangeRunner()
    @State private var isReturning = false
    @State private var note = ""

    private var start: Date {
        DateFormatting.parseYMD(week.weekStartDate) ?? Date()
    }

    var body: some View {
        let rows = (try? store.repo.weekByProject(workspaceID: week.workspaceID, memberID: week.memberID, weekStart: start, asOf: store.now)) ?? []
        VStack(spacing: 0) {
            HStack(spacing: 2) {
                ForEach(0 ..< 7, id: \.self) { day in
                    let date = Calendar.current.date(byAdding: .day, value: day, to: start) ?? start
                    let minutes = rows.reduce(Int64(0)) { $0 + $1.minutes[day] }
                    VStack(alignment: .leading, spacing: 6) {
                        Text(date.formatted(.dateTime.weekday(.abbreviated).day()))
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(Color.tallySecondary)
                        Text(TimeMath.formatHM(minutes: minutes))
                            .font(.system(size: 17, weight: minutes > 0 ? .semibold : .regular).monospacedDigit())
                            .foregroundStyle(minutes > 0 ? Color.tallyText : .tallyTertiary)
                        HourMarks(minutes: minutes).foregroundStyle(Color.tallyText)
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityElement(children: .combine)
                }
            }
            .padding(.horizontal, 10)
            ListHeading(rows.count == 1 ? "1 project" : "\(rows.count) projects") {
                Text(TimeMath.formatHM(minutes: rows.reduce(0) { $0 + $1.total })).foregroundStyle(Color.tallyText)
            }
            .padding(.top, 10)
            List(rows) { row in
                HStack {
                    Text(row.projectName).font(.system(size: 14, weight: .semibold))
                    Text(row.clientName).font(.system(size: 14)).foregroundStyle(Color.tallySecondary)
                    Spacer()
                    Text(TimeMath.formatHM(minutes: row.total)).font(.system(size: 16, weight: .medium).monospacedDigit())
                }
                .padding(.horizontal, 2)
                .frame(height: 43)
                .listRowInsets(EdgeInsets(top: 0, leading: 8, bottom: 0, trailing: 8))
            }
            .listStyle(.inset)
            .scrollContentBackground(.hidden)
            .fadeBottom()
            HStack(spacing: 8) {
                if week.status == .approved {
                    Text("This week is approved, so its time can’t be changed.").foregroundStyle(Color.tallySecondary)
                    Spacer()
                    Button("Withdraw Approval") {
                        changes.run(store, { try await $0.returnWeek(week.weekStartDate, memberID: week.memberID, note: "") }, then: onDone)
                    }
                } else {
                    Text("Approving locks this time so it can’t be changed.").foregroundStyle(Color.tallySecondary)
                    Spacer()
                    Button("Return…") { isReturning = true }
                    PrimaryButton("Approve") {
                        changes.run(store, { try await $0.approveWeek(week.weekStartDate, memberID: week.memberID) }, then: onDone)
                    }
                }
            }
            .tallyButtons()
            .disabled(changes.isWorking || store.isOffline)
            .padding(.horizontal, 26)
            .frame(height: 56)
        }
        .background(Color.tallyBackground)
        .navigationTitle(store.member(week.memberID)?.displayName ?? "")
        .navigationSubtitle(WeekRange.title(from: start))
        .changeErrors(changes)
        .alert("Return This Week", isPresented: $isReturning) {
            TextField("What needs to change?", text: $note)
            Button("Cancel", role: .cancel) {}
            Button("Return") {
                changes.run(store, { try await $0.returnWeek(week.weekStartDate, memberID: week.memberID, note: note) }, then: onDone)
            }
        } message: {
            Text("They’ll see your note and can submit the week again.")
        }
    }
}
