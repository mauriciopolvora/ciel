import Foundation

#if os(macOS)
    import CoreServices
#endif

public struct FileEvent: Equatable, Sendable {
    public struct Flags: OptionSet, Sendable {
        public let rawValue: UInt32
        public init(rawValue: UInt32) { self.rawValue = rawValue }
        public static let mustScanSubDirs = Flags(rawValue: 0x1)
        public static let userDropped = Flags(rawValue: 0x2)
        public static let kernelDropped = Flags(rawValue: 0x4)
        public static let idsWrapped = Flags(rawValue: 0x8)
        public static let historyDone = Flags(rawValue: 0x10)
        public static let rootChanged = Flags(rawValue: 0x20)
    }

    public var path: String
    public var flags: Flags
    public var id: UInt64

    public init(path: String, flags: Flags = [], id: UInt64) {
        self.path = path
        self.flags = flags
        self.id = id
    }
}

public enum FileRepair: Equatable, Sendable {
    case applied(WalkStats)
    case fullWalk(reason: String)
}

public enum CatchUp: Equatable, Sendable {
    case replay(since: UInt64)
    case walk(reason: String)

    public static let maximumGap: UInt64 = 20_000_000

    public static func decide(
        saved: FileIndex?, scope: FileScope, currentUUID: String?, currentEventID: UInt64
    ) -> CatchUp {
        guard let saved else { return .walk(reason: "no saved index") }
        guard saved.scope.hash == scope.hash else { return .walk(reason: "the scope changed") }
        guard let savedUUID = saved.deviceUUID, let currentUUID else {
            return .walk(reason: "no device UUID")
        }
        guard savedUUID == currentUUID else { return .walk(reason: "the device UUID changed") }
        guard saved.lastEventID > 0 else { return .walk(reason: "no saved event id") }
        guard saved.lastEventID <= currentEventID else {
            return .walk(reason: "the saved event id is ahead of the device")
        }
        guard currentEventID - saved.lastEventID < maximumGap else {
            return .walk(reason: "too many events since the save")
        }
        return .replay(since: saved.lastEventID)
    }
}

#if os(macOS)
    public final class FileEventStream: @unchecked Sendable {
        static let exclusionLimit = 8
        static let noisy = [
            "/Library/Caches", "/Library/Containers", "/Library/Group Containers", "/Library/Logs",
        ]

        let scope: FileScope
        let since: UInt64?
        let latency: Double
        let handler: @Sendable ([FileEvent]) -> Void
        private let queue = DispatchQueue(label: "ciel.file-events")
        private let lock = NSLock()
        private var stream: FSEventStreamRef?

        public init(
            scope: FileScope, since: UInt64?, latency: Double = 0.5,
            handler: @escaping @Sendable ([FileEvent]) -> Void
        ) {
            self.scope = scope
            self.since = since
            self.latency = latency
            self.handler = handler
        }

        deinit { stop() }

        static func exclusions(for scope: FileScope) -> [String] {
            let library = scope.home + FileRules.library
            let roots = FileRules(scope: scope).roots
            let holdsRoot = { (folder: String) in roots.contains { FileSettings.isWithin($0, folder) } }
            let quiet =
                holdsRoot(library) ? noisy.map { scope.home + $0 }.filter { !holdsRoot($0) } : [library]
            return Array((quiet + scope.exclusions).prefix(exclusionLimit))
        }

        public func start() -> Bool {
            lock.withLock {
                guard stream == nil else { return true }
                var context = FSEventStreamContext(
                    version: 0, info: Unmanaged.passUnretained(self).toOpaque(),
                    retain: { info in
                        guard let info else { return nil }
                        _ = Unmanaged<FileEventStream>.fromOpaque(info).retain()
                        return info
                    },
                    release: { info in
                        guard let info else { return }
                        Unmanaged<FileEventStream>.fromOpaque(info).release()
                    }, copyDescription: nil)
                let callback: FSEventStreamCallback = { _, info, count, paths, flags, ids in
                    guard let info else { return }
                    let stream = Unmanaged<FileEventStream>.fromOpaque(info).takeUnretainedValue()
                    let names = paths.assumingMemoryBound(to: UnsafePointer<CChar>.self)
                    let events = (0..<count).map { index in
                        FileEvent(
                            path: String(cString: names[index]),
                            flags: FileEvent.Flags(rawValue: flags[index]),
                            id: ids[index])
                    }
                    stream.handler(events)
                }
                let roots = FileRules(scope: scope).roots
                let created = FSEventStreamCreate(
                    nil, callback, &context, roots as CFArray,
                    since ?? FSEventStreamEventId(kFSEventStreamEventIdSinceNow), latency,
                    FSEventStreamCreateFlags(kFSEventStreamCreateFlagWatchRoot))
                guard let created else { return false }
                FSEventStreamSetDispatchQueue(created, queue)
                _ = FSEventStreamSetExclusionPaths(created, Self.exclusions(for: scope) as CFArray)
                guard FSEventStreamStart(created) else {
                    FSEventStreamInvalidate(created)
                    FSEventStreamRelease(created)
                    return false
                }
                stream = created
                return true
            }
        }

        public func stop() {
            lock.withLock {
                guard let stream else { return }
                FSEventStreamStop(stream)
                FSEventStreamInvalidate(stream)
                FSEventStreamRelease(stream)
                self.stream = nil
            }
        }

        public static func currentEventID() -> UInt64 { FSEventsGetCurrentEventId() }

        public static func deviceUUID(for path: String) -> String? {
            var info = stat()
            guard stat(path, &info) == 0, let uuid = FSEventsCopyUUIDForDevice(info.st_dev) else {
                return nil
            }
            return CFUUIDCreateString(nil, uuid) as String?
        }
    }
#endif
