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
    let addFolderButton = NSButton(title: "Add Folder…", target: nil, action: nil)
    let addExclusionButton = NSButton(title: "Add Exclusion…", target: nil, action: nil)
    let indexStatus = SettingsController.status()
    let updatedStatus = SettingsController.status()
    let rebuildButton = NSButton(title: "Rebuild", target: nil, action: nil)
    let meaningSwitch = MonochromeSwitch(frame: .zero)
    let meaningStatus = SettingsController.status()
    let meaningButton = NSButton(title: "", target: nil, action: nil)
    let scroll = NSScrollView()
    let form = FlippedView()
    private(set) var folderRemoves: [NSButton] = []
    private(set) var exclusionRemoves: [NSButton] = []
    var onChange: (() -> Void)?
    var onMeaningChange: (() -> Void)?
    var onClose: (() -> Void)?
    var choose: @MainActor (_ title: String) -> String? = FilesController.chooseFolder
    private let store: FileIndexStore
    let meaning: ModelStore
    private let preferences: Preferences
    private let home: String
    private let open: @MainActor (URL) -> Void

    init(
        hotKeys: HotKeys, store: FileIndexStore = .shared,
        meaning: ModelStore = ModelStore(model: .embeddingGemma2),
        preferences: Preferences = Preferences(), home: String = NSHomeDirectory(),
        open: @escaping @MainActor (URL) -> Void = { _ = NSWorkspace.shared.open($0) }
    ) {
        self.store = store
        self.meaning = meaning
        self.preferences = preferences
        self.home = home
        self.open = open
        super.init(title: "Files", size: NSSize(width: 480, height: 400), hotKeys: hotKeys)
        accessPopup.addItems(withTitles: FileAccessMode.allCases.map(\.title))
        accessPopup.target = self
        accessPopup.action = #selector(chooseAccess)
        accessPopup.font = .systemFont(ofSize: 12)
        accessPopup.setAccessibilityLabel("Access")
        let actions = [
            (accessButton, #selector(openAccessSettings)), (rebuildButton, #selector(rebuild)),
            (meaningButton, #selector(meaningAction)),
            (addFolderButton, #selector(addFolder)), (addExclusionButton, #selector(addExclusion)),
        ]
        for (button, action) in actions {
            button.bezelStyle = .rounded
            button.font = .systemFont(ofSize: 12)
            button.target = self
            button.action = action
        }
        meaningSwitch.target = self
        meaningSwitch.action = #selector(toggleMeaning)
        meaningSwitch.setAccessibilityLabel("Meaning search")
        for control in [accessPopup, accessButton, rebuildButton, meaningButton] {
            control.widthAnchor.constraint(equalToConstant: SettingsController.controlWidth).isActive = true
        }
        meaningStatus.alignment = .left
        meaningStatus.lineBreakMode = .byTruncatingTail
        let room = Self.lineEdge - Self.controlEdge - SettingsController.controlWidth - 8
        let slot = meaningStatus.widthAnchor.constraint(equalToConstant: room)
        slot.priority = .init(999)
        slot.isActive = true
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
        column("Access", [accessPopup], at: &y, in: form)
        column("", [accessStatus, accessButton], at: &y, in: form)
        rule(at: &y, in: form)
        let several = settings.folders.count > 1
        folderRemoves = paths(
            "Folders", settings.folders, removable: several, #selector(removeFolder), at: &y)
        column("", [addFolderButton], at: &y, in: form)
        rule(at: &y, in: form)
        exclusionRemoves = paths(
            "Excluded", settings.exclusions, removable: true, #selector(removeExclusion), at: &y)
        column(settings.exclusions.isEmpty ? "Excluded" : "", [addExclusionButton], at: &y, in: form)
        rule(at: &y, in: form)
        column("Index", [indexStatus], at: &y, in: form)
        column("Updated", [updatedStatus], at: &y, in: form)
        column("", [rebuildButton], at: &y, in: form)
        rule(at: &y, in: form)
        column("Meaning", [switchLine(meaningSwitch, "Meaning search")], at: &y, in: form)
        column("Model", [meaningStatus, meaningButton], at: &y, in: form)
        form.frame = NSRect(x: 0, y: 0, width: content.bounds.width, height: y + 20)
        fit(on: window?.screen ?? NSScreen.main)
        refresh()
    }

    private func paths(
        _ name: String, _ paths: [String], removable: Bool, _ action: Selector, at y: inout CGFloat
    ) -> [NSButton] {
        var removes: [NSButton] = []
        for (index, path) in paths.enumerated() {
            let shown = FilesController.display(path, home: home)
            let label = Theme.label(shown, size: 13)
            label.lineBreakMode = .byTruncatingMiddle
            label.toolTip = path
            label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            let remove = TextButton(size: 12, color: Theme.secondary, target: self, action: action)
            remove.text = "Remove"
            remove.tag = index
            remove.identifier = NSUserInterfaceItemIdentifier(path)
            remove.setAccessibilityLabel("Remove \(shown) from \(name)")
            remove.isHidden = !removable
            if removable { removes.append(remove) }
            column(index == 0 ? name : "", [label, remove], at: &y, height: 28, in: form)
        }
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
        meaningSwitch.state = preferences.meaningSearchEnabled ? .on : .off
        let model = meaning.state.status(for: meaning.model)
        meaningStatus.stringValue = model.text
        meaningStatus.toolTip = model.text
        meaningStatus.textColor =
            switch model.tone {
            case .quiet: Theme.secondary
            case .ready: Theme.success
            case .error: Theme.error
            }
        meaningButton.title = model.action.rawValue
        meaningButton.isEnabled = model.actionEnabled
        meaningButton.setAccessibilityLabel("\(model.action.rawValue) meaning model")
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

    @objc private func toggleMeaning() {
        preferences.meaningSearchEnabled = meaningSwitch.state == .on
        onMeaningChange?()
        refresh()
    }

    @objc private func meaningAction() {
        switch meaning.state.status.action {
        case .download: meaning.download()
        case .cancel: meaning.cancel()
        case .remove: meaning.remove()
        }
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
