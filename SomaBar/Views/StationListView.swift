import SwiftUI
import UniformTypeIdentifiers

struct PlayingRevealRequest: Equatable {
    let channelID: String

    var itemID: String { channelID }

    static func resolve(channelID: String?) -> PlayingRevealRequest? {
        guard let channelID else { return nil }
        return PlayingRevealRequest(channelID: channelID)
    }
}

/// Popularity order captured for one open-panel interaction. Listener labels
/// can update in place, but rows already under the pointer or keyboard focus
/// never jump. A newly opened panel builds a new snapshot from fresh counts.
@MainActor
struct ChannelBrowseOrder: Equatable {
    let channelIDs: [String]

    init(channels: [Channel]) {
        channelIDs = channels.sorted(by: AppState.popularityOrder).map(\.id)
    }

    func channels(from latest: [Channel], searchText: String) -> [Channel] {
        let byID = Dictionary(
            latest.map { ($0.id, $0) },
            uniquingKeysWith: { first, _ in first }
        )
        let knownIDs = Set(channelIDs)
        let existing = channelIDs.compactMap { byID[$0] }
        let additions = latest
            .filter { !knownIDs.contains($0.id) }
            .sorted(by: AppState.popularityOrder)
        let ordered = existing + additions
        guard !searchText.isEmpty else { return ordered }
        return ordered.filter { $0.name.localizedCaseInsensitiveContains(searchText) }
    }
}

struct StationListView: View {
    @Environment(AppState.self) private var appState
    @State private var allStationsExpanded = Prefs.bool(.allStationsExpanded, default: true)
    @State private var recentExpanded = Prefs.bool(.recentStationsExpanded, default: true)
    @State private var browseOrder: ChannelBrowseOrder?
    @State private var highlightedChannelID: String?
    @State private var pendingPlayingReveal: PlayingRevealRequest?
    @State private var draggedFavoriteId: String?
    @FocusState private var searchFocused: Bool

    var body: some View {
        VStack(spacing: 0) {
            // Search
            HStack(spacing: 0) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.secondary)
                    .font(.caption2)
                    .frame(width: PanelMetrics.iconSlot, alignment: .center)
                TextField("Search stations...", text: Bindable(appState).searchText)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12))
                    .focused($searchFocused)
                    .onKeyPress(.downArrow) {
                        moveHighlight(by: 1)
                        return .handled
                    }
                    .onKeyPress(.upArrow) {
                        moveHighlight(by: -1)
                        return .handled
                    }
                    .onSubmit {
                        let channels = displayedChannels
                        let selected = highlightedChannelID.flatMap { id in
                            channels.first { $0.id == id }
                        } ?? (appState.searchText.isEmpty ? nil : channels.first)
                        if let selected {
                            appState.playChannel(selected)
                        }
                    }
                    .onExitCommand {
                        appState.searchText = ""
                        highlightedChannelID = nil
                        searchFocused = false
                    }
                if !appState.searchText.isEmpty {
                    Button(action: { appState.searchText = "" }) {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.secondary)
                            .font(.caption)
                    }
                    .buttonStyle(.plain)
                    .padding(.leading, 4)
                }
            }
            .padding(.trailing, 16)
            .padding(.vertical, 6)
            .background(.quaternary.opacity(0.5))

            if appState.isLoading && !appState.channelsLoaded {
                VStack {
                    ProgressView()
                        .controlSize(.small)
                    Text("Loading stations...")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .frame(height: 200)
                .frame(maxWidth: .infinity)
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        // pinnedViews makes the section headers sticky: each
                        // pins at the top until the next header pushes it off
                        LazyVStack(alignment: .leading, spacing: 0, pinnedViews: [.sectionHeaders]) {
                            let searching = !appState.searchText.isEmpty
                            let showFavorites = !searching && !appState.favoriteChannels.isEmpty
                            let showRecents = !searching && !appState.recentStations.isEmpty

                            // Favorites — drag a row to rearrange; the manual
                            // order is the native order (Apple Music model).
                            if showFavorites {
                                Section {
                                    ForEach(appState.favoriteChannels) { item in
                                        ChannelRow(item: item)
                                            .id("fav-\(item.id)")
                                            .onDrag {
                                                draggedFavoriteId = item.id
                                                return NSItemProvider(object: item.id as NSString)
                                            }
                                            .onDrop(of: [.text], delegate: FavoriteDropDelegate(
                                                item: item,
                                                appState: appState,
                                                draggedId: $draggedFavoriteId
                                            ))
                                    }
                                    Divider()
                                        .padding(.top, 8)
                                } header: {
                                    SectionHeader(title: "My Favorites")
                                        .contextMenu {
                                            Button("Sort Favorites by Name") {
                                                appState.sortFavoritesByName()
                                            }
                                        }
                                        .help("Drag favorites to reorder. Right-click to sort.")
                                }
                            }

                            // Recently played
                            if showRecents {
                                Section {
                                    if recentExpanded {
                                        ForEach(appState.recentStations) { entry in
                                            RecentRow(entry: entry)
                                        }
                                    }
                                    Divider()
                                        .padding(.top, 8)
                                } header: {
                                    SectionHeader(
                                        title: "My Recently Played Stations",
                                        isExpanded: $recentExpanded
                                    )
                                }
                            }

                            // Search results are one flat list. Outside search,
                            // the catalog has its own persisted disclosure.
                            if searching {
                                if displayedChannels.isEmpty {
                                    SearchEmptyState(
                                        query: appState.searchText,
                                        onClear: { appState.searchText = "" }
                                    )
                                } else {
                                    allChannelRows
                                }
                            } else {
                                Section {
                                    if allStationsExpanded {
                                        allChannelRows
                                    }
                                } header: {
                                    SectionHeader(
                                        title: allChannelsTitle,
                                        isExpanded: $allStationsExpanded
                                    )
                                }
                            }
                        }
                    }
                    .frame(height: appState.artworkExpanded ? 180 : 280)
                    .onAppear {
                        browseOrder = ChannelBrowseOrder(channels: appState.channels)
                        searchFocused = true
                        if pendingPlayingReveal != nil {
                            fulfillPendingPlayingReveal(proxy: proxy)
                        } else {
                            scrollToPlaying(proxy: proxy)
                        }
                    }
                    .background(
                        // Cmd+L jumps to the playing station, as in iTunes
                        Button("") { requestPlayingReveal(proxy: proxy) }
                            .keyboardShortcut("l", modifiers: .command)
                            .opacity(0)
                    )
                    .onChange(of: pendingPlayingRevealIsAvailable) { _, available in
                        if available {
                            fulfillPendingPlayingReveal(proxy: proxy)
                        }
                    }
                    .onChange(of: highlightedChannelID) { _, channelID in
                        if let channelID,
                           displayedChannels.contains(where: { $0.id == channelID }) {
                            proxy.scrollTo("all-\(channelID)", anchor: .center)
                        }
                    }
                }
            }
        }
        .onChange(of: allStationsExpanded) { _, expanded in
            Prefs.set(expanded, for: .allStationsExpanded)
        }
        .onChange(of: recentExpanded) { _, expanded in
            Prefs.set(expanded, for: .recentStationsExpanded)
        }
        .onChange(of: appState.searchText) { _, _ in
            highlightedChannelID = nil
        }
        .onChange(of: displayedChannelIDs) { _, channelIDs in
            if let highlightedChannelID,
               !channelIDs.contains(highlightedChannelID) {
                self.highlightedChannelID = nil
            }
        }
        .onChange(of: searchFocused) { _, focused in
            appState.searchFieldFocused = focused
        }
        .onChange(of: appState.isLoading) { _, loading in
            guard pendingPlayingReveal != nil else { return }
            if !loading, appState.channelsLoaded {
                // The catalog is loaded; either the row resolves now or the
                // playing station is gone.
                fulfillPendingPlayingReveal(proxy: nil)
            }
        }
    }

    private var allChannelsTitle: String {
        "All Stations (\(displayedChannels.count))"
    }

    private var displayedChannels: [Channel] {
        guard let browseOrder else { return appState.filteredChannels }
        return browseOrder.channels(from: appState.channels, searchText: appState.searchText)
    }

    private var displayedChannelIDs: [String] {
        displayedChannels.map(\.id)
    }

    private var pendingPlayingRevealIsAvailable: Bool {
        guard let request = pendingPlayingReveal else { return false }
        return rowTarget(for: request) != nil
    }

    /// Keep the intent pending until the channel rows have loaded and
    /// rendered.
    private func requestPlayingReveal(proxy: ScrollViewProxy) {
        guard let request = PlayingRevealRequest.resolve(
            channelID: appState.audioPlayer.currentChannel?.id
        ) else {
            pendingPlayingReveal = nil
            return
        }

        pendingPlayingReveal = request

        if !appState.searchText.isEmpty,
           !displayedChannels.contains(where: { $0.id == request.itemID }) {
            // A navigation command should reveal its destination even when
            // the current search happens to filter that station out.
            appState.searchText = ""
        }

        fulfillPendingPlayingReveal(proxy: proxy)
    }

    private func fulfillPendingPlayingReveal(proxy: ScrollViewProxy?) {
        guard let request = pendingPlayingReveal else { return }
        if let proxy, scroll(to: request, proxy: proxy, animated: true) {
            pendingPlayingReveal = nil
        } else if appState.channelsLoaded, rowTarget(for: request) == nil {
            // The catalog loaded but no longer contains the playing station.
            pendingPlayingReveal = nil
        }
    }

    /// Opening the panel centers the playing row when it's on screen.
    private func scrollToPlaying(proxy: ScrollViewProxy) {
        guard let request = PlayingRevealRequest.resolve(
            channelID: appState.audioPlayer.currentChannel?.id
        ) else { return }
        _ = scroll(to: request, proxy: proxy, animated: false)
    }

    /// A playing favorite is shown in its Favorites row at the top, not its
    /// duplicate in All Channels. Expanding or replacing list contents needs
    /// one main-loop turn before ScrollViewReader can resolve the row ID.
    @discardableResult
    private func scroll(
        to request: PlayingRevealRequest,
        proxy: ScrollViewProxy,
        animated: Bool
    ) -> Bool {
        guard let target = rowTarget(for: request) else { return false }
        if target.hasPrefix("all-"), !allStationsExpanded {
            allStationsExpanded = true
        }

        let scroll: (String) -> Void = { target in
            if animated {
                withAnimation { proxy.scrollTo(target, anchor: .center) }
            } else {
                proxy.scrollTo(target, anchor: .center)
            }
        }
        DispatchQueue.main.async { scroll(target) }
        return true
    }

    private func rowTarget(for request: PlayingRevealRequest) -> String? {
        let itemId = request.itemID
        if appState.searchText.isEmpty,
           appState.favoriteChannels.contains(where: { $0.id == itemId }) {
            return "fav-\(itemId)"
        }
        if displayedChannels.contains(where: { $0.id == itemId }) {
            return "all-\(itemId)"
        }
        return nil
    }

    private func moveHighlight(by delta: Int) {
        let channels = displayedChannels
        let count = channels.count
        guard count > 0 else { return }
        // Arrow-key navigation targets the catalog, so reveal it first.
        if !allStationsExpanded { allStationsExpanded = true }
        let current = highlightedChannelID.flatMap { id in
            channels.firstIndex { $0.id == id }
        } ?? -1
        let next = min(max(current + delta, 0), count - 1)
        highlightedChannelID = channels[next].id
    }

    private var allChannelRows: some View {
        ForEach(displayedChannels) { item in
            ChannelRow(item: item, isHighlighted: item.id == highlightedChannelID)
                .id("all-\(item.id)")
        }
    }
}

private struct SearchEmptyState: View {
    let query: String
    let onClear: () -> Void

    var body: some View {
        VStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 18))
                .foregroundStyle(.tertiary)
            Text("No stations found")
                .font(.system(size: 12, weight: .semibold))
            Text("Nothing matches “\(query)”")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .lineLimit(2)
                .multilineTextAlignment(.center)
            Button("Clear Search", action: onClear)
                .buttonStyle(.plain)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(Color.accentColor)
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 28)
        .frame(maxWidth: .infinity)
    }
}

// MARK: - Favorites Drag Reorder

/// Live-reorders the favorites while a row drag hovers over its neighbors.
/// The move itself persists (see moveFavorite), so performDrop only clears
/// the drag state.
private struct FavoriteDropDelegate: DropDelegate {
    let item: Channel
    let appState: AppState
    @Binding var draggedId: String?

    func dropEntered(info: DropInfo) {
        MainActor.assumeIsolated {
            guard let draggedId, draggedId != item.id else { return }
            withAnimation(.easeInOut(duration: 0.15)) {
                appState.moveFavorite(id: draggedId, toSlotOf: item.id)
            }
        }
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        DropProposal(operation: .move)
    }

    func performDrop(info: DropInfo) -> Bool {
        MainActor.assumeIsolated {
            draggedId = nil
        }
        return true
    }
}

// MARK: - Channel Row

/// Two-line station row: name on the first line, a single metadata line —
/// genre and live listener count — underneath. The full description lives in
/// the hover help.
struct ChannelRow: View {
    @Environment(AppState.self) private var appState
    let item: Channel
    var isHighlighted: Bool = false
    /// RecentRow plays through playRecentStation so stale entries self-heal.
    var playAction: (() -> Void)? = nil
    @State private var isHovered = false

    private var isPlaying: Bool {
        appState.audioPlayer.currentChannel?.id == item.id
    }

    /// Drives the highlight, so the clicked row responds on the same frame as
    /// the click instead of waiting on the network — and so the outgoing row
    /// gives up its highlight at the same moment.
    private var isSelected: Bool { appState.selectedChannelId == item.id }

    /// Selected but not yet audible: either still resolving the stream (before
    /// currentChannel is assigned at all) or resolved and buffering. Both are
    /// the window between the click and any audio, and both must look live
    /// rather than paused. A genuinely paused station is not starting.
    private var isStarting: Bool {
        guard isSelected else { return false }
        if appState.startingChannelId == item.id { return true }
        return appState.audioPlayer.phase == .buffering
    }

    private var isFavorite: Bool {
        appState.favoriteIds.contains(item.id)
    }

    /// The genre alone reads as a phrase under the name. The listener count is
    /// a number meant to be compared down the list, so it lives in a
    /// right-aligned trailing column instead — see ListenerCount.
    private var subtitle: String? {
        item.primaryGenre == "Other" ? nil : item.primaryGenre
    }

    private var tooltipText: String { item.tooltipText }

    var body: some View {
        Button(action: { (playAction ?? { appState.playChannel(item) })() }) {
            HStack(spacing: 0) {
                // Icon column: play cue on hover, equalizer while current. Its
                // slot spans the whole inset up to the text column, so there is
                // no leading padding on the row itself.
                NowPlayingIndicator(
                    isCurrent: isPlaying,
                    isAudible: appState.audioPlayer.isAudiblyPlaying,
                    isHovered: isHovered,
                    isStarting: isStarting
                )

                HStack(spacing: 0) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(item.name)
                            .font(.system(size: 12))
                            .fontWeight(isSelected ? .semibold : .regular)
                            .playingHighlight(isSelected)
                            .lineLimit(1)
                        if let subtitle {
                            Text(subtitle)
                                .font(.system(size: 10))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .truncationMode(.tail)
                        }
                    }
                    Spacer(minLength: 8)

                    ListenerCount(
                        value: item.listenersCompact,
                        spoken: item.listenersLabel
                    )
                }
                // Help belongs only to the informative middle of the row.
                // The playback strip on the left and favorite strip on the
                // right stay tooltip-free so their controls never get buried.
                .help(tooltipText)
            }
            .padding(.trailing, PanelMetrics.favoriteControlWidth)
            .padding(.vertical, 4)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .overlay(alignment: .trailing) {
            FavoriteToggleButton(
                isFavorite: isFavorite,
                isVisible: isFavorite || isHovered,
                action: { appState.toggleFavorite(item) }
            )
        }
        .background(
            isSelected
                ? Color.accentColor.opacity(0.1)
                : (isHighlighted || isHovered ? Color.primary.opacity(0.06) : Color.clear)
        )
        .onHover { isHovered = $0 }
    }
}

/// The row's trailing listener count. Numbers are only worth aligning on the
/// ones digit, so the numeral gets a fixed right-aligned slot and the glyph
/// trails it as a unit suffix — the arrangement that keeps both the digits'
/// right edge and the glyph on a fixed x. An earlier version right-aligned the
/// glyph and number together as one variable-width group, which put the glyph
/// at a different x on every row and dragged the star column with it.
private struct ListenerCount: View {
    /// nil for a channel the feed reports nothing for. The column is held
    /// either way, so a missing reading can't shift the star.
    let value: String?
    /// The spelled-out form. The glyph reads as nothing to VoiceOver, so
    /// without this the row announces a bare number.
    let spoken: String?

    var body: some View {
        // No spacing: the glyph is the number's unit, not a second element.
        // Right-aligning the numeral fixes its right edge, so the gap to the
        // glyph is identical on every row however many digits the value has.
        HStack(spacing: 0) {
            if let value {
                Text(value)
                    .font(.system(size: 10))
                    .monospacedDigit()
                    .frame(width: PanelMetrics.listenerSlot, alignment: .trailing)
                Image(systemName: "headphones")
                    .font(.system(size: 8))
            }
        }
        .foregroundStyle(.tertiary)
        .frame(width: PanelMetrics.listenerColumn, alignment: .trailing)
        .padding(.trailing, PanelMetrics.listenerStarGap)
        .accessibilityElement()
        .accessibilityLabel(spoken ?? "")
    }
}

// MARK: - Recent Row

/// Row in the Recently Played section. The MRU entry stores only id + name;
/// when it resolves to a live channel the row is a full ChannelRow (playing
/// via playRecentStation so stale entries self-heal), otherwise a bare
/// name-only row.
struct RecentRow: View {
    @Environment(AppState.self) private var appState
    let entry: RecentStation
    @State private var isHovered = false

    private var channel: Channel? {
        appState.channels.first { $0.id == entry.channelId }
    }

    private var isPlaying: Bool {
        appState.audioPlayer.currentChannel?.id == entry.channelId
    }

    /// Mirrors ChannelRow — see there.
    private var isSelected: Bool { appState.selectedChannelId == entry.channelId }

    private var isStarting: Bool {
        guard isSelected else { return false }
        if appState.startingChannelId == entry.channelId { return true }
        return appState.audioPlayer.phase == .buffering
    }

    private var isFavorite: Bool {
        appState.favoriteIds.contains(entry.channelId)
    }

    var body: some View {
        if let channel {
            ChannelRow(item: channel, playAction: { appState.playRecentStation(entry) })
        } else {
            fallbackRow
        }
    }

    private var fallbackRow: some View {
        Button(action: { appState.playRecentStation(entry) }) {
            HStack(spacing: 0) {
                // Matches ChannelRow's icon column so a stale entry doesn't
                // sit misaligned against the resolved rows around it.
                NowPlayingIndicator(
                    isCurrent: isPlaying,
                    isAudible: appState.audioPlayer.isAudiblyPlaying,
                    isHovered: isHovered,
                    isStarting: isStarting
                )

                HStack(spacing: 0) {
                    Text(entry.name)
                        .font(.system(size: 12))
                        .fontWeight(isSelected ? .semibold : .regular)
                        .playingHighlight(isSelected)
                    Spacer()
                }
                .help(entry.name)
            }
            .padding(.trailing, PanelMetrics.favoriteControlWidth)
            .padding(.vertical, 5)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .overlay(alignment: .trailing) {
            FavoriteToggleButton(
                isFavorite: isFavorite,
                isVisible: isFavorite || isHovered,
                action: {
                    appState.toggleFavorite(channelId: entry.channelId, name: entry.name)
                }
            )
        }
        .background(
            isSelected
                ? Color.accentColor.opacity(0.1)
                : (isHovered ? Color.primary.opacity(0.06) : Color.clear)
        )
        .onHover { isHovered = $0 }
    }
}

/// A full-height trailing target. It deliberately has no help modifier: the
/// station's tooltip is useful over its text, but distracting while aiming at
/// the favorite control.
private struct FavoriteToggleButton: View {
    let isFavorite: Bool
    let isVisible: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            ZStack {
                Color.clear
                if isVisible {
                    Image(systemName: isFavorite ? "star.fill" : "star")
                        .font(.caption2)
                        .foregroundStyle(
                            isFavorite
                                ? AnyShapeStyle(Color.favoriteStar)
                                : AnyShapeStyle(.secondary)
                        )
                }
            }
            .frame(width: PanelMetrics.favoriteControlWidth)
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Section Header

struct SectionHeader: View {
    let title: String
    var isExpanded: Binding<Bool>? = nil

    var body: some View {
        HStack(spacing: 4) {
            Text(title.uppercased())
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(.secondary)
                // Never let a sticky header wrap to two lines
                .lineLimit(1)
                .minimumScaleFactor(0.85)

            if let isExpanded {
                Spacer()
                Button(action: {
                    withAnimation(.easeInOut(duration: 0.15)) {
                        isExpanded.wrappedValue.toggle()
                    }
                }) {
                    Image(systemName: "chevron.down")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .rotationEffect(.degrees(isExpanded.wrappedValue ? 0 : -90))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(isExpanded.wrappedValue ? "Collapse" : "Expand")
                .accessibilityLabel(isExpanded.wrappedValue ? "Collapse \(title)" : "Expand \(title)")
            }
        }
        // Text column, not the panel margin — a header sitting out at 16 with
        // its station names indented past it reads as an orphan.
        .padding(.leading, PanelMetrics.textColumn)
        .padding(.trailing, 11)
        .padding(.top, 10)
        .padding(.bottom, 4)
        .frame(maxWidth: .infinity, alignment: .leading)
        // Behind-window sampling makes this indistinguishable from the panel
        // base at rest, yet it occludes rows sliding under a pinned header —
        // so no pin detection is needed.
        .background(PanelMaterial())
    }
}
