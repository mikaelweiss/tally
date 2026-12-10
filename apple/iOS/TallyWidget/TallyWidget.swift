import AppIntents
import SwiftUI
import TallyCore
import WidgetKit

struct StopRunningTimerIntent: AppIntent {
    static let title: LocalizedStringResource = "Stop Running Timer"

    func perform() async throws -> some IntentResult {
        if let url = try? TallyDatabase.defaultAppSupportURL(appGroupID: "group.org.weisssolutions.tally"),
           let db = try? TallyDatabase(path: url.path) {
            let repo = WorkspaceRepository(db: db)
            if let ws = (try? repo.listWorkspaces())?.first,
               let active = try? repo.activeTimer(workspaceID: ws.id),
               let seg = active.runningSegment {
                try? repo.stopRunningTimer(workspace: ws, segmentID: seg.id, stoppedAt: Date())
            }
        }
        return .result()
    }
}

struct TallyWidgetEntry: TimelineEntry {
    let date: Date
    let clientName: String
    let projectTaskLabel: String
    let runningMinutes: Int64?
    let todayMinutes: Int64
}

struct TallyTimelineProvider: TimelineProvider {
    func placeholder(in context: Context) -> TallyWidgetEntry {
        TallyWidgetEntry(
            date: Date(),
            clientName: "Northstar Labs",
            projectTaskLabel: "Brand & Web · Design",
            runningMinutes: 102,
            todayMinutes: 375
        )
    }

    func getSnapshot(in context: Context, completion: @escaping (TallyWidgetEntry) -> Void) {
        completion(loadEntry())
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<TallyWidgetEntry>) -> Void) {
        let entry = loadEntry()
        let next = Calendar.current.date(byAdding: .minute, value: 1, to: Date()) ?? Date().addingTimeInterval(60)
        completion(Timeline(entries: [entry], policy: .after(next)))
    }

    private func loadEntry() -> TallyWidgetEntry {
        let now = Date()
        guard let url = try? TallyDatabase.defaultAppSupportURL(appGroupID: "group.org.weisssolutions.tally"),
              let db = try? TallyDatabase(path: url.path) else {
            return TallyWidgetEntry(date: now, clientName: "Tally", projectTaskLabel: "No timer running", runningMinutes: nil, todayMinutes: 0)
        }
        let repo = WorkspaceRepository(db: db)
        guard let ws = (try? repo.listWorkspaces())?.first else {
            return TallyWidgetEntry(date: now, clientName: "Tally", projectTaskLabel: "Connect a workspace", runningMinutes: nil, todayMinutes: 0)
        }
        let ymd = DateFormatting.ymd(now)
        let todayEntries = (try? repo.entries(workspaceID: ws.id, fromDate: ymd, toDate: ymd)) ?? []
        let todayMins = todayEntries.reduce(Int64(0)) { $0 + $1.totalMinutes(asOf: now) }
        if let active = try? repo.activeTimer(workspaceID: ws.id) {
            return TallyWidgetEntry(
                date: now,
                clientName: active.clientName,
                projectTaskLabel: "\(active.projectName) · \(active.taskName)",
                runningMinutes: active.totalMinutes(asOf: now),
                todayMinutes: todayMins
            )
        }
        return TallyWidgetEntry(date: now, clientName: ws.name, projectTaskLabel: "No timer running", runningMinutes: nil, todayMinutes: todayMins)
    }
}

struct TallyWidgetView: View {
    let entry: TallyWidgetEntry
    private let accent = Color(red: 0.878, green: 0.353, blue: 0.106)

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(entry.clientName)
                        .font(.system(size: 15, weight: .semibold))
                        .lineLimit(1)
                    Text(entry.projectTaskLabel)
                        .font(.system(size: 12.5))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer()
                Text("\(TimeMath.formatHM(minutes: entry.todayMinutes)) today")
                    .font(.system(size: 12, weight: .medium))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
            Spacer()
            HStack(alignment: .center) {
                if let mins = entry.runningMinutes {
                    Text(TimeMath.formatHM(minutes: mins))
                        .font(.system(size: 34, weight: .semibold))
                        .monospacedDigit()
                        .foregroundStyle(accent)
                    Spacer()
                    Button(intent: StopRunningTimerIntent()) {
                        Image(systemName: "stop.fill")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(.white)
                            .frame(width: 42, height: 42)
                            .background(Circle().fill(accent))
                    }
                    .buttonStyle(.plain)
                } else {
                    Text(TimeMath.formatHM(minutes: entry.todayMinutes))
                        .font(.system(size: 32, weight: .medium))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }
            }
        }
        .containerBackground(.background, for: .widget)
    }
}

@main
struct TallyTimerWidget: Widget {
    let kind = "TallyTimerWidget"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: TallyTimelineProvider()) { entry in
            TallyWidgetView(entry: entry)
        }
        .configurationDisplayName("Tally Timer")
        .description("View and stop your active timer from the Home Screen.")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}
