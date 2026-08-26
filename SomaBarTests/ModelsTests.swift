import XCTest
import UserNotifications
@testable import SomaBar

final class ModelsTests: XCTestCase {
    // MARK: - Notification authorization

    func testNotificationAuthorizationStatusMapping() {
        XCTAssertEqual(TrackNotifier.authorizationState(for: .authorized), .allowed)
        XCTAssertEqual(TrackNotifier.authorizationState(for: .provisional), .allowed)
        XCTAssertEqual(TrackNotifier.authorizationState(for: .notDetermined), .notDetermined)
        XCTAssertEqual(TrackNotifier.authorizationState(for: .denied), .denied)
    }

    func testNotificationSettingsURLTargetsSomaBar() {
        XCTAssertEqual(
            TrackNotifier.notificationSettingsURL(bundleIdentifier: "com.somabar.app").absoluteString,
            "x-apple.systempreferences:com.apple.Notifications-Settings.extension?id=com.somabar.app"
        )
        XCTAssertEqual(
            TrackNotifier.notificationSettingsURL(bundleIdentifier: nil).absoluteString,
            "x-apple.systempreferences:com.apple.Notifications-Settings.extension"
        )
    }

    // MARK: - Sleep timer input

    func testSleepTimerInputSanitizesCharactersAndExtraPeriods() {
        XCTAssertEqual(SleepTimerInput.sanitized("a1.2x.3"), "1.23")
        XCTAssertEqual(SleepTimerInput.sanitized(".1"), ".1")
        XCTAssertEqual(SleepTimerInput.sanitized("12"), "12")
    }

    func testSleepTimerInputAcceptsPositiveDecimalsOnly() {
        XCTAssertEqual(SleepTimerInput.minutes(from: "0.1"), 0.1)
        XCTAssertEqual(SleepTimerInput.minutes(from: ".1"), 0.1)
        XCTAssertEqual(SleepTimerInput.minutes(from: "1."), 1)
        XCTAssertNil(SleepTimerInput.minutes(from: ""))
        XCTAssertNil(SleepTimerInput.minutes(from: "."))
        XCTAssertNil(SleepTimerInput.minutes(from: "0"))
    }

    func testSleepTimerInputRetainsMaximumAndNormalizesStorage() {
        XCTAssertEqual(SleepTimerInput.effectiveMinutes(from: "900"), 720)
        XCTAssertEqual(SleepTimerInput.storedValue(for: 720), "720")
        XCTAssertEqual(SleepTimerInput.storedValue(for: 0.1), "0.1")
    }

    @MainActor
    func testDecimalSleepTimerBuildsSixSecondDeadline() {
        let timer = SleepTimer()
        let before = Date()
        timer.start(minutes: 0.1)
        let interval = timer.endDate?.timeIntervalSince(before)
        XCTAssertNotNil(interval)
        XCTAssertEqual(interval!, 6, accuracy: 0.1)
        timer.cancel()
    }

    // MARK: - Menu-bar line composition

    @MainActor
    func testMenuBarLineOneUsesChannelThenSomaFM() {
        XCTAssertEqual(
            AppState.composeMenuBarLine1(
                channel: "Groove Salad", showChannel: true, showSite: true
            ),
            "Groove Salad · SomaFM"
        )
    }

    @MainActor
    func testMenuBarLineOneHonorsIndependentChannelAndSiteToggles() {
        XCTAssertEqual(
            AppState.composeMenuBarLine1(
                channel: "Groove Salad", showChannel: true, showSite: false
            ),
            "Groove Salad"
        )
        XCTAssertEqual(
            AppState.composeMenuBarLine1(
                channel: "Groove Salad", showChannel: false, showSite: true
            ),
            "SomaFM"
        )
        XCTAssertNil(
            AppState.composeMenuBarLine1(
                channel: "Groove Salad", showChannel: false, showSite: false
            )
        )
    }

    @MainActor
    func testMenuBarLineOneSkipsEmptyChannelAndTruncatesCombinedLabel() {
        XCTAssertEqual(
            AppState.composeMenuBarLine1(
                channel: "", showChannel: true, showSite: true
            ),
            "SomaFM"
        )
        let composed = AppState.composeMenuBarLine1(
            channel: String(repeating: "A", count: 35),
            showChannel: true,
            showSite: true
        )
        XCTAssertEqual(composed?.count, 35)
        XCTAssertTrue(composed?.hasSuffix("…") == true)
    }

    func testMenuBarComponentOrderNormalizesStoredValues() {
        XCTAssertEqual(MenuBarComponent.decodedOrder(nil), MenuBarComponent.defaultOrder)
        XCTAssertEqual(
            MenuBarComponent.decodedOrder("song,station,song,unknown"),
            [.song, .station, .site, .artist]
        )
        XCTAssertEqual(
            MenuBarComponent.encodedOrder([.artist, .song, .site, .station]),
            "artist,song,site,station"
        )
    }

    func testMenuBarComponentOrderPersistsThroughPrefs() {
        let saved = Prefs.string(.menuBarComponentOrder)
        defer { Prefs.set(saved, for: .menuBarComponentOrder) }

        Prefs.set("song,artist,site,station", for: .menuBarComponentOrder)
        XCTAssertEqual(MenuBarComponent.storedOrder(), [.song, .artist, .site, .station])
    }

    func testMenuBarComponentSwapExchangesFixedSlots() {
        XCTAssertEqual(
            MenuBarComponent.swapping(.station, with: .song, in: MenuBarComponent.defaultOrder),
            [.song, .site, .artist, .station]
        )
    }

    @MainActor
    func testReorderedMenuBarLinesUseSemanticSeparators() {
        let lines = AppState.composeMenuBarLines(
            order: [.song, .artist, .station, .site],
            station: "Groove Salad", site: "SomaFM",
            artist: "Boards of Canada", song: "Roygbiv",
            showStation: true, showSite: true,
            showArtist: true, showSong: true
        )
        XCTAssertEqual(lines.line1, "Roygbiv – Boards of Canada")
        XCTAssertEqual(lines.line2, "Groove Salad · SomaFM")
    }

    @MainActor
    func testReorderedMenuBarLinesSkipHiddenAndLoadingComponents() {
        let lines = AppState.composeMenuBarLines(
            order: [.song, .artist, .station, .site],
            station: "Groove Salad", site: "SomaFM",
            artist: "Boards of Canada", song: "Loading...",
            showStation: false, showSite: true,
            showArtist: true, showSong: true
        )
        XCTAssertEqual(lines.line1, "Boards of Canada")
        XCTAssertEqual(lines.line2, "SomaFM")
    }

    /// The settings simulation draws the parts and the status item draws the
    /// joined line. Rejoining the parts must reproduce the line exactly, or the
    /// two drift apart.
    @MainActor
    func testMenuBarPartsRejoinToTheComposedLines() {
        func assertRejoins(
            order: [MenuBarComponent],
            station: String?, site: String?, artist: String?, song: String?,
            showStation: Bool = true, showSite: Bool = true,
            showArtist: Bool = true, showSong: Bool = true,
            line: UInt = #line
        ) -> (line1: String?, line2: String?) {
            let lines = AppState.composeMenuBarLines(
                order: order, station: station, site: site, artist: artist, song: song,
                showStation: showStation, showSite: showSite,
                showArtist: showArtist, showSong: showSong
            )
            let parts = AppState.composeMenuBarParts(
                order: order, station: station, site: site, artist: artist, song: song,
                showStation: showStation, showSite: showSite,
                showArtist: showArtist, showSong: showSong
            )
            func join(_ parts: [MenuBarPart]) -> String? {
                parts.isEmpty ? nil : parts.map { $0.separatorBefore + $0.text }.joined()
            }
            XCTAssertEqual(join(parts.line1), lines.line1, line: line)
            XCTAssertEqual(join(parts.line2), lines.line2, line: line)
            return lines
        }

        // Untruncated, both separator flavours.
        _ = assertRejoins(
            order: [.song, .artist, .station, .site],
            station: "Groove Salad", site: "SomaFM",
            artist: "Boards of Canada", song: "Roygbiv"
        )

        // The cut lands inside a component.
        _ = assertRejoins(
            order: MenuBarComponent.defaultOrder,
            station: String(repeating: "A", count: 20), site: String(repeating: "B", count: 20),
            artist: "Boards of Canada", song: "Roygbiv"
        )

        // The cut lands inside the " · " separator, orphaning it and the
        // ellipsis from any surviving part — the case the mapping must repair.
        let straddle = assertRejoins(
            order: MenuBarComponent.defaultOrder,
            station: String(repeating: "A", count: 33), site: "SomaFM",
            artist: "Boards of Canada", song: "Roygbiv"
        )
        XCTAssertEqual(straddle.line1?.count, 35)
        XCTAssertTrue(straddle.line1?.hasSuffix("…") == true)

        // Hidden components drop out of the parts entirely.
        _ = assertRejoins(
            order: MenuBarComponent.defaultOrder,
            station: "Groove Salad", site: "SomaFM",
            artist: "Boards of Canada", song: "Roygbiv",
            showStation: false, showSong: false
        )
    }

    func testSiteComponentDefaultsOnForFreshInstall() {
        withIsolatedSomaPreferences {
            XCTAssertTrue(Prefs.bool(.menuBarShowSite, default: true))
            XCTAssertEqual(Prefs.rawRead(Prefs.Key.defaultsV2.rawValue), "1")
            XCTAssertNil(Prefs.rawRead(Prefs.Key.menuBarShowSite.rawValue))
        }
    }

    func testSiteComponentMigratesOffForExistingInstall() {
        withIsolatedSomaPreferences {
            Prefs.rawSave(Prefs.Key.lastStationId.rawValue, "groovesalad")

            XCTAssertFalse(Prefs.bool(.menuBarShowSite, default: true))
            XCTAssertEqual(Prefs.rawRead(Prefs.Key.menuBarShowSite.rawValue), "0")
        }
    }

    func testSiteComponentMigrationPreservesExplicitValue() {
        withIsolatedSomaPreferences {
            Prefs.rawSave(Prefs.Key.lastStationId.rawValue, "groovesalad")
            Prefs.rawSave(Prefs.Key.menuBarShowSite.rawValue, "1")

            XCTAssertTrue(Prefs.bool(.menuBarShowSite, default: true))
            XCTAssertEqual(Prefs.rawRead(Prefs.Key.menuBarShowSite.rawValue), "1")
        }
    }

    private func withIsolatedSomaPreferences(_ body: () -> Void) {
        let defaults = UserDefaults.standard
        let prefix = "com.somabar."
        let snapshot = defaults.dictionaryRepresentation().filter { $0.key.hasPrefix(prefix) }
        for key in snapshot.keys {
            defaults.removeObject(forKey: key)
        }
        defer {
            for key in defaults.dictionaryRepresentation().keys where key.hasPrefix(prefix) {
                defaults.removeObject(forKey: key)
            }
            for (key, value) in snapshot {
                defaults.set(value, forKey: key)
            }
        }
        body()
    }

    // MARK: - NowPlaying.formatTime

    func testFormatTime() {
        XCTAssertEqual(NowPlaying.formatTime(0), "0:00")
        XCTAssertEqual(NowPlaying.formatTime(5), "0:05")
        XCTAssertEqual(NowPlaying.formatTime(65), "1:05")
        XCTAssertEqual(NowPlaying.formatTime(600), "10:00")
    }

    // MARK: - TrackArt (URL passthrough)

    func testStoragePathIsFullURL() {
        let url = URL(string: "https://api.somafm.com/logos/256/groovesalad256.png")!
        XCTAssertEqual(TrackArt.storagePath(from: url), url.absoluteString)
    }

    func testUrlFromStoredRoundTrips() {
        let original = URL(string: "https://api.somafm.com/logos/256/groovesalad256.png")!
        XCTAssertEqual(TrackArt.url(fromStored: TrackArt.storagePath(from: original)), original)
    }

    func testUrlFromStoredEmptyIsNil() {
        XCTAssertNil(TrackArt.url(fromStored: nil))
        XCTAssertNil(TrackArt.url(fromStored: ""))
    }

    // MARK: - Channel decoding (channels.json)

    /// Trimmed from the live feed. The critical quirk: every scalar is a JSON
    /// string, including listeners and updated.
    private static let channelJSON = Data("""
    {"channels": [
      {
        "id": "groovesalad",
        "title": "Groove Salad",
        "description": "A nicely chilled plate of ambient/downtempo beats and grooves.",
        "dj": "Rusty Hodge",
        "djmail": "rusty@somafm.com",
        "genre": "ambient|electronic",
        "image": "https://api.somafm.com/logos/120/groovesalad120.png",
        "largeimage": "https://api.somafm.com/logos/256/groovesalad256.png",
        "xlimage": "https://api.somafm.com/logos/512/groovesalad512.png",
        "twitter": "",
        "updated": "1780812672",
        "playlists": [
          { "url": "https://api.somafm.com/groovesalad256.pls", "format": "mp3", "quality": "highest" },
          { "url": "https://api.somafm.com/groovesalad130.pls", "format": "aac", "quality": "highest" },
          { "url": "https://api.somafm.com/groovesalad64.pls", "format": "aacp", "quality": "high" },
          { "url": "https://api.somafm.com/groovesalad32.pls", "format": "aacp", "quality": "low" }
        ],
        "preroll": [],
        "listeners": "1971",
        "lastPlaying": "Thomas Lemmer & Andreas Bach - Deep Ocean"
      },
      {
        "id": "minimal",
        "title": "Minimal Channel",
        "description": "",
        "dj": "",
        "djmail": "",
        "genre": "ambient",
        "image": "https://api.somafm.com/logos/120/minimal120.jpg",
        "largeimage": "",
        "xlimage": "",
        "twitter": "",
        "updated": "1674955401",
        "playlists": [
          { "url": "https://api.somafm.com/minimal.pls", "format": "mp3", "quality": "highest" }
        ],
        "preroll": [],
        "listeners": "0",
        "lastPlaying": "",
        "featured": "2"
      }
    ]}
    """.utf8)

    func testChannelDecodingHandlesStringScalars() throws {
        let decoded = try JSONDecoder().decode(ChannelsResponse.self, from: Self.channelJSON)
        XCTAssertEqual(decoded.channels.count, 2)

        let groove = decoded.channels[0]
        XCTAssertEqual(groove.id, "groovesalad")
        XCTAssertEqual(groove.name, "Groove Salad")
        XCTAssertEqual(groove.key, "groovesalad")
        XCTAssertEqual(groove.listenerCount, 1971)
        XCTAssertEqual(groove.genres, ["ambient", "electronic"])
        XCTAssertEqual(groove.playlists.count, 4)
        XCTAssertEqual(groove.playlists[0].format, "mp3")
        XCTAssertEqual(groove.playlists[0].quality, "highest")
    }

    func testChannelLogoURLPrefersLargeImage() throws {
        let decoded = try JSONDecoder().decode(ChannelsResponse.self, from: Self.channelJSON)
        XCTAssertEqual(
            decoded.channels[0].logoURL?.absoluteString,
            "https://api.somafm.com/logos/256/groovesalad256.png"
        )
        XCTAssertEqual(
            decoded.channels[0].xlLogoURL?.absoluteString,
            "https://api.somafm.com/logos/512/groovesalad512.png"
        )
    }

    func testChannelLogoURLFallsBackWhenLargerSizesEmpty() throws {
        let decoded = try JSONDecoder().decode(ChannelsResponse.self, from: Self.channelJSON)
        // largeimage/xlimage are "" — empty strings make no URL, so the
        // 120px image is the fallback.
        XCTAssertEqual(
            decoded.channels[1].logoURL?.absoluteString,
            "https://api.somafm.com/logos/120/minimal120.jpg"
        )
    }

    func testChannelPrimaryGenreAndListenersLabel() throws {
        let decoded = try JSONDecoder().decode(ChannelsResponse.self, from: Self.channelJSON)

        // First pipe segment, capitalized.
        XCTAssertEqual(decoded.channels[0].primaryGenre, "Ambient")
        // 1971 truncates to tenths of a thousand, with a locale-appropriate
        // decimal separator ("1.9k" in en_US).
        XCTAssertEqual(
            decoded.channels[0].listenersLabel,
            "\(1.9.formatted(.number.precision(.fractionLength(1))))k listeners"
        )
        // A zero reading means offline, not an audience of none.
        XCTAssertNil(decoded.channels[1].listenersLabel)

        // Missing and empty genres both read as Other.
        let bare = Channel(
            id: "x", title: "X", description: nil, dj: nil, genre: nil,
            image: nil, largeimage: nil, xlimage: nil,
            listeners: nil, lastPlaying: nil, playlists: []
        )
        XCTAssertEqual(bare.primaryGenre, "Other")
        let empty = Channel(
            id: "y", title: "Y", description: nil, dj: nil, genre: "",
            image: nil, largeimage: nil, xlimage: nil,
            listeners: nil, lastPlaying: nil, playlists: []
        )
        XCTAssertEqual(empty.primaryGenre, "Other")
    }

    func testListenersLabelPluralizesAbbreviatesAndDropsMissingReadings() {
        func label(_ listeners: String?) -> String? {
            Channel(
                id: "x", title: "X", description: nil, dj: nil, genre: nil,
                image: nil, largeimage: nil, xlimage: nil,
                listeners: listeners, lastPlaying: nil, playlists: []
            ).listenersLabel
        }

        XCTAssertEqual(label("1"), "1 listener")
        XCTAssertEqual(label("2"), "2 listeners")
        XCTAssertEqual(label("796"), "796 listeners")
        XCTAssertEqual(label("999"), "999 listeners")

        // At 1000 the count switches to truncated tenths of a thousand.
        let point = 1.0.formatted(.number.precision(.fractionLength(1)))
        XCTAssertEqual(label("1000"), "\(point)k listeners")
        XCTAssertEqual(
            label("1923"),
            "\(1.9.formatted(.number.precision(.fractionLength(1))))k listeners"
        )
        // Truncation, not rounding: 1971 stays at 1.9k.
        XCTAssertEqual(
            label("1971"),
            "\(1.9.formatted(.number.precision(.fractionLength(1))))k listeners"
        )

        // No reading at all — the caller drops the clause rather than
        // rendering a placeholder.
        XCTAssertNil(label(nil))
        XCTAssertNil(label(""))
        XCTAssertNil(label("n/a"))
        XCTAssertNil(label("0"))
    }

    /// The row shows the bare number against a headphones glyph, so it needs
    /// the abbreviation without the unit word — but the same readings that
    /// drop the spelled-out label have to drop this one too.
    func testListenersCompactIsTheNumberWithoutTheUnitWord() {
        func compact(_ listeners: String?) -> String? {
            Channel(
                id: "x", title: "X", description: nil, dj: nil, genre: nil,
                image: nil, largeimage: nil, xlimage: nil,
                listeners: listeners, lastPlaying: nil, playlists: []
            ).listenersCompact
        }

        XCTAssertEqual(compact("1"), "1")
        XCTAssertEqual(compact("796"), "796")
        XCTAssertEqual(compact("999"), "999")

        let onePointOh = 1.0.formatted(.number.precision(.fractionLength(1)))
        let onePointNine = 1.9.formatted(.number.precision(.fractionLength(1)))
        XCTAssertEqual(compact("1000"), "\(onePointOh)k")
        XCTAssertEqual(compact("1923"), "\(onePointNine)k")
        // Truncation, not rounding — same rule as listenersLabel.
        XCTAssertEqual(compact("1971"), "\(onePointNine)k")

        XCTAssertNil(compact(nil))
        XCTAssertNil(compact(""))
        XCTAssertNil(compact("n/a"))
        XCTAssertNil(compact("0"))
    }

    /// String.capitalized uppercases the first *letter*, not the first
    /// character, so "70s" came out as "70S" in the list and the tooltip.
    func testGenreCapitalizationLeavesADigitLeadingGenreAlone() {
        let channel = Self.channel(genre: "70s|rock")
        XCTAssertEqual(channel.primaryGenre, "70s")
        XCTAssertEqual(channel.genresDisplay, "70s · Rock")
    }

    func testGenresDisplayListsEveryGenre() {
        XCTAssertEqual(
            Self.channel(genre: "ambient|electronic").genresDisplay,
            "Ambient · Electronic"
        )
        XCTAssertEqual(Self.channel(genre: "jazz").genresDisplay, "Jazz")
        // An ungenred channel contributes nothing rather than "Other" — the
        // tooltip drops the clause, it doesn't label the absence.
        XCTAssertEqual(Self.channel(genre: nil).genresDisplay, "")
        XCTAssertEqual(Self.channel(genre: "").genresDisplay, "")
    }

    /// The row abbreviates; the tooltip does not. Same pluralization, same
    /// nil-on-no-reading rule.
    func testListenersLabelExactKeepsFullPrecision() {
        func exact(_ listeners: String?) -> String? {
            Self.channel(listeners: listeners).listenersLabelExact
        }

        XCTAssertEqual(exact("1"), "1 listener")
        XCTAssertEqual(exact("796"), "796 listeners")
        XCTAssertEqual(
            exact("1199"),
            "\(1199.formatted(.number.grouping(.automatic))) listeners"
        )
        // Where listenersLabel would say "1.9k", this stays at the reading.
        let channel = Self.channel(listeners: "1971")
        XCTAssertEqual(
            channel.listenersLabelExact,
            "\(1971.formatted(.number.grouping(.automatic))) listeners"
        )
        XCTAssertNotEqual(channel.listenersLabelExact, channel.listenersLabel)

        XCTAssertNil(exact(nil))
        XCTAssertNil(exact(""))
        XCTAssertNil(exact("n/a"))
        XCTAssertNil(exact("0"))
    }

    func testTooltipCarriesNameGenresCountAndDescription() {
        let full = Self.channel(
            title: "Groove Salad",
            description: "A nicely chilled plate of ambient/downtempo beats.",
            genre: "ambient|electronic",
            listeners: "1199"
        )
        XCTAssertEqual(full.tooltipText, """
            Groove Salad
            Ambient · Electronic · \(1199.formatted(.number.grouping(.automatic))) listeners

            A nicely chilled plate of ambient/downtempo
            beats.
            """)

        // Each part drops out on its own, and the blank line goes with the
        // description rather than being left dangling.
        XCTAssertEqual(
            Self.channel(title: "X", description: "Desc.", genre: nil, listeners: "5").tooltipText,
            "X\n5 listeners\n\nDesc."
        )
        XCTAssertEqual(
            Self.channel(title: "X", description: "Desc.", genre: "jazz", listeners: "0").tooltipText,
            "X\nJazz\n\nDesc."
        )
        XCTAssertEqual(
            Self.channel(title: "X", description: nil, genre: "jazz", listeners: "5").tooltipText,
            "X\nJazz · 5 listeners"
        )
        XCTAssertEqual(
            Self.channel(title: "X", description: "", genre: nil, listeners: nil).tooltipText,
            "X"
        )
    }

    func testDescriptionIsTrimmedSoTheTooltipHasNoTrailingBlankLines() {
        // The feed ships these unsanitized — trailing spaces on several
        // channels, trailing newlines on others. `.help` renders both verbatim.
        XCTAssertEqual(
            Self.channel(description: "We've got you covered. ").descriptionText,
            "We've got you covered."
        )
        XCTAssertEqual(
            Self.channel(description: "\nAtmospheric textures.\n\n").descriptionText,
            "Atmospheric textures."
        )
        XCTAssertEqual(
            Self.channel(description: "Desc.\n\n", listeners: "5").tooltipText,
            "X\n5 listeners\n\nDesc."
        )

        // Whitespace-only is nothing at all, so the blank separator line goes
        // with it instead of dangling off the end.
        XCTAssertNil(Self.channel(description: "  \n ").descriptionText)
        XCTAssertNil(Self.channel(description: "").descriptionText)
        XCTAssertNil(Self.channel(description: nil).descriptionText)
        XCTAssertEqual(Self.channel(description: " \n", listeners: "5").tooltipText, "X\n5 listeners")
    }

    func testTooltipWrapsDescriptionsWithoutReservingATrailingLine() {
        let droneZone = Self.channel(
            title: "Drone Zone",
            description: "Served best chilled, safe with most medications. Atmospheric textures with minimal beats.",
            genre: "ambient",
            listeners: "836"
        )
        XCTAssertEqual(droneZone.tooltipText, """
            Drone Zone
            Ambient · 836 listeners

            Served best chilled, safe with most medications.
            Atmospheric textures with minimal beats.
            """)
        XCTAssertFalse(droneZone.tooltipText.hasSuffix("\n"))

        let grooveSaladClassic = Self.channel(
            title: "Groove Salad Classic",
            description: "The classic (early 2000s) version of a nicely chilled plate of ambient/downtempo beats and grooves.",
            genre: "ambient|electronic",
            listeners: "320"
        )
        XCTAssertEqual(grooveSaladClassic.tooltipText, """
            Groove Salad Classic
            Ambient · Electronic · 320 listeners

            The classic (early 2000s) version of a nicely
            chilled plate of ambient/downtempo beats and
            grooves.
            """)
    }

    func testNameAndGenresAreTrimmedToo() {
        XCTAssertEqual(Self.channel(title: " Drone Zone\n").name, "Drone Zone")

        // A spaced or trailing delimiter would otherwise indent the row's genre
        // and leave an empty slot in the tooltip's dot-separated run.
        let spaced = Self.channel(genre: "ambient | electronic|")
        XCTAssertEqual(spaced.genres, ["ambient", "electronic"])
        XCTAssertEqual(spaced.primaryGenre, "Ambient")
        XCTAssertEqual(spaced.genresDisplay, "Ambient · Electronic")
        XCTAssertEqual(Self.channel(genre: " | ").primaryGenre, "Other")
    }

    private static func channel(
        title: String = "X",
        description: String? = nil,
        genre: String? = nil,
        listeners: String? = nil
    ) -> Channel {
        Channel(
            id: "x", title: title, description: description, dj: nil, genre: genre,
            image: nil, largeimage: nil, xlimage: nil,
            listeners: listeners, lastPlaying: nil, playlists: []
        )
    }

    func testChannelEqualityIsById() throws {
        let decoded = try JSONDecoder().decode(ChannelsResponse.self, from: Self.channelJSON)
        XCTAssertEqual(decoded.channels[0], decoded.channels[0])
        XCTAssertNotEqual(decoded.channels[0], decoded.channels[1])
    }

    // MARK: - Songs decoding (songs/{id}.json)

    func testSongsResponseDecoding() throws {
        let json = Data("""
        {"id": "groovesalad", "songs": [
          {"title": "From Zen To Fit", "artist": "Trestal", "album": "Chillville",
           "albumArt": "", "date": "1785444534"},
          {"title": "Dope", "artist": "Kruder & Dorfmeister", "album": "",
           "albumArt": "", "date": "1785442911"}
        ]}
        """.utf8)
        let decoded = try JSONDecoder().decode(SongsResponse.self, from: json)
        XCTAssertEqual(decoded.songs.count, 2)
        XCTAssertEqual(decoded.songs[0].artist, "Trestal")
        XCTAssertEqual(decoded.songs[0].album, "Chillville")
        XCTAssertEqual(decoded.songs[0].date, "1785444534")
    }

    // MARK: - StreamQuality

    func testStreamQualityTierMapping() {
        XCTAssertNil(StreamQuality.best.tier)
        XCTAssertEqual(StreamQuality.aacHighest.tier?.format, "aac")
        XCTAssertEqual(StreamQuality.aacHighest.tier?.quality, "highest")
        XCTAssertEqual(StreamQuality.aacpHigh.tier?.format, "aacp")
        XCTAssertEqual(StreamQuality.aacpHigh.tier?.quality, "high")
    }

    func testStreamQualityFromStoredMigratesLegacyValues() {
        // Old builds stored raw SomaFM tiers.
        XCTAssertEqual(StreamQuality.fromStored("mp3_highest"), .best)
        XCTAssertEqual(StreamQuality.fromStored("aacp_low"), .aacpHigh)
        // Current values pass through.
        XCTAssertEqual(StreamQuality.fromStored("best"), .best)
        XCTAssertEqual(StreamQuality.fromStored("aac_highest"), .aacHighest)
        XCTAssertEqual(StreamQuality.fromStored("aacp_high"), .aacpHigh)
        // Unknown/missing yields nil so callers apply the default.
        XCTAssertNil(StreamQuality.fromStored("premium_high"))
        XCTAssertNil(StreamQuality.fromStored(nil))
    }
}
