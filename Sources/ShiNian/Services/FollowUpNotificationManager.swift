import Foundation
@preconcurrency import UserNotifications

/// Pure, testable descriptor for a scheduled follow-up reminder notification.
struct ScheduledFollowUpNotice: Equatable {
    let identifier: String
    let taskId: UUID
    let title: String
    let body: String
    let fireDate: Date
}

/// Manages real macOS UserNotifications scheduling for task follow-up reminders.
/// Safely guards UNUserNotificationCenter access when running outside a `.app` bundle (e.g., `swift test` or CLI).
@MainActor
final class FollowUpNotificationManager {
    static let shared = FollowUpNotificationManager()

    nonisolated static let identifierPrefix = "looma.followup."

    private var hasRequestedAuthorization: Bool = false
    private var syncTask: Task<Void, Never>? = nil

    private var canUseUserNotificationCenter: Bool {
        Bundle.main.bundleURL.pathExtension.lowercased() == "app" && Bundle.main.bundleIdentifier != nil
    }

    /// Pure planner: determines which tasks should have active macOS notifications scheduled.
    static func buildSchedule(
        tasks: [TaskCard],
        projects: [Project],
        enabled: Bool,
        now: Date = Date()
    ) -> [ScheduledFollowUpNotice] {
        guard enabled else { return [] }

        let activeProjectById: [UUID: Project] = Dictionary(
            uniqueKeysWithValues: projects
                .filter { !$0.isDeleted && !$0.isArchived }
                .map { ($0.id, $0) }
        )

        var notices: [ScheduledFollowUpNotice] = []
        for task in tasks {
            guard !task.isDeleted,
                  task.column != .done,
                  let project = activeProjectById[task.projectId],
                  let due = task.followUpDate else { continue }

            // Schedule upcoming reminders, or due-today reminders slightly in the future if still due today
            let fireDate: Date
            if due > now {
                fireDate = due
            } else if Calendar.current.isDate(due, inSameDayAs: now) {
                fireDate = now.addingTimeInterval(15)
            } else {
                continue
            }

            let subtitleReason = task.waitingReason.trimmingCharacters(in: .whitespacesAndNewlines)
            let body = subtitleReason.isEmpty
                ? "项目「\(project.name)」有任务到了约定跟进时间"
                : "项目「\(project.name)」· 等待原因：\(subtitleReason)"

            notices.append(
                ScheduledFollowUpNotice(
                    identifier: "\(identifierPrefix)\(task.id.uuidString)",
                    taskId: task.id,
                    title: "待跟进：\(task.title)",
                    body: body,
                    fireDate: fireDate
                )
            )
        }

        return notices.sorted { $0.fireDate < $1.fireDate }
    }

    func syncNotifications(for store: AppStore) {
        guard canUseUserNotificationCenter else { return }

        let enabled = store.settings.enableSystemNotifications
        let planned = Self.buildSchedule(
            tasks: store.tasks,
            projects: store.projects,
            enabled: enabled
        )
        let shouldRequestAuth = enabled && !hasRequestedAuthorization
        if shouldRequestAuth {
            hasRequestedAuthorization = true
        }

        syncTask?.cancel()
        syncTask = Task {
            let center = UNUserNotificationCenter.current()
            let prefix = Self.identifierPrefix

            if !enabled {
                let existing = await center.pendingNotificationRequests()
                let staleIds = existing.map(\.identifier).filter { $0.hasPrefix(prefix) }
                if !staleIds.isEmpty {
                    center.removePendingNotificationRequests(withIdentifiers: staleIds)
                }
                return
            }

            let authorized: Bool
            if shouldRequestAuth {
                authorized = (try? await center.requestAuthorization(options: [.alert, .sound, .badge])) ?? false
            } else {
                let settings = await center.notificationSettings()
                authorized = (settings.authorizationStatus == .authorized || settings.authorizationStatus == .provisional)
            }
            guard authorized, !Task.isCancelled else { return }

            let existing = await center.pendingNotificationRequests()
            let staleIds = existing.map(\.identifier).filter { $0.hasPrefix(prefix) }
            if !staleIds.isEmpty {
                center.removePendingNotificationRequests(withIdentifiers: staleIds)
            }

            for notice in planned.prefix(48) {
                guard !Task.isCancelled else { return }
                let content = UNMutableNotificationContent()
                content.title = notice.title
                content.body = notice.body
                content.sound = .default

                let comps = Calendar.current.dateComponents(
                    [.year, .month, .day, .hour, .minute, .second],
                    from: notice.fireDate
                )
                let trigger = UNCalendarNotificationTrigger(dateMatching: comps, repeats: false)
                let request = UNNotificationRequest(
                    identifier: notice.identifier,
                    content: content,
                    trigger: trigger
                )
                try? await center.add(request)
            }
        }
    }
}
