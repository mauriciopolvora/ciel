import AppKit
import CielCore
import os

@MainActor enum MeaningQuitCheck {
    static func run() {
        guard let path = LaunchEnvironment[.meaningModel] else {
            print("FAIL the meaning quit check needs CIEL_MEANING_MODEL to name a meaning model file")
            exit(1)
        }
        let embedder = WatchedEmbedder(llama: LlamaEmbedder(modelURL: URL(fileURLWithPath: path)))
        let model = MeaningModel(embedder)
        let names = (0..<512).map {
            MeaningSearch.document(path: "/Users/ana/Documents/quarterly report \($0).pdf")
        }
        Task { @MainActor in
            await MeaningStore.shared.start(model)
            do {
                _ = try await model.documents(Array(names.prefix(8)), pace: .full)
            } catch {
                print("FAIL meaning model load or batch: \(error.localizedDescription)")
                exit(1)
            }
            print("PASS meaning model loaded and read one batch of file names")
            atexit(failWhenOpen)
            DispatchQueue.global().asyncAfter(deadline: .now() + 60) {
                print("FAIL quitting with the meaning model loaded did not finish within 60 s")
                exit(1)
            }
            Task { _ = try? await model.documents(names, pace: .full) }
            try? await Task.sleep(for: .milliseconds(100))
            guard WatchedEmbedder.state.withLock({ $0.running }) else {
                print("FAIL no batch ran when the quit started")
                exit(1)
            }
            NSApp.terminate(nil)
        }
    }
}

// WARNING: ggml aborts the exit only for a model on the GPU, and a CI Mac runs the model on the CPU, so the exit itself checks that the model is free.
private func failWhenOpen() {
    guard !WatchedEmbedder.state.withLock({ $0.closed }) else { return }
    print("FAIL the app exited before the meaning model was free")
    fflush(nil)
    _exit(1)
}

private struct WatchedEmbedder: Embedder {
    struct State {
        var running = false
        var closed = false
    }
    static let state = OSAllocatedUnfairLock(initialState: State())
    let llama: LlamaEmbedder

    func prepare() async throws { try await llama.prepare() }

    func embed(_ texts: [String]) async throws -> [[Float]] {
        Self.state.withLock { $0.running = true }
        defer { Self.state.withLock { $0.running = false } }
        return try await llama.embed(texts)
    }

    func close() async {
        await llama.close()
        Self.state.withLock { $0.closed = true }
    }
}
