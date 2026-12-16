#if DEBUG
import Foundation
import UIKit

/// Explicit developer-only, read-only inspection. No measurements, paths or account data are exported.
extension AppDataController {
    func captureDeviceBackupPolicyIfRequested() {
        guard ProcessInfo.processInfo.arguments.contains("--verify-backup-policy") else { return }
        do {
            func inspect(_ url: URL) throws -> [String: Any] {
                let excluded = try url.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup
                let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
                return ["excludedFromBackup": excluded.map { $0 as Any } ?? NSNull(),
                        "protection": attributes[.protectionKey].map { String(describing: $0) } ?? "unknown"]
            }
            var folders: [String: Any] = [:]
            for (key, url) in [("applicationData", paths.data), ("body", paths.body.deletingLastPathComponent()),
                               ("nutrition", paths.nutrition.deletingLastPathComponent()),
                               ("operations", paths.operations), ("temporary", paths.temporary)] {
                folders[key] = try inspect(url)
            }
            var stores: [String: Any] = [:]
            stores["body"] = try inspect(paths.body); stores["nutrition"] = try inspect(paths.nutrition)
            #if targetEnvironment(simulator)
            let physical = false
            #else
            let physical = true
            #endif
            let report: [String: Any] = ["version": 1, "physicalDevice": physical,
                "systemVersion": UIDevice.current.systemVersion, "folders": folders, "stores": stores]
            let data = try JSONSerialization.data(withJSONObject: report, options: [.sortedKeys, .prettyPrinted])
            try budget.reserve(Int64(data.count) + 32_768)
            try data.write(to: paths.temporary.appendingPathComponent("device-backup-policy.json"),
                           options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        } catch {
            // Diagnostics must not turn a healthy application into a failed maintenance state.
            NSLog("Lifestyle backup policy inspection failed: %@ %ld", (error as NSError).domain, (error as NSError).code)
        }
    }
}
#endif
