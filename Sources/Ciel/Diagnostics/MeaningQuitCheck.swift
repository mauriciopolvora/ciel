import AppKit
import CielCore

@MainActor enum MeaningQuitCheck {
    static func run() {
        guard let path = LaunchEnvironment[.meaningModel] else {
            print("FAIL the meaning quit check needs CIEL_MEANING_MODEL to name a meaning model file")
            exit(1)
        }
        let url = URL(fileURLWithPath: path)
        let model = MeaningModel { LlamaEmbedder(modelURL: url) }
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
            Task { _ = try? await model.documents(names, pace: .full) }
            while await model.users == 0 { try? await Task.sleep(for: .milliseconds(10)) }
            // The batch takes seconds, so by now llama.cpp runs it.
            try? await Task.sleep(for: .milliseconds(100))
            NSApp.terminate(nil)
        }
    }
}
