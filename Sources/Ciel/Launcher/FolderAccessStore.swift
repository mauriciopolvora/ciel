import CielCore
import Foundation
import os

final class FolderAccessStore: Sendable {
    static let shared = FolderAccessStore()
    private let state = OSAllocatedUnfairLock(initialState: FolderAccess())

    var current: FolderAccess { state.withLock { $0 } }

    func check(home: String = NSHomeDirectory()) async -> FolderAccess {
        let access = await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let folders = FileMatch.protectedFolders.filter { Self.isFolder(home + "/" + $0) }
                let access = FolderAccess.check(folders: folders) { Self.opens(home + "/" + $0) }
                continuation.resume(returning: access)
            }
        }
        state.withLock { $0 = access }
        return access
    }

    func forget() { state.withLock { $0 = FolderAccess() } }

    func showForCheck(_ access: FolderAccess) { state.withLock { $0 = access } }

    private static func isFolder(_ path: String) -> Bool {
        var isDirectory: ObjCBool = false
        let exists = FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory)
        return exists && isDirectory.boolValue
    }

    private static func opens(_ path: String) -> Bool {
        guard let folder = opendir(path) else { return false }
        closedir(folder)
        return true
    }
}
