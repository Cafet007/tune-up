import XCTest

/// End-to-end UI tests: drive the real app on a simulator. They need network access
/// (search and streaming go to YouTube), so they're slower than unit tests.
final class TuneUpUITests: XCTestCase {
    private var app: XCUIApplication!
    private let query = "daft punk one more time"

    override func setUp() {
        continueAfterFailure = false
        app = XCUIApplication()
    }

    // MARK: - Helpers

    /// Launches straight into Now Playing with a song from `query` playing.
    private func launchPlaying() {
        app.launchEnvironment["TUNEUP_AUTOPLAY_QUERY"] = query
        app.launchEnvironment["TUNEUP_OPEN_PLAYER"] = "1"
        app.launch()
        XCTAssertTrue(playPause.waitForExistence(timeout: 40))
        waitUntil(timeout: 40, "playback never started") { playPause.label == "Pause" }
        let slider = app.sliders["scrubber"]
        XCTAssertTrue(slider.waitForExistence(timeout: 10))
        waitUntil(timeout: 20, "duration never became known") { slider.isEnabled }
    }

    private func waitUntil(timeout: TimeInterval, _ message: String, _ condition: () -> Bool) {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition() {
            if Date() > deadline { XCTFail(message); return }
            RunLoop.current.run(until: Date().addingTimeInterval(0.25))
        }
    }

    /// "1:23", "-1:23" or "1:02:03" → seconds.
    private func seconds(_ text: String) -> Double {
        text.trimmingCharacters(in: CharacterSet(charactersIn: "-"))
            .split(separator: ":")
            .compactMap { Double($0) }
            .reduce(0) { $0 * 60 + $1 }
    }

    private var elapsed: Double { seconds(app.staticTexts["elapsedTime"].label) }
    private var remaining: Double { seconds(app.staticTexts["remainingTime"].label) }
    private var title: String { app.staticTexts["nowPlayingTitle"].label }
    /// Now Playing's own buttons (the mini player underneath has a Pause and a Next too).
    private var playPause: XCUIElement { app.buttons["playPause"] }

    /// A menu item by title, excluding the ♥ button (also labelled "Like").
    private func menuItem(_ label: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label == %@ AND identifier != 'likeButton'", label)).firstMatch
    }

    private func pause(_ seconds: TimeInterval) {
        RunLoop.current.run(until: Date().addingTimeInterval(seconds))
    }

    // MARK: - Tests

    func testTypingSearchPlaysSongAndOpensPlayer() {
        app.launch()
        let field = app.searchFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 15))
        field.tap()
        field.typeText(query + "\n")
        let firstRow = app.cells.firstMatch
        XCTAssertTrue(firstRow.waitForExistence(timeout: 25), "no search results")
        // Tap the title side; the trailing edge holds the download button.
        firstRow.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.5)).tap()
        let mini = app.buttons["miniPlayer"]
        XCTAssertTrue(mini.waitForExistence(timeout: 10), "mini player didn't appear")
        mini.tap()
        XCTAssertTrue(app.sliders["scrubber"].waitForExistence(timeout: 10), "Now Playing didn't open")
        XCTAssertTrue(app.buttons["Pause"].waitForExistence(timeout: 40), "playback never started")
    }

    func testScrubberSeeksOnFirstDragAndStays() {
        launchPlaying()
        pause(2)
        app.sliders["scrubber"].adjust(toNormalizedSliderPosition: 0.5)
        pause(1.5)
        let total = elapsed + remaining
        let afterSeek = elapsed
        // adjust(toNormalizedSliderPosition:) itself lands anywhere in ~0.42–0.59 (the thumb
        // moves while playing), so only check that the seek reached the middle of the song.
        XCTAssertEqual(afterSeek / total, 0.5, accuracy: 0.12, "seek didn't land mid-song (\(afterSeek)/\(total))")
        pause(3)
        // Playing on from the seek point: not snapped back, not frozen (a stuck drag value
        // used to hold the displayed time), not jumped elsewhere.
        let later = elapsed
        XCTAssertGreaterThan(later, afterSeek + 1, "displayed position froze or snapped back after seeking")
        XCTAssertLessThan(later, afterSeek + 10, "position jumped after seeking")
    }

    /// A real finger rarely lands on the slider's small thumb: a drag that starts elsewhere
    /// on the bar (here, from 25 % to 70 %) must still seek on the first try.
    private func dragScrubberOffThumb(from start: CGFloat = 0.25, to end: CGFloat = 0.7) {
        let slider = app.sliders["scrubber"]
        let from = slider.coordinate(withNormalizedOffset: CGVector(dx: start, dy: 0.5))
        let to = slider.coordinate(withNormalizedOffset: CGVector(dx: end, dy: 0.5))
        from.press(forDuration: 0.05, thenDragTo: to)
    }

    func testScrubberDragStartingOffThumbSeeksFirstTime() {
        launchPlaying()
        pause(2)
        XCTAssertLessThan(elapsed / (elapsed + remaining), 0.1)
        dragScrubberOffThumb()
        pause(1.5)
        let total = elapsed + remaining
        let afterSeek = elapsed
        XCTAssertEqual(afterSeek / total, 0.7, accuracy: 0.06, "first drag didn't seek (\(afterSeek)/\(total))")
        pause(3)
        XCTAssertGreaterThan(elapsed, afterSeek + 1, "snapped back or froze after the drag")
        XCTAssertLessThan(elapsed, afterSeek + 10)
    }

    /// Same on the iframe fallback, whose seeks take a moment to land: no snapping back.
    func testScrubberDragOnIframeFallbackStays() {
        app.launchEnvironment["TUNEUP_FORCE_IFRAME"] = "1"
        launchPlaying()
        pause(2)
        dragScrubberOffThumb(to: 0.6)
        let total = elapsed + remaining
        for _ in 0..<8 {
            pause(0.5)
            XCTAssertEqual(elapsed / total, 0.6, accuracy: 0.08, "position snapped back after seeking (\(elapsed)/\(total))")
        }
        waitUntil(timeout: 20, "iframe stopped playing after seek") { playPause.label == "Pause" }
        let t = elapsed
        pause(3)
        XCTAssertGreaterThan(elapsed, t + 1, "iframe not playing on from the new spot")
    }

    func testSkipForwardAndBack() {
        launchPlaying()
        pause(2)
        let before = elapsed
        app.buttons["Forward 15 seconds"].tap()
        pause(1.5)
        XCTAssertGreaterThanOrEqual(elapsed, before + 13, "forward 15 s didn't skip")
        let mid = elapsed
        app.buttons["Back 15 seconds"].tap()
        pause(1.5)
        XCTAssertLessThanOrEqual(elapsed, mid - 12, "back 15 s didn't skip")
    }

    func testPlayPauseToggles() {
        launchPlaying()
        playPause.tap()
        waitUntil(timeout: 5, "didn't pause") { playPause.label == "Play" }
        let pausedAt = elapsed
        pause(3)
        XCTAssertEqual(elapsed, pausedAt, accuracy: 1, "time kept moving while paused")
        playPause.tap()
        waitUntil(timeout: 10, "didn't resume") { playPause.label == "Pause" }
        pause(3)
        XCTAssertGreaterThan(elapsed, pausedAt + 1, "time didn't move after resuming")
    }

    func testNextThenPreviousReturnsToFirstSong() {
        launchPlaying()
        let first = title
        app.buttons["nextTrack"].tap()
        waitUntil(timeout: 10, "Next didn't change the song") { title != first }
        // Within 3 s of the start, Previous goes to the previous song (not a restart).
        app.buttons["previousTrack"].tap()
        waitUntil(timeout: 10, "Previous didn't return to the first song") { title == first }
    }

    func testShuffleAndRepeatCycle() {
        launchPlaying()
        app.buttons["Shuffle off"].tap()
        XCTAssertTrue(app.buttons["Shuffle on"].waitForExistence(timeout: 3))
        app.buttons["Shuffle on"].tap()
        XCTAssertTrue(app.buttons["Shuffle off"].waitForExistence(timeout: 3))

        for label in ["Repeat off", "Repeat all", "Repeat one"] {
            app.buttons[label].tap()
        }
        XCTAssertTrue(app.buttons["Repeat off"].waitForExistence(timeout: 3), "repeat didn't cycle back to off")
    }

    func testSleepTimerSetAndCancel() {
        launchPlaying()
        app.buttons["Sleep timer"].tap()
        let option = app.buttons["15 minutes"]
        XCTAssertTrue(option.waitForExistence(timeout: 3))
        // The menu must stay open and usable while the song plays (it used to blink).
        pause(2)
        XCTAssertTrue(option.isHittable, "sleep menu closed or redrew while open")
        option.tap()
        XCTAssertTrue(app.buttons["Sleep timer on"].waitForExistence(timeout: 3))
        app.buttons["Sleep timer on"].tap()
        app.buttons["Turn Off Timer"].tap()
        XCTAssertTrue(app.buttons["Sleep timer"].waitForExistence(timeout: 3))
    }

    func testSleepTimerEndOfSongPausesWithRepeatOne() {
        launchPlaying()
        let song = title
        for label in ["Repeat off", "Repeat all"] { app.buttons[label].tap() }
        XCTAssertTrue(app.buttons["Repeat one"].waitForExistence(timeout: 3))
        app.buttons["Sleep timer"].tap()
        app.buttons["End of Song"].tap()
        XCTAssertTrue(app.buttons["Sleep timer on"].waitForExistence(timeout: 3))
        app.sliders["scrubber"].adjust(toNormalizedSliderPosition: 0.98)
        // "Play" also shows while buffering after the scrub, so wait for the rewind too:
        // paused at the start of the same song (repeat-one didn't replay it), timer cleared.
        waitUntil(timeout: 30, "End of Song didn't pause at the start") {
            playPause.label == "Play" && elapsed < 2
        }
        XCTAssertEqual(title, song)
        let timerOff = app.buttons.matching(NSPredicate(format: "label == 'Sleep timer'")).firstMatch
        XCTAssertTrue(timerOff.waitForExistence(timeout: 3), "End of Song timer still on after firing")
        let stoppedAt = elapsed
        pause(3)
        XCTAssertEqual(elapsed, stoppedAt, accuracy: 1, "song kept playing after the sleep timer")
        XCTAssertEqual(playPause.label, "Play")
    }

    func testMoreMenuLikeLabelUpdates() {
        launchPlaying()
        app.buttons["More"].tap()
        let wasLiked = menuItem("Remove from Liked").waitForExistence(timeout: 3)
        menuItem(wasLiked ? "Remove from Liked" : "Like").tap()
        app.buttons["More"].tap()
        let expected = wasLiked ? "Like" : "Remove from Liked"
        XCTAssertTrue(menuItem(expected).waitForExistence(timeout: 3), "menu label didn't update after liking")
        menuItem(expected).tap() // restore original state
    }

    func testQueueSheetRemoveSong() {
        launchPlaying()
        app.buttons["Up Next"].tap()
        XCTAssertTrue(app.navigationBars["Queue"].waitForExistence(timeout: 5))
        // Scope to the sheet's list (the Search list behind it has rows too). Up Next songs
        // are buttons; headers and the Now Playing row are not.
        let list = app.collectionViews["queueList"]
        let songs = list.buttons
        waitUntil(timeout: 5, "queue too short") { songs.count >= 3 }
        // The list is lazy: a removed row is replaced by one scrolling into view, so the
        // rendered row count doesn't change. Check that the rows below moved up instead.
        let second = songs.element(boundBy: 1).label
        let third = songs.element(boundBy: 2).label
        songs.element(boundBy: 0).swipeLeft()
        let delete = list.buttons["Delete"]
        XCTAssertTrue(delete.waitForExistence(timeout: 3), "no Delete swipe action")
        delete.tap()
        waitUntil(timeout: 5, "swipe-to-delete didn't remove the song") {
            songs.element(boundBy: 0).label == second && songs.element(boundBy: 1).label == third
        }
        XCTAssertFalse(delete.exists, "Delete action still showing after removing the row")
    }

    func testQueueSheetMoveSong() {
        launchPlaying()
        app.buttons["Up Next"].tap()
        XCTAssertTrue(app.navigationBars["Queue"].waitForExistence(timeout: 5))
        let list = app.collectionViews["queueList"]
        let songs = list.buttons
        waitUntil(timeout: 5, "queue too short") { songs.count >= 3 }
        let first = songs.element(boundBy: 0).label
        let second = songs.element(boundBy: 1).label
        app.buttons["Edit"].tap()
        // In edit mode each row gets a drag handle (an image labelled "drag").
        let handles = list.images.matching(NSPredicate(format: "label == 'drag'"))
        waitUntil(timeout: 5, "no reorder handles") { handles.count >= 2 }
        let from = handles.element(boundBy: 0).coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        let to = handles.element(boundBy: 1).coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 1.2))
        from.press(forDuration: 0.6, thenDragTo: to)
        app.buttons["Done"].tap()
        waitUntil(timeout: 5, "drag didn't reorder Up Next") {
            songs.element(boundBy: 0).label == second && songs.element(boundBy: 1).label == first
        }
    }

    /// Plays the autoplay song, then skips to the next one from the mini player, so Recent
    /// holds [second, first] on top. Returns the Library list on the Recent section.
    private func openRecentAfterTwoPlays() -> XCUIElement {
        app.launchEnvironment["TUNEUP_AUTOPLAY_QUERY"] = query
        app.launch()
        let mini = app.buttons["miniPlayer"]
        XCTAssertTrue(mini.waitForExistence(timeout: 40))
        let firstLabel = mini.label
        app.buttons["Next"].firstMatch.tap()
        waitUntil(timeout: 10, "Next didn't change the song") { mini.label != firstLabel }
        app.buttons["Library"].firstMatch.tap()
        app.buttons["Recent"].tap()
        let list = app.collectionViews["libraryList"]
        XCTAssertTrue(list.waitForExistence(timeout: 5))
        return list
    }

    private func snapshot(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    private func rowTitle(_ list: XCUIElement, _ index: Int) -> String {
        list.cells.element(boundBy: index).staticTexts.firstMatch.label
    }

    func testRecentKeepsOrderWhilePlayingFromIt() {
        let list = openRecentAfterTwoPlays()
        waitUntil(timeout: 5, "history too short") { list.cells.count >= 2 }
        let top = rowTitle(list, 0)
        let second = rowTitle(list, 1)
        list.cells.element(boundBy: 1).coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.5)).tap()
        waitUntil(timeout: 10, "tapping a Recent song didn't play it") {
            app.buttons["miniPlayer"].label.contains(second)
        }
        pause(1)
        XCTAssertEqual(rowTitle(list, 0), top, "Recent reordered while in use")
        XCTAssertEqual(rowTitle(list, 1), second, "Recent reordered while in use")
        // Reopening the tab shows the up-to-date history.
        app.buttons["Search"].firstMatch.tap()
        app.buttons["Library"].firstMatch.tap()
        waitUntil(timeout: 5, "Recent didn't refresh on reopening") { rowTitle(list, 0) == second }
    }

    /// Play starts the list from the top, in order, and turns shuffle mode off.
    func testLibraryPlayStartsFromTopInOrder() {
        let list = openRecentAfterTwoPlays()
        waitUntil(timeout: 5, "history too short") { list.cells.count >= 2 }
        let top = rowTitle(list, 0)
        app.buttons["libraryShuffle"].tap()
        pause(1)
        snapshot("library-controls")
        app.buttons["libraryPlay"].tap()
        waitUntil(timeout: 10, "Play didn't start the first song") { app.buttons["miniPlayer"].label.contains(top) }
        app.buttons["miniPlayer"].tap()
        XCTAssertTrue(app.buttons["Shuffle off"].waitForExistence(timeout: 10), "Play left shuffle mode on")
    }

    /// Downloads has the same controls and the song menu.
    func testDownloadsControls() {
        app.launchEnvironment["TUNEUP_AUTOPLAY_QUERY"] = query
        app.launchEnvironment["TUNEUP_AUTODOWNLOAD"] = "1"
        app.launch()
        XCTAssertTrue(app.buttons["miniPlayer"].waitForExistence(timeout: 90), "download didn't finish")
        app.buttons["Library"].firstMatch.tap()
        app.buttons["Downloads"].tap()
        for id in ["libraryPlay", "libraryShuffle", "libraryMore"] {
            XCTAssertTrue(app.buttons[id].waitForExistence(timeout: 5), "\(id) missing in Downloads")
        }
        app.buttons["libraryMore"].tap()
        XCTAssertTrue(app.buttons["Play Next"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.buttons["Add to Queue"].exists)
        snapshot("downloads-menu")
    }

    /// Songs added one by one from the queue play next, in the order they were tapped.
    func testQueueAddSongsAndNext() {
        launchPlaying()
        let first = title
        app.buttons["Up Next"].tap()
        XCTAssertTrue(app.navigationBars["Queue"].waitForExistence(timeout: 5))
        snapshot("queue-controls")
        app.buttons["addSongs"].tap()
        let field = app.navigationBars["Add Songs"].searchFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5), "no search field in Add Songs")
        snapshot("add-songs")
        field.tap()
        field.typeText("queen bohemian rhapsody\n")
        let list = app.collectionViews["addSongsList"]
        waitUntil(timeout: 25, "no YouTube results") { list.cells.count >= 3 }
        let a = list.cells.element(boundBy: 1)
        let b = list.cells.element(boundBy: 2)
        let titles = [a, b].map { $0.staticTexts.firstMatch.label }
        a.tap()
        b.tap()
        pause(1)
        snapshot("add-songs-results")
        // Leave search first: its field covers Done.
        app.buttons.matching(NSPredicate(format: "label ==[c] 'Close' OR label ==[c] 'Cancel'")).allElementsBoundByIndex
            .last { $0.isHittable }?.tap()
        app.buttons["Done"].firstMatch.tap()
        let songs = app.collectionViews["queueList"].buttons
        waitUntil(timeout: 5, "added songs aren't next, in order") {
            songs.count >= 2 && songs.element(boundBy: 0).label.contains(titles[0])
                && songs.element(boundBy: 1).label.contains(titles[1])
        }
        snapshot("queue-after-add")
        app.buttons["queueNext"].tap()
        closeQueue()
        waitUntil(timeout: 15, "Next in the queue didn't play the added song") { title == titles[0] }
        XCTAssertNotEqual(title, first)
    }

    func testLibraryShuffleTurnsOnShuffleMode() {
        let list = openRecentAfterTwoPlays()
        waitUntil(timeout: 5, "history too short") { list.cells.count >= 2 }
        app.buttons["Shuffle"].tap()
        app.buttons["miniPlayer"].tap()
        XCTAssertTrue(app.buttons["Shuffle on"].waitForExistence(timeout: 10),
                      "Library Shuffle played shuffled without turning shuffle mode on")
    }

    func testIframeFallbackResumesRestoredPosition() {
        // Session 1 (AVPlayer): seek to mid-song and let the session save the position.
        launchPlaying()
        app.sliders["scrubber"].adjust(toNormalizedSliderPosition: 0.5)
        pause(1.5)
        let saved = elapsed
        XCTAssertGreaterThan(saved, 30)
        pause(6.5) // the session is saved at most every 5 s
        app.terminate()

        // Session 2: the restored song plays through the iframe fallback.
        app.launchEnvironment = ["TUNEUP_FORCE_IFRAME": "1", "TUNEUP_TEST_RESUME": "1", "TUNEUP_OPEN_PLAYER": "1"]
        app.launch()
        XCTAssertTrue(playPause.waitForExistence(timeout: 20))
        waitUntil(timeout: 40, "iframe playback never started") { playPause.label == "Pause" }
        pause(3)
        XCTAssertGreaterThanOrEqual(elapsed, saved - 2, "iframe playback didn't resume at the restored position")
        XCTAssertLessThan(elapsed, saved + 20)
    }

    func testLibraryAndSettingsTabs() {
        app.launch()
        app.buttons["Library"].firstMatch.tap()
        for segment in ["Liked", "Recent", "Downloads"] {
            let button = app.buttons[segment]
            XCTAssertTrue(button.waitForExistence(timeout: 5), "missing \(segment) segment")
            button.tap()
        }
        app.buttons["Settings"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["Streaming Quality"].waitForExistence(timeout: 5)
            || app.buttons["Streaming Quality"].waitForExistence(timeout: 1))
        XCTAssertTrue(app.staticTexts["Space Used"].exists)
    }

    // MARK: - Extended coverage (tester)

    private func launchPlaying(query q: String, openPlayer: Bool = true) {
        app.launchEnvironment["TUNEUP_AUTOPLAY_QUERY"] = q
        if openPlayer { app.launchEnvironment["TUNEUP_OPEN_PLAYER"] = "1" }
        app.launch()
        if openPlayer {
            XCTAssertTrue(playPause.waitForExistence(timeout: 40))
            waitUntil(timeout: 40, "playback never started") { playPause.label == "Pause" }
            let slider = app.sliders["scrubber"]
            XCTAssertTrue(slider.waitForExistence(timeout: 10))
            waitUntil(timeout: 20, "duration never became known") { slider.isEnabled }
        } else {
            XCTAssertTrue(app.buttons["miniPlayer"].waitForExistence(timeout: 40), "mini player never appeared")
        }
    }

    private func searchFor(_ text: String) {
        let field = app.searchFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 15))
        field.tap()
        if let current = field.value as? String, !current.isEmpty, current != "Songs, artists" {
            field.buttons["Clear text"].firstMatch.tap()
        }
        field.typeText(text + "\n")
    }

    /// Upcoming songs' labels in the queue sheet (opens and closes the sheet).
    private func upcomingLabels(close: Bool = true) -> [String] {
        app.buttons["Up Next"].tap()
        XCTAssertTrue(app.navigationBars["Queue"].waitForExistence(timeout: 5))
        pause(0.8)
        let labels = collectQueueLabels()
        if close { closeQueue() }
        return labels
    }

    /// The queue list is lazy: expand the sheet and scroll through it to read every row.
    private func collectQueueLabels() -> [String] {
        let list = app.collectionViews["queueList"]
        app.navigationBars["Queue"].swipeUp(velocity: .fast) // large detent
        pause(0.8)
        var labels: [String] = []
        var stale = 0
        while stale < 2 {
            let visible = list.buttons.allElementsBoundByIndex.map(\.label)
                .filter { $0 != "Delete" && !$0.isEmpty && !$0.hasPrefix("Reorder") && !$0.hasPrefix("Delete ") }
            let fresh = visible.filter { !labels.contains($0) }
            if fresh.isEmpty { stale += 1 } else { stale = 0; labels += fresh }
            list.swipeUp(velocity: .fast)
            pause(0.5)
        }
        // Swiping back down at the top would dismiss the sheet; close and reopen it instead.
        closeQueue()
        app.buttons["Up Next"].tap()
        XCTAssertTrue(app.navigationBars["Queue"].waitForExistence(timeout: 5))
        pause(0.8)
        return labels
    }

    private func closeQueue() {
        let close = app.buttons["closeQueue"]
        if close.exists && close.isHittable {
            close.tap()
            _ = app.navigationBars["Queue"].waitForNonExistence(timeout: 3)
        }
        for _ in 0..<3 where app.navigationBars["Queue"].exists {
            app.navigationBars["Queue"].swipeDown(velocity: .fast)
            pause(1)
        }
    }

    private func seekToEnd() {
        app.sliders["scrubber"].adjust(toNormalizedSliderPosition: 0.995)
    }

    private func longPressMenu(_ cell: XCUIElement, _ item: String) {
        let button = menuItem(item)
        for _ in 0..<3 where !button.exists {
            if !cell.isHittable { app.swipeDown() }
            cell.press(forDuration: 1.2)
            _ = button.waitForExistence(timeout: 3)
        }
        XCTAssertTrue(button.exists, "no '\(item)' in long-press menu")
        button.tap()
    }

    // Search

    func testSearchWhitespaceOnlyShowsPrompt() {
        app.launch()
        searchFor("   ")
        pause(2)
        XCTAssertFalse(app.staticTexts["Search Failed"].exists)
        XCTAssertTrue(app.staticTexts["Search Songs"].exists || app.cells.count == 0)
    }

    func testSearchGibberishShowsNoResults() {
        app.launch()
        searchFor("qzxqzvjwkqpxzqqzv zzqxj 9q8z7x")
        let noResults = app.staticTexts["No Results"]
        let failed = app.staticTexts["Search Failed"]
        waitUntil(timeout: 25, "search never finished") { noResults.exists || failed.exists || app.cells.count > 0 }
        XCTAssertFalse(failed.exists, "search failed instead of showing No Results")
    }

    func testSearchEmojiAndSpecialCharacters() {
        app.launch()
        for q in ["🔥🎵", "AC/DC \"back in black\" & <live> %20 #1"] {
            searchFor(q)
            let failed = app.staticTexts["Search Failed"]
            waitUntil(timeout: 25, "search '\(q)' never finished") {
                app.staticTexts["No Results"].exists || failed.exists || app.cells.count > 0
            }
            XCTAssertFalse(failed.exists, "search '\(q)' failed")
        }
    }

    /// A query containing the region-block phrase should search normally.
    func testSearchRegionPhraseIsNotRegionError() {
        app.launch()
        searchFor("not available in your country")
        waitUntil(timeout: 25, "search never finished") {
            app.cells.count > 0 || app.staticTexts["YouTube Unavailable"].exists || app.staticTexts["No Results"].exists
        }
        XCTAssertFalse(app.staticTexts["YouTube Unavailable"].exists, "query text was mistaken for a region block")
    }

    func testRapidResearchShowsLatestResults() {
        app.launch()
        let field = app.searchFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 15))
        field.tap()
        field.typeText("daft punk\n")
        field.tap()
        field.buttons["Clear text"].firstMatch.tap()
        field.typeText("adele hello\n")
        waitUntil(timeout: 25, "no results") { app.cells.count > 0 }
        pause(6) // let any stale response land
        let first = app.cells.firstMatch.label + " " + app.cells.firstMatch.staticTexts.allElementsBoundByIndex.map(\.label).joined(separator: " ")
        XCTAssertTrue(first.localizedCaseInsensitiveContains("adele") || first.localizedCaseInsensitiveContains("hello"),
                      "results are not for the latest query: \(first)")
        XCTAssertFalse(first.localizedCaseInsensitiveContains("daft"), "stale results: \(first)")
    }

    func testCancelSearchKeepsAppUsable() {
        app.launch()
        searchFor("daft punk")
        waitUntil(timeout: 25, "no results") { app.cells.count > 0 }
        // iOS 26 replaced the search bar's "Cancel" with an × ("Close") button.
        let cancel = app.buttons.matching(NSPredicate(format: "label IN {'Cancel', 'Close'}")).firstMatch
        XCTAssertTrue(cancel.waitForExistence(timeout: 3), "no Cancel/Close button next to search")
        cancel.tap()
        pause(1)
        XCTAssertEqual(app.searchFields.firstMatch.value as? String ?? "", app.searchFields.firstMatch.placeholderValue ?? "Songs, artists")
        XCTAssertFalse(app.staticTexts["Search Failed"].exists)
    }

    // Playback

    func testPlayPauseSpamEndsConsistent() {
        launchPlaying()
        for _ in 0..<9 { playPause.tap() }   // odd number → paused
        pause(3)
        let label = playPause.label
        let t0 = elapsed
        pause(3)
        let moved = elapsed - t0
        if label == "Play" {
            XCTAssertLessThan(moved, 1, "shows Play but time keeps moving")
        } else {
            XCTAssertGreaterThan(moved, 1, "shows Pause but time is stuck")
        }
        XCTAssertEqual(label, "Play", "9 taps should leave playback paused")
    }

    func testRapidNextNextNextLandsOnThirdNextSong() {
        launchPlaying()
        let upcoming = upcomingLabels()
        XCTAssertGreaterThanOrEqual(upcoming.count, 3)
        let next = app.buttons["nextTrack"]
        next.tap(); next.tap(); next.tap()
        waitUntil(timeout: 40, "didn't resume after rapid next") { playPause.label == "Pause" }
        pause(6)
        XCTAssertTrue(upcoming[2].hasPrefix(title), "expected \(upcoming[2]) but now playing \(title)")
        let t0 = elapsed
        pause(3)
        XCTAssertGreaterThan(elapsed, t0 + 1, "not actually playing after rapid next")
    }

    func testPreviousAfterThreeSecondsRestartsSong() {
        launchPlaying()
        app.buttons["nextTrack"].tap()
        waitUntil(timeout: 40, "next never played") { playPause.label == "Pause" && elapsed > 4 }
        let current = title
        app.buttons["previousTrack"].tap()
        pause(1.5)
        XCTAssertEqual(title, current, "Previous after 3 s changed the song")
        XCTAssertLessThan(elapsed, 3, "Previous after 3 s didn't restart")
    }

    func testSeekToZeroAndWhilePaused() {
        launchPlaying()
        pause(4)
        app.sliders["scrubber"].adjust(toNormalizedSliderPosition: 0)
        pause(1)
        // adjust(toNormalizedSliderPosition: 0) lands within ~2% of the start, not exactly on it.
        XCTAssertLessThan(elapsed / max(1, elapsed + remaining), 0.03, "seek to 0 didn't land at start")
        playPause.tap()
        waitUntil(timeout: 5, "didn't pause") { playPause.label == "Play" }
        app.sliders["scrubber"].adjust(toNormalizedSliderPosition: 0.6)
        pause(2)
        let total = elapsed + remaining
        XCTAssertEqual(elapsed / total, 0.6, accuracy: 0.08, "seek while paused didn't land")
        XCTAssertEqual(playPause.label, "Play", "seek while paused started playback")
        let t = elapsed
        pause(2)
        XCTAssertEqual(elapsed, t, accuracy: 1, "time moved while paused after seek")
    }

    func testSeekToEndAdvancesToNextSong() {
        launchPlaying()
        let first = title
        seekToEnd()
        waitUntil(timeout: 30, "didn't auto-advance after seeking to the end") { title != first }
        waitUntil(timeout: 40, "next song never played") { playPause.label == "Pause" }
    }

    func testSkipBackNearStartAndForwardNearEnd() {
        launchPlaying()
        app.buttons["Back 15 seconds"].tap()
        pause(1)
        XCTAssertLessThan(elapsed, 4, "back 15 near the start should clamp to 0")
        let first = title
        app.sliders["scrubber"].adjust(toNormalizedSliderPosition: 0.97)
        pause(1)
        app.buttons["Forward 15 seconds"].tap()
        waitUntil(timeout: 30, "forward 15 near the end didn't advance") { title != first }
    }

    func testEndOfQueueRepeatOffStopsAtStart() {
        launchPlaying()
        app.buttons["Up Next"].tap()
        XCTAssertTrue(app.navigationBars["Queue"].waitForExistence(timeout: 5))
        app.navigationBars["Queue"].buttons["Clear"].tap()
        closeQueue()
        let only = title
        XCTAssertFalse(app.buttons["nextTrack"].isEnabled, "Next should be disabled on the last song")
        seekToEnd()
        waitUntil(timeout: 20, "didn't stop at the end of the queue") { playPause.label == "Play" }
        pause(1)
        XCTAssertEqual(title, only)
        XCTAssertLessThan(elapsed, 2, "should rewind to the start at end of queue")
    }

    func testRepeatAllWrapsToFirstSong() {
        launchPlaying()
        app.buttons["Up Next"].tap()
        XCTAssertTrue(app.navigationBars["Queue"].waitForExistence(timeout: 5))
        app.navigationBars["Queue"].buttons["Clear"].tap()
        closeQueue()
        let only = title
        app.buttons["Repeat off"].tap() // → all
        XCTAssertTrue(app.buttons["Repeat all"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.buttons["nextTrack"].isEnabled, "Next should be enabled with repeat all")
        seekToEnd()
        pause(4)
        waitUntil(timeout: 40, "repeat all didn't restart the queue") { playPause.label == "Pause" && elapsed < 15 }
        XCTAssertEqual(title, only)
    }

    func testRepeatOneReplaysSameSong() {
        launchPlaying()
        let first = title
        app.buttons["Repeat off"].tap()
        app.buttons["Repeat all"].tap() // → one
        XCTAssertTrue(app.buttons["Repeat one"].waitForExistence(timeout: 3))
        seekToEnd()
        pause(4)
        waitUntil(timeout: 20, "repeat one didn't replay") { playPause.label == "Pause" && elapsed < 10 }
        XCTAssertEqual(title, first, "repeat one moved to another song")
        let t = elapsed
        pause(3)
        XCTAssertGreaterThan(elapsed, t + 1, "repeat one: not playing after replay")
    }

    // Shuffle / queue

    func testShufflePreservesCurrentAndRestoresOrder() {
        launchPlaying()
        let current = title
        let original = upcomingLabels()
        XCTAssertGreaterThan(original.count, 4)
        app.buttons["Shuffle off"].tap()
        XCTAssertEqual(title, current, "shuffle changed the current song")
        let shuffled = upcomingLabels()
        XCTAssertEqual(Set(shuffled), Set(original), "shuffle lost or added songs")
        XCTAssertNotEqual(shuffled, original, "shuffle didn't reorder")
        app.buttons["Shuffle on"].tap()
        XCTAssertEqual(title, current)
        XCTAssertEqual(upcomingLabels(), original, "unshuffle didn't restore order")
    }

    func testQueueJumpAndClear() {
        launchPlaying()
        let upcoming = upcomingLabels(close: false)
        let list = app.collectionViews["queueList"]
        list.buttons.element(boundBy: 2).tap()
        waitUntil(timeout: 10, "jump didn't change the song") { upcoming[2].hasPrefix(title) }
        pause(1)
        let after = collectQueueLabels()
        XCTAssertEqual(after.first, upcoming.count > 3 ? upcoming[3] : nil, "Up Next not updated after jump")
        app.navigationBars["Queue"].buttons["Clear"].tap()
        XCTAssertTrue(app.staticTexts["Nothing queued. Tap + to add songs."].waitForExistence(timeout: 3))
        closeQueue()
        XCTAssertFalse(app.buttons["nextTrack"].isEnabled)
    }

    /// Drag-reorders Up Next, then checks the new order survives closing and reopening the sheet.
    func testQueueReorderByDrag() {
        launchPlaying()
        app.buttons["Up Next"].tap()
        XCTAssertTrue(app.navigationBars["Queue"].waitForExistence(timeout: 5))
        let songs = app.collectionViews["queueList"].buttons
        waitUntil(timeout: 5, "queue too short") { songs.count >= 3 }
        let first = songs.element(boundBy: 0).label
        let second = songs.element(boundBy: 1).label
        app.navigationBars["Queue"].buttons["Edit"].tap()
        let handles = app.collectionViews["queueList"].images.matching(NSPredicate(format: "label == 'drag'"))
        waitUntil(timeout: 5, "no reorder handles in edit mode") { handles.count >= 2 }
        let from = handles.element(boundBy: 0).coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        let to = handles.element(boundBy: 1).coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 1.2))
        from.press(forDuration: 0.6, thenDragTo: to)
        app.navigationBars["Queue"].buttons["Done"].tap()
        let expected = [second, first]
        waitUntil(timeout: 5, "drag didn't reorder Up Next") {
            (0..<2).map { songs.element(boundBy: $0).label } == expected
        }
        closeQueue()
        XCTAssertFalse(app.navigationBars["Queue"].exists, "queue sheet didn't close")
        app.buttons["Up Next"].tap()
        XCTAssertTrue(app.navigationBars["Queue"].waitForExistence(timeout: 5))
        waitUntil(timeout: 5, "queue empty after reopening") { songs.count >= 2 }
        XCTAssertEqual((0..<2).map { songs.element(boundBy: $0).label }, expected, "reorder didn't persist")
    }

    func testPlayNextAndAddToQueueFromSearchMenu() {
        launchPlaying(query: query, openPlayer: false)
        let cells = app.cells
        waitUntil(timeout: 20, "no results") { cells.count >= 6 }
        XCTAssertTrue(app.buttons["Pause"].firstMatch.waitForExistence(timeout: 40))
        let fifth = cells.element(boundBy: 4)
        let fifthTitle = fifth.staticTexts.firstMatch.label
        longPressMenu(fifth, "Play Next")
        let sixth = cells.element(boundBy: 3)
        let sixthTitle = sixth.staticTexts.firstMatch.label
        longPressMenu(sixth, "Add to Queue")
        app.buttons["miniPlayer"].tap()
        XCTAssertTrue(app.sliders["scrubber"].waitForExistence(timeout: 10))
        let upcoming = upcomingLabels()
        XCTAssertTrue(upcoming.first?.hasPrefix(fifthTitle) == true, "Play Next didn't put \(fifthTitle) first: \(upcoming.first ?? "-")")
        XCTAssertTrue(upcoming.last?.hasPrefix(sixthTitle) == true, "Add to Queue didn't append \(sixthTitle): \(upcoming.last ?? "-")")
        XCTAssertEqual(upcoming.filter { $0.hasPrefix(fifthTitle) }.count, 1, "duplicate after Play Next")
    }

    func testShuffleThenAddToQueue() {
        launchPlaying(query: query, openPlayer: false)
        app.buttons["miniPlayer"].tap()
        XCTAssertTrue(app.buttons["Shuffle off"].waitForExistence(timeout: 10))
        app.buttons["Shuffle off"].tap()
        app.buttons["Close"].tap()
        pause(1)
        let cells = app.cells
        let target = cells.element(boundBy: 3)
        let t = target.staticTexts.firstMatch.label
        longPressMenu(target, "Add to Queue")
        app.buttons["miniPlayer"].tap()
        XCTAssertTrue(app.buttons["Shuffle on"].waitForExistence(timeout: 10))
        XCTAssertTrue(upcomingLabels().last?.hasPrefix(t) == true, "added song isn't last in shuffled queue")
        app.buttons["Shuffle on"].tap()
        let restored = upcomingLabels()
        XCTAssertTrue(restored.contains { $0.hasPrefix(t) })
    }

    // Likes / history

    func testLikeFromContextMenuShowsInLibraryAndLabelsStayInSync() {
        app.launch()
        searchFor(query)
        waitUntil(timeout: 25, "no results") { app.cells.count > 2 }
        let cell = app.cells.element(boundBy: 2)
        let t = cell.staticTexts.firstMatch.label
        cell.press(forDuration: 1.2)
        let wasLiked = menuItem("Remove from Liked").waitForExistence(timeout: 2)
        menuItem(wasLiked ? "Remove from Liked" : "Like").tap()
        cell.press(forDuration: 1.2)
        XCTAssertTrue(menuItem(wasLiked ? "Like" : "Remove from Liked").waitForExistence(timeout: 3), "context menu label stale")
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.04)).tap() // dismiss menu
        pause(1)
        // The first tap may only dismiss a context menu that is still closing; retry.
        for _ in 0..<3 where !app.buttons["Liked"].exists {
            let libraryTab = app.tabBars.buttons["Library"].exists ? app.tabBars.buttons["Library"] : app.buttons["Library"].firstMatch
            libraryTab.tap()
            _ = app.buttons["Liked"].waitForExistence(timeout: 3)
        }
        XCTAssertTrue(app.buttons["Liked"].exists, "Library tab didn't open")
        app.buttons["Liked"].tap()
        let likedRow = app.cells.containing(NSPredicate(format: "label CONTAINS %@", t)).firstMatch
        if wasLiked {
            XCTAssertFalse(likedRow.waitForExistence(timeout: 2), "unliked song still in Liked")
        } else {
            XCTAssertTrue(likedRow.waitForExistence(timeout: 5) || app.staticTexts[t].exists, "liked song not in Liked")
            // Unlike by swipe.
            let row = app.cells.firstMatch
            row.swipeLeft()
            app.buttons["Unlike"].tap()
            pause(1)
        }
    }

    func testRecentOrderingAndClearHistory() {
        launchPlaying()
        let first = title
        app.buttons["nextTrack"].tap()
        waitUntil(timeout: 10, "next didn't change song") { title != first }
        let second = title
        app.buttons["Close"].tap()
        app.buttons["Library"].firstMatch.tap()
        app.buttons["Recent"].tap()
        pause(1)
        let rows = app.cells
        XCTAssertGreaterThanOrEqual(rows.count, 2)
        let top = rows.element(boundBy: 0).staticTexts.firstMatch.label
        let next = rows.element(boundBy: 1).staticTexts.firstMatch.label
        XCTAssertEqual(top, second, "most recent song not first")
        XCTAssertEqual(next, first)
        app.navigationBars["Library"].buttons["Clear"].tap()
        app.buttons["Clear History"].tap()
        XCTAssertTrue(app.staticTexts["No History"].waitForExistence(timeout: 3))
    }

    // Session restore

    func testSessionRestoreSameSongPositionAndNextStartsAtZero() {
        launchPlaying()
        app.sliders["scrubber"].adjust(toNormalizedSliderPosition: 0.5)
        pause(7) // periodic session save is every 5 s
        let savedTitle = title
        let savedAt = elapsed
        app.terminate()
        app.launchEnvironment = [:]
        app.launch()
        let mini = app.buttons["miniPlayer"]
        XCTAssertTrue(mini.waitForExistence(timeout: 10), "no mini player after relaunch")
        mini.tap()
        XCTAssertTrue(app.sliders["scrubber"].waitForExistence(timeout: 10))
        XCTAssertEqual(title, savedTitle)
        XCTAssertEqual(elapsed, savedAt, accuracy: 8, "restored position wrong")
        XCTAssertEqual(playPause.label, "Play")
        playPause.tap()
        waitUntil(timeout: 40, "restored song never played") { playPause.label == "Pause" }
        pause(3)
        XCTAssertEqual(elapsed, savedAt + 3, accuracy: 9, "resume didn't continue from saved position")
        app.buttons["nextTrack"].tap()
        waitUntil(timeout: 10, "next didn't change song") { title != savedTitle }
        waitUntil(timeout: 40, "next never played") { playPause.label == "Pause" }
        XCTAssertLessThan(elapsed, 8, "different song didn't start at 0")
    }

    // Sleep timer

    func testSleepTimerEndOfSongPausesWithoutAdvancing() {
        launchPlaying()
        let first = title
        app.buttons["Sleep timer"].tap()
        app.buttons["End of Song"].tap()
        XCTAssertTrue(app.buttons["Sleep timer on"].waitForExistence(timeout: 3))
        seekToEnd()
        waitUntil(timeout: 20, "end-of-song timer didn't pause") { playPause.label == "Play" }
        pause(2)
        XCTAssertEqual(title, first, "advanced despite the end-of-song timer")
        XCTAssertTrue(app.buttons["Sleep timer"].exists, "timer still shown as on after firing")
    }

    // Mini player

    func testMiniPlayerControls() {
        launchPlaying(query: query, openPlayer: false)
        let mini = app.buttons["miniPlayer"]
        let pauseButton = app.buttons["Pause"].firstMatch
        XCTAssertTrue(pauseButton.waitForExistence(timeout: 40), "mini player never showed Pause")
        pauseButton.tap()
        XCTAssertTrue(app.buttons["Play"].firstMatch.waitForExistence(timeout: 5))
        let before = mini.label
        app.buttons["Next"].firstMatch.tap()
        waitUntil(timeout: 10, "mini Next didn't change song") { mini.label != before }
        XCTAssertTrue(app.buttons["Pause"].firstMatch.waitForExistence(timeout: 40), "Next from paused didn't play")
        // Mini player stays across tabs.
        app.buttons["Library"].firstMatch.tap()
        XCTAssertTrue(mini.waitForExistence(timeout: 3))
        app.buttons["Settings"].firstMatch.tap()
        XCTAssertTrue(mini.waitForExistence(timeout: 3))
    }

    // Downloads

    func testDownloadCancelAndDownloadPlayDelete() {
        app.launch()
        searchFor("daft punk around the world")
        waitUntil(timeout: 25, "no results") { app.cells.count > 3 }
        // Cancel mid-way.
        let cancelRow = app.cells.element(boundBy: 3)
        cancelRow.buttons["Download"].tap()
        let cancel = cancelRow.buttons["Cancel download"]
        XCTAssertTrue(cancel.waitForExistence(timeout: 5))
        cancel.tap()
        let start = Date()
        waitUntil(timeout: 30, "cancel never returned to Download") { cancelRow.buttons["Download"].exists }
        let cancelLatency = Date().timeIntervalSince(start)
        XCTAssertLessThan(cancelLatency, 2, "Cancel took \(cancelLatency) s to take effect")
        pause(5)
        XCTAssertFalse(cancelRow.images["Downloaded"].exists || cancelRow.otherElements["Downloaded"].exists, "cancelled download completed anyway")

        // Full download.
        let row = app.cells.element(boundBy: 0)
        let t = row.staticTexts.firstMatch.label
        if row.buttons["Download"].exists { row.buttons["Download"].tap() }
        waitUntil(timeout: 120, "download never finished") { !row.buttons["Cancel download"].exists && !row.buttons["Download"].exists && !row.buttons["Retry download"].exists }
        app.buttons["Library"].firstMatch.tap()
        app.buttons["Downloads"].tap()
        let dl = app.buttons.containing(NSPredicate(format: "label CONTAINS %@", t)).firstMatch
        XCTAssertTrue(dl.waitForExistence(timeout: 5) || app.staticTexts[t].exists, "download not listed")
        app.staticTexts[t].firstMatch.tap()
        app.buttons["miniPlayer"].tap()
        XCTAssertTrue(app.staticTexts["Downloaded"].waitForExistence(timeout: 10), "not playing the downloaded file")
        waitUntil(timeout: 20, "offline playback didn't start") { playPause.label == "Pause" }
        pause(2)
        let total = elapsed + remaining
        app.sliders["scrubber"].adjust(toNormalizedSliderPosition: 0.9)
        pause(2)
        XCTAssertEqual(elapsed / total, 0.9, accuracy: 0.06, "seek in offline file landed wrong")
        // Delete while playing.
        app.buttons["More"].tap()
        menuItem("Remove Download").tap()
        pause(3)
        XCTAssertEqual(playPause.label, "Pause", "deleting the download stopped playback")
        app.buttons["Close"].tap()
        XCTAssertTrue(app.staticTexts["No Downloads"].waitForExistence(timeout: 5) || !app.staticTexts[t].exists)
    }

    func testSettingsDeleteAllDownloads() {
        app.launch()
        searchFor("daft punk da funk")
        waitUntil(timeout: 25, "no results") { app.cells.count > 0 }
        let row = app.cells.element(boundBy: 0)
        row.buttons["Download"].tap()
        waitUntil(timeout: 120, "download never finished") { !row.buttons["Cancel download"].exists && !row.buttons["Download"].exists }
        app.buttons["Settings"].firstMatch.tap()
        let deleteAll = app.buttons["Delete All Downloads"]
        XCTAssertTrue(deleteAll.waitForExistence(timeout: 5))
        XCTAssertTrue(deleteAll.isEnabled)
        deleteAll.tap()
        app.buttons["Delete All"].tap()
        pause(1)
        XCTAssertFalse(deleteAll.isEnabled, "Delete All didn't remove everything")
        // LabeledContent may expose "Space Used" and its value as one element.
        let zero = app.descendants(matching: .any)
            .matching(NSPredicate(format: "label CONTAINS 'Zero' OR value CONTAINS 'Zero'")).firstMatch
        XCTAssertTrue(zero.waitForExistence(timeout: 3), "space used not zero")
    }

    /// Scrubbing a restored (not yet loaded) session, then pressing play, should start at the scrubbed spot.
    func testSeekOnRestoredSessionBeforePlay() {
        launchPlaying()
        app.sliders["scrubber"].adjust(toNormalizedSliderPosition: 0.7)
        pause(7)
        app.terminate()
        app.launchEnvironment = [:]
        app.launch()
        let mini = app.buttons["miniPlayer"]
        XCTAssertTrue(mini.waitForExistence(timeout: 10))
        mini.tap()
        XCTAssertTrue(app.sliders["scrubber"].waitForExistence(timeout: 10))
        app.sliders["scrubber"].adjust(toNormalizedSliderPosition: 0.2)
        pause(1)
        let total = elapsed + remaining
        let target = elapsed
        XCTAssertEqual(target / total, 0.2, accuracy: 0.08)
        playPause.tap()
        waitUntil(timeout: 40, "never played") { playPause.label == "Pause" }
        pause(3)
        XCTAssertEqual(elapsed, target + 3, accuracy: 6, "play started at \(elapsed), not the scrubbed \(target)")
    }

    /// A seek issued while the next song is still loading should not be silently dropped.
    func testSeekWhileLoadingNextSong() {
        launchPlaying()
        app.buttons["nextTrack"].tap()
        app.sliders["scrubber"].adjust(toNormalizedSliderPosition: 0.5)
        let total = max(1, elapsed + remaining)
        waitUntil(timeout: 40, "next never played") { playPause.label == "Pause" }
        pause(3)
        let pos = elapsed / max(1, elapsed + remaining)
        // Either the scrubber should have been disabled (pos ≈ 0) or the seek honoured (≈ 0.5).
        XCTAssertTrue(pos > 0.4, "seek during loading was dropped (position \(elapsed) of \(total))")
    }

    func testRapidSkipForwardAccumulates() {
        launchPlaying()
        pause(2)
        let before = elapsed
        let fwd = app.buttons["Forward 15 seconds"]
        fwd.tap(); fwd.tap(); fwd.tap()
        pause(2)
        XCTAssertGreaterThanOrEqual(elapsed, before + 40, "3x +15 only moved \(elapsed - before) s")
    }

    /// Tapping pause while the song is still loading should not be ignored.
    func testPauseTappedWhileLoadingIsHonoured() {
        launchPlaying()
        app.buttons["nextTrack"].tap()
        pause(0.2)
        playPause.tap()
        pause(15)
        XCTAssertEqual(playPause.label, "Play", "pause tapped during loading was ignored; song started anyway")
    }
}

// MARK: - Playlists

final class TuneUpPlaylistUITests: XCTestCase {
    private var app: XCUIApplication!
    private let mixLink = "https://youtube.com/playlist?list=RD5dPwBWvmcbQ&playnext=1&si=vHocizzTb8exBKmF"

    override func setUp() {
        continueAfterFailure = false
        // No URL on the clipboard, so the import sheet doesn't trigger the system paste prompt.
        UIPasteboard.general.string = "tuneup-ui-test"
        app = XCUIApplication()
        app.launch()
    }

    /// Download All must skip songs already saved and fetch only the rest.
    func testDownloadAllSkipsSavedSongsAndFinishes() {
        app.terminate()
        app.launchEnvironment["TUNEUP_IMPORT_PLAYLIST"] = mixLink
        app.launch()
        let list = app.collectionViews["playlistSongs"]
        XCTAssertTrue(list.waitForExistence(timeout: 40), "imported playlist didn't open")
        let downloadAll = app.buttons["playlistDownloadAll"]
        XCTAssertTrue(downloadAll.waitForExistence(timeout: 10), "no Download All button")
        XCTAssertTrue(downloadAll.label.hasPrefix("Download All"), "fresh playlist label: \(downloadAll.label)")
        let total = Int(downloadAll.label.components(separatedBy: CharacterSet.decimalDigits.inverted)
            .first { !$0.isEmpty } ?? "") ?? 0
        XCTAssertGreaterThan(total, 1)

        // Save one song on its own first (its row's download button).
        list.buttons.matching(identifier: "arrow.down.circle").firstMatch.tap()
        let remainingLabel = "Download \(total - 1) Remaining"
        let deadline = Date().addingTimeInterval(60)
        while downloadAll.label != remainingLabel {
            XCTAssertLessThan(Date(), deadline, "single download didn't finish (label: \(downloadAll.label))")
            RunLoop.current.run(until: Date().addingTimeInterval(0.5))
        }

        downloadAll.tap()
        XCTAssertTrue(app.buttons["playlistDownloading"].waitForExistence(timeout: 10), "no progress shown")
        XCTAssertTrue(
            app.descendants(matching: .any)["playlistDownloaded"].waitForExistence(timeout: 300),
            "playlist download didn't finish"
        )
    }

    private func openPlaylists() {
        app.buttons["Library"].firstMatch.tap()
        let segment = app.buttons["Playlists"]
        XCTAssertTrue(segment.waitForExistence(timeout: 5), "missing Playlists segment")
        segment.tap()
    }

    private func addPlaylistMenu(_ item: String) {
        let add = app.buttons["Add Playlist"]
        XCTAssertTrue(add.waitForExistence(timeout: 5), "missing + menu")
        add.tap()
        // An empty Playlists screen has its own buttons with the same titles; skip those.
        let entry = app.buttons.matching(
            NSPredicate(format: "label == %@ AND NOT (identifier BEGINSWITH 'empty')", item)
        ).firstMatch
        XCTAssertTrue(entry.waitForExistence(timeout: 3), "missing \(item) in + menu")
        entry.tap()
    }

    /// Keeps a screenshot in the result bundle (for reviewing the UI).
    private func snapshot(_ name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    private func deleteOpenPlaylist() {
        app.buttons["Playlist Options"].tap()
        app.buttons["Delete Playlist"].firstMatch.tap()
        let confirm = app.buttons.matching(identifier: "Delete Playlist").element(boundBy: 0)
        XCTAssertTrue(confirm.waitForExistence(timeout: 3))
        confirm.tap()
    }

    func testCreatePlaylistAndAddSong() {
        let name = "UITest \(Int(Date().timeIntervalSince1970) % 100_000)"

        openPlaylists()
        addPlaylistMenu("New Playlist")
        let field = app.alerts.textFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5), "name alert didn't appear")
        field.typeText(name)
        app.alerts.buttons["Create"].tap()

        // The new, empty playlist opens.
        let title = app.staticTexts["playlistTitle"]
        XCTAssertTrue(title.waitForExistence(timeout: 5), "new playlist didn't open")
        XCTAssertEqual(title.label, name)
        XCTAssertFalse(app.buttons["playlistPlay"].isEnabled, "Play should be disabled for an empty playlist")

        // Long-press a search result → Add to Playlist → the new playlist.
        app.buttons["Search"].firstMatch.tap()
        let search = app.searchFields.firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 10))
        search.tap()
        search.typeText("daft punk one more time\n")
        let firstRow = app.cells.firstMatch
        XCTAssertTrue(firstRow.waitForExistence(timeout: 25), "no search results")
        firstRow.press(forDuration: 1.2)
        let addTo = app.buttons["Add to Playlist"]
        XCTAssertTrue(addTo.waitForExistence(timeout: 5), "no Add to Playlist in the song menu")
        snapshot("song-menu")
        addTo.tap()
        let target = app.buttons[name]
        XCTAssertTrue(target.waitForExistence(timeout: 5), "playlist missing from the submenu")
        snapshot("add-to-playlist-submenu")
        target.tap()

        // Back in the Library the playlist (still open) shows the song.
        app.buttons["Library"].firstMatch.tap()
        XCTAssertTrue(title.waitForExistence(timeout: 5))
        let songs = app.collectionViews["playlistSongs"].cells
        waitUntil(timeout: 5, "song wasn't added") { songs.count >= 2 } // header row + song
        XCTAssertTrue(app.buttons["playlistPlay"].isEnabled)
        snapshot("playlist-with-song")
        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(app.staticTexts[name].waitForExistence(timeout: 5), "playlist missing from the list")
        snapshot("playlists-list")
        app.staticTexts[name].tap()
        XCTAssertTrue(title.waitForExistence(timeout: 5))

        deleteOpenPlaylist()
        XCTAssertFalse(app.staticTexts[name].waitForExistence(timeout: 2), "playlist wasn't deleted")
    }

    /// Network: imports the YouTube Mix link, then taps a song and checks it plays.
    func testImportYouTubeMixAndPlaySong() {
        openPlaylists()
        addPlaylistMenu("Import from YouTube…")
        let field = app.textFields["playlistLinkField"]
        XCTAssertTrue(field.waitForExistence(timeout: 5), "import sheet didn't appear")
        field.tap()
        field.typeText(mixLink)
        snapshot("import-sheet")
        app.buttons["importPlaylistButton"].tap()

        let title = app.staticTexts["playlistTitle"]
        XCTAssertTrue(title.waitForExistence(timeout: 30), "imported playlist didn't open")
        XCTAssertTrue(title.label.hasPrefix("Mix - "), "unexpected title \(title.label)")
        let songs = app.collectionViews["playlistSongs"].cells
        // The list is lazy: only on-screen rows exist (header + a few songs).
        waitUntil(timeout: 5, "no songs imported") { songs.count >= 3 }
        XCTAssertTrue(app.staticTexts["25 songs"].exists || app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH '25 songs'")).count > 0,
                      "expected the mix's 25 songs")

        // Tap the first song (cell 0 is the header): it plays with the playlist queued.
        // Lower rows can sit under the mini player now that the header has Download All.
        let row = songs.element(boundBy: 1)
        XCTAssertTrue(row.isHittable, "first song row not on screen")
        row.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.5)).tap()
        let mini = app.buttons["miniPlayer"]
        XCTAssertTrue(mini.waitForExistence(timeout: 10), "mini player didn't appear")
        XCTAssertTrue(app.buttons["Pause"].waitForExistence(timeout: 40), "playback never started")
        XCTAssertTrue(app.buttons["Next"].isEnabled, "rest of the playlist wasn't queued")
        snapshot("imported-mix-playing")

        deleteOpenPlaylist()
    }

    private func waitUntil(timeout: TimeInterval, _ message: String, _ condition: () -> Bool) {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition() {
            if Date() > deadline { XCTFail(message); return }
            RunLoop.current.run(until: Date().addingTimeInterval(0.25))
        }
    }
}

// MARK: - Home Screen widget

/// Adds the Now Playing widget to the Home Screen and uses its buttons. Drives SpringBoard,
/// whose layout varies by iOS version, so it records screenshots at each step.
final class TuneUpWidgetUITests: XCTestCase {
    private let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")

    private func shot(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    func testAddNowPlayingWidgetAndControlPlayback() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["TUNEUP_AUTOPLAY_QUERY"] = "daft punk one more time"
        app.launch()
        XCTAssertTrue(app.buttons["miniPlayer"].waitForExistence(timeout: 40), "nothing started playing")
        Thread.sleep(forTimeInterval: 6)

        XCUIDevice.shared.press(.home)
        Thread.sleep(forTimeInterval: 1.5)
        // Long-press an empty spot to enter jiggle mode.
        springboard.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.55)).press(forDuration: 2)
        Thread.sleep(forTimeInterval: 1.5)
        shot("1-jiggle")
        print("SB-TREE-1", springboard.debugDescription)

        let edit = springboard.buttons["Edit"]
        if edit.waitForExistence(timeout: 3) {
            edit.tap()
            Thread.sleep(forTimeInterval: 1)
            print("SB-TREE-EDIT", springboard.debugDescription)
        }
        let addWidget = springboard.buttons.matching(NSPredicate(format: "label CONTAINS[c] 'Add Widget' OR label CONTAINS[c] 'Widget'")).firstMatch
        XCTAssertTrue(addWidget.waitForExistence(timeout: 5), "no Add Widget button")
        addWidget.tap()
        Thread.sleep(forTimeInterval: 2)
        shot("2-gallery")

        let search = springboard.searchFields.firstMatch
        if search.waitForExistence(timeout: 5) {
            search.tap()
            search.typeText("TuneUp")
            Thread.sleep(forTimeInterval: 1.5)
        }
        print("SB-TREE-2", springboard.debugDescription)
        let entry = galleryEntry
        XCTAssertTrue(entry.waitForExistence(timeout: 5), "TuneUp not in the widget gallery")
        entry.tap()
        Thread.sleep(forTimeInterval: 2)
        shot("3-sizes")
        // Show the medium size (second page) when there is one.
        springboard.swipeLeft()
        Thread.sleep(forTimeInterval: 1)
        shot("4-medium")
        print("SB-TREE-3", springboard.debugDescription)
        let add = springboard.descendants(matching: .any)
            .matching(NSPredicate(format: "label CONTAINS[c] 'Add Widget'")).firstMatch
        XCTAssertTrue(add.waitForExistence(timeout: 5), "no Add Widget confirm button")
        add.tap()
        Thread.sleep(forTimeInterval: 2)
        let done = springboard.buttons["Done"]
        if done.waitForExistence(timeout: 3) { done.tap() } else { XCUIDevice.shared.press(.home) }
        Thread.sleep(forTimeInterval: 3)
        shot("5-home-widget")
        print("SB-TREE-4", springboard.debugDescription)

        // firstMatch: an earlier test may have left another TuneUp widget, and all of them update.
        let pause = springboard.buttons["Pause"].firstMatch
        XCTAssertTrue(pause.waitForExistence(timeout: 10), "widget shows no Pause button")
        pause.tap()
        let play = springboard.buttons["Play"].firstMatch
        XCTAssertTrue(play.waitForExistence(timeout: 10), "widget Pause didn't pause")
        shot("6-paused")
        play.tap()
        XCTAssertTrue(pause.waitForExistence(timeout: 10), "widget Play didn't resume")
        shot("7-playing")
    }

    /// The small widget is also what CarPlay shows, so it needs its own Next and Previous.
    func testSmallWidgetNextChangesSong() {
        continueAfterFailure = false
        let first = launchPlayingAndReadTitle()
        XCUIDevice.shared.press(.home)
        Thread.sleep(forTimeInterval: 1.5)
        if smallWidget == nil { addSmallWidget() }
        shot("small-1")

        guard let widget = smallWidget else { return XCTFail("small widget wasn't added") }
        func button(_ label: String) -> XCUIElement? {
            springboard.buttons.matching(NSPredicate(format: "label == %@", label))
                .allElementsBoundByIndex.first { widget.frame.contains($0.frame) }
        }
        XCTAssertNotNil(button("Previous"), "small widget has no Previous button")
        guard let next = button("Next") else { return XCTFail("small widget has no Next button") }
        next.tap()
        Thread.sleep(forTimeInterval: 8)
        shot("small-2-after-next")
        XCTAssertNotEqual(currentTitle(), first, "Next on the widget didn't change the song")
    }

    /// Adds TuneUp's Next Song button to Control Center and uses it.
    func testControlCenterNextSongControl() {
        continueAfterFailure = false
        let first = launchPlayingAndReadTitle()
        openControlCenter()
        let control = springboard.descendants(matching: .any)
            .matching(NSPredicate(format: "label BEGINSWITH[c] 'Next Song'")).firstMatch
        if !control.waitForExistence(timeout: 2) {
            springboard.buttons["Add Controls"].tap()
            Thread.sleep(forTimeInterval: 1.5)
            print("SB-TREE-CC-EDIT", springboard.debugDescription)
            springboard.buttons.matching(NSPredicate(format: "label CONTAINS[c] 'Add a Control'")).firstMatch.tap()
            Thread.sleep(forTimeInterval: 2)
            let search = springboard.searchFields.firstMatch
            if search.waitForExistence(timeout: 5) {
                search.tap()
                search.typeText("TuneUp")
                Thread.sleep(forTimeInterval: 2)
            }
            shot("control-gallery")
            print("SB-TREE-CC-GALLERY", springboard.debugDescription)
            XCTAssertTrue(control.waitForExistence(timeout: 5), "Next Song isn't in the controls gallery")
            control.tap()
            Thread.sleep(forTimeInterval: 2)
            shot("control-added")
            XCUIDevice.shared.press(.home) // Leaves editing, then closes Control Center.
            Thread.sleep(forTimeInterval: 1)
            XCUIDevice.shared.press(.home)
            Thread.sleep(forTimeInterval: 1.5)
            openControlCenter()
        }
        shot("control-center")
        XCTAssertTrue(control.waitForExistence(timeout: 5), "Next Song isn't in Control Center")
        control.tap()
        Thread.sleep(forTimeInterval: 8)
        XCTAssertNotEqual(currentTitle(), first, "Next Song in Control Center didn't change the song")
    }

    private func openControlCenter() {
        springboard.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.005))
            .press(forDuration: 0.1, thenDragTo: springboard.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.6)))
        Thread.sleep(forTimeInterval: 2)
    }

    private var smallWidget: XCUIElement? {
        springboard.icons.matching(NSPredicate(format: "label == 'TuneUp' AND value == 'Widget'"))
            .allElementsBoundByIndex.first { $0.frame.width < 250 }
    }

    /// TuneUp's row in the widget gallery, not its icon or widget on the Home Screen behind it.
    private var galleryEntry: XCUIElement {
        springboard.cells.matching(NSPredicate(format: "label BEGINSWITH 'TuneUp'")).firstMatch
    }

    private func launchPlayingAndReadTitle() -> String {
        let app = XCUIApplication()
        app.launchEnvironment["TUNEUP_AUTOPLAY_QUERY"] = "daft punk one more time"
        app.launch()
        XCTAssertTrue(app.buttons["miniPlayer"].waitForExistence(timeout: 40), "nothing started playing")
        Thread.sleep(forTimeInterval: 6)
        return app.buttons["miniPlayer"].label
    }

    private func currentTitle() -> String {
        let app = XCUIApplication()
        app.activate()
        XCTAssertTrue(app.buttons["miniPlayer"].waitForExistence(timeout: 10))
        return app.buttons["miniPlayer"].label
    }

    private func addSmallWidget() {
        springboard.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.55)).press(forDuration: 2)
        Thread.sleep(forTimeInterval: 1.5)
        let edit = springboard.buttons["Edit"]
        if edit.waitForExistence(timeout: 3) {
            edit.tap()
            Thread.sleep(forTimeInterval: 1)
        }
        springboard.buttons.matching(NSPredicate(format: "label CONTAINS[c] 'Widget'")).firstMatch.tap()
        Thread.sleep(forTimeInterval: 2)
        let search = springboard.searchFields.firstMatch
        if search.waitForExistence(timeout: 5) {
            search.tap()
            search.typeText("TuneUp")
            Thread.sleep(forTimeInterval: 1.5)
        }
        galleryEntry.tap()
        Thread.sleep(forTimeInterval: 2)
        // Small is the first page.
        springboard.descendants(matching: .any)
            .matching(NSPredicate(format: "label CONTAINS[c] 'Add Widget'")).firstMatch.tap()
        Thread.sleep(forTimeInterval: 2)
        let done = springboard.buttons["Done"]
        if done.waitForExistence(timeout: 3) { done.tap() } else { XCUIDevice.shared.press(.home) }
        Thread.sleep(forTimeInterval: 3)
    }
}

// MARK: - Landscape

final class TuneUpLandscapeUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() {
        continueAfterFailure = false
        app = XCUIApplication()
    }

    override func tearDown() {
        XCUIDevice.shared.orientation = .portrait
    }

    private func pause(_ seconds: TimeInterval) {
        RunLoop.current.run(until: Date().addingTimeInterval(seconds))
    }

    private func snapshot(_ name: String) {
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    /// Every main control must be on screen and tappable in landscape, not cut off.
    private func assertHittable(_ element: XCUIElement, _ what: String) {
        XCTAssertTrue(element.waitForExistence(timeout: 10), "\(what) missing in landscape")
        XCTAssertTrue(element.isHittable, "\(what) not reachable in landscape")
    }

    func testLandscapeLayouts() {
        app.launchEnvironment["TUNEUP_AUTOPLAY_QUERY"] = "daft punk one more time"
        app.launchEnvironment["TUNEUP_OPEN_PLAYER"] = "1"
        app.launch()
        let playPause = app.buttons["playPause"]
        XCTAssertTrue(playPause.waitForExistence(timeout: 40))
        let started = NSPredicate(format: "label == 'Pause'")
        expectation(for: started, evaluatedWith: playPause)
        waitForExpectations(timeout: 40)

        XCUIDevice.shared.orientation = .landscapeLeft
        pause(2)
        snapshot("1-now-playing")
        assertHittable(app.sliders["scrubber"], "scrubber")
        assertHittable(playPause, "play/pause")
        assertHittable(app.buttons["nextTrack"], "next")
        assertHittable(app.buttons["previousTrack"], "previous")
        assertHittable(app.buttons["Up Next"], "Up Next")
        assertHittable(app.buttons["likeButton"], "like")
        assertHittable(app.buttons["More"], "more menu")

        // The slider seeks on the first drag in landscape too.
        let slider = app.sliders["scrubber"]
        slider.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.5))
            .press(forDuration: 0.05, thenDragTo: slider.coordinate(withNormalizedOffset: CGVector(dx: 0.6, dy: 0.5)))
        pause(1.5)
        let seconds: (String) -> Double = { text in
            text.trimmingCharacters(in: CharacterSet(charactersIn: "-")).split(separator: ":")
                .compactMap { Double($0) }.reduce(0) { $0 * 60 + $1 }
        }
        let elapsed = seconds(app.staticTexts["elapsedTime"].label)
        let total = elapsed + seconds(app.staticTexts["remainingTime"].label)
        XCTAssertEqual(elapsed / total, 0.6, accuracy: 0.07, "landscape drag didn't seek (\(elapsed)/\(total))")

        // Controls still work after rotating.
        playPause.tap()
        expectation(for: NSPredicate(format: "label == 'Play'"), evaluatedWith: playPause)
        waitForExpectations(timeout: 10)
        playPause.tap()

        app.buttons["Up Next"].tap()
        XCTAssertTrue(app.navigationBars["Queue"].waitForExistence(timeout: 5))
        pause(1)
        snapshot("2-queue")
        app.buttons["closeQueue"].tap()
        pause(1)

        app.buttons["Close"].firstMatch.tap()
        pause(1.5)
        snapshot("3-search")
        assertHittable(app.buttons["miniPlayer"], "mini player")

        app.tabBars.buttons["Library"].firstMatch.tap()
        pause(1.5)
        snapshot("4-library")
        app.tabBars.buttons["Settings"].firstMatch.tap()
        pause(1.5)
        snapshot("5-settings")

        // Back to portrait: nothing stuck in the landscape layout.
        XCUIDevice.shared.orientation = .portrait
        pause(1.5)
        app.buttons["miniPlayer"].tap()
        assertHittable(app.sliders["scrubber"], "scrubber after rotating back")
        snapshot("6-portrait-again")
    }
}
