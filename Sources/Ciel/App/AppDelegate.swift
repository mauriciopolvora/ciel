import AppKit
import CielCore

@MainActor final class AppDelegate: NSObject, NSApplicationDelegate {
    private let catalog = AppCatalog()
    private let windows = WindowController()
    private let hud = StatusHUD()
    private let pill = DictationPill()
    private let history = UsageHistory()
    private let speech = ModelStore()
    private let meaningModel = ModelStore(model: .embeddingGemma2)
    private lazy var meaning = MeaningSetup(model: meaningModel)
    private lazy var updater = Updater { [weak self] found in
        self?.notices.found(found.map { UpdateOffer(build: $0.build, version: $0.version, date: Now.date) })
        self?.refreshNotice()
    }
    private var canCheckObservation: NSKeyValueObservation?
    private let notices = LauncherNotices(
        preferences: Preferences(),
        running: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "",
        build: Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "",
        entries: WhatsNewController.folder.map(WhatsNew.load) ?? [])
    private var transcriber: TranscribeCppTranscriber?
    private lazy var hotKeys = HotKeys(
        registrar: SystemHotKeyRegistrar(),
        onPress: { [weak self] command in self?.hotKeyPressed(command) },
        onRelease: { [weak self] command in if command == .dictation { self?.dictation.release() } },
        onCancel: { [weak self] command in if command == .dictation { self?.dictation.cancel() } },
        onChange: { [weak self] in self?.updateToolTip() })
    private let paster = TextPaster()
    private lazy var dictation = Dictation(
        recorder: Microphone(onLevel: { [weak self] rms, interval in self?.pill.level(rms, every: interval) }
        ),
        transcriber: { [weak self] in
            guard let self else { throw DictationError.off }
            return try self.speechTranscriber()
        },
        deliver: { [weak self] text in
            guard let self, !self.paster.paste(text) else { return }
            self.hud.show("Copied. Allow window access in Settings to paste.")
        },
        fail: { [weak self] message in self?.hud.show(message, error: true) },
        onActivity: { [weak self] activity in self?.pill.show(activity) },
        onText: { [weak self] committed, tentative in
            self?.pill.text(committed: committed, tentative: tentative)
        })
    private lazy var panel = LauncherPanel()
    private var statusItem: NSStatusItem!
    private var settings: SettingsController?
    private var keyboardGuide: KeyboardGuideController?
    private var about: AboutController?
    private var onboarding: OnboardingController?
    private let whatsNew = SharedLoad<WhatsNewController>()
    private var observers: [Cleanup] = []
    private var session: WindowTarget?
    private var pendingCheck: (@MainActor (CheckHandles) -> Void)?
    private var fileStatus = FileIndexStatus()
    private var configuring: Task<Void, Never>?
    private var meaningLive = false

    init(check: (@MainActor (CheckHandles) -> Void)?) {
        pendingCheck = check
    }

    private func fileSearchChanged() {
        let preferences = Preferences()
        let settings = preferences.fileSearchEnabled ? preferences.fileSettings : nil
        let allowed = FullDiskAccess.isAllowed()
        let previous = configuring
        configuring = Task {
            await previous?.value
            await FileIndexStore.shared.configure(settings, fullDiskAllowed: allowed)
        }
        panel.launcher.setFileSearch(enabled: preferences.fileSearchEnabled)
        panel.searchFilesAgain()
        meaningChanged()
    }

    private func meaningChanged(wake: ModelLife.Wake? = nil) {
        settings?.refreshIfVisible()
        guard meaningLive else { return }
        let preferences = Preferences()
        meaning.update(
            wanted: preferences.fileSearchEnabled && preferences.meaningSearchEnabled,
            files: FileIndexStore.shared.readyIndex, pace: PowerSource.pace, wake: wake)
        panel.launcher.setMeaning(enabled: meaning.isOn)
    }

    private func fileIndexChanged() {
        let status = FileIndexStore.shared.status
        meaningChanged()
        let previous = fileStatus
        fileStatus = status
        guard status.changesResults(since: previous) else { return }
        panel.searchFilesAgain()
    }

    private func fileAccessMayHaveChanged() {
        guard FullDiskAccess.isAllowed() == FileIndexStore.shared.status.fullDiskAllowed else {
            return fileSearchChanged()
        }
        guard Preferences().fileSearchEnabled else { return }
        Task { await FileIndexStore.shared.recheck() }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.appearance = NSAppearance(named: .darkAqua)
        NSApp.setActivationPolicy(.accessory)
        setupMenu()
        panel.launcher.onExecute = { [weak self] entry, query in self?.execute(entry, query: query) }
        panel.launcher.onAllowAccess = {
            _ = NSWorkspace.shared.open(FullDiskAccess.settings(for: Preferences().fileSettings.access))
        }
        panel.onSettings = { [weak self] in self?.showSettings() }
        catalog.onUpdate = { [weak self] update in self?.catalogUpdated(update) }
        speech.onChange = { [weak self] in self?.speechChanged() }
        speechChanged()
        meaningModel.onChange = { [weak self] in self?.meaningChanged() }
        reloadEntries()
        catalog.refresh()
        observers = [
            NSWorkspace.didMountNotification, NSWorkspace.didUnmountNotification,
            NSWorkspace.didWakeNotification,
        ].map { name in
            NSWorkspace.shared.notificationCenter.observe(name) { [weak self] in
                self?.catalog.refresh()
                self?.fileAccessMayHaveChanged()
            }
        }
        let activation = [
            NSApplication.didBecomeActiveNotification, NSApplication.didResignActiveNotification,
        ]
        observers += activation.map { name in
            NotificationCenter.default.observe(name) { [weak self] in self?.hotKeys.retryUnregistered() }
        }
        observers.append(
            NotificationCenter.default.observe(NSApplication.didBecomeActiveNotification) { [weak self] in
                self?.fileAccessMayHaveChanged()
            })
        DistributedNotificationCenter.default().addObserver(
            self, selector: #selector(accessibilityChanged),
            name: Notification.Name("com.apple.accessibility.api"),
            object: nil, suspensionBehavior: .deliverImmediately)
        let whatsNewLaunch = WhatsNewLaunch(
            running: notices.running, lastSeen: Preferences().lastSeenVersion,
            onboarded: Preferences().onboarded,
            checking: pendingCheck != nil, entries: notices.entries)
        if let version = whatsNewLaunch.remember { Preferences().lastSeenVersion = version }
        notices.launched(whatsNewLaunch, at: Now.date)
        guard pendingCheck == nil else { return }
        FileIndexStore.shared.observe { [weak self] in self?.fileIndexChanged() }
        meaningLive = true
        observers += PowerSource.observe { [weak self] in self?.meaningChanged() }
        fileSearchChanged()
        updater.start()
        canCheckObservation = updater.observeCanCheck { [weak self] _ in self?.refreshNotice() }
        Preferences().dropRetiredKeys()
        let accessLost = Preferences().windowAccessLost(trusted: WindowController.isTrusted)
        if !hotKeys.isLive(.launcher) {
            hud.show(
                "Launcher shortcut unavailable. Open Ciel from Applications, then press Command–Comma to change it.",
                error: true)
        } else if accessLost {
            hud.show(
                "An update reset window access. Remove Ciel in Accessibility settings, then add it again.",
                error: true)
        } else if hotKeys.shortcut(for: .dictation) != nil, !hotKeys.isLive(.dictation) {
            hud.show(HotKeyError.needsAccess.localizedDescription, error: true)
        }
        if let entry = whatsNewLaunch.show { return showWhatsNew(entry) }
        guard !NSAppleEventManager.shared().launchedAsLoginItem else { return }
        open()
    }

    private func showWhatsNew(_ entry: WhatsNew) {
        guard let folder = WhatsNewController.folder else { return }
        whatsNew.use(
            loading: { [weak self] in
                let controller = await WhatsNewController.make(entry, videos: folder)
                controller.onClose = { self?.whatsNew.clear() }
                return controller
            }, then: { $0.present() })
    }

    /// The reply goes through the run loop, not the main actor: a quit started inside a main queue job holds that
    /// queue until the reply arrives.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        paster.giveBack()
        history.saveForQuit()
        FileIndexStore.shared.saveForQuit()
        MeaningStore.shared.saveForQuit()
        Task.detached { [transcriber] in
            await transcriber?.close()
            await MeaningStore.shared.close()
            let main = CFRunLoopGetMain()
            CFRunLoopPerformBlock(main, CFRunLoopMode.commonModes.rawValue) {
                MainActor.assumeIsolated { NSApp.reply(toApplicationShouldTerminate: true) }
            }
            CFRunLoopWakeUp(main)
        }
        return .terminateLater
    }

    private func open() {
        guard !Preferences().onboarded else { return present() }
        if let onboarding { return onboarding.present() }
        let onboarding = OnboardingController(hotKeys: hotKeys)
        onboarding.onFinish = { [weak self] in
            Preferences().onboarded = true
            self?.onboarding = nil
            self?.present()
        }
        self.onboarding = onboarding
        onboarding.present()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        guard NSApp.activationPolicy() == .accessory else { return true }
        open()
        return false
    }

    private func setupMenu() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        statusItem.button?.image = NSImage(systemSymbolName: "cloud", accessibilityDescription: "Ciel")
        updateToolTip()
        let menu = NSMenu()
        menu.addItem(NSMenuItem(title: "Open Ciel", action: #selector(menuOpen), keyEquivalent: ""))
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: "About Ciel…", action: #selector(showAbout), keyEquivalent: ""))
        menu.addItem(updater.menuItem())
        menu.addItem(NSMenuItem(title: "Keyboard Guide…", action: #selector(showGuide), keyEquivalent: ""))
        menu.addItem(NSMenuItem(title: "License Notices…", action: #selector(showNotices), keyEquivalent: ""))
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: "Settings…", action: #selector(showSettings), keyEquivalent: ","))
        menu.addItem(
            NSMenuItem(title: "Window Shortcuts…", action: #selector(showWindowShortcuts), keyEquivalent: ""))
        menu.addItem(NSMenuItem(title: "Rescan Applications", action: #selector(rescan), keyEquivalent: ""))
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: "Quit Ciel", action: #selector(quit), keyEquivalent: "q"))
        for item in menu.items where item.target == nil { item.target = self }
        statusItem.menu = menu
        updateMenuBarIcon()
    }

    private func updateMenuBarIcon() {
        statusItem.isVisible = Preferences().showMenuBarIcon
    }

    private func updateToolTip() {
        statusItem.button?.toolTip = "Ciel · \(hotKeys.shortcut(for: .launcher)?.display ?? "")"
    }

    private func hotKeyPressed(_ command: HotKeyCommand) {
        switch command {
        case .launcher: if panel.isVisible { panel.dismiss() } else { present() }
        case .window(let action): run(action)
        case .dictation: dictation.press()
        }
    }

    private func speechTranscriber() throws -> TranscribeCppTranscriber {
        if let blocked = DictationError.blocking(
            speechEnabled: Preferences().speechEnabled, model: speech.state)
        {
            throw blocked
        }
        if let transcriber { return transcriber }
        let loaded = TranscribeCppTranscriber(modelURL: speech.fileURL)
        transcriber = loaded
        return loaded
    }

    private func speechChanged() {
        if Preferences().speechEnabled, speech.state == .ready {
            if transcriber == nil, let loading = try? speechTranscriber() {
                Task { await speech.load(loading) }
            }
        } else {
            dictation.stop()
            transcriber = nil
        }
        hotKeys.retryUnregistered()
        settings?.refresh()
    }

    /// `AXIsProcessTrusted` turns true a moment after this notification.
    @objc private func accessibilityChanged() {
        Task {
            try? await Task.sleep(for: .seconds(1))
            hotKeys.retryUnregistered()
        }
    }

    private func catalogUpdated(_ update: CatalogUpdate) {
        panel.launcher.invalidateIcons(paths: update.invalidatedIconPaths)
        if update.entriesChanged { reloadEntries() }
        if let check = pendingCheck {
            pendingCheck = nil
            start(check)
        }
    }

    private func reloadEntries() {
        let entries = catalog.entries + SearchEntry.commands + SearchEntry.utilities
        panel.launcher.update(entries: entries, usage: history.usage)
    }

    private func recordUsage(_ id: SearchEntry.ID, query: String? = nil) {
        history.record(id, query: query)
        panel.launcher.updateUsage(history.usage)
    }

    @objc private func menuOpen() { open() }

    private func present() {
        guard !panel.isDragging else { return }
        MeaningStore.shared.wake(.launcher)
        session = windows.capture(.frontmost)
        panel.launcher.setNotice(currentNotice())
        panel.present()
    }

    private func currentNotice() -> SearchEntry? {
        notices.current(at: Now.date, canUpdate: updater.canCheck)
    }

    private func refreshNotice() { panel.launcher.setNotice(currentNotice()) }

    private func execute(_ entry: SearchEntry, query: String) {
        if entry.notice != nil {
            guard let notice = notices.confirmed(entry, at: Now.date, canUpdate: updater.canCheck) else {
                return refreshNotice()
            }
            panel.dismiss()
            notices.opened(notice)
            switch notice {
            case .whatsNew: if let entry = notices.whatsNew { showWhatsNew(entry) }
            case .update: updater.showUpdate()
            }
            return
        }
        if let action = entry.action {
            run(action, query: query)
            return
        }
        if entry.kind == .file, let path = entry.path {
            panel.dismiss()
            if NSWorkspace.shared.open(URL(fileURLWithPath: path)) {
                recordUsage(entry.id, query: query)
            } else {
                hud.show("Could not open \(entry.title).", error: true)
            }
        } else if let path = entry.path {
            panel.dismiss()
            let config = NSWorkspace.OpenConfiguration()
            config.activates = true
            OffMainCallbacks.launchApplication(at: URL(fileURLWithPath: path), configuration: config) {
                @Sendable [weak self] app, error in
                DispatchQueue.main.async {
                    if let error {
                        self?.hud.show(error.localizedDescription, error: true)
                        self?.catalog.refresh()
                    } else {
                        self?.recordUsage(entry.id, query: query)
                    }
                }
            }
        } else if let utility = entry.utility {
            recordUsage(entry.id, query: query)
            switch utility {
            case .settings: showSettings()
            case .rescan:
                panel.dismiss()
                rescan()
            }
        }
    }

    private func run(_ action: WindowAction, query: String? = nil) {
        guard !windows.isBusy else { return }
        guard WindowController.isTrusted else {
            panel.dismiss()
            showSettings()
            WindowController.requestPermission()
            return
        }
        Preferences().hadWindowAccess = true
        let target = (panel.isVisible ? session : nil) ?? windows.capture(.frontmost)
        panel.dismiss()
        windows.perform(action, on: target) { [weak self] result in
            guard let self else { return }
            switch result {
            case .success(let outcome):
                self.recordUsage(action.id, query: query)
                if let notice = outcome.notice { self.hud.show(notice) }
            case .failure(let error): self.hud.show(error.localizedDescription, error: true)
            }
        }
    }

    @objc private func showSettings() { openSettings() }

    @objc private func showWindowShortcuts() { openSettings(.shortcuts) }

    private func openSettings(_ section: SettingsSection? = nil) {
        let screen =
            (panel.isVisible ? panel.screen : nil)
            ?? NSScreen.screens.first { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) }
        panel.dismiss()
        if settings == nil {
            settings = SettingsController(
                hotKeys: hotKeys, speech: speech, meaning: meaningModel, updater: updater)
            settings?.onMenuBarIconChange = { [weak self] in self?.updateMenuBarIcon() }
            settings?.onSpeechChange = { [weak self] in self?.speechChanged() }
            settings?.onFileSearchChange = { [weak self] in self?.fileSearchChanged() }
            settings?.onMeaningChange = { [weak self] in self?.meaningChanged(wake: .settings) }
            settings?.onGuide = { [weak self] in self?.showGuide() }
            settings?.onAbout = { [weak self] in self?.showAbout() }
        }
        settings?.open(section, on: screen)
    }

    @objc private func showGuide() {
        panel.dismiss()
        if keyboardGuide == nil { keyboardGuide = KeyboardGuideController(hotKeys: hotKeys) }
        keyboardGuide?.present()
    }

    @objc private func showAbout() {
        panel.dismiss()
        if about == nil { about = AboutController() }
        about?.present()
    }

    @objc private func showNotices() {
        if let url = Bundle.main.url(forResource: "ThirdPartyNotices", withExtension: "txt") {
            NSWorkspace.shared.open(url)
        }
    }

    @objc private func rescan() {
        catalog.refresh()
        hud.show("Refreshing applications")
    }

    @objc private func quit() { NSApp.terminate(nil) }

    private func start(_ check: @MainActor (CheckHandles) -> Void) {
        present()
        check(
            CheckHandles(
                launcher: panel.launcher, panel: panel, openLauncher: { [self] in present() },
                fieldEditor: panel.fieldEditor, catalog: catalog,
                hotKeys: hotKeys, speech: speech, hud: hud,
                loadSpeech: { [self] model in
                    let loaded = TranscribeCppTranscriber(modelURL: model)
                    transcriber = loaded
                    return loaded
                },
                menu: statusItem.menu,
                showSettings: { [self] in
                    showSettings()
                    return settings
                },
                showGuide: { [self] in
                    showGuide()
                    return keyboardGuide
                }))
    }
}

extension NSAppleEventManager {
    fileprivate var launchedAsLoginItem: Bool {
        currentAppleEvent?.paramDescriptor(forKeyword: keyAEPropData)?.enumCodeValue
            == keyAELaunchedAsLogInItem
    }
}
