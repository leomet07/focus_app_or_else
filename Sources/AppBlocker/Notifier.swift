import AppBlockerCore
import Foundation
import UserNotifications

/// "Discord locks again in 1 minute" warnings. Silently does nothing when notifications
/// aren't available (e.g. not running from an .app bundle) or the user said no.
@MainActor
enum Notifier {
    private static let delegate = ForegroundDelegate()
    private static var isAvailable: Bool { Bundle.main.bundleIdentifier != nil && Bundle.main.bundleURL.pathExtension == "app" }

    static func setUp() {
        guard isAvailable else { return }
        UNUserNotificationCenter.current().delegate = delegate
    }

    static func scheduleExpiryWarning(for grant: UnlockGrant, appNames: [String]) {
        guard isAvailable else { return }
        let warnAt = grant.expiresAt.addingTimeInterval(-60)
        let delay = warnAt.timeIntervalSinceNow
        guard delay > 1 else { return }

        let center = UNUserNotificationCenter.current()
        let content = UNMutableNotificationContent()
        content.title = "1 minute left"
        content.body = "\(ListFormatter.localizedString(byJoining: appNames)) will be blocked again in a minute."
        let request = UNNotificationRequest(
            identifier: "grant-\(grant.id.uuidString)", content: content,
            trigger: UNTimeIntervalNotificationTrigger(timeInterval: delay, repeats: false)
        )
        Task {
            do {
                guard try await center.requestAuthorization(options: [.alert, .sound]) else { return }
                try await center.add(request)
            } catch {
                log.error("Notification failed: \(error.localizedDescription, privacy: .public)")
            }
        }
    }
}

/// Shows banners even though we're technically the "foreground" app when a notification fires.
private final class ForegroundDelegate: NSObject, UNUserNotificationCenterDelegate, Sendable {
    func userNotificationCenter(
        _ center: UNUserNotificationCenter, willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        [.banner, .sound]
    }
}
