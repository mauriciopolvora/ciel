import SwiftParser
import SwiftSyntax

public enum Wrapper: CaseIterable, Sendable {
    case settings, environment, clock, mediaTime, testClock

    public var path: String {
        switch self {
        case .settings: "Sources/CielCore/SettingsStore.swift"
        case .environment: "Sources/CielCore/LaunchEnvironment.swift"
        case .clock: "Sources/CielCore/Now.swift"
        case .mediaTime: "Sources/Ciel/Diagnostics/InteractionTiming.swift"
        case .testClock: "Tests/CielAppTests/Support/WaitUntil.swift"
        }
    }

    public var message: String {
        switch self {
        case .settings:
            "Read and write settings through SettingsStore, and add a SettingsKey there for a new setting."
        case .environment:
            "Read environment variables through LaunchEnvironment, and add an EnvironmentName there for a new variable. The lint cannot see the type of an implicit .processInfo, so it flags each one."
        case .clock:
            "Read the clock through Now. The lint cannot see the type of an implicit .now or .init(), so it allows .now only as an asyncAfter deadline and .init() only with a type annotation: write the type."
        case .mediaTime:
            "Read the clock through Now. CACurrentMediaTime is only for the CADisplayLink timebase of InteractionTiming."
        case .testClock:
            "A test that reads the real clock bets that the work ends in time, but every main actor test shares one busy main thread (#65). Wait with waitUntil or waitFor, which count their own polls, or drive a fake clock such as fixture.clock in WindowOperationTests."
        }
    }
}

public struct SourceFile: Sendable {
    public let path: String
    public let text: String

    public init(path: String, text: String) {
        self.path = path
        self.text = text
    }
}

public struct Finding: Sendable {
    public let path: String
    public let line: Int
    public let column: Int
    public let code: String
    public let wrapper: Wrapper
}

public struct Report: Sendable {
    public let findings: [Finding]
    public let unparsable: [String]
}

public func lint(_ files: [SourceFile]) -> Report {
    let trees = files.map { (file: $0, tree: Parser.parse(source: $0.text)) }
    let unparsable = trees.filter { $0.tree.hasError }.map(\.file.path)
    var findings: [Finding] = []
    for (file, tree) in trees where !tree.hasError {
        let checker = Checker(file: file, tree: tree)
        checker.walk(tree)
        findings += checker.findings
    }
    var seen = Set<String>()
    let unique = findings.sorted { ($0.path, $0.line, $0.column) < ($1.path, $1.line, $1.column) }
        .filter {
            seen.insert("\($0.path)\t\($0.line)\t\($0.wrapper == .testClock ? $0.column : 0)\t\($0.wrapper)")
                .inserted
        }
    return Report(findings: unique, unparsable: unparsable)
}

private enum Names {
    static let settings: Set = ["NSUserDefaults", "UserDefaults", "AppStorage", "NSUbiquitousKeyValueStore"]
    static let environment: Set = ["getenv", "setenv", "unsetenv", "putenv", "environ", "_NSGetEnviron"]
    static let clockFunctions: Set = [
        "CFAbsoluteTimeGetCurrent", "mach_absolute_time", "mach_continuous_time", "mach_approximate_time",
        "mach_continuous_approximate_time", "clock_gettime_nsec_np", "gettimeofday",
        "systemUptime", "timeIntervalSinceNow",
    ]
    static let modules: Set = [
        "Foundation", "Darwin", "Dispatch", "Glibc", "Musl", "Swift", "CoreFoundation", "QuartzCore",
        "_Concurrency", "ObjectiveC", "CielCore",
    ]
    static let nested: Set = ["ContinuousClock.Instant", "SuspendingClock.Instant"]
    static let nowTypes: Set = [
        "Date", "NSDate", "ContinuousClock", "SuspendingClock", "ContinuousClock.Instant",
        "SuspendingClock.Instant", "DispatchTime", "DispatchWallTime",
    ]
    static let emptyInitTypes: Set = ["Date", "NSDate", "ContinuousClock", "SuspendingClock"]
    static let dates: Set = ["Date", "NSDate"]
    static let processes: Set = ["ProcessInfo", "Process"]
    static let cpuClocks: Set = ["CLOCK_PROCESS_CPUTIME_ID", "CLOCK_THREAD_CPUTIME_ID"]
    static let deadlineLabels: Set = ["deadline", "wallDeadline"]
}

private func name(_ token: TokenSyntax) -> String {
    token.identifier?.name ?? token.text
}

private func name(_ reference: DeclReferenceExprSyntax) -> String {
    name(reference.baseName)
}

private func unwrapParentheses(_ expression: ExprSyntax) -> ExprSyntax {
    var expression = expression
    while let tuple = expression.as(TupleExprSyntax.self), tuple.elements.count == 1,
        let only = tuple.elements.first, only.label == nil
    {
        expression = only.expression
    }
    return expression
}

private func outermostParentheses(_ node: Syntax) -> Syntax {
    var node = node
    while let element = node.parent?.as(LabeledExprSyntax.self), element.label == nil,
        let list = element.parent?.as(LabeledExprListSyntax.self), list.count == 1,
        let tuple = list.parent?.as(TupleExprSyntax.self)
    {
        node = Syntax(tuple)
    }
    return node
}

private func isEmptyCall(_ call: FunctionCallExprSyntax) -> Bool {
    call.arguments.isEmpty && call.trailingClosure == nil && call.additionalTrailingClosures.isEmpty
}

private func callee(of expression: some SyntaxProtocol) -> FunctionCallExprSyntax? {
    guard let call = expression.parent?.as(FunctionCallExprSyntax.self),
        call.calledExpression.id == expression.id
    else { return nil }
    return call
}

private func nestedName(_ base: String?, _ text: String) -> String? {
    guard let base, Names.nested.contains("\(base).\(text)") else { return nil }
    return "\(base).\(text)"
}

private func typeName(_ type: TypeSyntax) -> String? {
    if let identifier = type.as(IdentifierTypeSyntax.self) { return name(identifier.name) }
    if let member = type.as(MemberTypeSyntax.self) {
        if let base = member.baseType.as(IdentifierTypeSyntax.self), Names.modules.contains(name(base.name)) {
            return name(member.name)
        }
        return nestedName(typeName(member.baseType), name(member.name))
    }
    if let optional = type.as(OptionalTypeSyntax.self) { return typeName(optional.wrappedType) }
    if let optional = type.as(ImplicitlyUnwrappedOptionalTypeSyntax.self) {
        return typeName(optional.wrappedType)
    }
    if let attributed = type.as(AttributedTypeSyntax.self) { return typeName(attributed.baseType) }
    return nil
}

private func typeName(_ expression: ExprSyntax) -> String? {
    let expression = unwrapParentheses(expression)
    if let reference = expression.as(DeclReferenceExprSyntax.self) { return name(reference) }
    if let type = expression.as(TypeExprSyntax.self) { return typeName(type.type) }
    guard let member = expression.as(MemberAccessExprSyntax.self), let base = member.base else {
        return nil
    }
    let text = name(member.declName)
    if text == "self" { return typeName(base) }
    if let module = base.as(DeclReferenceExprSyntax.self), Names.modules.contains(name(module)) {
        return text
    }
    return nestedName(typeName(base), text)
}

private func constructedType(_ call: FunctionCallExprSyntax) -> String? {
    let called = unwrapParentheses(call.calledExpression)
    if let member = called.as(MemberAccessExprSyntax.self), name(member.declName) == "init" {
        return member.base.flatMap { typeName($0) }
    }
    return typeName(called)
}

private final class Checker: SyntaxVisitor {
    let file: SourceFile
    let converter: SourceLocationConverter
    let lines: [Substring]
    let isTest: Bool
    var findings: [Finding] = []

    init(file: SourceFile, tree: SourceFileSyntax) {
        self.file = file
        self.isTest = file.path.hasPrefix("Tests/")
        self.converter = SourceLocationConverter(fileName: file.path, tree: tree)
        self.lines = file.text.split(separator: "\n", omittingEmptySubsequences: false)
        super.init(viewMode: .sourceAccurate)
    }

    func flag(_ node: some SyntaxProtocol, _ wrapper: Wrapper) {
        var wrapper = wrapper
        if isTest {
            guard wrapper == .clock || wrapper == .mediaTime else { return }
            wrapper = .testClock
        } else if file.path == wrapper.path {
            return
        }
        let location = converter.location(for: node.positionAfterSkippingLeadingTrivia)
        let code = location.line <= lines.count ? String(lines[location.line - 1]) : ""
        findings.append(
            Finding(
                path: file.path, line: location.line, column: location.column, code: code, wrapper: wrapper))
    }

    override func visit(_ token: TokenSyntax) -> SyntaxVisitorContinueKind {
        guard case .identifier = token.tokenKind else { return .skipChildren }
        let text = name(token)
        if Names.settings.contains(text) || text.hasPrefix("CFPreferences") { flag(token, .settings) }
        if Names.environment.contains(text) { flag(token, .environment) }
        if Names.clockFunctions.contains(text) { flag(token, .clock) }
        if text == "CACurrentMediaTime" { flag(token, .mediaTime) }
        if text == "clock_gettime" && !isCPUClockCall(token) { flag(token, .clock) }
        return .skipChildren
    }

    func isCPUClockCall(_ token: TokenSyntax) -> Bool {
        guard let reference = token.parent?.as(DeclReferenceExprSyntax.self) else { return false }
        var called = ExprSyntax(reference)
        if let member = reference.parent?.as(MemberAccessExprSyntax.self), member.declName.id == reference.id
        {
            guard let module = member.base?.as(DeclReferenceExprSyntax.self),
                Names.modules.contains(name(module))
            else { return false }
            called = ExprSyntax(member)
        }
        guard let call = callee(of: called), let first = call.arguments.first, first.label == nil else {
            return false
        }
        let clock = unwrapParentheses(first.expression)
        if let reference = clock.as(DeclReferenceExprSyntax.self) {
            return Names.cpuClocks.contains(name(reference))
        }
        guard let member = clock.as(MemberAccessExprSyntax.self),
            let module = member.base?.as(DeclReferenceExprSyntax.self), Names.modules.contains(name(module))
        else { return false }
        return Names.cpuClocks.contains(name(member.declName))
    }

    override func visit(_ node: MemberAccessExprSyntax) -> SyntaxVisitorContinueKind {
        let member = name(node.declName)
        guard let base = node.base else {
            if member == "now" && !isDispatchDeadline(node) { flag(node, .clock) }
            if member == "processInfo" { checkProcessInfo(ExprSyntax(node)) }
            return .visitChildren
        }
        let baseType = typeName(base)
        if isTest && member != "self" && baseType == "Now" { flag(node, .clock) }
        switch member {
        case "now" where baseType.map(Names.nowTypes.contains) == true:
            flag(node, .clock)
        case "timeIntervalSinceReferenceDate" where baseType.map(Names.dates.contains) == true:
            flag(node, .clock)
        case "init" where baseType.map(Names.emptyInitTypes.contains) == true:
            if callee(of: node) == nil && (node.declName.argumentNames?.arguments.isEmpty ?? true) {
                flag(node, .clock)
            }
        case "environment" where readsEnvironment(base):
            flag(node, .environment)
        case "processInfo" where baseType == "ProcessInfo":
            checkProcessInfo(ExprSyntax(node))
        default:
            break
        }
        return .visitChildren
    }

    func readsEnvironment(_ base: ExprSyntax) -> Bool {
        let base = unwrapParentheses(base)
        if let call = base.as(FunctionCallExprSyntax.self), isEmptyCall(call) {
            return Names.processes.contains(constructedType(call) ?? "")
        }
        if let member = base.as(MemberAccessExprSyntax.self), name(member.declName) == "processInfo",
            let root = member.base, typeName(root) == "ProcessInfo"
        {
            return true
        }
        return Names.processes.contains(typeName(base) ?? "")
    }

    func checkProcessInfo(_ value: ExprSyntax) {
        if let member = value.parent?.as(MemberAccessExprSyntax.self), member.base?.id == value.id {
            return
        }
        flag(value, .environment)
    }

    override func visit(_ node: FunctionCallExprSyntax) -> SyntaxVisitorContinueKind {
        guard isEmptyCall(node) else { return .visitChildren }
        let called = unwrapParentheses(node.calledExpression)
        if let member = called.as(MemberAccessExprSyntax.self), member.base == nil,
            name(member.declName) == "init"
        {
            if let annotation = annotation(of: Syntax(node)) {
                if typeName(annotation).map(Names.emptyInitTypes.contains) == true { flag(node, .clock) }
            } else {
                flag(node, .clock)
            }
            return .visitChildren
        }
        let type = constructedType(node)
        if type.map(Names.emptyInitTypes.contains) == true { flag(node, .clock) }
        if type == "ProcessInfo" { checkProcessInfo(ExprSyntax(node)) }
        return .visitChildren
    }

    override func visit(_ node: KeyPathExprSyntax) -> SyntaxVisitorContinueKind {
        let properties = node.components.compactMap { $0.component.as(KeyPathPropertyComponentSyntax.self) }
            .map { name($0.declName) }
        let root = node.root.flatMap { typeName($0) }
        if Names.processes.contains(root ?? "") && properties.contains("environment") {
            flag(node, .environment)
        }
        return .visitChildren
    }

    func isDispatchDeadline(_ now: MemberAccessExprSyntax) -> Bool {
        guard !isTest, let call = callee(of: now), isEmptyCall(call) else { return false }
        var node = outermostParentheses(Syntax(call))
        if let list = node.parent?.as(ExprListSyntax.self),
            let sequence = list.parent?.as(SequenceExprSyntax.self)
        {
            let elements = Array(list)
            guard elements.count >= 3, elements[0].id == node.id,
                elements[1].as(BinaryOperatorExprSyntax.self)?.operator.text == "+"
            else { return false }
            node = outermostParentheses(Syntax(sequence))
        }
        guard let argument = node.parent?.as(LabeledExprSyntax.self),
            let label = argument.label, Names.deadlineLabels.contains(name(label)),
            let call = argument.parent?.parent?.as(FunctionCallExprSyntax.self)
        else { return false }
        guard let member = unwrapParentheses(call.calledExpression).as(MemberAccessExprSyntax.self),
            name(member.declName) == "asyncAfter"
        else { return false }
        return member.base != nil
    }

    func annotation(of expression: Syntax) -> TypeSyntax? {
        let node = outermostParentheses(expression)
        if let initializer = node.parent?.as(InitializerClauseSyntax.self) {
            if let binding = initializer.parent?.as(PatternBindingSyntax.self) {
                return binding.typeAnnotation?.type
            }
            if let parameter = initializer.parent?.as(FunctionParameterSyntax.self) { return parameter.type }
            if let parameter = initializer.parent?.as(EnumCaseParameterSyntax.self) { return parameter.type }
            return nil
        }
        guard let list = node.parent?.as(ExprListSyntax.self) else { return nil }
        let elements = Array(list)
        guard let index = elements.firstIndex(where: { $0.id == node.id }), index + 2 < elements.count,
            elements[index + 1].is(UnresolvedAsExprSyntax.self)
        else { return nil }
        return elements[index + 2].as(TypeExprSyntax.self)?.type
    }
}
