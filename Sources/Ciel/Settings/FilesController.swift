import AppKit
import CielCore

final class FilesController: PreferencesController {
    enum Focus: Equatable {
        case access, addFolder, addExclusion
        case folder(Int)
        case exclusion(Int)
    }
    let accessPopup = NSPopUpButton(frame: .zero, pullsDown: false)
    let accessStatus = SettingsController.status()
    let accessButton = NSButton(title: "Open Settings…", target: nil, action: nil)
    let addFolderButton = TextButton(size: 14, color: Theme.secondary, target: nil, action: nil)
    let addExclusionButton = TextButton(size: 14, color: Theme.secondary, target: nil, action: nil)
    let indexStatus = SettingsController.status()
    let updatedStatus = SettingsController.status()
    let rebuildButton = TextButton(size: 14, color: Theme.secondary, target: nil, action: nil)
    let scroll = NSScrollView()
    let form = FlippedView()
    private(set) var folderRemoves: [NSButton] = []
    private(set) var exclusionRemoves: [NSButton] = []
    var onChange: (() -> Void)?
    var onClose: (() -> Void)?
    var choose: @MainActor (_ title: String) -> String? = FilesController.chooseFolder
    private let store: FileIndexStore
    private let preferences: Preferences
    private let home: String
    private let open: @MainActor (URL) -> Void

    init(
        hotKeys: HotKeys, store: FileIndexStore = .shared, preferences: Preferences = Preferences(),
        home: String = NSHomeDirectory(),
        open: @escaping @MainActor (URL) -> Void = { _ = NSWorkspace.shared.open($0) }
    ) {
        self.store = store
        self.preferences = preferences
        self.home = home
        self.open = open
        super.init(title: "Files", size: NSSize(width: 480, height: 400), hotKeys: hotKeys)
        accessPopup.addItems(withTitles: FileAccessMode.allCases.map(\.title))
        accessPopup.target = self
        accessPopup.action = #selector(chooseAccess)
        accessPopup.font = .systemFont(ofSize: 12)
        accessPopup.setAccessibilityLabel("Access")
        accessButton.bezelStyle = .rounded
        accessButton.font = .systemFont(ofSize: 12)
        accessButton.target = self
        accessButton.action = #selector(openAccessSettings)
        let actions = [
            (addFolderButton, "Add Folder…", #selector(addFolder)),
            (addExclusionButton, "Add Exclusion…", #selector(addExclusion)),
            (rebuildButton, "Rebuild Index", #selector(rebuild)),
        ]
        for (button, title, action) in actions {
            button.text = title
            button.target = self
            button.action = action
        }
        rebuildButton.setAccessibilityLabel("Rebuild index")
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.drawsBackground = false
        scroll.scrollerStyle = .overlay
        scroll.documentView = form
        content.addSubview(scroll)
        (window as? PreferencesWindow)?.onCancel = { [weak self] in self?.close() }
        build()
    }
    required init?(coder: NSCoder) { fatalError() }

    private func build() {
        for view in form.subviews { view.removeFromSuperview() }
        let settings = preferences.fileSettings
        var y: CGFloat = 20
        let access: [(NSView, [NSView])] = [
            (Self.name("Search in"), [accessPopup]), (Self.name("Access"), [accessStatus, accessButton]),
        ]
        section("Access", access, at: &y)
        folderRemoves = paths(
            "Folders", settings.folders, removable: settings.folders.count > 1, #selector(removeFolder),
            add: addFolderButton, at: &y)
        exclusionRemoves = paths(
            "Excluded", settings.exclusions, removable: true, #selector(removeExclusion),
            add: addExclusionButton, at: &y)
        let index: [(NSView, [NSView])] = [
            (Self.name("Indexed"), [indexStatus]), (Self.name("Updated"), [updatedStatus]),
            (rebuildButton, []),
        ]
        section("Index", index, at: &y)
        form.frame = NSRect(x: 0, y: 0, width: content.bounds.width, height: y)
        fit(on: window?.screen ?? NSScreen.main)
        refresh()
    }

    private func section(_ title: String, _ lines: [(NSView, [NSView])], at y: inout CGFloat) {
        let header = Theme.label(title, size: 12, color: Theme.secondary)
        header.frame = NSRect(x: 36, y: y, width: 408, height: 16)
        form.addSubview(header)
        y = rows(lines, at: y + 22, in: form).frame.maxY + 20
    }

    private static func name(_ text: String) -> NSView { Theme.label(text, size: 14) }

    private func paths(
        _ title: String, _ paths: [String], removable: Bool, _ action: Selector, add: NSButton,
        at y: inout CGFloat
    ) -> [NSButton] {
        var removes: [NSButton] = []
        var lines: [(NSView, [NSView])] = []
        for (index, path) in paths.enumerated() {
            let shown = FilesController.display(path, home: home)
            let label = Theme.label(shown, size: 14)
            label.lineBreakMode = .byTruncatingMiddle
            label.toolTip = path
            label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            let remove = TextButton(size: 12, color: Theme.secondary, target: self, action: action)
            remove.text = "Remove"
            remove.tag = index
            remove.identifier = NSUserInterfaceItemIdentifier(path)
            remove.setAccessibilityLabel("Remove \(shown) from \(title)")
            remove.isHidden = !removable
            if removable { removes.append(remove) }
            lines.append((label as NSView, [remove as NSView]))
        }
        section(title, lines + [(add as NSView, [])], at: &y)
        return removes
    }

    private func fit(on screen: NSScreen?) {
        guard let window else { return }
        let most = screen.map { window.contentRect(forFrameRect: $0.visibleFrame).height }
        let height = min(form.frame.height, most ?? .greatestFiniteMagnitude)
        resize(toHeight: height)
        scroll.frame = NSRect(x: 0, y: 0, width: content.bounds.width, height: height)
        guard let area = screen?.visibleFrame else { return }
        let top = area.maxY - window.frame.height
        window.setFrameOrigin(NSPoint(x: window.frame.minX, y: min(max(window.frame.minY, area.minY), top)))
    }

    override func present(on screen: NSScreen) {
        fit(on: screen)
        super.present(on: screen)
    }

    override func windowWillClose(_ notification: Notification) {
        super.windowWillClose(notification)
        onClose?()
    }

    func focusTarget(_ focus: Focus) -> NSView {
        switch focus {
        case .access: accessPopup
        case .addFolder: addFolderButton
        case .addExclusion: addExclusionButton
        case .folder(let index): Self.nearest(index, in: folderRemoves) ?? addFolderButton
        case .exclusion(let index): Self.nearest(index, in: exclusionRemoves) ?? addExclusionButton
        }
    }

    private static func nearest(_ index: Int, in buttons: [NSButton]) -> NSButton? {
        buttons.isEmpty ? nil : buttons[min(index, buttons.count - 1)]
    }

    override func refresh() {
        super.refresh()
        let settings = preferences.fileSettings
        let status = store.status
        accessPopup.selectItem(at: FileAccessMode.allCases.firstIndex(of: settings.access) ?? 0)
        let line = FilesController.accessLine(settings.access, status: status)
        let blocked = line.state == .partly || line.state == .denied
        let note = blocked ? status.access.note : nil
        accessStatus.stringValue = line.text
        accessStatus.textColor = line.state == .allowed ? Theme.success : Theme.secondary
        accessStatus.toolTip = note
        accessStatus.setAccessibilityLabel([line.text, note].compactMap { $0 }.joined(separator: ". "))
        accessButton.isHidden = !blocked
        indexStatus.stringValue = status.summary
        updatedStatus.stringValue = status.updated.map(FilesController.updatedText) ?? "Never"
        rebuildButton.isEnabled = status.phase == .ready
    }

    static func accessLine(
        _ mode: FileAccessMode, status: FileIndexStatus
    ) -> (text: String, state: FolderAccess.State) {
        let state: FolderAccess.State =
            switch mode {
            case .fullDisk: status.fullDiskAllowed ? .allowed : .denied
            case .folders: status.access.state
            }
        switch state {
        case .unchecked: return ("Not checked", state)
        case .allowed: return ("Allowed", state)
        case .partly: return ("Partly allowed", state)
        case .denied: return ("Not allowed", state)
        }
    }

    static func display(_ path: String, home: String) -> String {
        FileSettings.isWithin(path, home) ? "~" + path.dropFirst(home.count) : path
    }

    static func updatedText(_ date: Date) -> String {
        date.formatted(date: Calendar.current.isDateInToday(date) ? .omitted : .abbreviated, time: .shortened)
    }

    private func save(_ settings: FileSettings, focus: Focus) {
        preferences.fileSettings = settings
        onChange?()
        build()
        let target = focusTarget(focus)
        window?.makeFirstResponder(target)
        target.scrollToVisible(target.bounds)
    }

    @objc private func chooseAccess() {
        var settings = preferences.fileSettings
        settings.access = FileAccessMode.allCases[max(accessPopup.indexOfSelectedItem, 0)]
        save(settings, focus: .access)
    }

    @objc private func openAccessSettings() {
        let fullDisk = preferences.fileSettings.access == .fullDisk
        open(fullDisk ? FullDiskAccess.settings : FullDiskAccess.folderSettings)
    }

    @objc private func addFolder() {
        guard let path = choose("Add") else { return }
        save(preferences.fileSettings.adding(folder: path), focus: .addFolder)
    }

    @objc private func addExclusion() {
        guard let path = choose("Exclude") else { return }
        save(preferences.fileSettings.adding(exclusion: path), focus: .addExclusion)
    }

    @objc private func removeFolder(_ sender: NSButton) {
        var settings = preferences.fileSettings
        guard let path = sender.identifier?.rawValue, settings.folders.count > 1 else { return }
        settings.folders.removeAll { $0 == path }
        save(settings, focus: .folder(sender.tag))
    }

    @objc private func removeExclusion(_ sender: NSButton) {
        var settings = preferences.fileSettings
        guard let path = sender.identifier?.rawValue else { return }
        settings.exclusions.removeAll { $0 == path }
        save(settings, focus: .exclusion(sender.tag))
    }

    @objc private func rebuild() {
        Task { [store] in await store.rebuild() }
    }

    private static func chooseFolder(_ title: String) -> String? {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = title
        panel.directoryURL = URL(fileURLWithPath: NSHomeDirectory())
        guard panel.runModal() == .OK, let url = panel.url else { return nil }
        return url.standardizedFileURL.path
    }
}

extension FileIndexStatus {
    var summary: String {
        switch phase {
        case .off: "Off"
        case .indexing: count == 0 ? "Indexing…" : "Indexing… \(count.formatted())"
        case .ready: count == 1 ? "1 file" : "\(count.formatted()) files"
        }
    }
}
