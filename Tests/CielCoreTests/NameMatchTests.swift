import CielCore
import Testing

@Suite("Name match")
struct NameMatchTests {
    static let home = "/Users/ana"
    static let files = [
        "code/site/README.md", "code/site/readme-assets/", "Documents/Read Me First.pdf",
        "notes/red memo.txt",
        "code/site/package.json", "code/site/package-lock.json", "code/packages/",
        "Documents/park-and-garage.txt",
        "code/site/tsconfig.json", "code/site/tsconfig.base.json", "code/tsconfig/",
        "code/api/Dockerfile", "code/api/docker-compose.yml",
        "code/app/main.swift", "code/app/MainView.swift", "code/app/domain.swift",
        "code/app/Search.swift", "code/app/SearchTests.swift",
        "code/site/CHANGELOG.md", "notes/change log notes.txt", "notes/changes.md",
        "Pictures/chain gel logo.png",
        "code/api/Makefile", "code/api/make-file-list.sh",
        "code/rust/Cargo.toml", "code/rust/Cargo.lock",
        "Documents/Invoice 2024-02 Hooli.pdf", "Documents/Invoice 2023-11.pdf",
        "Pictures/Screenshot 2026-01-05 at 10.12.png", "Pictures/Screen Recording.mov",
        "Documents/Tax Return 2024.pdf", "Documents/tax-receipts.txt",
        "Documents/Resume Maria Silva.pdf", "Documents/Resume Sofia Pereira.pdf",
        "code/site/public/favicon.ico", "code/site/fav-icons/",
    ]
    static let index: FileIndex = {
        var index = FileIndex(
            scope: FileScope(home: home, protected: Set(FileScope.protectedFolders(home: home))))
        _ = index.walk(lister: MemoryLister(home: home, files))
        return index
    }()

    @Test(arguments: [
        ("readme", "README.md"), ("readem", "README.md"), ("pack json", "package.json"),
        ("pakage", "package.json"), ("tsconfig", "tsconfig.json"), ("tsconfgi", "tsconfig.json"),
        ("dockerfile", "Dockerfile"), ("dockerfiel", "Dockerfile"), ("main.swift", "main.swift"),
        ("search.swift", "Search.swift"), ("changelog", "CHANGELOG.md"), ("changelgo", "CHANGELOG.md"),
        ("makefle", "Makefile"), ("cargo toml", "Cargo.toml"), ("invoice 2024", "Invoice 2024-02 Hooli.pdf"),
        ("screenshot", "Screenshot 2026-01-05 at 10.12.png"), ("tax return", "Tax Return 2024.pdf"),
        ("resume maria", "Resume Maria Silva.pdf"), ("favicon", "favicon.ico"),
    ])
    func fileQueryPutsTheWantedFileFirst(query: String, wanted: String) {
        #expect(Self.index.search(query, usage: Usage()).first?.title == wanted)
    }

    static let apps = [
        "Safari", "Mail", "Messages", "FaceTime", "Maps", "Photos", "Preview", "Notes", "Reminders",
        "Calendar",
        "Contacts", "Music", "Podcasts", "TV", "News", "Stocks", "Books", "App Store", "System Settings",
        "System Information", "Activity Monitor", "Terminal", "Console", "Disk Utility", "Keychain Access",
        "Script Editor", "Automator", "Shortcuts", "Finder", "Calculator", "Dictionary", "Font Book",
        "Image Capture", "Migration Assistant", "Screenshot", "TextEdit", "QuickTime Player", "Time Machine",
        "Voice Memos", "Weather", "Clock", "Freeform", "Home", "Find My", "Passwords", "Chess", "Stickies",
        "Photo Booth", "Mission Control", "Launchpad", "Siri", "Xcode", "Instruments", "Simulator",
        "Visual Studio Code", "Cursor", "Zed", "Sublime Text", "Nova", "BBEdit", "IntelliJ IDEA", "PyCharm",
        "WebStorm", "Android Studio", "Google Chrome", "Google Chrome Canary", "Firefox", "Arc",
        "Brave Browser",
        "Microsoft Edge", "Orion", "Slack", "Discord", "Telegram", "WhatsApp", "Signal", "Zoom",
        "Microsoft Teams",
        "Microsoft Word", "Microsoft Excel", "Microsoft PowerPoint", "Microsoft Outlook", "OneNote", "Pages",
        "Numbers", "Keynote", "GarageBand", "iMovie", "Final Cut Pro", "Logic Pro", "Motion", "Compressor",
        "Figma", "Sketch", "Adobe Photoshop 2025", "Adobe Illustrator 2025", "Adobe Lightroom Classic",
        "Adobe Acrobat Reader", "Affinity Designer 2", "Affinity Photo 2", "Pixelmator Pro", "Spotify", "VLC",
        "IINA", "1Password", "Bitwarden", "Raycast", "Alfred 5", "Rectangle", "Magnet", "BetterTouchTool",
        "Bartender 5", "CleanShot X", "Docker", "OrbStack", "iTerm", "Warp", "Ghostty", "Kitty", "Alacritty",
        "TablePlus", "Postman", "Insomnia", "Proxyman", "Charles", "GitHub Desktop", "Tower", "Fork",
        "Sourcetree", "Obsidian", "Notion", "Bear", "Things 3", "Todoist", "OmniFocus 4", "Fantastical",
        "Craft",
        "Linear", "Trello", "Dropbox", "Google Drive", "OneDrive", "Transmit", "Cyberduck", "The Unarchiver",
        "Keka", "AppCleaner", "CleanMyMac", "DaisyDisk", "Little Snitch", "Tailscale", "Mullvad VPN",
        "NordVPN",
        "Steam", "Epic Games Launcher", "Kindle", "Calibre", "Audacity", "HandBrake", "OBS", "Loom",
        "Grammarly Desktop", "DeepL", "ChatGPT", "Claude", "Perplexity", "LM Studio", "Ollama", "Ciel",
    ]

    @Test(arguments: [
        ("safari", "Safari"), ("safri", "Safari"), ("sfari", "Safari"), ("saf", "Safari"),
        ("visual studio", "Visual Studio Code"), ("vscode", "Visual Studio Code"),
        ("code", "Visual Studio Code"),
        ("chrome", "Google Chrome"), ("chrom", "Google Chrome"), ("crome", "Google Chrome"),
        ("termnal", "Terminal"), ("term", "Terminal"), ("slakc", "Slack"), ("slack", "Slack"),
        ("system settings", "System Settings"), ("sys set", "System Settings"),
        ("settings", "System Settings"),
        ("activty monitor", "Activity Monitor"), ("xcod", "Xcode"), ("photshop", "Adobe Photoshop 2025"),
        ("spotfy", "Spotify"), ("calc", "Calculator"), ("notes", "Notes"), ("mail", "Mail"),
        ("finder", "Finder"),
        ("iterm", "iTerm"), ("1pass", "1Password"), ("discrod", "Discord"), ("figam", "Figma"),
        ("obsidain", "Obsidian"),
    ])
    func appQueryPutsTheWantedAppFirst(query: String, wanted: String) {
        let index = NameIndex(names: Self.apps)
        let order = Self.apps.indices.map { UInt64(Self.apps[$0].utf8.count) << 20 | UInt64($0) }
        let found = index.search(NameQuery(query), limit: 5, order: order)
        #expect(found.first.map { Self.apps[$0.index] } == wanted)
    }

    func titles(_ paths: [String], _ query: String, mtimes: [String: Double] = [:]) -> [String] {
        var index = FileIndex(scope: FileScope(home: Self.home))
        _ = index.walk(lister: MemoryLister(home: Self.home, paths, mtimes: mtimes))
        return index.search(query, usage: Usage(), limit: 10).map(\.title)
    }

    @Test func aStemPrefixMeasuresItsLengthWithoutTheExtension() {
        #expect(titles(["code/tsconfigs", "code/tsconfig.json"], "tscon") == ["tsconfig.json", "tsconfigs"])
    }

    @Test func anExactStemRanksFirstAndRecencyDecidesBetweenEqualNames() {
        let paths = ["a/tsconfig.base.json", "a/tsconfig.json", "b/tsconfig.json", "tsconfig-paths.js"]
        let found = titles(paths, "tsconfig", mtimes: ["a/tsconfig.json": 100, "b/tsconfig.json": 200])
        #expect(found.prefix(2) == ["tsconfig.json", "tsconfig.json"])
        var index = FileIndex(scope: FileScope(home: Self.home))
        _ = index.walk(lister: MemoryLister(home: Self.home, paths, mtimes: ["b/tsconfig.json": 200]))
        #expect(index.search("tsconfig", usage: Usage()).first?.path == Self.home + "/b/tsconfig.json")
    }

    @Test func aFileGoesBeforeAFolderAtEqualScore() {
        let paths = ["reports/", "deep/er/reports.txt"]
        #expect(titles(paths, "repo", mtimes: ["reports": 900]) == ["reports.txt", "reports"])
    }

    @Test func aFolderNamedLikeTheQueryDoesNotBeatAFileWithThatStem() {
        #expect(titles(["tsconfig/", "deep/tsconfig.json"], "tsconfig") == ["tsconfig.json", "tsconfig"])
    }

    @Test(arguments: [
        ("pakage", "park-and-garage-entry.txt", "package.json"),
        ("changelgo", "chain gel logo.png", "CHANGELOG.md"),
    ])
    func aTypoAtTheFirstLetterFindsAFileAndAScatteredMatchDoesNot(
        query: String, scattered: String, wanted: String
    ) {
        let paths = [scattered, "deep/er/still/" + wanted]
        #expect(titles(paths, query, mtimes: [scattered: 900]) == [wanted])
        let names = [scattered, wanted]
        let found = NameIndex(names: names).search(NameQuery(query), limit: 5, order: [0, 1])
        #expect(found.map { names[$0.index] } == [wanted, scattered])
    }

    @Test(arguments: ["mentori", "mentoria"])
    func aWordThatEndsInAnotherLanguageStillFindsTheFileByItsStem(query: String) {
        let paths = ["notes/anciios-mentorship.md", "code/alpha-mentorship/", "notes/monitor.txt"]
        #expect(Set(titles(paths, query)) == ["anciios-mentorship.md", "alpha-mentorship"])
    }

    @Test func anExactFileNameBeatsTheSameStemWithAnExtension() {
        #expect(titles(["Makefile.am", "deep/Makefile"], "makefile") == ["Makefile", "Makefile.am"])
    }
}
