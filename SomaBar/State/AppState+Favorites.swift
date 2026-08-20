import Foundation
import os

private let log = Logger(subsystem: "com.somabar", category: "AppState")

/// Favorites: purely local — SomaFM has no accounts, so the persisted list in
/// Prefs is the single source of truth. Order is manual (drag to rearrange,
/// new favorites append), like an Apple Music playlist; pre-ordering builds
/// stored a sorted set, which loads as an alphabetical initial order.
extension AppState {
    var favoriteChannels: [Channel] {
        favoriteOrder.compactMap { id in channels.first(where: { $0.id == id }) }
    }

    func loadFavorites() {
        favoriteOrder = Prefs.stringArray(.favoriteStationIds)
    }

    func toggleFavorite(_ channel: Channel) {
        toggleFavorite(channelId: channel.id, name: channel.name)
    }

    /// Id-based variant for rows that don't hold a full Channel (recents).
    func toggleFavorite(channelId: String, name: String) {
        let adding = !favoriteIds.contains(channelId)
        if adding {
            if favoriteOrder.contains(channelId) {
                // A session-unfavorited ghost kept its slot; restore in place.
                sessionUnfavorited.remove(channelId)
            } else {
                favoriteOrder.append(channelId)
            }
        } else {
            // Keep the id in favoriteOrder so the ghost row holds its slot
            // until relaunch; it just stops being persisted.
            sessionUnfavorited.insert(channelId)
        }
        persistFavorites()
        log.info("toggleFavorite: \(adding ? "add" : "remove") \(name, privacy: .public)")
    }

    /// Live reorder during a favorites drag: the dragged favorite takes the
    /// target row's slot and the target shifts toward the vacated gap —
    /// dropEntered semantics. Persists immediately: onDrag has no
    /// drag-cancelled callback, so waiting for performDrop would lose the
    /// order when a drop lands outside a row.
    func moveFavorite(id: String, toSlotOf targetId: String) {
        guard id != targetId,
              let from = favoriteOrder.firstIndex(of: id),
              let to = favoriteOrder.firstIndex(of: targetId)
        else { return }
        favoriteOrder.move(fromOffsets: IndexSet(integer: from), toOffset: to > from ? to + 1 : to)
        persistFavorites()
    }

    func persistFavorites() {
        Prefs.set(favoriteOrder.filter { !sessionUnfavorited.contains($0) }, for: .favoriteStationIds)
    }

    /// Resets the manual order to alphabetical. Ids that don't resolve to a
    /// loaded channel sink to the end rather than being dropped.
    func sortFavoritesByName() {
        favoriteOrder.sort { lhsId, rhsId in
            let lhs = channels.first(where: { $0.id == lhsId })
            let rhs = channels.first(where: { $0.id == rhsId })
            switch (lhs, rhs) {
            case let (lhs?, rhs?): return Self.channelOrder(lhs, rhs)
            case (.some, .none): return true
            case (.none, _): return false
            }
        }
        persistFavorites()
        log.info("sortFavoritesByName")
    }
}
