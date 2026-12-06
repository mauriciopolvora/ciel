import Testing
import WrapperLint

struct Case: CustomTestStringConvertible, Sendable {
    let name: String
    let files: [SourceFile]
    let expected: Wrapper?
    var testDescription: String { name }

    init(_ name: String, _ expected: Wrapper?, _ source: String, at path: String = "Sources/Ciel/Other.swift")
    {
        self.name = name
        self.files = [SourceFile(path: path, text: "import Foundation\n\(source)\n")]
        self.expected = expected
    }

    init(_ name: String, _ expected: Wrapper?, files: [SourceFile]) {
        self.name = name
        self.files = files
        self.expected = expected
    }
}

let settings: [Case] = [
    Case("UserDefaults in the app", .settings, "let a = UserDefaults.standard"),
    Case(
        "UserDefaults in another CielCore file", .settings, #"let a = UserDefaults(suiteName: "x")"#,
        at: "Sources/CielCore/Other.swift"),
    Case(
        "UserDefaults in the benchmarks", .settings, "let a: UserDefaults = .standard",
        at: "Sources/CielBenchmarks/Other.swift"),
    Case("a CFPreferences call", .settings, "let a = CFPreferencesCopyAppValue(k, d)"),
    Case("an AppStorage property", .settings, #"@AppStorage("a") var a = false"#),
    Case("NSUbiquitousKeyValueStore", .settings, "let a = NSUbiquitousKeyValueStore.default"),
    Case("NSUserDefaults", .settings, "let a = NSUserDefaults.self"),
    Case("UserDefaults after a closed block comment", .settings, "/* a */ let a = UserDefaults.standard"),
    Case(
        "UserDefaults in the wrapper", nil, "let a = UserDefaults.standard",
        at: "Sources/CielCore/SettingsStore.swift"),
    Case("UserDefaults in a line comment", nil, "let a = 1 // UserDefaults.standard"),
    Case("UserDefaults in a block comment", nil, "/*\nUserDefaults.standard\n*/"),
    Case("UserDefaults in a doc comment", nil, "/// UserDefaults.standard\nlet a = 1"),
    Case("UserDefaults in a string", nil, #"let a = "UserDefaults""#),
    Case(
        "UserDefaults in a string interpolation", .settings,
        #"let a = "\(UserDefaults.standard.bool(forKey: "b"))""#),
    Case(
        "UserDefaults in a raw string interpolation", .settings, ##"let a = #"b \#(UserDefaults.standard)"#"##
    ),
    Case(
        "UserDefaults in a multiline string interpolation", .settings,
        "let a = \"\"\"\n\\(UserDefaults.standard)\n\"\"\""),
    Case("UserDefaults after an escaped quote in a raw string", nil, ##"let a = #"b \#"# UserDefaults c"#"##),
    Case(
        "UserDefaults after a regex literal with slashes", .settings,
        "let a = #/https://b/#; let c = UserDefaults.standard"),
    Case("UserDefaults in a regex literal", nil, "let a = #/UserDefaults/#"),
    Case("a name with a non-ASCII letter", nil, "let caféUserDefaults = 1"),
    Case("a longer name", nil, "let a = MyUserDefaultsStore()"),
    Case(
        "UserDefaults after a non-ASCII operator", .settings,
        #"let a = √UserDefaults.standard.double(forKey: "b")"#),
    Case("a backticked UserDefaults", .settings, "let a = `UserDefaults`.standard"),
    Case("a name with an emoji before UserDefaults", nil, "let 🐱UserDefaults = 1"),
    Case(
        "UserDefaults in an inactive #if branch", .settings,
        "#if NEVER\nlet a = UserDefaults.standard\n#endif"),
    Case(
        "UserDefaults in the env wrapper", .settings, "let a = UserDefaults.standard",
        at: "Sources/CielCore/LaunchEnvironment.swift"),
]

let environment: [Case] = [
    Case(
        "an environment read in the app", .environment, #"let a = ProcessInfo.processInfo.environment["A"]"#),
    Case("getenv in CielCore", .environment, #"let a = getenv("A")"#, at: "Sources/CielCore/Other.swift"),
    Case("setenv in the app", .environment, #"setenv("A", "b", 1)"#),
    Case(
        "environ in the benchmarks", .environment, "let a = environ", at: "Sources/CielBenchmarks/Other.swift"
    ),
    Case(
        "an environment read in the env wrapper", nil, "let a = ProcessInfo.processInfo.environment",
        at: "Sources/CielCore/LaunchEnvironment.swift"),
    Case("a name that starts with environment", nil, "let a = b.environmentName"),
    Case("a variable name in a string", nil, #"let a = "getenv""#),
    Case("getenv after a non-ASCII operator", .environment, #"let a = √getenv("A")"#),
    Case(
        "getenv after an operator that ends with a combining mark", .environment,
        "let a = √\u{0301}getenv(\"A\")"),
    Case(
        "getenv after a combining-mark operator with no space", .environment,
        "let a = b+\u{0301}getenv(\"A\")"),
    Case("a name with a non-ASCII letter before environ", nil, "let caféenviron = 1"),
    Case("a name with a combining mark before getenv", nil, "let e\u{0301}getenv = 1"),
    Case("the SwiftUI environment modifier", nil, #"let a = b.environment(\.c, d)"#),
    Case("unsetenv", .environment, #"unsetenv("A")"#),
    Case("putenv", .environment, "putenv(a)"),
    Case("_NSGetEnviron", .environment, "let a = _NSGetEnviron()"),
    Case(
        "a backticked environment property", .environment,
        #"let a = ProcessInfo.processInfo.`environment`["A"]"#),
    Case("a qualified backticked getenv", .environment, #"let a = Darwin.`getenv`("A")"#),
    Case("the ProcessInfo environment key path", .environment, #"let a = \ProcessInfo.environment"#),
    Case("a ProcessInfo instance", .environment, "let a = ProcessInfo().environment"),
    Case("a ProcessInfo.init instance", .environment, "let a = ProcessInfo.init().environment"),
    Case("a Process instance", .environment, "let a = Process().environment"),
    Case("a qualified ProcessInfo", .environment, "let a = Foundation.ProcessInfo.processInfo.environment"),
    Case(
        "a ProcessInfo type alias", .environment,
        "typealias Info = ProcessInfo\nlet a = Info.processInfo.environment"),
    Case("an environment property of another type", nil, "let a = Configuration().environment"),
    Case(
        "an environment key path of another type", nil, #"let a: KeyPath<Configuration, Int> = \.environment"#
    ),
    Case("an environment argument label", nil, "func a(environment: Int) { print(environment) }"),
    Case("a name with an emoji before getenv", nil, "let 🐱getenv = 1"),
    Case(
        "a ProcessInfo alias", .environment,
        "let info = ProcessInfo.processInfo\nlet a = info.environment[\"A\"]"),
    Case("ProcessInfo as an argument", .environment, "run(ProcessInfo.processInfo)"),
    Case("ProcessInfo in parentheses", .environment, "let a = (ProcessInfo.processInfo).environment"),
    Case(
        "a ProcessInfo subscript", .environment, #"let a = ProcessInfo.processInfo[keyPath: \.environment]"#),
    Case(
        "an environment read on the next line", .environment,
        "let a = ProcessInfo.processInfo\n    .environment[\"A\"]"),
    Case(
        "an environment read after a blank line and a comment", .environment,
        "let a = ProcessInfo\n\n    // b\n    .processInfo\n    .environment[\"A\"]"),
    Case("a ProcessInfo member", nil, "let a = ProcessInfo.processInfo.thermalState"),
    Case("a ProcessInfo nested type", nil, "let a: ProcessInfo.ThermalState = .nominal"),
    Case("a ProcessInfo member on the next line", nil, "let a = ProcessInfo.processInfo\n    .thermalState"),
    Case("a processInfo property of another type", nil, "let a = Model().processInfo.environment"),
    Case("a child Process", nil, "let a = Process()\na.arguments = []"),
    Case("a backticked getenv after return", .environment, #"func a() { return`getenv`("A") }"#),
    Case(
        "an implicit .processInfo", .environment,
        "let info: ProcessInfo = .processInfo\nlet a = info.environment[\"A\"]"),
    Case(
        "a bare processInfo in a ProcessInfo extension", .environment,
        "extension ProcessInfo {\n    static var all: [String: String] { processInfo.environment }\n}"),
    Case(
        "a bare environment in a ProcessInfo extension", .environment,
        "extension ProcessInfo {\n    var all: [String: String] { environment }\n}"),
    Case(
        "a ProcessInfo alias in an inactive #if branch", .environment,
        "#if NEVER\ntypealias ProcessInfo = Model\n#endif\nlet a = ProcessInfo.processInfo.environment"),
    Case(
        "a processInfo case of another enum", nil,
        "enum Service { case processInfo, other }\nlet service: Service = .processInfo"),
    Case(
        "a processInfo case in a switch pattern", nil,
        "switch service { case .processInfo: break; default: break }"),
    Case("an implicit .processInfo as an argument", .environment, "run(.processInfo)"),
    Case(
        "a bare environment in a Process subclass", .environment,
        "final class Child: Process, @unchecked Sendable {\n    var values: [String: String]? { environment }\n}"
    ),
]

let clock: [Case] = [
    Case("Date() in the app", .clock, "let a = Date()"),
    Case("Date.now in CielCore", .clock, "let a = Date.now", at: "Sources/CielCore/Other.swift"),
    Case("ContinuousClock.now", .clock, "let a = ContinuousClock.now"),
    Case("a ContinuousClock instance", .clock, "let a = ContinuousClock()"),
    Case("SuspendingClock.now", .clock, "let a = SuspendingClock.now"),
    Case(
        "DispatchTime.now() in the benchmarks", .clock, "let a = DispatchTime.now().uptimeNanoseconds",
        at: "Sources/CielBenchmarks/Other.swift"),
    Case("DispatchWallTime.now()", .clock, "let a = DispatchWallTime.now()"),
    Case("systemUptime", .clock, "let a = ProcessInfo.processInfo.systemUptime"),
    Case("timeIntervalSinceNow", .clock, "let a = b.timeIntervalSinceNow"),
    Case("CFAbsoluteTimeGetCurrent", .clock, "let a = CFAbsoluteTimeGetCurrent()"),
    Case("mach_absolute_time", .clock, "let a = mach_absolute_time()"),
    Case("mach_approximate_time", .clock, "let a = mach_approximate_time()"),
    Case("an implicit .now", .clock, "let a: ContinuousClock.Instant = .now"),
    Case("an implicit .now as an argument", .clock, "let a = b.duration(to: .now)"),
    Case("an implicit .now in a comparison", .clock, "let a = deadline < .now"),
    Case("an implicit .now as a plain argument", .clock, "f(.now)"),
    Case("an implicit .now() as a plain argument", .clock, "f(.now())"),
    Case("an implicit .now after return", .clock, "func a() -> Date { return .now }"),
    Case("an implicit .now in an assignment", .clock, "var a: Date?\na = .now"),
    Case("an implicit .now in a switch case", .clock, "switch a { case .now: break; default: break }"),
    Case("Date() after a non-ASCII operator", .clock, "let a = √Date()"),
    Case("a clock read in the clock wrapper", nil, "let a = Date()", at: "Sources/CielCore/Now.swift"),
    Case("a Date from a fixed time", nil, "let a = Date(timeIntervalSince1970: 1)"),
    Case("Date(timeIntervalSinceNow:)", .clock, "let a = Date(timeIntervalSinceNow: 5)"),
    Case("an asyncAfter deadline", nil, "DispatchQueue.main.asyncAfter(deadline: .now() + 1) {}"),
    Case(
        "an asyncAfter deadline in parentheses", nil,
        "DispatchQueue.main.asyncAfter(deadline: (.now() + 1)) {}"),
    Case("an asyncAfter wall deadline", nil, "DispatchQueue.main.asyncAfter(wallDeadline: .now()) {}"),
    Case("a .now() deadline of another call", .clock, "schedule(deadline: .now() + 1)"),
    Case(
        "a .now() deadline on the right of +", .clock,
        "DispatchQueue.main.asyncAfter(deadline: 1 + .now()) {}"),
    Case("an injected clock", nil, "let a = clock.now"),
    Case("the ContinuousClock.Instant type", nil, "var a: ContinuousClock.Instant?"),
    Case("a longer name", nil, "let a = MyDate()"),
    Case("Date() in a string", nil, #"let a = "Date()""#),
    Case("a name with an emoji before Date", nil, "let a = 🐱Date()"),
    Case("a name with an emoji before Date.now", nil, "let a = 🐱Date.now"),
    Case("a backticked Date", .clock, "let a = `Date`()"),
    Case("a qualified Date", .clock, "let a = Foundation.Date()"),
    Case("a Date type alias", .clock, "typealias Stamp = Date\nlet a = Stamp()"),
    Case("a Date metatype", .clock, "let kind = Date.self\nlet a = kind.now"),
    Case("Date.self.now", .clock, "let a = Date.self.now"),
    Case("NSDate()", .clock, "let a = NSDate()"),
    Case("a backticked systemUptime", .clock, "let a = ProcessInfo.processInfo.`systemUptime`"),
    Case("a clock read on the next line", .clock, "let a = ProcessInfo.processInfo\n    .systemUptime"),
    Case("Date.init()", .clock, "let a = Date.init()"),
    Case("a Date.init reference", .clock, "let make = Date.init\nlet a = make()"),
    Case("a Date.init reference with labels", nil, "let make = Date.init(timeIntervalSince1970:)"),
    Case("an empty Date call over two lines", .clock, "let a = Date(\n)"),
    Case("the static timeIntervalSinceReferenceDate", .clock, "let a = Date.timeIntervalSinceReferenceDate"),
    Case("an instance timeIntervalSinceReferenceDate", nil, "let a = updated.timeIntervalSinceReferenceDate"),
    Case("ContinuousClock.Instant.now", .clock, "let a = ContinuousClock.Instant.now"),
    Case("a SuspendingClock instance", .clock, "let a = SuspendingClock()"),
    Case("mach_continuous_time", .clock, "let a = mach_continuous_time()"),
    Case("clock_gettime_nsec_np", .clock, "let a = clock_gettime_nsec_np(CLOCK_UPTIME_RAW)"),
    Case("gettimeofday", .clock, "gettimeofday(&a, nil)"),
    Case(
        "a stored DispatchTime .now()", .clock,
        "let start: DispatchTime = .now()\nlet nanos = start.uptimeNanoseconds"),
    Case("DispatchTime with .now() on the next line", .clock, "let start = DispatchTime\n    .now()"),
    Case("a Date default argument of .now", .clock, "func a(at: Date = .now) {}"),
    Case(
        "clock_gettime of the wall clock", .clock, "clock_gettime(CLOCK_REALTIME, &time)",
        at: "Sources/CielBenchmarks/FileBenchmarks.swift"),
    Case("clock_gettime of a monotonic clock", .clock, "clock_gettime(CLOCK_MONOTONIC, &time)"),
    Case(
        "clock_gettime of the process CPU time", nil, "clock_gettime(CLOCK_PROCESS_CPUTIME_ID, &time)",
        at: "Sources/CielBenchmarks/FileBenchmarks.swift"),
    Case(
        "clock_gettime with a CPU clock in an expression", .clock,
        "clock_gettime(CLOCK_PROCESS_CPUTIME_ID == a ? CLOCK_PROCESS_CPUTIME_ID : CLOCK_REALTIME, &time)"),
    Case(
        "clock_gettime with a CPU clock in parentheses", nil,
        "clock_gettime((CLOCK_PROCESS_CPUTIME_ID), &time)"),
    Case(
        "clock_gettime with a qualified thread CPU clock", nil,
        "clock_gettime(Darwin.CLOCK_THREAD_CPUTIME_ID, &time)"
    ),
    Case(
        "clock_gettime with a CPU clock on the next line", nil,
        "clock_gettime(\n    CLOCK_THREAD_CPUTIME_ID,\n    &time\n)"),
    Case(
        "a qualified clock_gettime of the CPU clock", nil,
        "Darwin.clock_gettime(CLOCK_PROCESS_CPUTIME_ID, &time)"),
    Case("a clock_gettime reference", .clock, "let read = clock_gettime"),
    Case(
        "timeIntervalSinceNow in a Date extension", .clock,
        "extension Date {\n    var age: TimeInterval { -timeIntervalSinceNow }\n}"),
    Case(
        "systemUptime in a ProcessInfo extension", .clock,
        "extension ProcessInfo {\n    var uptime: TimeInterval { systemUptime }\n}"),
    Case(
        "a static now in a Date extension", .clock,
        "extension Date {\n    static var current: Date { now }\n}"),
    Case(
        "Self() in a Date extension", .clock, "extension Date {\n    static var current: Date { Self() }\n}"),
    Case(
        "Self.now in a Date extension", .clock,
        "extension Date {\n    static var current: Date { Self.now }\n}"),
    Case(
        "self.init() in a Date extension", .clock,
        "extension Date {\n    init(current: Void) { self.init() }\n}"),
    Case(
        "systemUptime in a ProcessInfo subclass", .clock,
        "final class Info: ProcessInfo, @unchecked Sendable {\n    var uptime: TimeInterval { systemUptime }\n}"
    ),
    Case("a local named timeIntervalSinceNow", nil, "let timeIntervalSinceNow = 1"),
    Case(
        "a local systemUptime binding in a ProcessInfo extension", nil,
        "extension ProcessInfo {\n    var uptime: TimeInterval { let systemUptime = Now.uptime; return 0 }\n}"
    ),
    Case(
        "a now property of a nested type in a Date extension", nil,
        "extension Date {\n    struct Ticker { var now = 0; var a: Int { now } }\n}"),
    Case(
        "a Date extension in another file", nil,
        files: [
            SourceFile(path: "Sources/Ciel/A.swift", text: "import Foundation\nextension Date {}\n"),
            SourceFile(
                path: "Sources/Ciel/B.swift", text: "import Foundation\nlet a = timeIntervalSinceNow\n"),
        ]),
    Case("a grouped DispatchTime .now()", .clock, "let start: DispatchTime = (\n    .now()\n)"),
    Case("a Date .init()", .clock, "let start: Date = .init()"),
    Case("an optional Date .init()", .clock, "let start: Date? = .init()"),
    Case("an implicit .init() with no type", .clock, "f(.init())"),
    Case("an implicit .init() of another type", nil, "let a: Configuration = .init()"),
    Case("an implicit .init() with arguments", nil, "f(.init(timeIntervalSince1970: 1))"),
    Case(".now as Date", .clock, "let a = (.now as Date)"),
    Case(".now() as DispatchTime", .clock, "let a = .now() as DispatchTime"),
    Case(
        "an injected clock now cast to Date", nil,
        "let a = (model.clock?.now as Date?, model.clocks[0].now as Date)"),
    Case("an injected clock with .now on the next line", nil, "let a = clock\n        .now"),
    Case("a local named systemUptime", nil, "let systemUptime = Now.uptime"),
    Case("a now case of another enum", nil, "enum Activation { case now, later }\nlet a: Activation = .now"),
    Case(
        "a now case of another enum as a default argument", nil,
        "enum Activation { case now, later }\nfunc a(at: Activation = .now) {}"),
    Case(
        "a now case of another enum with as", nil,
        "enum Activation { case now, later }\nlet a = .now as Activation"),
    Case(
        "a now case of an enum type alias", .clock,
        "enum Activation { case now, later }\ntypealias Moment = Date\nlet a: Moment = .now"),
    Case("a timeIntervalSinceNow key path", .clock, #"let a = \Date.timeIntervalSinceNow"#),
    Case(
        "a Date type alias in an inactive #if branch", .clock,
        "#if NEVER\ntypealias Date = Int\n#endif\nlet a = Date()"),
    Case(
        "a qualified Date with a nested Date alias", .clock,
        "struct Stamp {}\nstruct Box { typealias Date = Stamp }\nlet a = Foundation.Date()"),
    Case(
        "an asyncAfter function of the app", .clock,
        "func asyncAfter(deadline: DispatchTime, _ work: () -> Void) {}\nasyncAfter(deadline: .now()) {}"),
    Case("an asyncAfter method of another type", .clock, "Scheduler.main.asyncAfter(deadline: .now()) {}"),
    Case("an asyncAfter of a stored queue", .clock, "queue.asyncAfter(deadline: .now() + 1) {}"),
    Case(
        "an asyncAfter of a global queue", nil,
        "DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 1) {}"),
    Case(
        "an asyncAfter of a qualified queue", nil,
        "Dispatch.DispatchQueue.main.asyncAfter(deadline: .now()) {}"),
    Case(
        "an asyncAfter of a DispatchQueue type of the app", .clock,
        "struct DispatchQueue { static let main = DispatchQueue() }\nDispatchQueue.main.asyncAfter(deadline: .now()) {}"
    ),
    Case(
        "a CPU clock name that the app declares", .clock,
        "let CLOCK_PROCESS_CPUTIME_ID = CLOCK_REALTIME\nclock_gettime(CLOCK_PROCESS_CPUTIME_ID, &time)"),
    Case(
        "a CPU clock name as a parameter", .clock,
        "func read(CLOCK_THREAD_CPUTIME_ID: clockid_t) { clock_gettime(CLOCK_THREAD_CPUTIME_ID, &time) }"),
    Case("a timeIntervalSinceNow label of a function", nil, "describe(timeIntervalSinceNow: 1)"),
    Case("a timeIntervalSinceNow label of a method", nil, "model.describe(timeIntervalSinceNow: 1)"),
    Case(
        "a timeIntervalSinceNow label of another type", nil, "let a = Model.init(timeIntervalSinceNow: 1)"),
    Case(
        "a Date.init(timeIntervalSinceNow:) reference", .clock, "let make = Date.init(timeIntervalSinceNow:)"),
    Case("an implicit .init(timeIntervalSinceNow:)", .clock, "let a: Date = .init(timeIntervalSinceNow: 1)"),
    Case(
        "Self(timeIntervalSinceNow:) in a Date extension", .clock,
        "extension Date {\n    static var soon: Date { Self(timeIntervalSinceNow: 5) }\n}"),
    Case(
        "a Date type alias with timeIntervalSinceNow", .clock,
        "typealias Stamp = Date\nlet a = Stamp(timeIntervalSinceNow: 1)"),
    Case(
        "an asyncAfter of a value named DispatchQueue", .clock,
        "struct Scheduler { func asyncAfter(deadline: DispatchTime, execute: () -> Void) {} }\nlet DispatchQueue = Scheduler()\nDispatchQueue.asyncAfter(deadline: .now()) {}"
    ),
    Case(
        "a nested Date alias with timeIntervalSinceNow", .clock,
        "enum Model { typealias Stamp = Date }\nlet a = Model.Stamp(timeIntervalSinceNow: 1)"),
    Case(
        "a nested Date alias with an implicit .now", .clock,
        "enum Model { typealias Stamp = Date }\nlet a: Model.Stamp = .now"),
    Case(
        "a Date alias with a nested alias of the same name after it", .clock,
        "enum Activation { case now }\ntypealias Timing = Date\nstruct Box { typealias Timing = Activation }\nlet value: Timing = .now"
    ),
    Case(
        "a Date alias with a nested alias of the same name before it", .clock,
        "enum Activation { case now }\nstruct Box { typealias Timing = Activation }\ntypealias Timing = Date\nlet value: Timing = .now"
    ),
    Case(
        "a now case of an enum through a type alias", nil,
        "enum Activation { case now }\ntypealias Timing = Activation\nlet value: Timing = .now"),
    Case(
        "a now case of an enum with a Date alias in an inactive #if branch", .clock,
        "enum Activation { case now }\n#if NEVER\ntypealias Activation = Date\n#endif\nlet value: Activation = .now"
    ),
]

let mediaTime: [Case] = [
    Case("CACurrentMediaTime outside InteractionTiming", .mediaTime, "let a = CACurrentMediaTime()"),
    Case(
        "CACurrentMediaTime in InteractionTiming", nil, "let a = CACurrentMediaTime()",
        at: "Sources/Ciel/Diagnostics/InteractionTiming.swift"),
    Case(
        "a Date read in InteractionTiming", .clock, "let a = Date()",
        at: "Sources/Ciel/Diagnostics/InteractionTiming.swift"),
]

let testClock: [Case] = [
    Case(
        "ContinuousClock.now in a test", .testClock, "let a = ContinuousClock.now",
        at: "Tests/CielAppTests/Other.swift"),
    Case(
        "an implicit .now in a test", .testClock, "let a: ContinuousClock.Instant = .now",
        at: "Tests/CielAppTests/Other.swift"),
    Case(
        "CACurrentMediaTime in a test", .testClock, "let a = CACurrentMediaTime()",
        at: "Tests/CielAppTests/Other.swift"),
    Case("Now.instant in a test", .testClock, "let a = Now.instant", at: "Tests/CielAppTests/Other.swift"),
    Case(
        "a deadline in the wait helper", .testClock,
        "let deadline = ContinuousClock.now.advanced(by: timeout)",
        at: "Tests/CielAppTests/Support/WaitUntil.swift"),
    Case("a fake clock in a test", nil, "let a = fixture.clock.now", at: "Tests/CielAppTests/Other.swift"),
    Case(
        "a fixed Date in a test", nil, "let a = Date(timeIntervalSinceReferenceDate: 1)",
        at: "Tests/CielAppTests/Other.swift"),
    Case(
        "UserDefaults in a test", nil, "let a = UserDefaults.standard", at: "Tests/CielAppTests/Other.swift"),
    Case("an environment read in a test", nil, #"let a = getenv("A")"#, at: "Tests/CielAppTests/Other.swift"),
    Case("Now.instant in the app", nil, "let a = Now.instant"),
    Case(
        "a qualified Now.instant in a test", .testClock, "let a = CielCore.Now.instant",
        at: "Tests/CielAppTests/Other.swift"),
    Case("the Now type in a test", nil, "let a = Now.self", at: "Tests/CielAppTests/Other.swift"),
    Case(
        "an alias of the qualified Now in a test", .testClock,
        "private typealias Live = CielCore.Now\nlet a = Live.instant", at: "Tests/CielAppTests/Other.swift"),
    Case(
        "the qualified Now type in parentheses in a test", .testClock, "let a = (CielCore.Now.self).instant",
        at: "Tests/CielAppTests/Other.swift"),
    Case(
        "an asyncAfter deadline in a test", .testClock,
        "DispatchQueue.main.asyncAfter(deadline: .now() + 1) {}", at: "Tests/CielAppTests/Other.swift"),
    Case(
        "a Date alias in a test next to a type of the app with the same name", nil,
        files: [
            SourceFile(
                path: "Sources/Ciel/A.swift",
                text: "enum Stamp { case now }\nlet stamp: Stamp = .now\n"),
            SourceFile(path: "Tests/CielAppTests/B.swift", text: "private typealias Stamp = Date\n"),
        ]),
]

@Test func twoClockReadsOnOneLineOfATestCountTwice() {
    let report = lint([
        SourceFile(
            path: "Tests/CielAppTests/Other.swift", text: "import Foundation\n_ = Date(); _ = Date()\n")
    ])
    #expect(report.findings.map(\.wrapper) == [.testClock, .testClock])
}

@Test(arguments: settings + environment + clock + mediaTime + testClock)
func ban(_ example: Case) {
    let report = lint(example.files)
    #expect(report.unparsable.isEmpty)
    #expect(Set(report.findings.map(\.wrapper)) == Set([example.expected].compactMap(\.self)))
}

@Test func findingNamesTheLineAndColumn() {
    let report = lint([
        SourceFile(path: "Sources/Ciel/A.swift", text: "import Foundation\n\nlet a =  Date()\n")
    ])
    #expect(
        report.findings.map { "\($0.path):\($0.line):\($0.column): \($0.code)" } == [
            "Sources/Ciel/A.swift:3:10: let a =  Date()"
        ])
}

@Test func oneFindingPerLineAndWrapper() {
    let report = lint([
        SourceFile(path: "Sources/Ciel/A.swift", text: "let a = (Date(), Date.now, UserDefaults.standard)\n")
    ])
    #expect(report.findings.map(\.wrapper) == [.clock, .settings])
}

@Test func unparsableFile() {
    let report = lint([SourceFile(path: "Sources/Ciel/A.swift", text: "let a = (Date()\n")])
    #expect(report.unparsable == ["Sources/Ciel/A.swift"])
}
