import Foundation
import Testing

@testable import CielApp

@Suite struct EmbedderThreadTests {
    @Test func theEmbedderRunsOnItsOwnQueueSoABatchTakesNoThreadOfTheSharedPool() async {
        let embedder = LlamaEmbedder(modelURL: URL(fileURLWithPath: "/no-model"))
        #expect(await embedder.currentQueue() == "app.ciel.embedder")
    }
}

extension LlamaEmbedder {
    fileprivate func currentQueue() -> String { String(cString: __dispatch_queue_get_label(nil)) }
}
