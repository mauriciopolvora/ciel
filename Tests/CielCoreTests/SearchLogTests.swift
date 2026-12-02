import Foundation
import Testing

@testable import CielCore

@Suite("Search log")
struct SearchLogTests {
    func entry(_ query: String, ms: Int = 4, meaning: SearchLog.Meaning = .off) -> SearchLog.Entry {
        SearchLog.Entry(query: query, name: .init(count: 2, milliseconds: ms), meaning: meaning)
    }

    @Test func itKeepsTheNewestEightSearchesNewestFirst() {
        var log = SearchLog()
        for index in 1...10 { log.record(entry("\(index) query")) }
        #expect(log.entries.count == SearchLog.capacity)
        #expect(log.entries.first?.query == "10 query")
        #expect(log.entries.last?.query == "3 query")
    }

    @Test func aSkippedPassSaysWhyInItsDetailAndOtherOutcomesRepeatTheirText() {
        #expect(
            SearchLog.Meaning.skipped(.shortQuery).detail
                == "skipped, the query is shorter than 3 characters")
        #expect(
            SearchLog.Meaning.skipped(.namesFilled).detail == "skipped, name search already filled the list")
        #expect(SearchLog.Meaning.unavailable.detail == "unavailable")
    }

    @Test func aFinishedPassLandsOnItsOwnQueryAndOnlyWhileItIsSearching() {
        var log = SearchLog()
        let tax = log.record(entry("tax", meaning: .searching))
        let notes = log.record(entry("notes", meaning: .searching))
        log.finish(tax, meaning: .ran(.init(count: 2, milliseconds: 9)))
        #expect(log.entries.map(\.meaning) == [.searching, .ran(.init(count: 2, milliseconds: 9))])
        log.finish(notes, meaning: .stopped)
        log.finish(notes, meaning: .off)
        #expect(log.entries.map(\.meaning) == [.stopped, .ran(.init(count: 2, milliseconds: 9))])
        let typed = log.record(entry("me", meaning: .searching))
        log.record(entry("men", meaning: .searching))
        log.finish(typed, meaning: .ran(.init(count: 1, milliseconds: 3)))
        #expect(log.entries.first?.query == "men" && log.entries.first?.meaning == .searching)
        log.finish(nil, meaning: .off)
        #expect(log.entries.first?.meaning == .searching)
    }

    @Test func typingOnOrBackOverTheNewestQueryReplacesIt() {
        var log = SearchLog()
        for query in ["me", "men", "mentoria", "Mentori"] { log.record(entry(query)) }
        log.record(entry("tax"))
        #expect(log.entries.map(\.query) == ["tax", "Mentori"])
    }

    @Test func aBlankQueryIsNotRecordedAndAQueryIsTrimmed() {
        var log = SearchLog()
        log.record(entry("   "))
        #expect(log.entries.isEmpty)
        log.record(entry("  tax  ", ms: 9))
        #expect(log.entries.map(\.query) == ["tax"])
        #expect(log.lastNameMilliseconds == 9)
    }

    @Test func eachPassReadsAsFilesAndMilliseconds() {
        #expect(SearchLog.Pass(count: 1, milliseconds: 3).text == "1 file · 3 ms")
        #expect(SearchLog.Pass(count: 5, milliseconds: 14).text == "5 files · 14 ms")
        #expect(SearchLog.Pass(count: 0, milliseconds: -2).milliseconds == 0)
        #expect(SearchLog.Meaning.off.text == "off")
        #expect(SearchLog.Meaning.unavailable.text == "unavailable")
        #expect(SearchLog.Meaning.skipped(.shortQuery).text == "skipped")
        #expect(SearchLog.Meaning.skipped(.namesFilled).text == "skipped")
        #expect(SearchLog.Meaning.indexing.text == "indexing")
        #expect(SearchLog.Meaning.searching.text == "searching…")
        #expect(SearchLog.Meaning.stopped.text == "stopped")
        #expect(SearchLog.Meaning.ran(.init(count: 3, milliseconds: 41)).text == "3 files · 41 ms")
    }

    @Test func aMeaningPassThatRanCountsOnlyTheRowsItAddedBelowTheNames() {
        let notes = SearchEntry(id: "notes", title: "notes.txt", subtitle: "~", kind: .file)
        let taxes = SearchEntry(id: "taxes", title: "2024 taxes.pdf", subtitle: "~", kind: .file)
        let result = MeaningResult(names: [notes], blended: [notes, taxes], milliseconds: 41)
        #expect(result.entries == [notes, taxes])
        #expect(result.meaning == .ran(.init(count: 1, milliseconds: 41)))
        #expect(SearchLog.milliseconds(.milliseconds(41) + .microseconds(900)) == 41)
        #expect(SearchLog.milliseconds(.seconds(2)) == 2000)
    }

    @Test func bothColumnsShareOneScaleThatFitsTheLongestPass() {
        let quick = SearchLog(entries: [
            entry("a", ms: 14), entry("b", ms: 4, meaning: .skipped(.namesFilled)),
        ])
        #expect(quick.barWidth(14) == 28)
        #expect(quick.barWidth(4) == 8)
        #expect(quick.barWidth(SearchLog.Meaning.skipped(.namesFilled).milliseconds) == 0)
        let slow = SearchLog(entries: [
            entry("tax", ms: 20, meaning: .ran(.init(count: 3, milliseconds: 160))),
            entry("trip", ms: 40, meaning: .indexing),
        ])
        #expect(slow.barWidth(160) == SearchLog.longestBar)
        #expect(slow.barWidth(20) == SearchLog.longestBar / 8)
        #expect(slow.barWidth(40) == 2 * slow.barWidth(20))
        #expect(SearchLog().barWidth(10) == 20)
    }
}

@Suite("Files text")
struct FilesTextTests {
    let home = "/Users/ana"

    @Test func countsGroupThousands() {
        #expect(FilesText.count(0) == "0")
        #expect(FilesText.count(999) == "999")
        #expect(FilesText.count(10_327) == "10,327")
        #expect(FilesText.count(1_234_567) == "1,234,567")
    }

    @Test func theScopeNamesHomeOrTheFolderCountAndTheBlockedFolders() {
        #expect(FilesText.scope(folders: [home], home: home, blocked: 0) == "files in ~")
        #expect(FilesText.scope(folders: [home], home: home, blocked: 4) == "files in ~ (4 folders blocked)")
        #expect(FilesText.scope(folders: [home], home: home, blocked: 1) == "files in ~ (1 folder blocked)")
        #expect(
            FilesText.scope(folders: [home + "/Code", "/Volumes/Work"], home: home, blocked: 0)
                == "files in 2 folders")
    }

    @Test func aPathInHomeShowsAsTilde() {
        #expect(FilesText.display(home + "/Code", home: home) == "~/Code")
        #expect(FilesText.display("/Volumes/Work", home: home) == "/Volumes/Work")
        #expect(FilesText.display(home + "ia/Code", home: home) == home + "ia/Code")
    }

    @Test func theModelLineSaysWhatTheMeaningModelNeedsOrDoes() {
        #expect(
            FilesText.model(.notDownloaded, size: "295.5 MB") == "Needs a 295.5 MB model, on this Mac only.")
        #expect(FilesText.model(.downloading(fraction: 0.37), size: "") == "Downloading… 37%")
        #expect(FilesText.model(.downloading(fraction: 1), size: "") == "Checking…")
        #expect(FilesText.model(.verifying, size: "") == "Checking…")
        #expect(FilesText.model(.ready, size: "") == "Model ready")
        #expect(FilesText.model(.failed("The download stopped."), size: "") == "The download stopped.")
    }

    @Test func theBannerNamesEachBlockedFolder() {
        let access = FolderAccess(denied: ["Desktop", "Documents", "Downloads", "iCloud Drive"])
        #expect(access.banner == "Ciel can't search Desktop, Documents, Downloads and iCloud Drive.")
        #expect(access.note == "No access to Desktop, Documents, Downloads and iCloud Drive")
        #expect(FolderAccess(denied: ["Downloads"]).banner == "Ciel can't search Downloads.")
        #expect(FolderAccess().banner == nil)
        #expect(FileAccessMode.fullDisk.allowHint == "Turn on Ciel in Full Disk Access, then come back.")
    }

    @Test func meaningStatsStayInsideTheirTotal() {
        let stats = MeaningStats(embedded: 12, total: 10, bytes: 3_145_728, pace: .gentle)
        #expect(stats.embedded == 10)
        #expect(stats.fraction == 1)
        #expect(stats.paceNote == nil)
        #expect(stats.sizeText == "3.0 MB on disk")
        #expect(stats.caption == "of 10 file names ready")
        let waiting = MeaningStats(embedded: 2, total: 8, pace: .gentle)
        #expect(waiting.paceNote == "Slower on battery")
        #expect(waiting.fraction == 0.25)
        #expect(waiting.sizeText == nil)
        #expect(MeaningStats(embedded: 2, total: 8).paceNote == nil)
        #expect(MeaningStats().caption == "file names ready")
        #expect(MeaningStats().fraction == 0)
    }

    @Test(arguments: [
        (true, false, ProcessInfo.ThermalState.nominal, MeaningPace.full),
        (true, false, .fair, .full),
        (false, false, .nominal, .gentle),
        (false, false, .fair, .gentle),
        (true, true, .nominal, .paused(.lowPower)),
        (false, true, .critical, .paused(.lowPower)),
        (true, false, .serious, .paused(.hot)),
        (false, false, .critical, .paused(.hot)),
    ])
    func meaningPaceFollowsPowerLowPowerModeAndHeat(
        onAC: Bool, lowPower: Bool, thermal: ProcessInfo.ThermalState, pace: MeaningPace
    ) {
        #expect(MeaningPace(onAC: onAC, lowPower: lowPower, thermal: thermal) == pace)
    }

    @Test func onBatteryMeaningRestsThreeTimesItsBatchAndAtLeastTwoSeconds() {
        #expect(MeaningPace.full.batch == 16 && MeaningPace.full.rest(after: .seconds(5)) == .zero)
        #expect(MeaningPace.gentle.batch == 8)
        #expect(MeaningPace.gentle.rest(after: .milliseconds(40)) == .seconds(2))
        #expect(MeaningPace.gentle.rest(after: .seconds(3)) == .seconds(9))
        #expect(MeaningPace.paused(.hot).batch == nil)
        #expect(MeaningPace.paused(.hot).note == "Paused while the Mac cools down")
        #expect(MeaningPace.paused(.lowPower).note == "Paused in Low Power Mode")
    }

    @Test func modelLifeSaysWhatWokeTheModelAndHowLongItTook() {
        #expect(ModelLife().text == "Model asleep" && ModelLife().detail == nil)
        #expect(ModelLife(phase: .warming, wake: .launcher).text == "Model warming up…")
        #expect(ModelLife(phase: .warming, wake: .launcher).detail == "Woke for the launcher")
        let ready = ModelLife(phase: .ready, wake: .embedding, readyIn: .milliseconds(812))
        #expect(ready.text == "Model ready")
        #expect(ready.detail == "Woke to read file names, ready in 812 ms")
        let slow = ModelLife(phase: .asleep, wake: .settings, readyIn: .milliseconds(1460))
        #expect(slow.detail == "Woke for Settings, ready in 1.5 s")
        #expect(
            ModelLife(wake: .search, readyIn: .milliseconds(90)).detail == "Woke for a search, ready in 90 ms"
        )
    }
}
