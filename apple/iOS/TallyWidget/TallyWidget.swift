import AppIntents
import SwiftUI
import TallyCore
import TallyUI
import WidgetKit

private enum Shared {
    static let appGroup = "group.org.weisssolutions.tally"

    typealias Snapshot = (repo: WorkspaceRepository, workspace: Workspace, timer: TimeEntryDetail?)

    /// The workspace with a timer running, or the one last used in the app.
    static func load() -> Snapshot? {
        guard let url = try? TallyDatabase.defaultAppSupportURL(appGroupID: appGroup),
              let db = try? TallyDatabase(path: url.path) else { return nil }
        let repo = WorkspaceRepository(db: db)
        let workspaces = (try? repo.listWorkspaces()) ?? []
        for workspace in workspaces {
            if let timer = try? repo.activeTimer(workspaceID: workspace.id, memberID: workspace.currentMemberID) {
                return (repo, workspace, timer)
            }
        }
        let saved = UserDefaults(suiteName: appGroup)?.string(forKey: "workspace")
        return (workspaces.first { $0.id == saved } ?? workspaces.first).map { (repo, $0, nil) }
    }
}

struct StopRunningTimerIntent: AppIntent {
    static let title: LocalizedStringResource = "Stop Timer"

    func perform() async throws -> some IntentResult {
        if let (repo, workspace, timer) = Shared.load(), let segment = timer?.runningSegment {
            try repo.stopRunningTimer(workspace: workspace, segmentID: segment.id, stoppedAt: Date())
        }
        return .result()
    }
}

struct TallyWidgetEntry: TimelineEntry {
    struct Timer {
        let project: String
        let client: String
        let task: String
        let minutes: Int64
    }

    let date: Date
    var workspace: String?
    var timer: Timer?
    var todayMinutes: Int64 = 0
    var days: [DayTotal] = []

    var weekMinutes: Int64 { days.reduce(0) { $0 + $1.minutes } }
}

struct TallyTimelineProvider: TimelineProvider {
    func placeholder(in context: Context) -> TallyWidgetEntry {
        TallyWidgetEntry(date: .now, workspace: "Tally", timer: .init(project: "Brand & Web", client: "Northstar Labs", task: "Design", minutes: 72), todayMinutes: 287)
    }

    func getSnapshot(in context: Context, completion: @escaping (TallyWidgetEntry) -> Void) {
        completion(entry(at: .now, from: Shared.load()))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<TallyWidgetEntry>) -> Void) {
        let now = Date()
        let snapshot = Shared.load()
        guard snapshot?.timer != nil else {
            let midnight = Calendar.current.nextDate(after: now, matching: DateComponents(hour: 0), matchingPolicy: .nextTime) ?? now.addingTimeInterval(3600)
            completion(Timeline(entries: [entry(at: now, from: snapshot)], policy: .after(midnight)))
            return
        }
        // One entry a minute keeps a running timer current without asking the system to reload each time.
        let minutes = (0..<60).map { entry(at: now.addingTimeInterval(Double($0) * 60), from: snapshot) }
        completion(Timeline(entries: minutes, policy: .atEnd))
    }

    private func entry(at date: Date, from snapshot: Shared.Snapshot?) -> TallyWidgetEntry {
        guard let (repo, workspace, timer) = snapshot else { return TallyWidgetEntry(date: date) }
        let week = try? repo.weekTotals(workspaceID: workspace.id, memberID: workspace.currentMemberID, anchorDate: date, weekStartDay: workspace.weekStartDay, asOf: date)
        let days = week?.days ?? []
        return TallyWidgetEntry(
            date: date,
            workspace: workspace.name,
            timer: timer.map { .init(project: $0.projectName, client: $0.clientName, task: $0.taskName, minutes: $0.totalMinutes(asOf: date)) },
            todayMinutes: days.first { $0.dateString == DateFormatting.ymd(date) }?.minutes ?? 0,
            days: days
        )
    }
}

struct TallyWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: TallyWidgetEntry

    var body: some View {
        Group {
            if entry.workspace == nil {
                VStack(alignment: .leading) {
                    Text("Tally").font(.headline)
                    Spacer()
                    Text("Open Tally to get started.").font(.subheadline).foregroundStyle(Color.tallySecondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            } else if let timer = entry.timer {
                running(timer)
            } else if family == .systemSmall {
                today
            } else {
                week
            }
        }
        .foregroundStyle(Color.tallyText)
        .containerBackground(Color.tallyBackground, for: .widget)
    }

    private func running(_ timer: TallyWidgetEntry.Timer) -> some View {
        let isSmall = family == .systemSmall
        return VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(timer.project).font(isSmall ? .subheadline.weight(.semibold) : .headline)
                    Text(isSmall ? timer.client : "\(timer.client) · \(timer.task)").font(.footnote).foregroundStyle(Color.tallySecondary)
                }
                if !isSmall {
                    Spacer()
                    HourMarks(minutes: entry.todayMinutes, height: 15)
                    Text("\(TimeMath.formatHM(minutes: entry.todayMinutes)) today").font(.footnote.weight(.medium)).foregroundStyle(Color.tallySecondary)
                }
            }
            Spacer()
            HStack {
                Text(TimeMath.formatHM(minutes: timer.minutes))
                    .font(.system(size: isSmall ? 34 : 46, weight: .bold))
                    .foregroundStyle(Color.tallyAccent)
                    .minimumScaleFactor(0.6)
                Spacer(minLength: 4)
                Button(intent: StopRunningTimerIntent()) {
                    TimerSymbol(isRunning: true, size: isSmall ? 40 : 52)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Stop Timer")
            }
        }
        .lineLimit(1)
        .monospacedDigit()
    }

    private var today: some View {
        VStack(alignment: .leading) {
            Text("Today").font(.subheadline.weight(.semibold))
            Spacer()
            HourMarks(minutes: entry.todayMinutes, height: 38)
            Spacer()
            Text(TimeMath.formatHM(minutes: entry.todayMinutes)).font(.system(size: 28, weight: .bold).monospacedDigit())
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var week: some View {
        VStack {
            HStack {
                Text(entry.workspace ?? "").font(.subheadline.weight(.semibold)).lineLimit(1)
                Spacer()
                Text("\(TimeMath.formatHM(minutes: entry.weekMinutes)) this week").font(.footnote.weight(.medium)).foregroundStyle(Color.tallySecondary)
            }
            Spacer()
            HStack(alignment: .bottom, spacing: 0) {
                ForEach(entry.days) { day in
                    let isToday = day.dateString == DateFormatting.ymd(entry.date)
                    VStack(spacing: 5) {
                        HourMarks(minutes: day.minutes, height: 18)
                        Text(TimeMath.formatHM(minutes: day.minutes))
                            .font(.caption.weight(isToday ? .semibold : .regular))
                            .foregroundStyle(day.minutes > 0 ? Color.tallyText : .tallyTertiary)
                        Text(day.shortLabel.prefix(1)).font(.caption2.weight(.semibold)).foregroundStyle(Color.tallySecondary)
                    }
                    .frame(maxWidth: .infinity)
                }
            }
        }
        .monospacedDigit()
    }
}

@main
struct TallyTimerWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "TallyTimerWidget", provider: TallyTimelineProvider()) { entry in
            TallyWidgetView(entry: entry)
        }
        .configurationDisplayName("Tally")
        .description("See your timer and your week, and stop the timer from your Home Screen.")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}
