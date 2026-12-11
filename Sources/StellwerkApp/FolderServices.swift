import Foundation
import StellwerkCore

/// Folder group scan of a main folder. Runs off the main actor.
protocol FolderScanning: Sendable {
    func scanFolders(mainFolder: URL, home: URL) async -> FolderScanResult
}

/// Folder listing for the folder browser and the existence check of known projects.
protocol FolderListing: Sendable {
    /// Runs off the main actor; throws when the folder cannot be read.
    func listFolder(_ folder: URL, home: URL) async throws -> [FolderEntry]
    func parent(of folder: URL) -> URL?
    func exists(_ folder: URL) -> Bool
}

extension FolderScanner: FolderScanning {
    func scanFolders(mainFolder: URL, home: URL) async -> FolderScanResult {
        await Task.detached(priority: .utility) {
            scan(mainFolder: mainFolder, home: home)
        }.value
    }
}

extension FolderLister: FolderListing {
    func listFolder(_ folder: URL, home: URL) async throws -> [FolderEntry] {
        try await Task.detached(priority: .userInitiated) {
            try list(folder, home: home)
        }.value
    }
}
