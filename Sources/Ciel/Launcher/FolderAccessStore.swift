import CielCore
import Foundation
import os

final class FolderAccessStore: Sendable {
    typealias Probe = @Sendable (_ path: String) -> Bool
    static let shared = FolderAccessStore()
    private let state = OSAllocatedUnfairLock<(round: Int, access: FolderAccess?)>(initialState: (0, nil))
    private let isFolder: Probe
    private let opens: Probe

    init(
        isFolder: @escaping Probe = { FolderAccessStore.folderExists($0) },
        opens: @escaping Probe = { FolderAccessStore.opensFolder($0) }
    ) {
        self.isFolder = isFolder
        self.opens = opens
    }

    var current: FolderAccess? { state.withLock { $0.access } }

    func begin() -> Int {
        state.withLock { state in
            state.round += 1
            return state.round
        }
    }

    @discardableResult
    func check(_ round: Int, home: String = NSHomeDirectory()) async -> FolderAccess? {
        let access = await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async { [self] in
                let folders = FileMatch.protectedFolders.filter {
                    isCurrent(round) && isFolder(FileMatch.path(of: $0, home: home))
                }
                let access = FolderAccess.check(folders: folders) {
                    isCurrent(round) && opens(FileMatch.path(of: $0, home: home))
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

    func isCurrent(_ round: Int) -> Bool { state.withLock { $0.round == round } }

    static func folderExists(_ path: String) -> Bool {
        var isDirectory: ObjCBool = false
        let exists = FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory)
        return exists && isDirectory.boolValue
    }

    static func opensFolder(_ path: String) -> Bool {
        guard let folder = opendir(path) else { return false }
        closedir(folder)
        return true
    }
}
