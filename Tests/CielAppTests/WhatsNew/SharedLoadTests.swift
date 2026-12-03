import Foundation
import Testing

@testable import CielApp

@MainActor private final class Loader {
    private(set) var loads = 0
    private var gate: CheckedContinuation<Void, Never>?
    var isWaiting: Bool { gate != nil }

    func load() async -> NSObject {
        loads += 1
        await withCheckedContinuation { gate = $0 }
        return NSObject()
    }

    func finish() {
        gate?.resume()
        gate = nil
    }
}

@MainActor @Suite("Shared load", .timeLimit(.minutes(1)))
struct SharedLoadTests {
    @Test func aRequestDuringALoadGetsTheSameValue() async throws {
        let loader = Loader()
        let shared = SharedLoad<NSObject>()
        var used: [NSObject] = []
        shared.use(loading: { await loader.load() }, then: { used.append($0) })
        shared.use(loading: { await loader.load() }, then: { used.append($0) })
        try await waitUntil { loader.isWaiting }
        loader.finish()
        try await waitUntil { used.count == 2 }
        #expect(loader.loads == 1)
        #expect(used[0] === used[1])
        shared.use(loading: { await loader.load() }, then: { used.append($0) })
        #expect(used.count == 3)
        #expect(used[2] === used[0])
    }

    @Test func aClearedValueLoadsAgain() async throws {
        let loader = Loader()
        let shared = SharedLoad<NSObject>()
        var used: [NSObject] = []
        shared.use(loading: { await loader.load() }, then: { used.append($0) })
        try await waitUntil { loader.isWaiting }
        loader.finish()
        try await waitUntil { used.count == 1 }
        shared.clear()
        shared.use(loading: { await loader.load() }, then: { used.append($0) })
        try await waitUntil { loader.isWaiting }
        loader.finish()
        try await waitUntil { used.count == 2 }
        #expect(loader.loads == 2)
        #expect(used[0] !== used[1])
    }
}
