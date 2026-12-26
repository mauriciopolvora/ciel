#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
root="$PWD"
shard=1
shards=1
lanes=1
usage='Usage: bash scripts/mutants.sh [--shard <n>/<total>] [--lanes <count>]
With --shard, runs every mutant whose 0-based index modulo <total> is <n> - 1.
A mutant can name the tests that fail on it, after a second |. Those tests run first, and the whole suite runs only when they do not fail.
With --lanes, <count> checkouts test mutants at the same time. A test run leaves half of a 3 core runner idle, so 2 lanes test two mutants in about the time of one. Each lane after the first runs the unmutated suite while the others work. When that suite fails, the lanes were too much for the machine, and each mutant is tested again, one at a time.
'
while [[ $# -gt 0 ]]; do
    if [[ $# -ge 2 && "$1" == --shard && "$2" =~ ^([1-9][0-9]*)/([1-9][0-9]*)$ ]] && ((BASH_REMATCH[1] <= BASH_REMATCH[2])); then
        shard=${BASH_REMATCH[1]}
        shards=${BASH_REMATCH[2]}
    elif [[ $# -ge 2 && "$1" == --lanes && "$2" =~ ^[1-9]$ ]]; then
        lanes=$2
    else
        printf '%s' "$usage" >&2
        exit 64
    fi
    shift 2
done

mutants=(
    "M1|Rename a LauncherPlacement field|testPlacementInTheStoredFormatStillRestores"
    "M2|Change a WindowAction raw value|everyShippedEntryIDStillResolves shortcutsInTheStoredFormatStillLoad"
    "M3|Rename Shortcut.keyCode"
    "M4|Add a WindowAction case with only a title"
    "M5|Rename the settings utility id|everyShippedEntryIDStillResolves lateApplicationIconDoesNotReplaceUtilitySymbolInReusedCell"
    "M6|Reverse the Tab category cycle|tabCyclesAllAppsWindowsAndShiftTabReverses theAccessNoteAndOptionReturnStayBelowAnyNumberOfResults"
    "M7|Change the window engine success value|lateResponseFromOffscreenWindow discordInFrontOfAnActiveAppWithNoWindow"
    "M8|Change AppIdentity without Info.plist|checkScriptFlagsRunTheirCheckInTheChecksBundle checksRunInTheChecksBundle"
    "M9|Run a native check under any bundle identifier|checksRefuseEveryOtherIdentity"
    "M10|Launch the app on an unknown flag|unknownArgumentsNeverLaunchTheApp"
    "M11|Match FSEvents paths against uncanonicalized catalog roots|anIconOnlyChangeInvalidatesTheAppWithoutAnEntryChange eventsAtTheRealPathRefreshASymlinkedRoot"
    "M12|Bind window hotkeys under a renamed key|aShortcutSavedUnderAShippedKeyFiresItsCommand shortcutsInTheStoredFormatStillLoad"
    "M13|Save a shortcut that was never registered|aCancelReachesTheCancelHandler aClaimEndsWhenItsShortcutChangesBeforeTheRelease"
    "M14|Let a window command target Ciel itself|discordInFrontOfAnActiveAppWithNoWindow ownProcessIsNeverATarget"
    "M15|Read an unset toggle as off|togglesAreOnUntilTurnedOffUnderTheirShippedKeys"
    "M16|Yield to a visibility correction before the window responds|lateResponseFromOffscreenWindow"
    "M17|Wait 0.25 s before retrying an unchanged window|droppedWriteIsRetriedAfterTwoTenths"
    "M18|Retry from the original frame instead of the last observed one|retryRepairsAMoveTheAppMade"
    "M19|Shrink the frame tolerance to 2 points|matchWithinTolerance"
    "M20|Settle as constrained when the frame changed after the retry|frameChangedAfterRetryKeepsPolling"
    "M21|Deliver an icon load that was invalidated and requested again|invalidationRejectsInFlightImageAndStartsFreshLoad"
    "M22|Let an invalidated icon load keep its in-flight slot|invalidationRejectsInFlightImageAndStartsFreshLoad invalidatedRunningLoadsStillCountTowardPendingLimit"
    "M23|Accept a speech model download without checking its SHA-256|aFileOfTheRightSizeWithTheWrongDigestFailsOnLaunch aChecksumMismatchFailsAndKeepsNoFiles"
    "M24|Save a launcher shortcut that Spotlight still holds|choosingAgainDuringTheHoldReplacesTheCard theCardSaysTheShortcutIsFreeThenCloses"
    "M25|Read a Spotlight shortcut missing from the saved list as off|theCardSaysTheShortcutIsFreeThenCloses choosingAgainDuringTheHoldReplacesTheCard"
    "M26|Save a launcher shortcut from Settings that Spotlight still holds|choosingAgainDuringTheHoldReplacesTheCard theCardSaysTheShortcutIsFreeThenCloses"
    "M27|Report a downloading speech model as not downloaded|aPressWorksAsSoonAsTheDownloadEnds aPressBeforeTheModelIsReadySaysWhy"
    "M28|Drop the default dictation key while it waits for access|turningOnSpeechSavesRightCommandToWaitForAccess"
    "M29|Refuse a full screen window instead of taking it out of full screen|leaveFullScreenReportsTheExit"
    "M30|Let the selected row style recolor result icons|resultIconsDrawInTheirRowColorsSelectedOrNot"
    "M31|Open Keyboard settings without the Spotlight anchor|recordingAShortcutSpotlightHoldsKeepsTheOldOneUntilSpotlightLetsGo"
    "M32|Never show the Spotlight card under System Settings|theCardSaysTheShortcutIsFreeThenCloses choosingAgainDuringTheHoldReplacesTheCard"
    "M33|Match a pick only when its query equals the typed query|aPickRanksFirstForEveryStartOfTheQueryItWasPickedFor anExactTitleOutranksALearnedEntry"
    # WARNING: the tests that fail on M34 fail only under the load of the whole suite, and they pass when they run alone, so M34 names none.
    "M34|Count a test wait's budget in wall time instead of in its own polls"
    "M35|Read a string Info.plist flag as false|testInfoPlistShapes"
    "M36|Drop menu bar apps from search|testDiscovery testInfoPlistShapes"
    "M37|Skip the window list when an app has no focused or main window|unreadableWindowInList refusedAttributeReads"
    "M38|Give up on a busy app after one window read|lateLookupKeepsLayoutBudget stuckApplication"
    "M39|Take a minimized window from an app's window list|noUsableWindow electronWindowList"
    "M40|Show a file answer for a key the user has typed past|aStaleAnswerIsDropped"
    "M41|Move the selection to the first row when file rows arrive|aDroppedPickStaysUnselectedWhenTheMeaningAnswerFillsAnEmptyList aPickedMeaningRowThatTheRefreshDropsLeavesNoSelection"
    "M42|Hold the app rows until the file search answers|aDroppedPickStaysUnselectedWhenTheMeaningAnswerFillsAnEmptyList aPickedMeaningRowThatTheRefreshDropsLeavesNoSelection"
    "M43|Show No matches while the file search is still running|noMatchesNamesTheDeniedFolders theNoMatchesNoteStaysWhileTheNextKeyIsSearched"
    "M44|Target only the active app, so an active app with no window gives no target|busyAppInFrontOfDiscord finderDesktopIsNotAWindow"
    "M45|Take an app's focused element as its window when its role is not AXWindow|busyRoleReadOnFocusedWindow finderDesktopIsNotAWindow"
    "M46|Take an app's main or listed element as its window when its role is not AXWindow|finderDesktopIsNotAWindow"
    "M47|Take the main window when the focused window's role read is busy|busyRoleReadOnFocusedWindow"
    "M48|Search files while Search files is off|fileSearchRunsOnlyWhenOnUnderAllForTwoOrMoreCharacters noMatchesNamesFilesOnlyWhenAFileSearchRan"
    "M49|Walk the protected folders without Full Disk Access|aFolderInsideAnExclusionOrABlockedProtectedFolderIsNotWalked theStandardScopeIsHomeWithEveryProtectedFolderOnlyWithFullDiskAccess"
    "M50|Hide the note that a folder has no access|noMatchesNamesTheDeniedFolders theNoMatchesNoteStaysWhileTheNextKeyIsSearched"
    "M51|Forget the version after showing What's New, so it shows on every launch|aDowngradeShowsNothingAndKeepsTheNewestSeenVersion aVersionWithoutAnEntryShowsNothingAndIsRemembered"
    "M52|Let a walk that turning Search files off replaced run on|turningOffStopsTheWalkAndPublishesNothing"
    "M53|Index node_modules and the other build folders, so their files fill the rows|aCanceledSearchReturnsNothingFromAReadyIndex aRelaunchChecksAccessBeforeItShowsTheSavedNames"
    "M54|Say only apps and window commands under No matches after a file search ran|noMatchesNamesFilesOnlyWhenAFileSearchRan"
    "M55|Rank a learned pick below the matcher score, so the file the user picked drops|aLearnedPickBeatsAHigherScore aLearnedPickIsFoundOutsideTheTopMatches"
    "M56|Search the index for a file search that was canceled|aCanceledSearchReturnsNothingFromAReadyIndex"
    "M57|Index the inside of a folder that holds CACHEDIR.TAG|removingTheCacheTagBringsTheFolderBack theWalkListsWhatPeopleOpenAndSkipsTheRest"
    "M58|Index the contents of a package instead of the package as one entry|aPackageIsOneEntry theWalkListsWhatPeopleOpenAndSkipsTheRest"
    "M59|Replay saved events after the device UUID changed|catchUpReplaysOnlyAGapItCanTrust"
    "M60|Replay a gap of the maximum number of events or more|catchUpReplaysOnlyAGapItCanTrust"
    "M61|Remove the entries of a folder that the lister denied|aRecheckListsAFolderThatAccessOpenedLater aRelaunchChecksAccessBeforeItShowsTheSavedNames"
    "M62|Walk only one subtree when a must-scan event names a folder at or above a root|aSubdirectoryScanAtOrAboveARootAsksForAFullWalk"
    "M63|Save the event id of a batch that needs a full walk, so its gap is never replayed|aDroppedOrMovedStreamAsksForAFullWalk"
    "M64|Measure the length bonus of a stem prefix with the extension, so tsconfigs beats tsconfig.json|aFileGoesBeforeAFolderAtEqualScore aStemPrefixMeasuresItsLengthWithoutTheExtension"
    "M65|Put a folder before a file at equal score|aFolderNamedLikeTheQueryDoesNotBeatAFileWithThatStem fileQueryPutsTheWantedFileFirst"
    "M66|Give a folder named like the query the exact-name bonus of a file|aFolderNamedLikeTheQueryDoesNotBeatAFileWithThatStem fileQueryPutsTheWantedFileFirst"
    "M67|Score a typo at the first letter like a scattered subsequence|eachTopResultIsTheRecordedOneOrAnAcceptedChange aTypoAtTheFirstLetterFindsAFileAndAScatteredMatchDoesNot"
    "M68|Show No matches while the meaning search is still running|noMatchesWaitsForTheMeaningAnswer"
    "M69|Hide Searching files when the name pass ends while the meaning search still runs|aMeaningPassThatEndsDuringTheIndicatorHoldKeepsItsOutcomeAfterANewQuery noMatchesWaitsForTheMeaningAnswer"
    "M70|Select the first row of a meaning answer after a dropped pick emptied the list|aDroppedPickStaysUnselectedWhenTheMeaningAnswerFillsAnEmptyList"
    "M71|Hide the Files banner while a folder is blocked|missingAccessShowsTheBannerThatOpensTheSettingsOfTheMode theMeaningHelpStaysBelowItsButtonWhenTheBannerPushesTheCardDown"
    "M72|Make Allow Access in the launcher do nothing|theAccessNoteAndOptionReturnStayBelowAnyNumberOfResults anAccessNoteBesideResultsOffersAllowAccessWithReturnLeftToTheResult"
)

mutate() {
    case "$1" in
        M1) swap Sources/CielCore/LauncherPlacement.swift 's/\bhorizontal\b/horizontalFraction/g' ;;
        M2) swap Sources/CielCore/WindowAction.swift 's/case maximize, /case maximize = "maximise"\n    case /' ;;
        M3)
            swap Sources/Ciel/Shortcuts/HotKeys.swift 's/let keyCode: UInt32/let code: UInt32/' &&
                swap Sources/Ciel/Shortcuts/HotKeys.swift 's/keyName\(keyCode\)/keyName(code)/' &&
                swap Sources/Ciel/Shortcuts/HotKeys.swift 's/rawValue: keyCode\)/rawValue: code)/' &&
                swap Sources/Ciel/Shortcuts/HotKeys.swift 's/Shortcut\(keyCode:/Shortcut(code:/g' &&
                swap Sources/Ciel/Shortcuts/HotKeys.swift 's/shortcut\.keyCode/shortcut.code/g'
            ;;
        M4)
            swap Sources/CielCore/WindowAction.swift 's/bottomRight, minimize\n/bottomRight, minimize, leftThird\n/' &&
                swap Sources/CielCore/WindowAction.swift \
                    's/(case \.minimize: return "Minimize"\n)/$1        case .leftThird: return "Left Third"\n/'
            ;;
        M5) swap Sources/CielCore/Search.swift 's/case settings, rescan/case settings = "preferences", rescan/' ;;
        M6)
            swap Sources/Ciel/Launcher/LauncherView.swift \
                's/(insertTab\(_:\)\):\n\s+selectFilter\()filter == nil \? 1 : filter == \.application \? 2 : 0/${1}filter == nil ? 2 : filter == .application ? 0 : 1/' &&
                swap Sources/Ciel/Launcher/LauncherView.swift \
                    's/(insertBacktab\(_:\)\):\n\s+selectFilter\()filter == nil \? 2 : filter == \.application \? 0 : 1/${1}filter == nil ? 1 : filter == .application ? 2 : 0/'
            ;;
        M7) swap Sources/Ciel/Windows/WindowOperationEngine.swift 's/(\.positionLimited\s*\}\n\s+return )\.applied/$1.sizeLimited/' ;;
        M8) swap Sources/Ciel/App/AppIdentity.swift 's/"app\.mauriciopolvora\.ciel"/"app.mauriciopolvora.ciel-app"/' ;;
        M9)
            swap Sources/Ciel/Diagnostics/LaunchMode.swift \
                's/\n\s+guard bundleIdentifier == AppIdentity\.checksBundleIdentifier else \{\n[^\n]*\n\s+\}//'
            ;;
        M10) swap Sources/Ciel/Diagnostics/LaunchMode.swift 's/default: return nil/default: self = .app/' ;;
        M11)
            swap Sources/Ciel/Launcher/AppCatalog.swift \
                's/canonicalRoots = roots\.map \{ CatalogPaths\.canonical\(\$0\.path\) \}/canonicalRoots = roots.map(\\.path)/g'
            ;;
        M12) swap Sources/Ciel/Shortcuts/HotKeys.swift 's/case \.window\(let action\): action\.id/case .window(let action): "win." + action.rawValue/' ;;
        M13)
            swap Sources/Ciel/Shortcuts/HotKeys.swift \
                's/(registrations\[command\] != nil \{ return \}\n)\s+try register\(command, shortcut\)\n/$1/'
            ;;
        M14)
            swap Sources/Ciel/Windows/WindowController.swift \
                's/guard let pid, pid != ProcessInfo\.processInfo\.processIdentifier else/guard let pid else/'
            ;;
        M15) swap Sources/Ciel/App/Preferences.swift 's/defaults\.object\(forKey: key\) == nil \|\| //' ;;
        M16) swap Sources/CielCore/FrameSettle.swift 's/needsVisibilityCorrection, !isUnchanged, /needsVisibilityCorrection, /' ;;
        M17) swap Sources/CielCore/FrameSettle.swift 's/(unchangedRetryDelay: TimeInterval = )0\.2\n/${1}0.25\n/' ;;
        M18) swap Sources/Ciel/Windows/WindowOperationEngine.swift 's/try update\(window, from: settle\.last,/try update(window, from: original,/' ;;
        M19) swap Sources/CielCore/FrameSettle.swift 's/tolerance: CGFloat = 3/tolerance: CGFloat = 2/' ;;
        M20) swap Sources/CielCore/FrameSettle.swift 's/\n\s+guard Self\.matches\(last, retryFrame\) else \{ return \.keepPolling \}//' ;;
        M21) swap Sources/Ciel/Launcher/IconCache.swift 's/guard loads\[path\] === load else/guard loads[path] != nil else/' ;;
        M22)
            swap Sources/Ciel/Launcher/IconCache.swift \
                's/\n(\s+)loadsInFlight -= 1\n(\s+defer \{ startQueuedLoads\(\) \}\n\s+guard loads\[path\] === load else \{ return \}\n)/\n$2$1loadsInFlight -= 1\n/'
            ;;
        M23) swap Sources/Ciel/App/ModelStore.swift 's/return digest == model\.sha256/return !digest.isEmpty/' ;;
        M24) swap Sources/Ciel/Onboarding/SpotlightGuide.swift 's/if spotlight\.owns\(shortcut\) \{/if false {/' ;;
        M25)
            swap Sources/Ciel/Shortcuts/SpotlightShortcuts.swift \
                's/guard let entry = saved\[id\] as\? \[String: Any\] else \{ return shipped \}/guard let entry = saved[id] as? [String: Any] else { return nil }/'
            ;;
        M26)
            swap Sources/Ciel/Settings/SettingsController.swift \
                's/\n\s+launcher\.onRecord = \{ \[weak self\] shortcut in self\?\.spotlightGuide\.choose\(shortcut\) \}//'
            ;;
        M27)
            swap Sources/Ciel/Dictation/Dictation.swift \
                's/case \.downloading\(let fraction\): return \.downloading\(percent: Int\(fraction \* 100\)\)/case .downloading: return .notReady/'
            ;;
        M28)
            swap Sources/Ciel/Shortcuts/HotKeys.swift \
                's/do \{ try register\(command, shortcut\) \} catch HotKeyError\.needsAccess \{\}/try register(command, shortcut)/'
            ;;
        M29)
            swap Sources/Ciel/Windows/WindowOperationEngine.swift \
                's/= try leaveFullScreen\(window, check: budget\)\n/= try { () throws -> Bool in if try window.isFullScreen(timeout: budget.timeout()) { throw WindowError.fullScreen }; return false }()\n/'
            ;;
        M30)
            swap Sources/Ciel/Launcher/LauncherResults.swift \
                's/\n\s+override var interiorBackgroundStyle: NSView\.BackgroundStyle \{ \.normal \}//'
            ;;
        M31) swap Sources/Ciel/Shortcuts/SpotlightShortcuts.swift 's/\.extension\?Spotlight"/.extension"/' ;;
        M32) swap Sources/Ciel/Onboarding/SpotlightGuide.swift 's/\n\s+companion\.show\(\)//' ;;
        M33) swap Sources/CielCore/Search.swift 's/where pick\.query\.hasPrefix\(key\)/where pick.query == key/' ;;
        M34)
            swap Tests/CielAppTests/Support/WaitUntil.swift \
                's/for _ in 0\.\.<polls \{\n\s+if condition\(\) \{ return \}\n(\s+try await Task\.sleep\(for: \.milliseconds\(1\)\)\n)\s+\}\n\s+guard condition\(\) else \{ throw WaitTimedOut\(\) \}/let deadline = ContinuousClock.now.advanced(by: .milliseconds(polls))\n    while !condition() {\n        guard ContinuousClock.now < deadline else { throw WaitTimedOut() }\n$1    }/'
            ;;
        M35) swap Sources/CielCore/ApplicationScanner.swift 's/\n\s+case let string as String: \(string as NSString\)\.boolValue//' ;;
        M36) swap Sources/CielCore/ApplicationScanner.swift 's/\{ !isBackgroundOnly \|\| isMenuBarApp \}/{ !isBackgroundOnly \&\& !isMenuBarApp }/' ;;
        M37)
            swap Sources/Ciel/Windows/WindowOperationEngine.swift \
                's/\{ try app\.windows\(timeout: budget\.timeout\(\)\) \} \?\? \[\]/{ [any WindowAccess]() } ?? []/'
            ;;
        M38) swap Sources/Ciel/Windows/WindowOperationEngine.swift 's/try budget\.pause\(Self\.lookupRetryInterval\)/throw WindowError.timedOut/' ;;
        M39) swap Sources/Ciel/Windows/WindowOperationEngine.swift 's/\n\s+if try window\.isMinimized\(timeout: budget\.timeout\(\)\) \{ return nil \}//' ;;
        M40) swap Sources/Ciel/Launcher/LauncherState.swift 's/\n\s+guard fileSearch\.key == key else \{ return Change\(\) \}//' ;;
        M41) swap Sources/Ciel/Launcher/LauncherState.swift 's/var change = commit\(preserveSelection: true, update: update\)/var change = commit(preserveSelection: false, update: update)/' ;;
        M42) swap Sources/Ciel/Launcher/LauncherState.swift 's/results = apps \+ fileSearch\.rows/results = fileSearch.isSearching ? [] : apps + fileSearch.rows/' ;;
        M43) swap Sources/Ciel/Launcher/LauncherView.swift 's/let waiting = state\.fileSearch\.isSearching \|\| /let waiting = /' ;;
        M44) swap Sources/Ciel/Windows/WindowOperationEngine.swift 's/for owner in accessibility\.windowOwners\(\) \{/for owner in accessibility.windowOwners().prefix(0) {/' ;;
        M45) swap Sources/Ciel/Windows/WindowOperationEngine.swift 's/if try isWindow\(focused, budget: budget, busy: &roleBusy\) \{/if try isWindow(focused, budget: budget, busy: &roleBusy) || true {/' ;;
        M46) swap Sources/Ciel/Windows/WindowOperationEngine.swift 's/\n\s+if try !window\.isWindow\(timeout: budget\.timeout\(\)\) \{ return nil \}//' ;;
        M47) swap Sources/Ciel/Windows/WindowOperationEngine.swift 's/\n\s+if roleBusy \{ throw LookupBusy\(\) \}//' ;;
        M48) swap Sources/CielCore/FileMatch.swift 's/enabled && filter == nil/filter == nil/' ;;
        M49) swap Sources/CielCore/FileSettings.swift 's/return fullDiskAllowed \? Set\(protected\) : \[\]/return Set(protected)/' ;;
        M50) swap Sources/Ciel/Launcher/LauncherView.swift 's/where files\.isEmpty && state\.meaning\.isEmpty: folderAccess\(\)\.note/where files.isEmpty && state.meaning.isEmpty: nil/' ;;
        M51) swap Sources/CielCore/WhatsNew.swift 's/remember = running/remember = lastSeen/' ;;
        M52) swap Sources/Ciel/Launcher/FileIndexStore.swift 's/\n\s+walking\?\.cancel\(\)//' ;;
        M53) swap Sources/CielCore/FileScope.swift 's/\n\s+if Self\.skippedFolders\.contains\(item\.name\) \{ return \.skip \}//' ;;
        M54) swap Sources/Ciel/Launcher/LauncherView.swift 's/let kinds = state\.fileSearch == \.off \?/let kinds = true ?/' ;;
        M55)
            swap Sources/CielCore/FileIndex.swift \
                's/(\n\s+if one\.learned != other\.learned \{[^\n]*\})(\n\s+if one\.score != other\.score \{[^\n]*\})/$2$1/'
            ;;
        M56)
            swap Sources/Ciel/Launcher/FileIndexStore.swift 's/\n\s+guard !Task\.isCancelled else \{ return \[\] \}//' &&
                swap Sources/Ciel/Launcher/FileIndexStore.swift 's/\n\s+search\.cancel\(\)//'
            ;;
        M57) swap Sources/CielCore/FileIndex.swift 's/items\.contains\(where: \{ \$0\.name == FileRules\.cacheTag \}\)/false/' ;;
        M58) swap Sources/CielCore/FileScope.swift 's/return Self\.isPackage\(item\.name\) \? \.package : \.folder/return .folder/' ;;
        M59) swap Sources/CielCore/FileEvents.swift 's/guard savedUUID == currentUUID else/guard !savedUUID.isEmpty else/' ;;
        M60) swap Sources/CielCore/FileEvents.swift 's/currentEventID - saved\.lastEventID < maximumGap/currentEventID - saved.lastEventID <= maximumGap/' ;;
        M61) swap Sources/CielCore/FileIndex.swift 's/case \.failure\(\.missing\):/case .failure(.missing), .failure(.denied):/' ;;
        M62) swap Sources/CielCore/FileIndex.swift 's/if covers \{ return \.fullWalk/if false, covers { return .fullWalk/' ;;
        M63)
            swap Sources/CielCore/FileIndex.swift \
                's/(\n(\s+)return \.fullWalk\(reason: Self\.reason\(event\.flags\)\))/\n$2lastEventID = events.map(\\.id).max() ?? lastEventID$1/'
            ;;
        M64) swap Sources/CielCore/NameMatch.swift 's/\(end <= stem \? stem : name\) - count/name - count/' ;;
        M65) swap Sources/CielCore/FileIndex.swift 's/if one\.file != other\.file \{ return one\.file \}/if one.file != other.file { return other.file }/' ;;
        M66) swap Sources/CielCore/NameMatch.swift 's/Tier\.exact \+ \(file \? Tier\.fileName : 0\)/Tier.exact + Tier.fileName/' ;;
        M67) swap Sources/CielCore/NameMatch.swift 's/return Tier\.anchoredTypo \+/return Tier.subsequence +/' ;;
        M68) swap Sources/Ciel/Launcher/LauncherView.swift 's/ \|\| state\.meaningPending\n/\n/' ;;
        M69) swap Sources/Ciel/Launcher/LauncherView.swift 's/if !state\.meaningPending \{ stopIndicator\(\) \}/stopIndicator()/' ;;
        M70) swap Sources/Ciel/Launcher/LauncherState.swift 's/ \|\| keepsNoSelection\)/)/' ;;
        M71) swap Sources/Ciel/Settings/FilesPane.swift 's/let shows = text != nil/let shows = false/' ;;
        M72) swap Sources/Ciel/Launcher/LauncherView.swift 's/func allowAccess\(\) \{ onAllowAccess\?\(\) \}/func allowAccess() {}/' ;;
    esac
}

swap() {
    local file="$work/$1"
    if ! perl -0777 -ne "exit((${2}) ? 0 : 3)" "$file"; then
        printf '%s no longer applies to %s. Update its pattern in scripts/mutants.sh so it matches the code that it targets.\n' "$id" "$1" >&2
        return 1
    fi
    perl -0777 -i -pe "$2" "$file"
    touched+=("$1")
}

run_tests() {
    (cd "$work" && bash scripts/test.sh "${@:2}") >"$1" 2>&1
}

classify() {
    local name="$1" status=0
    if ! rm -f "$logs/$name.log" || ! : >"$logs/$name.log"; then
        echo "NOT TESTED: .build/mutants/$name.log could not be opened fresh, so the run did not start"
        return 1
    fi
    run_tests "$logs/$name.log" "${@:2}" || status=$?
    bash "$root/scripts/mutant-result.sh" "$name" "$logs/$name.log" "$work" "$status"
}

clean() {
    if ! (cd "$work" && swift package clean) >"$logs/$1.clean.log" 2>&1; then
        echo "NOT TESTED: \`swift package clean\` failed, so no clean build ran. See .build/mutants/$1.clean.log"
        return 1
    fi
}

filter() {
    printf '(^|[./])(%s)\\(' "${1// /|}"
}

test_mutant() {
    local result control code=0 stale=""
    # WARNING: the whole suite takes about 10 s on a runner and a mutant needs one failed test, so the tests that the mutant names run first. Any other result of that run proves nothing here, and the whole suite decides.
    if [[ -n "$guards" ]]; then
        result="$(classify "$id.named" --filter "$(filter "$guards")")" || code=$?
        case "$code" in
            0) echo "$result" && return ;;
            3) stale=", by the whole suite, because the tests that $id names ($guards) passed: name the tests that fail on it in scripts/mutants.sh" ;;
        esac
        [[ "$result" != *"no test passed"* ]] || stale=", by the whole suite, because no test has a name that $id names ($guards): name the tests that fail on it in scripts/mutants.sh"
        code=0
    fi
    result="$(classify "$id")" || code=$?
    case "$code" in
        0) echo "$result$stale" && return ;;
        3) echo "$result" && return 1 ;;
    esac
    # WARNING: an incremental build that recompiles SettingsController.swift and OnboardingController.swift can fail to link PreferencesController.announce, which a clean build links.
    if ! mv "$logs/$id.log" "$logs/$id.incremental.log"; then
        echo "NOT TESTED: \`mv\` of .build/mutants/$id.log failed, so no clean build ran"
        return 1
    fi
    clean "$id" || return 1
    code=0
    result="$(classify "$id")" || code=$?
    case "$code" in
        0) echo "$result, after a clean build" && return ;;
        2) ;;
        *) echo "$result, after a clean build" && return 1 ;;
    esac
    for file in ${touched[@]+"${touched[@]}"}; do cp "$root/$file" "$work/$file"; done
    clean "$id.control" || return 1
    code=0
    control="$(classify "$id.control")" || code=$?
    if ((code != 3)); then
        echo "NOT TESTED: $result, but the control build without the mutant did not pass: $control"
        return 1
    fi
    echo "caught: $result, confirmed by a clean build and a passing control build without the mutant"
}

works=()
pids=()
state=""
# WARNING: a lane is a background job, which ignores Control-C, and a kill of the lane leaves its swift test running. So each lane leads its own process group (set -m), and stop kills each group.
stop() {
    for pid in ${pids[@]+"${pids[@]}"}; do kill -- "-$pid" 2>/dev/null || true; done
    rm -rf ${works[@]+"${works[@]}"} ${state:+"$state"}
}
trap stop EXIT
for ((lane = 1; lane <= lanes; lane++)); do
    work="$(mktemp -d "${TMPDIR:-/tmp}/ciel-mutants.XXXXXX")"
    works+=("$(cd "$work" && pwd -P)")
done
state="$(mktemp -d "${TMPDIR:-/tmp}/ciel-mutants-state.XXXXXX")"
mkdir "$state/claimed" "$state/failed" "$state/tested"
logs="$root/.build/mutants"
mkdir -p "$logs"

work="${works[0]}"
rsync -a --exclude /.build --exclude /dist --exclude /.git "$root/" "$work/"
id=baseline
code=0
baseline="$(classify baseline)" || code=$?
if ((code != 3)); then
    printf 'The unmutated suite must pass with at least one test before a mutant runs. Make bash scripts/test.sh pass first. %s\n' "$baseline" >&2
    exit 1
fi

named=""
for index in "${!mutants[@]}"; do
    ((index % shards == shard - 1)) || continue
    entry="${mutants[index]#*|}"
    [[ "$entry" != *"|"* ]] || named+="${named:+ }${entry#*|}"
done
# WARNING: a test can pass in the whole suite and fail when it runs alone, and each mutant that names it would then count as caught, so the named tests also run alone before a mutant runs.
if [[ -n "$named" ]]; then
    code=0
    baseline="$(classify baseline.named --filter "$(filter "$named")")" || code=$?
    if ((code != 3)) && [[ "$baseline" != *"no test passed"* ]]; then
        printf 'The tests that the mutants name must pass without a mutant when only they run. Fix the test that fails alone, or take its name out of scripts/mutants.sh. %s\n' "$baseline" >&2
        exit 1
    fi
fi

# WARNING: a lane is a subshell, so it counts a failure as a file in $state/failed and a printed row as a file in $state/tested. Each lane takes the next mutant that no lane has claimed. A file made with noclobber claims it, because only one such write of a path succeeds.
run_lane() {
    local lane="$1" index entry mistake guards result code=0
    work="${works[lane - 1]}"
    if ((lane > 1)); then
        rsync -a --exclude /.build --exclude /dist --exclude /.git "$root/" "$work/"
        id="baseline.lane$lane"
        result="$(classify "$id")" || code=$?
        if ((code != 3)); then
            printf 'lane %s: %s\n' "$lane" "$result" >"$state/load"
            return
        fi
    fi
    for index in "${!mutants[@]}"; do
        ((index % shards == shard - 1)) || continue
        [[ ! -e "$state/load" ]] || return 0
        (set -C && : >"$state/claimed/$index") 2>/dev/null || continue
        entry="${mutants[index]}"
        id="${entry%%|*}"
        mistake="${entry#*|}"
        guards=""
        if [[ "$mistake" == *"|"* ]]; then
            guards="${mistake#*|}"
            mistake="${mistake%%|*}"
        fi
        touched=()
        if ! mutate "$id"; then
            result="FAILED TO APPLY"
            : >"$state/failed/$id"
        elif ! result="$(test_mutant)"; then
            : >"$state/failed/$id"
        fi
        for file in ${touched[@]+"${touched[@]}"}; do cp "$root/$file" "$work/$file"; done
        printf '| %s | %s | %s |\n' "$id" "$mistake" "$result"
        : >"$state/tested/$id"
    done
}

printf '| Mutant | Mistake | Result |\n| --- | --- | --- |\n'
expected=0
for index in "${!mutants[@]}"; do
    ((index % shards != shard - 1)) || expected=$((expected + 1))
done
run_lanes() {
    local count="$1" lane pid
    set -m
    for ((lane = 1; lane <= count; lane++)); do
        run_lane "$lane" </dev/null &
        pids+=($!)
    done
    set +m
    crashed=0
    for pid in "${pids[@]}"; do wait "$pid" || crashed=1; done
    pids=()
}
run_lanes "$lanes"

# WARNING: two suites at once run at about half the speed, and a test that waits a fixed time for background work can then time out (four tests of ModelStoreTests, run 52005112953). A failed job for that blocks a pull request that did not cause it, so the mutants are tested again in one lane, where the suite ran alone and passed.
if [[ -e "$state/load" ]] && ((crashed == 0)); then
    printf 'The unmutated suite passed alone, then did not pass in a second lane while the lanes ran at once (%s). A test that fails under load makes a mutant look caught, so no result above counts, and each mutant is tested again, one at a time. The test that failed waits too short a time on a busy machine. Its log is .build/mutants/baseline.lane<n>.log.\n' "$(cat "$state/load")" >&2
    rm -rf "$state/claimed" "$state/failed" "$state/tested" "$state/load"
    mkdir "$state/claimed" "$state/failed" "$state/tested"
    printf '| Mutant | Mistake | Result |\n| --- | --- | --- |\n'
    run_lanes 1
fi
if ((crashed != 0)); then
    printf 'A lane of scripts/mutants.sh stopped before it tested each of its mutants. Read the error above.\n' >&2
    exit 1
fi
# WARNING: a claim can fail for another reason than a lane that has the mutant, such as a full disk, and then no lane tests it.
tested="$(find "$state/tested" -type f | wc -l | tr -d ' ')"
if ((tested != expected)); then
    printf 'Only %d of the %d mutants of this run were tested, so the run proves nothing for the others. Read the error above, and check that %s can be written.\n' "$tested" "$expected" "$state" >&2
    exit 1
fi
failures="$(find "$state/failed" -type f | wc -l | tr -d ' ')"
if ((failures > 0)); then
    printf '%d mutant(s) survived, failed to apply or were not tested. For SURVIVED, add or fix a test that fails on that mistake. For FAILED TO APPLY, update its pattern in scripts/mutants.sh. For NOT TESTED, read its log and make the run reach the tests. Logs are in .build/mutants.\n' "$failures" >&2
    exit 1
fi
