import Foundation

#if canImport(Glibc)
    import Glibc
#elseif canImport(Darwin)
    import Darwin
#endif

public struct DirectoryItem: Equatable, Sendable {
    public var name: String
    public var isDirectory: Bool
    public var mtime: Double

    public init(name: String, isDirectory: Bool, mtime: Double) {
        self.name = name
        self.isDirectory = isDirectory
        self.mtime = mtime
    }
}

public enum ListError: Error, Equatable, Sendable {
    case denied, missing
    case failed(Int32)

    init(errno code: Int32) {
        switch code {
        case EACCES, EPERM: self = .denied
        case ENOENT, ENOTDIR, ELOOP: self = .missing
        default: self = .failed(code)
        }
    }
}

public protocol DirectoryLister: Sendable {
    func list(_ path: String) throws(ListError) -> [DirectoryItem]
    func probe(_ path: String) throws(ListError)
}

extension DirectoryLister {
    public func probe(_ path: String) throws(ListError) { _ = try list(path) }
}

func readFirstEntry(_ path: String) throws(ListError) {
    try withoutDownloads { () throws(ListError) in
        let descriptor = open(path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard descriptor >= 0 else { throw ListError(errno: errno) }
        guard let directory = fdopendir(descriptor) else {
            let code = errno
            close(descriptor)
            throw ListError(errno: code)
        }
        defer { closedir(directory) }
        errno = 0
        if readdir(directory) == nil, errno != 0 { throw ListError(errno: errno) }
    }
}

public struct POSIXLister: DirectoryLister {
    public init() {}

    public func probe(_ path: String) throws(ListError) { try readFirstEntry(path) }

    public func list(_ path: String) throws(ListError) -> [DirectoryItem] {
        try withoutDownloads { () throws(ListError) -> [DirectoryItem] in
            let descriptor = open(path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
            guard descriptor >= 0 else { throw ListError(errno: errno) }
            var info = stat()
            guard fstat(descriptor, &info) == 0, let directory = fdopendir(descriptor) else {
                let code = errno
                close(descriptor)
                throw ListError(errno: code)
            }
            defer { closedir(directory) }
            let device = info.st_dev
            var items: [DirectoryItem] = []
            while let entry = readdir(directory) {
                let name = withUnsafePointer(to: &entry.pointee.d_name) {
                    String(cString: UnsafeRawPointer($0).assumingMemoryBound(to: CChar.self))
                }
                guard name != ".", name != ".." else { continue }
                var item = stat()
                guard fstatat(dirfd(directory), name, &item, AT_SYMLINK_NOFOLLOW) == 0 else { continue }
                let folder = item.st_mode & S_IFMT == S_IFDIR && item.st_dev == device
                items.append(DirectoryItem(name: name, isDirectory: folder, mtime: Self.seconds(item)))
            }
            return items
        }
    }

    static func seconds(_ info: stat) -> Double {
        #if canImport(Darwin)
            Double(info.st_mtimespec.tv_sec) + Double(info.st_mtimespec.tv_nsec) / 1e9
        #else
            Double(info.st_mtim.tv_sec) + Double(info.st_mtim.tv_nsec) / 1e9
        #endif
    }
}

func withoutDownloads<T>(_ body: () throws(ListError) -> T) throws(ListError) -> T {
    #if os(macOS)
        let type = IOPOL_TYPE_VFS_MATERIALIZE_DATALESS_FILES
        let previous = getiopolicy_np(type, IOPOL_SCOPE_THREAD)
        setiopolicy_np(type, IOPOL_SCOPE_THREAD, IOPOL_MATERIALIZE_DATALESS_FILES_OFF)
        defer { if previous >= 0 { setiopolicy_np(type, IOPOL_SCOPE_THREAD, previous) } }
    #endif
    return try body()
}

#if os(macOS)
    public struct BulkLister: DirectoryLister {
        static let bufferSize = 256 * 1024
        static let directoryType: UInt32 = 2

        public init() {}

        public func probe(_ path: String) throws(ListError) { try readFirstEntry(path) }

        public func list(_ path: String) throws(ListError) -> [DirectoryItem] {
            try withoutDownloads { () throws(ListError) -> [DirectoryItem] in
                let descriptor = open(path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
                guard descriptor >= 0 else { throw ListError(errno: errno) }
                defer { close(descriptor) }
                var info = stat()
                guard fstat(descriptor, &info) == 0 else { throw ListError(errno: errno) }
                var request = attrlist()
                request.bitmapcount = u_short(ATTR_BIT_MAP_COUNT)
                request.commonattr =
                    attrgroup_t(ATTR_CMN_RETURNED_ATTRS) | attrgroup_t(ATTR_CMN_NAME)
                    | attrgroup_t(ATTR_CMN_DEVID) | attrgroup_t(ATTR_CMN_OBJTYPE)
                    | attrgroup_t(ATTR_CMN_MODTIME) | attrgroup_t(ATTR_CMN_ERROR)
                let buffer = UnsafeMutableRawPointer.allocate(byteCount: Self.bufferSize, alignment: 16)
                defer { buffer.deallocate() }
                var items: [DirectoryItem] = []
                while true {
                    let count = getattrlistbulk(descriptor, &request, buffer, Self.bufferSize, 0)
                    guard count >= 0 else { throw ListError(errno: errno) }
                    guard count > 0 else { return items }
                    var entry = UnsafeRawPointer(buffer)
                    for _ in 0..<count {
                        if let item = Self.item(at: entry, device: info.st_dev) { items.append(item) }
                        entry += Int(entry.loadUnaligned(as: UInt32.self))
                    }
                }
            }
        }

        static func item(at entry: UnsafeRawPointer, device: dev_t) -> DirectoryItem? {
            var field = entry + 4
            let returned = field.loadUnaligned(as: attribute_set_t.self).commonattr
            field += MemoryLayout<attribute_set_t>.size
            let has = { (bit: attrgroup_t) in returned & bit != 0 }
            if has(attrgroup_t(ATTR_CMN_ERROR)) {
                guard field.loadUnaligned(as: UInt32.self) == 0 else { return nil }
                field += 4
            }
            guard has(attrgroup_t(ATTR_CMN_NAME)) else { return nil }
            let reference = field.loadUnaligned(as: attrreference_t.self)
            let name = String(
                cString: (field + Int(reference.attr_dataoffset)).assumingMemoryBound(to: CChar.self))
            field += MemoryLayout<attrreference_t>.size
            var same = true
            if has(attrgroup_t(ATTR_CMN_DEVID)) {
                same = field.loadUnaligned(as: dev_t.self) == device
                field += MemoryLayout<dev_t>.size
            }
            var folder = false
            if has(attrgroup_t(ATTR_CMN_OBJTYPE)) {
                folder = field.loadUnaligned(as: fsobj_type_t.self) == directoryType
                field += MemoryLayout<fsobj_type_t>.size
            }
            var mtime = 0.0
            if has(attrgroup_t(ATTR_CMN_MODTIME)) {
                let time = field.loadUnaligned(as: timespec.self)
                mtime = Double(time.tv_sec) + Double(time.tv_nsec) / 1e9
            }
            guard name != ".", name != ".." else { return nil }
            return DirectoryItem(name: name, isDirectory: folder && same, mtime: mtime)
        }
    }
#endif
