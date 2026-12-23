import UIKit

/// Time to finish a thing after the app was left (iOS gives some thirty seconds): a document on its way into the trash of a library, a scan on its way to
/// the NAS. Without it the app stops between two steps.
@MainActor
final class BackgroundTime {
    private var id = UIBackgroundTaskIdentifier.invalid

    private init(_ name: String) {
        id = UIApplication.shared.beginBackgroundTask(withName: name) { [weak self] in self?.end() }
    }

    private func end() {
        guard id != .invalid else { return }
        UIApplication.shared.endBackgroundTask(id)
        id = .invalid
    }

    static func with<T>(_ name: String, _ work: () async throws -> T) async rethrows -> T {
        let time = BackgroundTime(name)
        defer { time.end() }
        return try await work()
    }
}
