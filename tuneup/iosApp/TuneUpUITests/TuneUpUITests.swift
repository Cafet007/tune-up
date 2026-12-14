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
        XCTAssertEqual(afterSeek / total, 0.5, accuracy: 0.08, "seek didn't land mid-song (\(afterSeek)/\(total))")
        pause(3)
        XCTAssertGreaterThanOrEqual(elapsed, afterSeek - 1, "position snapped back after seeking")
        XCTAssertEqual(elapsed / total, 0.5, accuracy: 0.08)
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
        waitUntil(timeout: 5, "queue is empty") { songs.count >= 2 }
        let before = songs.count
        let removed = songs.element(boundBy: 0).label
        songs.element(boundBy: 0).swipeLeft()
        let delete = list.buttons["Delete"]
        XCTAssertTrue(delete.waitForExistence(timeout: 3), "no Delete swipe action")
        delete.tap()
        waitUntil(timeout: 5, "swipe-to-delete didn't remove the song") { songs.count == before - 1 }
        XCTAssertNotEqual(songs.element(boundBy: 0).label, removed)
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

        // Tap the second song: it plays with the playlist queued.
        let row = songs.element(boundBy: 2)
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
