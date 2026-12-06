import SwiftParser
import SwiftSyntax

public enum Wrapper: String, CaseIterable, Sendable {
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
            "Read environment variables through LaunchEnvironment, and add an EnvironmentName there for a new variable. The lint cannot see the type of an implicit .processInfo, so it allows one only with a type annotation that names a type of Sources: write the type."
        case .clock:
            "Read the clock through Now. The lint cannot see the type of an implicit .now or .init(), so it allows one only with a type annotation that names a type of Sources: write the type."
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

public struct Finding: Hashable, Sendable {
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
    var app = Project()
    for (file, tree) in trees where !file.path.hasPrefix("Tests/") { app.collect(tree) }
    var withTests = app
    for (file, tree) in trees where file.path.hasPrefix("Tests/") { withTests.collect(tree) }
    var findings: [Finding] = []
    for (file, tree) in trees where !tree.hasError {
        let project = file.path.hasPrefix("Tests/") ? withTests : app
        let checker = Checker(file: file, tree: tree, resolver: Resolver(project: project))
        checker.walk(tree)
        findings += checker.findings
    }
    var seen = Set<String>()
    let unique = findings.sorted { ($0.path, $0.line, $0.column) < ($1.path, $1.line, $1.column) }
        .filter { seen.insert("\($0.path)\t\($0.line)\t\($0.wrapper == .testClock ? $0.column : 0)\t\($0.wrapper)").inserted }
    return Report(findings: unique, unparsable: unparsable)
}

private enum Names {
    static let settings: Set = ["NSUserDefaults", "UserDefaults", "AppStorage", "NSUbiquitousKeyValueStore"]
    static let environment: Set = ["getenv", "setenv", "unsetenv", "putenv", "environ", "_NSGetEnviron"]
    static let clockFunctions: Set = [
        "CFAbsoluteTimeGetCurrent", "mach_absolute_time", "mach_continuous_time", "mach_approximate_time",
        "mach_continuous_approximate_time", "clock_gettime_nsec_np", "gettimeofday",
    ]
    static let modules: Set = [
        "Foundation", "Darwin", "Dispatch", "Glibc", "Musl", "Swift", "CoreFoundation", "QuartzCore",
        "_Concurrency", "ObjectiveC",
    ]
    static let nested: Set = ["ContinuousClock.Instant", "SuspendingClock.Instant"]
    static let nowTypes: Set = [
        "Date", "NSDate", "ContinuousClock", "SuspendingClock", "ContinuousClock.Instant",
        "SuspendingClock.Instant", "DispatchTime", "DispatchWallTime",
    ]
    static let emptyInitTypes: Set = ["Date", "NSDate", "ContinuousClock", "SuspendingClock"]
    static let dates: Set = ["Date", "NSDate"]
    static let processes: Set = ["ProcessInfo", "Process"]
    static let implicitSelfTypes = nowTypes.union(["ProcessInfo"])
    static let banned = implicitSelfTypes.union(processes).union(["DispatchQueue"])
    static let implicitSelfReads: Set = [
        "now", "systemUptime", "timeIntervalSinceNow", "timeIntervalSinceReferenceDate",
    ]
    static let clockMembers: Set = ["systemUptime", "timeIntervalSinceNow"]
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

private struct Project {
    var aliases: [String: [Syntax]] = [:]
    var types: Set<String> = []
    var declared: Set<String> = []

    mutating func collect(_ tree: SourceFileSyntax) {
        let collector = Collector(viewMode: .sourceAccurate)
        collector.walk(tree)
        aliases.merge(collector.aliases) { $0 + $1 }
        types.formUnion(collector.types)
        declared.formUnion(collector.declared)
    }
}

private final class Collector: SyntaxVisitor {
    var aliases: [String: [Syntax]] = [:]
    var types: Set<String> = []
    var declared: Set<String> = []

    override func visit(_ token: TokenSyntax) -> SyntaxVisitorContinueKind {
        guard case .identifier = token.tokenKind, let parent = token.parent else { return .skipChildren }
        if !parent.is(DeclReferenceExprSyntax.self) && !parent.is(IdentifierTypeSyntax.self)
            && !parent.is(MemberTypeSyntax.self)
        {
            declared.insert(name(token))
        }
        return .skipChildren
    }

    override func visit(_ node: TypeAliasDeclSyntax) -> SyntaxVisitorContinueKind {
        aliases[name(node.name), default: []].append(Syntax(node.initializer.value))
        return .visitChildren
    }

    override func visit(_ node: PatternBindingSyntax) -> SyntaxVisitorContinueKind {
        if let pattern = node.pattern.as(IdentifierPatternSyntax.self),
            let value = node.initializer?.value.as(MemberAccessExprSyntax.self),
            name(value.declName) == "self", let base = value.base
        {
            aliases[name(pattern.identifier), default: []].append(Syntax(base))
        }
        return .visitChildren
    }

    override func visit(_ node: StructDeclSyntax) -> SyntaxVisitorContinueKind {
        types.insert(name(node.name))
        return .visitChildren
    }

    override func visit(_ node: ClassDeclSyntax) -> SyntaxVisitorContinueKind {
        types.insert(name(node.name))
        return .visitChildren
    }

    override func visit(_ node: EnumDeclSyntax) -> SyntaxVisitorContinueKind {
        types.insert(name(node.name))
        return .visitChildren
    }

    override func visit(_ node: ActorDeclSyntax) -> SyntaxVisitorContinueKind {
        types.insert(name(node.name))
        return .visitChildren
    }
}

private struct Resolver {
    let project: Project

    func resolve(_ name: String, seen: Set<String> = []) -> String {
        guard !Names.banned.contains(name), !seen.contains(name), let targets = project.aliases[name] else {
            return name
        }
        let seen = seen.union([name])
        let names = targets.map { target in
            if let type = target.as(TypeSyntax.self) {
                return typeName(type, selfType: nil, seen: seen) ?? name
            }
            if let expression = target.as(ExprSyntax.self) {
                return typeName(expression, selfType: nil, seen: seen) ?? name
            }
            return name
        }
        return names.min { rank($0) < rank($1) } ?? name
    }

    func rank(_ name: String) -> Int {
        if Names.banned.contains(name) { return 0 }
        return isDeclared(name) ? 2 : 1
    }

    func typeName(_ type: TypeSyntax, selfType: String?, seen: Set<String> = []) -> String? {
        if let identifier = type.as(IdentifierTypeSyntax.self) {
            let text = name(identifier.name)
            return text == "Self" ? selfType : resolve(text, seen: seen)
        }
        if let member = type.as(MemberTypeSyntax.self) {
            if let base = member.baseType.as(IdentifierTypeSyntax.self),
                Names.modules.contains(name(base.name))
            {
                return name(member.name)
            }
            let text = name(member.name)
            if let base = typeName(member.baseType, selfType: selfType, seen: seen),
                Names.nested.contains("\(base).\(text)")
            {
                return "\(base).\(text)"
            }
            return project.aliases[text] == nil ? nil : resolve(text, seen: seen)
        }
        if let optional = type.as(OptionalTypeSyntax.self) {
            return typeName(optional.wrappedType, selfType: selfType, seen: seen)
        }
        if let optional = type.as(ImplicitlyUnwrappedOptionalTypeSyntax.self) {
            return typeName(optional.wrappedType, selfType: selfType, seen: seen)
        }
        if let attributed = type.as(AttributedTypeSyntax.self) {
            return typeName(attributed.baseType, selfType: selfType, seen: seen)
        }
        return nil
    }

    func typeName(_ expression: ExprSyntax, selfType: String?, seen: Set<String> = []) -> String? {
        let expression = unwrapParentheses(expression)
        if let reference = expression.as(DeclReferenceExprSyntax.self) {
            let text = name(reference)
            return text == "Self" || text == "self" ? selfType : resolve(text, seen: seen)
        }
        if let type = expression.as(TypeExprSyntax.self) {
            return typeName(type.type, selfType: selfType, seen: seen)
        }
        guard let member = expression.as(MemberAccessExprSyntax.self), let base = member.base else {
            return nil
        }
        let text = name(member.declName)
        if text == "self" { return typeName(base, selfType: selfType, seen: seen) }
        if let module = base.as(DeclReferenceExprSyntax.self), Names.modules.contains(name(module)) {
            return text
        }
        if let baseType = typeName(base, selfType: selfType, seen: seen),
            Names.nested.contains("\(baseType).\(text)")
        {
            return "\(baseType).\(text)"
        }
        return project.aliases[text] == nil ? nil : resolve(text, seen: seen)
    }

    func selfType(of node: some SyntaxProtocol) -> String? {
        var parent = node.parent
        while let current = parent {
            if let decl = current.as(ExtensionDeclSyntax.self) {
                return typeName(decl.extendedType, selfType: nil)
            }
            if let decl = current.as(ClassDeclSyntax.self) {
                let inherited = decl.inheritanceClause?.inheritedTypes.compactMap {
                    typeName($0.type, selfType: nil)
                }
                return inherited?.first { Names.implicitSelfTypes.union(Names.processes).contains($0) }
                    ?? name(decl.name)
            }
            if let decl = current.as(StructDeclSyntax.self) { return name(decl.name) }
            if let decl = current.as(EnumDeclSyntax.self) { return name(decl.name) }
            if let decl = current.as(ActorDeclSyntax.self) { return name(decl.name) }
            if current.is(ProtocolDeclSyntax.self) { return nil }
            parent = current.parent
        }
        return nil
    }

    func typeName(of expression: ExprSyntax) -> String? {
        typeName(expression, selfType: selfType(of: expression))
    }

    func constructedType(_ call: FunctionCallExprSyntax) -> String? {
        let called = unwrapParentheses(call.calledExpression)
        if let member = called.as(MemberAccessExprSyntax.self), name(member.declName) == "init" {
            guard let base = member.base else { return nil }
            return typeName(of: base)
        }
        return typeName(of: called)
    }

    func declaresType(_ type: TypeSyntax) -> Bool {
        if let optional = type.as(OptionalTypeSyntax.self) { return declaresType(optional.wrappedType) }
        if let optional = type.as(ImplicitlyUnwrappedOptionalTypeSyntax.self) {
            return declaresType(optional.wrappedType)
        }
        if let identifier = type.as(IdentifierTypeSyntax.self) {
            return isDeclared(resolve(name(identifier.name)))
        }
        if let member = type.as(MemberTypeSyntax.self) {
            return declaresType(member.baseType) && isDeclared(name(member.name))
        }
        return false
    }

    func isDeclared(_ name: String) -> Bool {
        project.aliases[name] == nil && project.types.contains(name) && !Names.banned.contains(name)
    }

    func isDispatchQueue(_ expression: ExprSyntax) -> Bool {
        var expression = unwrapParentheses(expression)
        while true {
            if let call = expression.as(FunctionCallExprSyntax.self) {
                expression = unwrapParentheses(call.calledExpression)
            } else if let member = expression.as(MemberAccessExprSyntax.self), let base = member.base,
                typeName(expression, selfType: nil) == nil
            {
                expression = unwrapParentheses(base)
            } else {
                break
            }
        }
        return typeName(expression, selfType: nil) == "DispatchQueue"
            && !project.declared.contains("DispatchQueue") && project.aliases["DispatchQueue"] == nil
    }
}

private final class Checker: SyntaxVisitor {
    let file: SourceFile
    let converter: SourceLocationConverter
    let lines: [Substring]
    let resolver: Resolver
    let isTest: Bool
    var findings: [Finding] = []

    init(file: SourceFile, tree: SourceFileSyntax, resolver: Resolver) {
        self.file = file
        self.isTest = file.path.hasPrefix("Tests/")
        self.converter = SourceLocationConverter(fileName: file.path, tree: tree)
        self.lines = file.text.split(separator: "\n", omittingEmptySubsequences: false)
        self.resolver = resolver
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
        if Names.cpuClocks.contains(text) && token.parent?.is(DeclReferenceExprSyntax.self) != true {
            flag(token, .clock)
        }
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

    override func visit(_ node: DeclReferenceExprSyntax) -> SyntaxVisitorContinueKind {
        if let member = node.parent?.as(MemberAccessExprSyntax.self), member.declName.id == node.id {
            return .visitChildren
        }
        let text = name(node)
        guard Names.implicitSelfReads.contains(text) || text == "environment" || text == "processInfo",
            let type = resolver.selfType(of: node)
        else { return .visitChildren }
        if Names.implicitSelfReads.contains(text) && Names.implicitSelfTypes.contains(type) {
            flag(node, .clock)
        }
        if text == "environment" && Names.processes.contains(type) { flag(node, .environment) }
        if text == "processInfo" && type == "ProcessInfo" { checkProcessInfo(ExprSyntax(node)) }
        return .visitChildren
    }

    override func visit(_ node: MemberAccessExprSyntax) -> SyntaxVisitorContinueKind {
        let member = name(node.declName)
        if Names.clockMembers.contains(member) { flag(node.declName, .clock) }
        guard let base = node.base else {
            if member == "now" && !implicitNowAllowed(node) { flag(node, .clock) }
            if member == "processInfo" && !implicitProcessInfoAllowed(node) {
                checkProcessInfo(ExprSyntax(node))
            }
            if member == "init" && readsTimeIntervalSinceNow(node.declName) { flag(node, .clock) }
            return .visitChildren
        }
        let baseType = resolver.typeName(of: base)
        if isTest && member != "self" && (baseType == "Now" || isCielCoreNow(base)) { flag(node, .clock) }
        if member == "init" && readsTimeIntervalSinceNow(node.declName)
            && baseType.map(Names.dates.contains) ?? true
        {
            flag(node, .clock)
        }
        switch member {
        case "now" where baseType.map(Names.nowTypes.contains) == true:
            flag(node, .clock)
        case "timeIntervalSinceReferenceDate" where baseType == "Date" || baseType == "NSDate":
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

    func readsTimeIntervalSinceNow(_ reference: DeclReferenceExprSyntax) -> Bool {
        reference.argumentNames?.arguments.contains { name($0.name) == "timeIntervalSinceNow" } ?? false
    }

    func readsEnvironment(_ base: ExprSyntax) -> Bool {
        let base = unwrapParentheses(base)
        if let call = base.as(FunctionCallExprSyntax.self), isEmptyCall(call) {
            return Names.processes.contains(resolver.constructedType(call) ?? "")
        }
        if let reference = base.as(DeclReferenceExprSyntax.self), name(reference) == "processInfo",
            resolver.selfType(of: reference) == "ProcessInfo"
        {
            return true
        }
        if let member = base.as(MemberAccessExprSyntax.self), name(member.declName) == "processInfo",
            let root = member.base, resolver.typeName(of: root) == "ProcessInfo"
        {
            return true
        }
        return Names.processes.contains(resolver.typeName(of: base) ?? "")
    }

    func checkProcessInfo(_ value: ExprSyntax) {
        if let member = value.parent?.as(MemberAccessExprSyntax.self), member.base?.id == value.id {
            return
        }
        flag(value, .environment)
    }

    override func visit(_ node: FunctionCallExprSyntax) -> SyntaxVisitorContinueKind {
        if node.arguments.contains(where: { $0.label.map(name) == "timeIntervalSinceNow" })
            && constructsDate(node)
        {
            flag(node, .clock)
        }
        guard isEmptyCall(node) else { return .visitChildren }
        let called = unwrapParentheses(node.calledExpression)
        if let member = called.as(MemberAccessExprSyntax.self), member.base == nil,
            name(member.declName) == "init"
        {
            let annotation = annotation(of: Syntax(node))
            if annotation.map({ resolver.typeName($0, selfType: resolver.selfType(of: node)) })
                .map({ $0.map(Names.emptyInitTypes.contains) ?? false }) ?? true
            {
                flag(node, .clock)
            }
            return .visitChildren
        }
        let type = resolver.constructedType(node)
        if type.map(Names.emptyInitTypes.contains) == true { flag(node, .clock) }
        if type == "ProcessInfo" { checkProcessInfo(ExprSyntax(node)) }
        return .visitChildren
    }

    func constructsDate(_ call: FunctionCallExprSyntax) -> Bool {
        let called = unwrapParentheses(call.calledExpression)
        if let member = called.as(MemberAccessExprSyntax.self), name(member.declName) == "init" {
            guard let base = member.base else { return true }
            return resolver.typeName(of: base).map(Names.dates.contains) ?? true
        }
        return resolver.constructedType(call).map(Names.dates.contains) ?? false
    }

    override func visit(_ node: KeyPathExprSyntax) -> SyntaxVisitorContinueKind {
        let properties = node.components.compactMap { $0.component.as(KeyPathPropertyComponentSyntax.self) }
            .map { name($0.declName) }
        let root = node.root.flatMap { resolver.typeName($0, selfType: resolver.selfType(of: node)) }
        if Names.processes.contains(root ?? "") && properties.contains("environment") {
            flag(node, .environment)
        }
        if properties.contains(where: Names.clockMembers.contains) { flag(node, .clock) }
        return .visitChildren
    }

    func implicitProcessInfoAllowed(_ member: MemberAccessExprSyntax) -> Bool {
        if outermostParentheses(Syntax(member)).parent?.is(ExpressionPatternSyntax.self) == true {
            return true
        }
        guard let type = annotation(of: Syntax(member)) else { return false }
        return resolver.declaresType(type)
    }

    func isCielCoreNow(_ base: ExprSyntax) -> Bool {
        guard let member = unwrapParentheses(base).as(MemberAccessExprSyntax.self),
            let module = member.base?.as(DeclReferenceExprSyntax.self)
        else { return false }
        return name(module) == "CielCore" && name(member.declName) == "Now"
    }

    func implicitNowAllowed(_ member: MemberAccessExprSyntax) -> Bool {
        var expression = Syntax(member)
        if let call = callee(of: member) {
            if !isTest && isEmptyCall(call) && isDispatchDeadline(call) { return true }
            expression = Syntax(call)
        }
        guard let type = annotation(of: expression) else { return false }
        return resolver.declaresType(type)
    }

    func isDispatchDeadline(_ call: FunctionCallExprSyntax) -> Bool {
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
            name(member.declName) == "asyncAfter", let base = member.base
        else { return false }
        return resolver.isDispatchQueue(base)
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
