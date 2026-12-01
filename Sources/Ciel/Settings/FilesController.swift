import AppKit
import CielCore

final class FilesController: PreferencesController {
    let accessPopup = NSPopUpButton(frame: .zero, pullsDown: false)
    let accessStatus = SettingsController.status()
    let accessButton = NSButton(title: "Open Settings…", target: nil, action: nil)
    let indexStatus = SettingsController.status()
    let updatedStatus = SettingsController.status()
    let rebuildButton = NSButton(title: "Rebuild", target: nil, action: nil)
    let meaningSwitch = MonochromeSwitch(frame: .zero)
    let meaningStatus = SettingsController.status()
    let meaningButton = NSButton(title: "", target: nil, action: nil)
    private(set) var folderRows: [String: NSButton] = [:]
    private(set) var exclusionRows: [String: NSButton] = [:]
    var onChange: (() -> Void)?
    var onMeaningChange: (() -> Void)?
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
        rebuildButton.setAccessibilityLabel("Rebuild index")
        build()
    }
    required init?(coder: NSCoder) { fatalError() }

    private func build() {
        for view in content.subviews where view !== errorLabel { view.removeFromSuperview() }
        let settings = preferences.fileSettings
        var y: CGFloat = 20
        column("Access", [accessPopup], at: &y)
        column("", [accessStatus, accessButton], at: &y)
        rule(at: &y)
        folderRows = list("Folders", settings.folders, removable: settings.folders.count > 1, at: &y)
        column("", [button("Add Folder…", #selector(addFolder))], at: &y)
        rule(at: &y)
        exclusionRows = list("Excluded", settings.exclusions, removable: true, at: &y)
        let exclude = button("Add Exclusion…", #selector(addExclusion))
        column(settings.exclusions.isEmpty ? "Excluded" : "", [exclude], at: &y)
        rule(at: &y)
        column("Index", [indexStatus], at: &y)
        column("Updated", [updatedStatus], at: &y)
        column("", [rebuildButton], at: &y)
        rule(at: &y)
        column("Meaning", [switchLine(meaningSwitch, "Meaning search")], at: &y)
        column("Model", [meaningStatus, meaningButton], at: &y)
        resize(toHeight: y + 20)
        refresh()
    }

    private func list(
        _ name: String, _ paths: [String], removable: Bool, at y: inout CGFloat
    ) -> [String: NSButton] {
        var removes: [String: NSButton] = [:]
        for (index, path) in paths.enumerated() {
            let shown = FilesController.display(path, home: home)
            let label = Theme.label(shown, size: 13)
            label.lineBreakMode = .byTruncatingMiddle
            label.toolTip = path
            label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            let remove = TextButton(
                size: 12, color: Theme.secondary, target: self, action: #selector(removePath))
            remove.text = "Remove"
            remove.identifier = NSUserInterfaceItemIdentifier(path)
            remove.setAccessibilityLabel("Remove \(shown)")
            remove.isHidden = !removable
            removes[path] = remove
            column(index == 0 ? name : "", [label, remove], at: &y, height: 28)
        }
        return removes
    }

    private func button(_ title: String, _ action: Selector) -> NSButton {
        let button = NSButton(title: title, target: self, action: action)
        button.bezelStyle = .rounded
        button.font = .systemFont(ofSize: 12)
        return button
    }

    override func refresh() {
        super.refresh()
        let settings = preferences.fileSettings
        let status = store.status
        accessPopup.selectItem(at: FileAccessMode.allCases.firstIndex(of: settings.access) ?? 0)
        let line = FilesController.accessLine(settings.access, status: status)
        accessStatus.stringValue = line.text
        accessStatus.textColor = line.allowed ? Theme.success : Theme.secondary
        accessStatus.toolTip = line.allowed ? nil : status.access.note
        accessButton.isHidden = line.allowed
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
        meaningButton.setAccessibilityLabel("\(model.action.rawValue) meaning model")
    }

    static func accessLine(_ mode: FileAccessMode, status: FileIndexStatus) -> (text: String, allowed: Bool) {
        switch mode {
        case .fullDisk: status.fullDiskAllowed ? ("Allowed", true) : ("Not allowed", false)
        case .folders: status.access.denied.isEmpty ? ("Allowed", true) : ("Partly allowed", false)
        }
    }

    static func display(_ path: String, home: String) -> String {
        FileSettings.isWithin(path, home) ? "~" + path.dropFirst(home.count) : path
    }

    static func updatedText(_ date: Date) -> String {
        date.formatted(date: Calendar.current.isDateInToday(date) ? .omitted : .abbreviated, time: .shortened)
    }

    private func save(_ settings: FileSettings) {
        preferences.fileSettings = settings
        onChange?()
        build()
    }

    @objc private func chooseAccess() {
        var settings = preferences.fileSettings
        settings.access = FileAccessMode.allCases[max(accessPopup.indexOfSelectedItem, 0)]
        save(settings)
    }

    @objc private func openAccessSettings() {
        let fullDisk = preferences.fileSettings.access == .fullDisk
        open(fullDisk ? FullDiskAccess.settings : FullDiskAccess.folderSettings)
    }

    @objc private func addFolder() {
        guard let path = choose("Add") else { return }
        save(preferences.fileSettings.adding(folder: path))
    }

    @objc private func addExclusion() {
        guard let path = choose("Exclude") else { return }
        save(preferences.fileSettings.adding(exclusion: path))
    }

    @objc private func removePath(_ sender: NSButton) {
        guard let path = sender.identifier?.rawValue else { return }
        let settings = preferences.fileSettings
        save(
            FileSettings(
                folders: settings.folders.filter { $0 != path || settings.folders.count == 1 },
                exclusions: settings.exclusions.filter { $0 != path }, access: settings.access))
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
        case .indexing: count == 0 ? "Indexing…" : "Indexing… \(count.formatted()) files"
        case .ready: count == 1 ? "1 file" : "\(count.formatted()) files"
        }
    }
}
