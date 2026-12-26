import CielCore
import Foundation
import Metal
import llama
import os

protocol Embedder: Sendable {
    func prepare() async throws
    func embed(_ texts: [String]) async throws -> [[Float]]
    func close() async
}

// WARNING: a llama.cpp context allows one thread at a time, so an actor owns it.
actor LlamaEmbedder: Embedder {
    private let modelURL: URL
    private let gpuLayers: Int32
    private var engine: Engine?
    // WARNING: a batch blocks its thread until it ends. Swift's shared pool has one thread per core, so the embedder has its own.
    private nonisolated let queue = DispatchSerialQueue(label: "app.ciel.embedder")
    private nonisolated let revoked = OSAllocatedUnfairLock(initialState: false)

    static let tokenLimit = 128
    static let batchTokens = 1024
    static let sequences = 32

    init(modelURL: URL, gpuLayers: Int32 = LlamaEmbedder.gpuLayers) {
        self.modelURL = modelURL
        self.gpuLayers = gpuLayers
    }

    nonisolated var unownedExecutor: UnownedSerialExecutor { queue.asUnownedSerialExecutor() }

    // WARNING: a paravirtual GPU (Apple5, as on CI Macs) runs ggml Metal kernels wrong, so it gets the CPU.
    static var gpuLayers: Int32 {
        MTLCreateSystemDefaultDevice()?.supportsFamily(.apple7) == true ? -1 : 0
    }

    func prepare() throws {
        try live()
        _ = try loaded()
    }

    // WARNING: a llama.cpp run holds the actor until it returns, so close() sets the flag before it waits.
    nonisolated func close() async {
        revoked.withLock { $0 = true }
        await free()
    }

    private func free() { engine = nil }

    func tokenCount(_ texts: [String]) throws -> Int {
        let engine = try loaded()
        return texts.reduce(0) { $0 + engine.tokens($1).count }
    }

    func embed(_ texts: [String]) async throws -> [[Float]] {
        try live()
        let engine = try loaded()
        var vectors: [[Float]] = []
        var group: [[llama_token]] = []
        var size = 0
        for tokens in texts.map(engine.tokens) {
            if !group.isEmpty, group.count == Self.sequences || size + tokens.count > Self.batchTokens {
                try live()
                vectors += try engine.run(group)
                group = []
                size = 0
            }
            group.append(tokens)
            size += tokens.count
        }
        if !group.isEmpty {
            try live()
            vectors += try engine.run(group)
        }
        return vectors
    }

    private func live() throws {
        try Task.checkCancellation()
        if revoked.withLock({ $0 }) { throw CancellationError() }
    }

    private func loaded() throws -> Engine {
        if let engine { return engine }
        let loaded = try Engine(modelURL: modelURL, gpuLayers: gpuLayers)
        engine = loaded
        return loaded
    }
}

private final class Engine {
    private static let backend: Void = {
        llama_log_set({ _, _, _ in }, nil)
        llama_backend_init()
    }()
    private let model: OpaquePointer
    private let context: OpaquePointer
    private let batch: OpaquePointer
    private let vocab: OpaquePointer
    private let width: Int

    init(modelURL: URL, gpuLayers: Int32) throws {
        _ = Self.backend
        var modelParameters = llama_model_default_params()
        modelParameters.n_gpu_layers = gpuLayers
        guard let model = llama_model_load_from_file(modelURL.path, modelParameters) else {
            throw EmbedderError.load
        }
        var parameters = llama_context_default_params()
        parameters.n_ctx = UInt32(LlamaEmbedder.batchTokens)
        parameters.n_batch = UInt32(LlamaEmbedder.batchTokens)
        parameters.n_ubatch = UInt32(LlamaEmbedder.batchTokens)
        parameters.n_seq_max = UInt32(LlamaEmbedder.sequences)
        parameters.kv_unified = true
        parameters.embeddings = true
        parameters.pooling_type = LLAMA_POOLING_TYPE_MEAN
        let threads = Int32(max(1, ProcessInfo.processInfo.activeProcessorCount - 2))
        parameters.n_threads = threads
        parameters.n_threads_batch = threads
        guard let context = llama_init_from_model(model, parameters) else {
            llama_model_free(model)
            throw EmbedderError.load
        }
        guard let batch = llama_batch_ext_init(context) else {
            llama_free(context)
            llama_model_free(model)
            throw EmbedderError.load
        }
        guard let vocab = llama_model_get_vocab(model) else {
            llama_batch_ext_free(batch)
            llama_free(context)
            llama_model_free(model)
            throw EmbedderError.load
        }
        self.model = model
        self.context = context
        self.batch = batch
        self.vocab = vocab
        width = Int(llama_model_n_embd_out(model))
    }

    deinit {
        llama_batch_ext_free(batch)
        llama_free(context)
        llama_model_free(model)
    }

    func tokens(_ text: String) -> [llama_token] {
        let length = Int32(text.utf8.count)
        var tokens = [llama_token](repeating: 0, count: Int(length) + 8)
        let count = llama_tokenize(vocab, text, length, &tokens, Int32(tokens.count), true, false)
        guard count > 0 else { return [] }
        let all = tokens.prefix(Int(count))
        guard all.count > LlamaEmbedder.tokenLimit else { return Array(all) }
        return Array(all.prefix(LlamaEmbedder.tokenLimit - 1)) + [all[all.count - 1]]
    }

    func run(_ group: [[llama_token]]) throws -> [[Float]] {
        llama_memory_clear(llama_get_memory(context), true)
        llama_batch_ext_clear(batch)
        for (sequence, tokens) in group.enumerated() {
            for (position, token) in tokens.enumerated() {
                let index = llama_batch_ext_add_token(batch, llama_seq_id(sequence), token)
                guard index >= 0 else { throw EmbedderError.run }
                var position = llama_pos(position)
                llama_batch_ext_set_pos(batch, index, &position)
                llama_batch_ext_set_output_embd(batch, index, true)
            }
        }
        guard llama_process(context, LLAMA_PROCESS_TYPE_DECODE, batch) == 0 else { throw EmbedderError.run }
        return try group.indices.map { sequence in
            guard group[sequence].count > 0 else { return [] }
            guard let output = llama_get_embeddings_seq(context, llama_seq_id(sequence)) else {
                throw EmbedderError.run
            }
            return MeaningSearch.reduce(Array(UnsafeBufferPointer(start: output, count: width)))
        }
    }
}

enum EmbedderError: LocalizedError, Equatable {
    case load, run

    var errorDescription: String? {
        switch self {
        case .load: "Meaning search could not load its model"
        case .run: "Meaning search could not read a file name"
        }
    }
}
