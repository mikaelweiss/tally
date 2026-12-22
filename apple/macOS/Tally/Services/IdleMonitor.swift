import AppKit
import CoreGraphics
import Foundation
import Observation
import TallyCore

@MainActor
@Observable
final class IdleMonitor {
    struct PendingIdlePrompt: Equatable {
        let entry: TimeEntryDetail
        let runningSegment: TimeSegment
        let idleStartedAt: Date
        let detectedAt: Date

        var idleMinutes: Int64 {
            max(1, Int64((detectedAt.timeIntervalSince(idleStartedAt) / 60.0).rounded()))
        }
    }

    var activePrompt: PendingIdlePrompt?
    private var pollTimer: Timer?
    private var sleepStartedAt: Date?
    private var lastIdleStart: Date?
    private weak var appStore: AppStore?

    func start(appStore: AppStore) {
        self.appStore = appStore
        observeSleepWake()
        pollTimer?.invalidate()
        pollTimer = Timer.scheduledTimer(withTimeInterval: 15, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.checkIdleState()
            }
        }
    }

    func stop() {
        pollTimer?.invalidate()
        pollTimer = nil
    }

    private func observeSleepWake() {
        let nc = NSWorkspace.shared.notificationCenter
        nc.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.sleepStartedAt = Date()
            }
        }
        nc.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, let sleptAt = self.sleepStartedAt else { return }
                self.sleepStartedAt = nil
                self.evaluateAwaySpan(awaySince: sleptAt, now: Date())
            }
        }
    }

    private func checkIdleState() {
        guard let store = appStore,
              let ws = store.currentWorkspace,
              let running = store.activeTimer,
              let _ = running.runningSegment
        else {
            lastIdleStart = nil
            return
        }
        // Zero Accessibility permission required: CGEventSource reports idle seconds directly.
        let anyInput = CGEventType(rawValue: ~0) ?? .mouseMoved
        let idleSeconds = CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: anyInput)
        let thresholdSeconds = TimeInterval(max(1, ws.idleThresholdMinutes) * 60)

        if idleSeconds >= thresholdSeconds {
            if lastIdleStart == nil {
                lastIdleStart = Date().addingTimeInterval(-idleSeconds)
            }
            if let started = lastIdleStart {
                presentPrompt(entry: running, idleStartedAt: started, now: Date())
            }
        } else if let started = lastIdleStart {
            // User returned after being idle past threshold: keep showing the full idle span until dismissed.
            presentPrompt(entry: running, idleStartedAt: started, now: Date())
            lastIdleStart = nil
        }
    }

    private func evaluateAwaySpan(awaySince: Date, now: Date) {
        guard let store = appStore,
              let ws = store.currentWorkspace,
              let running = store.activeTimer else { return }
        let thresholdSeconds = TimeInterval(max(1, ws.idleThresholdMinutes) * 60)
        if now.timeIntervalSince(awaySince) >= thresholdSeconds {
            presentPrompt(entry: running, idleStartedAt: awaySince, now: now)
        }
    }

    private func presentPrompt(entry: TimeEntryDetail, idleStartedAt: Date, now: Date) {
        guard let seg = entry.runningSegment else { return }
        activePrompt = PendingIdlePrompt(entry: entry, runningSegment: seg, idleStartedAt: idleStartedAt, detectedAt: now)
        IdleAlertWindowController.shared.show(monitor: self)
    }

    func resolve(_ action: IdleAction) {
        guard let prompt = activePrompt, let store = appStore else { return }
        store.applyIdleResolution(action: action, prompt: prompt)
        activePrompt = nil
        lastIdleStart = nil
        IdleAlertWindowController.shared.close()
    }
}
