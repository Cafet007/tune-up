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
