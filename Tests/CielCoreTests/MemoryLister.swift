import CielCore

struct MemoryLister: DirectoryLister {
    private(set) var tree: [String: [DirectoryItem]] = [:]
    var denied: Set<String> = []

    init(home: String, _ paths: [String], mtimes: [String: Double] = [:], denied: Set<String> = []) {
        tree[home] = []
        self.denied = denied
        for path in paths {
            let folder = path.hasSuffix("/")
            var parent = home
            let names = path.split(separator: "/").map(String.init)
            for (index, name) in names.enumerated() {
                let child = parent + "/" + name
                let isDirectory = folder || index < names.count - 1
                if !(tree[parent] ?? []).contains(where: { $0.name == name }) {
                    let relative = String(child.dropFirst(home.count + 1))
                    let mtime = mtimes[relative] ?? 0
                    tree[parent, default: []].append(
                        DirectoryItem(name: name, isDirectory: isDirectory, mtime: mtime))
                }
                if isDirectory, tree[child] == nil { tree[child] = [] }
                parent = child
            }
        }
    }

    func list(_ path: String) throws(ListError) -> [DirectoryItem] {
        if denied.contains(path) { throw .denied }
        guard let items = tree[path] else { throw .missing }
        return items
    }
}
