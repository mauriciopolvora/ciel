import AppKit
import CielCore

@MainActor enum MeaningQuitCheck {
    static func run() {
        guard let path = LaunchEnvironment[.meaningModel] else {
            print("FAIL the meaning quit check needs CIEL_MEANING_MODEL to name a meaning model file")
            exit(1)
        }
        let url = URL(fileURLWithPath: path)
        // WARNING: ggml aborts the exit only for a model on the GPU, and a CI Mac runs the model on the CPU by default.
        let model = MeaningModel { LlamaEmbedder(modelURL: url, gpuLayers: -1) }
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
            DispatchQueue.global().asyncAfter(deadline: .now() + 30) {
                print("FAIL quitting with the meaning model loaded did not finish within 30 s")
                exit(1)
            }
            Task {
                guard (try? await model.documents(names, pace: .full)) != nil else { return }
                print("FAIL the second batch ended before the quit stopped it")
                exit(1)
            }
            while await model.users == 0 { try? await Task.sleep(for: .milliseconds(10)) }
            try? await Task.sleep(for: .milliseconds(100))
            NSApp.terminate(nil)
        }
    }
}
