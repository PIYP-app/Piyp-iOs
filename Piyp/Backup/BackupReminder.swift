import UserNotifications

/// Tells the person when automatic backups have not worked for a week.
///
/// The notification is scheduled in advance and pushed back by each successful backup. It therefore
/// also shows up when iOS never runs the app, which no code of the app could notice.
@MainActor
enum BackupReminder {
    private static let identifier = "backup.reminder"
    private static let delay: TimeInterval = 7 * 24 * 60 * 60

    /// Only in answer to the person turning on automatic backups.
    static func askForPermission() async {
        _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])
    }

    /// Counts the week from now. To call after a backup, and when the settings change.
    static func reset(settings: BackupSettings) {
        let center = UNUserNotificationCenter.current()
        guard settings.isConfigured, settings.isAutomaticBackupEnabled else {
            center.removePendingNotificationRequests(withIdentifiers: [identifier])
            return
        }
        let content = UNMutableNotificationContent()
        content.title = "Photos non sauvegardées"
        content.body = "Depuis au moins 7 jours, aucune sauvegarde n'est allée au bout. Ouvre Piyp pour voir pourquoi."
        content.sound = .default
        // A request with the same identifier replaces the previous one.
        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: delay, repeats: true)
        center.add(UNNotificationRequest(identifier: identifier, content: content, trigger: trigger))
    }
}
