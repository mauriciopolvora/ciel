import CielCore
import Foundation
import os

final class FolderAccessStore: Sendable {
    static let shared = FolderAccessStore()
    private let state = OSAllocatedUnfairLock<(round: Int, access: FolderAccess?)>(initialState: (0, nil))

    var current: FolderAccess? { state.withLock { $0.access } }

    @discardableResult
    func check(home: String = NSHomeDirectory()) async -> FolderAccess? {
        let round = state.withLock { state in
            state.round += 1
            return state.round
        }
        let access = await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async { [self] in
                let folders = FileMatch.protectedFolders.filter {
                    Self.isFolder(FileMatch.path(of: $0, home: home))
                }
                let access = FolderAccess.check(folders: folders) {
                    isCurrent(round) && Self.opens(FileMatch.path(of: $0, home: home))
                }
                continuation.resume(returning: access)
            }
        }
        return state.withLock { state in
            guard state.round == round else { return nil }
            state.access = access
            return access
        }
    }

    func forget() {
        state.withLock { state in
            state.round += 1
            state.access = nil
        }
    }

    func showForCheck(_ access: FolderAccess?) { state.withLock { $0.access = access } }

    private func isCurrent(_ round: Int) -> Bool { state.withLock { $0.round == round } }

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
