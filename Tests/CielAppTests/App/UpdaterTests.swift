import Foundation
import Testing

@testable import CielApp

@Suite("Updater")
struct UpdaterTests {
    private func sparkle(_ message: String, underlying: NSError? = nil) -> NSError {
        var info: [String: Any] = [NSLocalizedDescriptionKey: message]
        info[NSUnderlyingErrorKey] = underlying
        return NSError(domain: "SUSparkleErrorDomain", code: 2001, userInfo: info)
    }

    private func feed(_ status: String) -> NSError {
        let download = sparkle(
            "A network error occurred while downloading https://github.com/appcast.xml. \(status)")
        return sparkle(
            "An error occurred in retrieving update information. Please try again later.",
            underlying: sparkle("An error occurred while downloading the update.", underlying: download))
    }

    @Test(arguments: ["not found (404)", "gone (410)"])
    func aFeedThatIsGoneWithdrawsTheOffer(_ status: String) {
        #expect(Updater.isGone(feed(status)))
    }

    @Test func aDownloadThatIsGoneAfterTheFeedLoadedKeepsTheOffer() {
        var cycle = UpdateCycle()
        cycle.loadedAppcast()
        let download = cycle.withdrawsOffer(endingWith: feed("not found (404)"))
        let nextFeed = cycle.withdrawsOffer(endingWith: feed("not found (404)"))
        let clean = cycle.withdrawsOffer(endingWith: nil)
        let server = cycle.withdrawsOffer(endingWith: feed("internal server error (500)"))
        #expect(!download)
        #expect(nextFeed)
        #expect(!clean)
        #expect(!server)
    }

    @Test func aFailureThatCanPassKeepsTheOffer() {
        #expect(!Updater.isGone(feed("internal server error (500)")))
        let offline = NSError(domain: NSURLErrorDomain, code: NSURLErrorNotConnectedToInternet)
        #expect(!Updater.isGone(sparkle("Failed to download temporary data.", underlying: offline)))
        #expect(
            !Updater.isGone(
                NSError(domain: "Other", code: 2001, userInfo: [NSLocalizedDescriptionKey: "(404)"])))
    }
}
