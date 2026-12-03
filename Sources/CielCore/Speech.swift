import Foundation

/// 16 kHz mono samples in [-1, 1].
public struct AudioClip: Sendable {
    public let samples: [Float]

    public init(samples: [Float]) { self.samples = samples }
}

public struct Transcript: Sendable, Equatable {
    public let words: [SpokenWord]

    public init(words: [SpokenWord]) { self.words = words }

    public var text: String { words.map(\.text).joined(separator: " ") }
}

public protocol Transcriber: Sendable {
    func prepare() async throws
    func transcribe(_ clip: AudioClip) async throws -> Transcript
}

extension Transcriber {
    public func prepare() async throws {}
}

public struct ModelFile: Sendable, Equatable {
    public let fileName: String
    public let url: URL
    public let byteCount: Int64
    public let sha256: String

    public init(fileName: String, url: URL, byteCount: Int64, sha256: String) {
        self.fileName = fileName
        self.url = url
        self.byteCount = byteCount
        self.sha256 = sha256
    }

    /// Pinned to one Hugging Face commit, so the size and hash below can never drift from the file.
    public static let parakeetUltra = ModelFile(
        fileName: "parakeet-ultra-Q5_K_M.gguf",
        url: URL(
            string: huggingFace + "a1539be1b849ea7463b88343e5277b373d0c4ea9/parakeet-ultra-Q5_K_M.gguf")!,
        byteCount: 549_800_864, sha256: "f6e3d8172547a3bb468e92ff395696e6d2e0371a9e52690a27741b4e8561c997")

    public static let embeddingGemma2 = ModelFile(
        fileName: "embeddinggemma-2-Q8_0.gguf",
        url: URL(
            string: "https://huggingface.co/ggml-org/embeddinggemma-2-GGUF/resolve/"
                + "6ea3e3a309d12a4779cfda98b8c19800d2d5da71/embeddinggemma-2-Q8_0.gguf")!,
        byteCount: 309_855_456, sha256: "2188ac1deca4b77dffefd603c2776a9d76d9d74ec01841392982ebb840b09135")

    public var size: String {
        FilesText.quantity(String(format: "%.1f", Double(byteCount) / 1_000_000), "MB")
    }

    private static let huggingFace = "https://huggingface.co/handy-computer/parakeet-ultra-gguf/resolve/"
}

public enum ModelState: Sendable, Equatable {
    case notDownloaded
    case downloading(fraction: Double)
    case verifying
    case ready
    case failed(String)

    public enum Event: Sendable, Equatable {
        case start
        case progress(Double)
        case verified
        case failed(String)
        case cancelled
        case removed
    }

    public func applying(_ event: Event) -> ModelState {
        switch (self, event) {
        case (.notDownloaded, .start), (.failed, .start): .downloading(fraction: 0)
        case (.downloading, .progress(let fraction)): .downloading(fraction: min(max(fraction, 0), 1))
        case (.downloading, .verified), (.verifying, .verified): .ready
        case (.downloading, .failed(let message)), (.verifying, .failed(let message)): .failed(message)
        case (.downloading, .cancelled), (_, .removed): .notDownloaded
        default: self
        }
    }
}

public struct ModelStatus: Sendable, Equatable {
    public enum Tone: Sendable { case quiet, ready, error }
    public enum Action: String, Sendable {
        case download = "Download"
        case cancel = "Cancel"
        case remove = "Remove"
    }

    public let text: String
    public let tone: Tone
    public let action: Action
    public var actionEnabled = true
}

extension ModelState {
    public func status(for model: ModelFile) -> ModelStatus {
        guard self == .notDownloaded else { return status }
        return ModelStatus(text: model.size, tone: .quiet, action: .download)
    }

    public var status: ModelStatus {
        switch self {
        case .notDownloaded: ModelStatus(text: "Not downloaded", tone: .quiet, action: .download)
        case .downloading(let fraction) where fraction >= 1:
            ModelStatus(text: "Checking…", tone: .quiet, action: .cancel)
        case .downloading(let fraction):
            ModelStatus(text: "Downloading \(Int(fraction * 100))%", tone: .quiet, action: .cancel)
        case .verifying: ModelStatus(text: "Checking…", tone: .quiet, action: .remove, actionEnabled: false)
        case .ready: ModelStatus(text: "Ready", tone: .ready, action: .remove)
        case .failed(let message): ModelStatus(text: message, tone: .error, action: .download)
        }
    }
}
