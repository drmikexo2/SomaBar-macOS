import XCTest
@testable import SomaBar

// AppState is @MainActor, so its statics are too.
@MainActor
final class ChannelListTests: XCTestCase {
    private func channel(
        id: String, name: String, genre: String? = nil, listeners: String? = nil
    ) -> Channel {
        Channel(
            id: id, title: name, description: nil, dj: nil, genre: genre,
            image: nil, largeimage: nil, xlimage: nil,
            listeners: listeners, lastPlaying: nil, playlists: []
        )
    }

    private var channels: [Channel] {
        [
            channel(id: "chillout", name: "Chillout"),
            channel(id: "ambient", name: "Ambient"),
            channel(id: "sleep", name: "Sleep"),
        ]
    }

    // MARK: - Channel list

    func testSearchFiltersList() {
        let filtered = AppState.filteredChannels(channels: channels, searchText: "chill")
        XCTAssertEqual(filtered.map(\.name), ["Chillout"])
    }

    func testSearchIsCaseInsensitive() {
        let filtered = AppState.filteredChannels(channels: channels, searchText: "AMBIENT")
        XCTAssertEqual(filtered.map(\.name), ["Ambient"])
    }

    // MARK: - Popularity sort

    func testPopularitySortsByListenersDescending() {
        let list = [
            channel(id: "quiet", name: "Quiet", listeners: "12"),
            channel(id: "big", name: "Big", listeners: "1971"),
            channel(id: "mid", name: "Mid", listeners: "350"),
        ]
        let sorted = AppState.filteredChannels(channels: list, searchText: "")
        XCTAssertEqual(sorted.map(\.id), ["big", "mid", "quiet"])
    }

    func testPopularityTiesBreakAlphabetically() {
        let list = [
            channel(id: "b", name: "Bravo", listeners: "100"),
            channel(id: "a", name: "Alpha", listeners: "100"),
            channel(id: "c", name: "Charlie", listeners: "200"),
        ]
        let sorted = AppState.filteredChannels(channels: list, searchText: "")
        XCTAssertEqual(sorted.map(\.id), ["c", "a", "b"])
    }

    func testPopularityMissingOrGarbageListenersSortLast() {
        let list = [
            channel(id: "none", name: "Aaa None", listeners: nil),
            channel(id: "real", name: "Real", listeners: "5"),
            channel(id: "junk", name: "Junk", listeners: "n/a"),
        ]
        let sorted = AppState.filteredChannels(channels: list, searchText: "")
        XCTAssertEqual(sorted.map(\.id), ["real", "none", "junk"])
    }

    func testSearchStaysPopularityOrdered() {
        let list = [
            channel(id: "dronezone", name: "Drone Zone", listeners: "800"),
            channel(id: "deepspaceone", name: "Deep Space One", listeners: "350"),
            channel(id: "groovesalad", name: "Groove Salad", listeners: "1971"),
        ]
        let filtered = AppState.filteredChannels(channels: list, searchText: "one")
        XCTAssertEqual(filtered.map(\.id), ["dronezone", "deepspaceone"])
    }

    // MARK: - RecentStation id

    func testRecentStationIdIsChannelId() {
        let recent = RecentStation(channelId: "groovesalad", name: "Groove Salad")
        XCTAssertEqual(recent.id, "groovesalad")
    }

    // MARK: - Favorite toggling (id-based overload)

    // Favorites persist in Prefs — snapshot and restore around each test.
    private func withFavoritesPrefSnapshot(_ body: () -> Void) {
        let saved = Prefs.stringArray(.favoriteStationIds)
        defer { Prefs.set(saved, for: .favoriteStationIds) }
        body()
    }

    func testToggleFavoriteByIdMatchesChannelOverload() {
        withFavoritesPrefSnapshot {
            let state = AppState()
            let ch = channel(id: "teststation", name: "Test Station")

            state.toggleFavorite(channelId: ch.id, name: ch.name)
            XCTAssertTrue(state.favoriteIds.contains(ch.id))
            XCTAssertTrue(Prefs.stringSet(.favoriteStationIds).contains(ch.id))

            // The Channel overload must undo the id-based toggle symmetrically
            state.toggleFavorite(ch)
            XCTAssertFalse(state.favoriteIds.contains(ch.id))
            XCTAssertFalse(Prefs.stringSet(.favoriteStationIds).contains(ch.id))
            XCTAssertTrue(state.sessionUnfavorited.contains(ch.id))
        }
    }

    // MARK: - Favorites manual order

    func testStringArrayRoundTripsUnsorted() {
        withFavoritesPrefSnapshot {
            Prefs.set(["b", "a", "c"], for: .favoriteStationIds)
            XCTAssertEqual(Prefs.stringArray(.favoriteStationIds), ["b", "a", "c"])
        }
    }

    func testStringArrayDedupesKeepingFirstOccurrence() {
        withFavoritesPrefSnapshot {
            Prefs.set(["b", "a", "b", "c", "a"], for: .favoriteStationIds)
            XCTAssertEqual(Prefs.stringArray(.favoriteStationIds), ["b", "a", "c"])
        }
    }

    func testLegacySortedSetLoadsAsAlphabeticalOrder() {
        withFavoritesPrefSnapshot {
            // Old builds persisted via the Set overload, which sorts.
            Prefs.set(Set(["sleep", "ambient", "chillout"]), for: .favoriteStationIds)

            let state = AppState()
            state.loadFavorites()
            XCTAssertEqual(state.favoriteOrder, ["ambient", "chillout", "sleep"])
        }
    }

    func testAbsentPrefLoadsEmpty() {
        withFavoritesPrefSnapshot {
            Prefs.set(nil as String?, for: .favoriteStationIds)
            let state = AppState()
            state.loadFavorites()
            XCTAssertEqual(state.favoriteOrder, [])
        }
    }

    func testNewFavoriteAppendsToEnd() {
        withFavoritesPrefSnapshot {
            let state = AppState()
            state.favoriteOrder = ["sleep", "ambient"]

            state.toggleFavorite(channelId: "chillout", name: "Chillout")
            XCTAssertEqual(state.favoriteOrder, ["sleep", "ambient", "chillout"])
            XCTAssertEqual(Prefs.stringArray(.favoriteStationIds), ["sleep", "ambient", "chillout"])
        }
    }

    func testUnfavoriteKeepsSlotButIsNotPersisted() {
        withFavoritesPrefSnapshot {
            let state = AppState()
            state.favoriteOrder = ["sleep", "ambient", "chillout"]

            state.toggleFavorite(channelId: "ambient", name: "Ambient")
            // Ghost keeps its display slot...
            XCTAssertEqual(state.favoriteOrder, ["sleep", "ambient", "chillout"])
            XCTAssertFalse(state.favoriteIds.contains("ambient"))
            // ...but persistence drops it.
            XCTAssertEqual(Prefs.stringArray(.favoriteStationIds), ["sleep", "chillout"])

            // Re-favoriting the ghost restores it in place, not at the end.
            state.toggleFavorite(channelId: "ambient", name: "Ambient")
            XCTAssertEqual(state.favoriteOrder, ["sleep", "ambient", "chillout"])
            XCTAssertTrue(state.favoriteIds.contains("ambient"))
            XCTAssertEqual(Prefs.stringArray(.favoriteStationIds), ["sleep", "ambient", "chillout"])
        }
    }

    func testMoveFavoriteTakesTargetSlotAndPersists() {
        withFavoritesPrefSnapshot {
            let state = AppState()
            state.favoriteOrder = ["a", "b", "c", "d"]

            // Dragging up: d lands in b's slot, b and c shift down.
            state.moveFavorite(id: "d", toSlotOf: "b")
            XCTAssertEqual(state.favoriteOrder, ["a", "d", "b", "c"])
            // Dragging down: a lands in c's slot, everything shifts up.
            state.moveFavorite(id: "a", toSlotOf: "c")
            XCTAssertEqual(state.favoriteOrder, ["d", "b", "c", "a"])

            // Each move persists on its own — a drag abandoned outside any
            // drop target must not lose the reorder.
            XCTAssertEqual(Prefs.stringArray(.favoriteStationIds), ["d", "b", "c", "a"])
        }
    }

    func testSortFavoritesByNameResetsOrder() {
        withFavoritesPrefSnapshot {
            let state = AppState()
            state.channels = channels
            state.favoriteOrder = ["sleep", "ghost-station", "chillout", "ambient"]

            state.sortFavoritesByName()
            // Alphabetical by resolved name; unresolvable ids sink to the end.
            XCTAssertEqual(state.favoriteOrder, ["ambient", "chillout", "sleep", "ghost-station"])
            XCTAssertEqual(
                Prefs.stringArray(.favoriteStationIds),
                ["ambient", "chillout", "sleep", "ghost-station"]
            )
        }
    }

    func testFavoriteChannelsFollowManualOrder() {
        withFavoritesPrefSnapshot {
            let state = AppState()
            state.channels = channels
            state.favoriteOrder = ["sleep", "ambient"]

            // The section (and hotkey cycling, which shares this order)
            // must show the manual order, not alphabetical.
            XCTAssertEqual(state.favoriteChannels.map(\.id), ["sleep", "ambient"])
        }
    }

    // MARK: - Playing station reveal

    func testPlayingRevealResolvesFromChannelId() {
        let request = PlayingRevealRequest.resolve(channelID: "groovesalad")
        XCTAssertEqual(request?.channelID, "groovesalad")
        XCTAssertEqual(request?.itemID, "groovesalad")
    }

    func testPlayingRevealNeedsAChannel() {
        XCTAssertNil(PlayingRevealRequest.resolve(channelID: nil))
    }
}
