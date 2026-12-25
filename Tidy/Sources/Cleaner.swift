import Foundation

/// Finds loose files (files sitting directly in a folder, not in a subfolder)
/// and moves them to the Trash. Never deletes anything permanently.
enum Cleaner {
    struct Moved {
        let original: URL
        let trashed: URL
    }

    struct Outcome {
        var moved: [Moved] = []
        var failed: [(url: URL, error: Error)] = []
    }

    /// Browsers use these while a download is still running.
    static let unfinishedDownloads: Set<String> = ["crdownload", "part", "partial", "download", "opdownload"]

    /// Subfolders, app/document bundles, symlinks and hidden files are left alone.
    /// With `minimumAge`, files that arrived more recently than that are skipped too.
    static func looseFiles(in folder: URL, minimumAge: TimeInterval = 0, now: Date = Date()) throws -> [URL] {
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .addedToDirectoryDateKey, .creationDateKey]
        return try FileManager.default
            .contentsOfDirectory(at: folder, includingPropertiesForKeys: Array(keys), options: [.skipsHiddenFiles])
            .filter { url in
                guard let values = try? url.resourceValues(forKeys: keys),
                      values.isRegularFile == true,
                      !unfinishedDownloads.contains(url.pathExtension.lowercased())
                else { return false }
                guard minimumAge > 0 else { return true }
                guard let arrived = values.addedToDirectoryDate ?? values.creationDate else { return false }
                return now.timeIntervalSince(arrived) >= minimumAge
            }
            .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
    }

    static func moveToTrash(_ files: [URL]) -> Outcome {
        var outcome = Outcome()
        for file in files {
            do {
                var result: NSURL?
                try FileManager.default.trashItem(at: file, resultingItemURL: &result)
                if let trashed = result as URL? {
                    outcome.moved.append(Moved(original: file, trashed: trashed))
                }
            } catch {
                outcome.failed.append((file, error))
            }
        }
        return outcome
    }

    /// Puts files back where they were. Returns the ones that could not be restored.
    /// An existing file with the same name is never overwritten.
    static func restore(_ items: [Moved]) -> [Moved] {
        items.filter { item in
            do {
                try FileManager.default.moveItem(at: item.trashed, to: item.original)
                return false
            } catch {
                return true
            }
        }
    }
}
