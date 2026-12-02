import CielCore
import Foundation

@MainActor final class MeaningSetup {
    private let model: ModelStore
    private let store: MeaningStore
    private let embedder: @Sendable (URL) -> any Embedder
    private var configuring: Task<Void, Never>?
    private(set) var isOn = false

    init(
        model: ModelStore, store: MeaningStore = .shared,
        embedder: @escaping @Sendable (URL) -> any Embedder = { LlamaEmbedder(modelURL: $0) }
    ) {
        self.model = model
        self.store = store
        self.embedder = embedder
    }

    func update(wanted: Bool, files: FileIndex?, pace: MeaningPace, wake: ModelLife.Wake? = nil) {
        guard model.state != .verifying else { return }
        let on = wanted && model.state == .ready
        isOn = on
        let previous = configuring
        let modelURL = model.fileURL
        configuring = Task { [store, embedder] in
            await previous?.value
            guard on else { return await store.turnOff() }
            await store.start(MeaningModel { embedder(modelURL) })
            await store.sync(files, pace: pace)
            if let wake { store.wake(wake) }
        }
    }

    func idle() async {
        await configuring?.value
    }
}
