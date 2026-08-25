import SwiftUI
import os

private let log = Logger(subsystem: "com.somabar", category: "AppState")

/// Demand-driven channel refresh bookkeeping. The channel feed currently
/// publishes listener changes roughly once a minute, so opening the station
/// chooser sooner than that reuses the last good response. A failed attempt
/// keeps the same cooldown to avoid hammering SomaFM during an outage.
struct ChannelRefreshPolicy {
    static let defaultMinimumInterval: TimeInterval = 60

    let minimumInterval: TimeInterval
    private(set) var lastAttemptAt: Date?
    private(set) var lastSuccessAt: Date?
    private(set) var isRefreshing = false

    init(minimumInterval: TimeInterval = Self.defaultMinimumInterval) {
        self.minimumInterval = minimumInterval
    }

    mutating func beginRefreshIfNeeded(at now: Date) -> Bool {
        guard !isRefreshing else { return false }
        if let lastSuccessAt,
           now.timeIntervalSince(lastSuccessAt) < minimumInterval {
            return false
        }
        if let lastAttemptAt,
           now.timeIntervalSince(lastAttemptAt) < minimumInterval {
            return false
        }
        lastAttemptAt = now
        isRefreshing = true
        return true
    }

    mutating func recordSuccess(at now: Date) {
        lastSuccessAt = now
        isRefreshing = false
    }

    mutating func recordFailure() {
        isRefreshing = false
    }
}

/// One-shot gate between launch bootstrap and update recovery. Loading channel
/// and station data continues normally while suppressed; only the automatic
/// request to start the saved station is deferred. An explicit play discards
/// that deferred request because the user's newer choice wins.
struct AutomaticPlaybackRestorePolicy {
    private(set) var isSuppressed: Bool
    private(set) var restoreWasDeferred = false

    init(isSuppressed: Bool = false) {
        self.isSuppressed = isSuppressed
    }

    mutating func requestRestore() -> Bool {
        guard !isSuppressed else {
            restoreWasDeferred = true
            return false
        }
        return true
    }

    mutating func suppress() {
        isSuppressed = true
    }

    mutating func noteExplicitPlayback() {
        restoreWasDeferred = false
    }

    /// Returns true when releasing the gate should perform the deferred
    /// automatic restore now.
    mutating func release() -> Bool {
        isSuppressed = false
        guard restoreWasDeferred else { return false }
        restoreWasDeferred = false
        return true
    }
}

@Observable
@MainActor
final class AppState {
    typealias ChannelFetcher = () async throws -> [Channel]

    // Internal (not private) so the topic extensions in AppState+*.swift can
    // reach it; nothing outside AppState's files should touch it.
    var didBootstrap = false

    // Channels
    var channels: [Channel] = []
    var channelsLoaded = false
    @ObservationIgnored private var channelRefreshPolicy = ChannelRefreshPolicy()
    @ObservationIgnored private let channelFetcher: ChannelFetcher
    @ObservationIgnored private let now: () -> Date
    @ObservationIgnored private var channelLoadErrorMessage: String?

    // Favorites — the persisted list is the single source of truth (no
    // server). Order is the user's manual arrangement (Apple Music's
    // "playlist order"); it also includes session-unfavorited ghosts so
    // their row keeps its slot until relaunch.
    var favoriteOrder: [String] = []

    /// Currently-favorited ids (ghosts excluded).
    var favoriteIds: Set<String> {
        Set(favoriteOrder).subtracting(sessionUnfavorited)
    }

    // Stations unfavorited this session stay visible in the Favorites section
    // (with an outline star) so they're easy to re-favorite. Resets on relaunch.
    var sessionUnfavorited: Set<String> = []

    // Search
    var searchText: String = ""

    // Recently played stations, most recent first
    let recentStationsStore = RecentStationsStore()
    var recentStations: [RecentStation] { recentStationsStore.entries }

    // Playback
    let audioPlayer = AudioPlayer()
    @ObservationIgnored private var automaticPlaybackRestorePolicy: AutomaticPlaybackRestorePolicy

    // Listening history
    let historyRecorder: HistoryRecorder

    // Scrobbling
    let scrobbler: Scrobbler

    // Track-change notifications
    let trackNotifier: TrackNotifier
    /// Shown under the Settings row when macOS denied notification permission.
    var notifyPermissionHint: String?
    var notifyTrackChanges: Bool = Prefs.bool(.notifyTrackChanges, default: false) {
        didSet {
            Prefs.set(notifyTrackChanges, for: .notifyTrackChanges)
            trackNotifier.setEnabled(notifyTrackChanges)
            synchronizeNotificationAuthorization(requestIfNeeded: notifyTrackChanges)
        }
    }
    /// Banner after a hotkey-driven channel switch — the feedback that
    /// makes switching without the popover open usable. Default ON.
    var notifySwitchChanges: Bool = Prefs.bool(.notifyChannelSwitch, default: true) {
        didSet {
            Prefs.set(notifySwitchChanges, for: .notifyChannelSwitch)
            synchronizeNotificationAuthorization(requestIfNeeded: notifySwitchChanges)
        }
    }

    // Output device routing
    let deviceManager = AudioDeviceManager()
    /// The user's chosen device UID; kept even while the device is absent so
    /// the route re-applies when it comes back.
    var outputDeviceUID: String? = Prefs.string(.outputDeviceUID)

    func setOutputDevice(uid: String?) {
        outputDeviceUID = uid
        Prefs.set(uid, for: .outputDeviceUID)
        applyOutputDevice()
    }

    private func applyOutputDevice() {
        let available = outputDeviceUID.map { uid in
            deviceManager.devices.contains { $0.uid == uid }
        } ?? false
        audioPlayer.setOutputDevice(uid: available ? outputDeviceUID : nil)
    }

    // Global hotkeys — default on.
    private let hotkeyManager = HotkeyManager()
    var globalHotkeysEnabled: Bool = Prefs.bool(.globalHotkeys, default: true) {
        didSet {
            Prefs.set(globalHotkeysEnabled, for: .globalHotkeys)
            hotkeyManager.setEnabled(globalHotkeysEnabled)
        }
    }

    // Sleep timer — session-only; never persisted across launches
    let sleepTimer = SleepTimer()
    var sleepTimerEndDate: Date? { sleepTimer.endDate }
    var sleepTimerQuitsApp: Bool = Prefs.bool(.sleepTimerQuits, default: false) {
        didSet { Prefs.set(sleepTimerQuitsApp, for: .sleepTimerQuits) }
    }

    // Settings
    var selectedQuality: StreamQuality =
        StreamQuality.fromStored(Prefs.string(.quality)) ?? .best

    // UI
    var isLoading: Bool = false
    /// The station the user just clicked, held only until it becomes the
    /// audioPlayer's currentChannel or the resolve fails. Stream resolution is
    /// one or two network round trips, and currentChannel isn't assigned until
    /// after them, so without this the clicked row sits dark for ~a second and
    /// the click reads as dropped.
    private(set) var startingChannelId: String?
    /// The station the list highlights: the one the user just asked for while a
    /// request is in flight, otherwise whatever is actually playing. Without the
    /// override the outgoing station keeps its highlight until the new one
    /// resolves, so two rows look selected at once.
    var selectedChannelId: String? {
        startingChannelId ?? audioPlayer.currentChannel?.id
    }
    var errorMessage: String?
    var searchFieldFocused: Bool = false
    var artworkExpanded: Bool = false
    // Menu bar label components. All default ON for new installs; the site is
    // pinned off for existing installs by the one-time defaults migration.
    var menuBarShowPlayState: Bool = Prefs.bool(.menuBarShowPlayState, default: true) {
        didSet { Prefs.set(menuBarShowPlayState, for: .menuBarShowPlayState) }
    }
    var menuBarShowStation: Bool = Prefs.bool(.menuBarShowStation, default: true) {
        didSet { Prefs.set(menuBarShowStation, for: .menuBarShowStation) }
    }
    var menuBarShowSite: Bool = Prefs.bool(.menuBarShowSite, default: true) {
        didSet { Prefs.set(menuBarShowSite, for: .menuBarShowSite) }
    }
    var menuBarShowArtist: Bool = Prefs.bool(.menuBarShowArtist, default: true) {
        didSet { Prefs.set(menuBarShowArtist, for: .menuBarShowArtist) }
    }
    var menuBarShowSong: Bool = Prefs.bool(.menuBarShowSong, default: true) {
        didSet { Prefs.set(menuBarShowSong, for: .menuBarShowSong) }
    }
    var menuBarComponentOrder: [MenuBarComponent] = MenuBarComponent.storedOrder() {
        didSet {
            Prefs.set(MenuBarComponent.encodedOrder(menuBarComponentOrder), for: .menuBarComponentOrder)
        }
    }

    // MARK: - Computed

    var filteredChannels: [Channel] {
        Self.filteredChannels(channels: channels, searchText: searchText)
    }

    /// Pure so tests can exercise the fixed popularity ordering and search.
    static func filteredChannels(
        channels: [Channel],
        searchText: String
    ) -> [Channel] {
        let sorted = channels.sorted(by: popularityOrder)
        if searchText.isEmpty { return sorted }
        return sorted.filter { $0.name.localizedCaseInsensitiveContains(searchText) }
    }

    /// Alphabetical by channel name.
    static func channelOrder(_ lhs: Channel, _ rhs: Channel) -> Bool {
        lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
    }

    /// Listener count descending, alphabetical tiebreak.
    static func popularityOrder(_ lhs: Channel, _ rhs: Channel) -> Bool {
        if lhs.listenerCount != rhs.listenerCount {
            return lhs.listenerCount > rhs.listenerCount
        }
        return channelOrder(lhs, rhs)
    }

    // MARK: - Lifecycle

    init(
        suppressAutomaticPlaybackRestore: Bool = false,
        channelFetcher: @escaping ChannelFetcher = { try await SomaClient.fetchChannels() },
        now: @escaping () -> Date = Date.init
    ) {
        self.channelFetcher = channelFetcher
        self.now = now
        automaticPlaybackRestorePolicy = AutomaticPlaybackRestorePolicy(
            isSuppressed: suppressAutomaticPlaybackRestore
        )
        historyRecorder = HistoryRecorder(player: audioPlayer)
        trackNotifier = TrackNotifier(player: audioPlayer)
        scrobbler = Scrobbler(recorder: historyRecorder)
        historyRecorder.setEnabled(true)
        historyRecorder.start()
        historyRecorder.onTrackStarted = { [weak self] artist, title, duration in
            self?.scrobbler.trackStarted(artist: artist, title: title, duration: duration)
        }
        historyRecorder.onSegmentClosed = { [weak self] artist, title, duration, startedAt, endedAt, reason in
            self?.scrobbler.segmentClosed(
                artist: artist, title: title, duration: duration,
                startedAt: startedAt, endedAt: endedAt, reason: reason
            )
        }
        scrobbler.start()
        trackNotifier.setEnabled(notifyTrackChanges)
        trackNotifier.start()
        // Ask for notification permission up front — a deliberate first-launch
        // moment instead of a prompt buried under a hotkey press.
        synchronizeNotificationAuthorization(requestIfNeeded: true)
        audioPlayer.onNextTrack = { [weak self] in self?.cycleToNextFavorite() }
        audioPlayer.onPreviousTrack = { [weak self] in self?.cycleToPreviousFavorite() }
        hotkeyManager.onAction = { [weak self] action in
            log.info("hotkey action: \(String(describing: action), privacy: .public)")
            switch action {
            case .playPause: self?.togglePlayPause()
            case .nextFavorite: self?.cycleToNextFavorite()
            case .previousFavorite: self?.cycleToPreviousFavorite()
            }
        }
        hotkeyManager.setEnabled(globalHotkeysEnabled)
        sleepTimer.onFire = { [weak self] in
            guard let self else { return }
            self.audioPlayer.pause()
            if self.sleepTimerQuitsApp {
                NSApp.terminate(nil)
            }
        }
        deviceManager.onDevicesChanged = { [weak self] in
            self?.applyOutputDevice()
        }
        applyOutputDevice()
        Task { [weak self] in
            await self?.bootstrap()
        }
    }

    /// Launch bootstrap — no accounts, so the app is usable immediately.
    func bootstrap() async {
        guard !didBootstrap else { return }
        didBootstrap = true
        recentStationsStore.load()
        loadFavorites()
        await loadChannels(restoreStation: true)
    }

    // MARK: - Data Loading

    /// Fetches at launch and, afterward, only when the station chooser opens
    /// with data at least a minute old. Repeated opens and concurrent callers
    /// coalesce through ChannelRefreshPolicy.
    func loadChannels(restoreStation: Bool = false) async {
        let attemptAt = now()
        guard channelRefreshPolicy.beginRefreshIfNeeded(at: attemptAt) else { return }

        let isInitialLoad = !channelsLoaded
        if isInitialLoad { isLoading = true }
        defer {
            if isInitialLoad { isLoading = false }
        }

        do {
            let fetched = try await channelFetcher()
            channels = fetched
            channelsLoaded = true
            channelRefreshPolicy.recordSuccess(at: now())
            if errorMessage == channelLoadErrorMessage {
                errorMessage = nil
            }
            channelLoadErrorMessage = nil
            log.info("loadChannels: \(fetched.count) channels loaded")

            // Only auto-resume the saved station at app launch.
            if restoreStation {
                restoreSavedStationIfNeeded()
            }
        } catch {
            channelRefreshPolicy.recordFailure()
            // A refresh must never replace usable station data with an error
            // banner. Initial load still needs to explain why no rows exist.
            if isInitialLoad {
                let message = error.localizedDescription
                channelLoadErrorMessage = message
                errorMessage = message
            }
            log.error("loadChannels error: \(error.localizedDescription)")
        }
    }

    /// Called by the panel lifecycle. Kept separate from openPanel so the
    /// network operation never delays presenting the chooser.
    func refreshChannelsIfNeeded() async {
        await loadChannels()
    }

    // MARK: - Playback

    func playChannel(_ channel: Channel) {
        automaticPlaybackRestorePolicy.noteExplicitPlayback()
        startPlayback(channel)
    }

    private func startPlayback(_ channel: Channel) {
        Prefs.set(channel.id, for: .lastStationId)
        recentStationsStore.record(channel)
        // Claim the row before the await so the click registers immediately.
        startingChannelId = channel.id
        let quality = selectedQuality
        log.info("playChannel: \(channel.name, privacy: .public) at \(quality.rawValue, privacy: .public)")
        Task { [weak self] in
            // Only release the claim if it is still ours: a second click during
            // resolution owns the highlight, and this Task must not steal it
            // back when its own resolve finishes.
            defer {
                if self?.startingChannelId == channel.id { self?.startingChannelId = nil }
            }
            do {
                let stream = try await SomaClient.resolveStream(channel: channel, quality: quality)
                self?.audioPlayer.play(channel: channel, stream: stream)
            } catch {
                self?.errorMessage = error.localizedDescription
                log.error("playChannel resolve failed: \(error.localizedDescription)")
            }
        }
    }

    /// Prevent launch bootstrap from starting the saved station while an
    /// already-staged update is being recovered.
    func suppressAutomaticPlaybackRestore() {
        automaticPlaybackRestorePolicy.suppress()
    }

    /// Release a recovery gate. If bootstrap reached the restore point while
    /// suppressed, perform it once now unless explicit playback superseded it.
    func releaseAutomaticPlaybackRestore() {
        guard automaticPlaybackRestorePolicy.release() else { return }
        restoreSavedStationIfNeeded()
    }

    /// Hotkey actions: jump to the next/previous favorite (manual favorites
    /// order — the same order the Favorites section shows — wrapping).
    func cycleToNextFavorite() { cycleFavorite(offset: 1) }
    func cycleToPreviousFavorite() { cycleFavorite(offset: -1) }

    private func cycleFavorite(offset: Int) {
        let favorites = favoriteOrder
            .filter { !sessionUnfavorited.contains($0) }
            .compactMap { id in channels.first(where: { $0.id == id }) }
        guard !favorites.isEmpty else { return }
        let count = favorites.count
        let base: Int
        if let current = favorites.firstIndex(where: { $0.id == audioPlayer.currentChannel?.id }) {
            base = current + offset
        } else {
            // Idle: forward starts at the first favorite, back at the last
            base = offset > 0 ? 0 : count - 1
        }
        playChannel(favorites[((base % count) + count) % count])
        announceSwitchIfEnabled()
    }

    // No authorization round-trip here: permission is ensured at launch and on
    // toggle-on, and a transient failure must never silently kill the feature.
    private func announceSwitchIfEnabled() {
        guard notifySwitchChanges || notifyTrackChanges else { return }
        trackNotifier.announceSwitch()
    }

    // MARK: - Recently Played Stations

    /// Plays a recent entry. Stale entries (station gone from the channel
    /// list) self-heal by dropping out.
    func playRecentStation(_ entry: RecentStation) {
        guard let channel = channels.first(where: { $0.id == entry.channelId }) else {
            log.warning("playRecentStation: '\(entry.name, privacy: .public)' no longer available")
            recentStationsStore.remove(id: entry.id)
            return
        }
        playChannel(channel)
    }

    // MARK: - Song Votes

    /// The user's local vote on the current track (+1 / -1), nil when unvoted.
    var currentTrackVote: Int?

    func refreshCurrentTrackVote() {
        guard let track = audioPlayer.currentTrack,
              let songKey = TrackMatching.songKey(artist: track.artist, title: track.title)
        else {
            currentTrackVote = nil
            return
        }
        currentTrackVote = historyRecorder.vote(forSongKey: songKey)
    }

    /// Votes are local-only — SomaFM has no voting API. Keyed on the
    /// normalized artist|title, since there are no track ids either.
    func voteCurrentTrack(up: Bool) {
        guard let track = audioPlayer.currentTrack,
              let channel = audioPlayer.currentChannel,
              let songKey = TrackMatching.songKey(artist: track.artist, title: track.title)
        else { return }

        let newVote = up ? 1 : -1
        if historyRecorder.vote(forSongKey: songKey) == newVote {
            // Tapping the same thumb again removes the vote
            historyRecorder.clearVote(songKey: songKey)
            currentTrackVote = nil
        } else {
            historyRecorder.recordVote(
                songKey: songKey, vote: newVote,
                artist: track.artist, title: track.title,
                channelId: channel.id, channelName: channel.name,
                artPath: TrackArt.storagePath(from: track.artURL)
            )
            currentTrackVote = newVote
        }
    }

    func restartStreamForQualityChange() {
        guard audioPlayer.isPlaying,
              let channel = audioPlayer.currentChannel
        else { return }
        log.info("restartStreamForQualityChange: \(channel.name, privacy: .public) at \(self.selectedQuality.rawValue)")
        startPlayback(channel)
    }

    func togglePlayPause() {
        audioPlayer.togglePlayPause()
    }

    // MARK: - Sleep Timer

    func startSleepTimer(minutes: Double) {
        sleepTimer.start(minutes: minutes)
    }

    func cancelSleepTimer() {
        sleepTimer.cancel()
    }

    func refreshNotificationAuthorization() {
        synchronizeNotificationAuthorization(requestIfNeeded: false)
    }

    private var notificationsAreWanted: Bool {
        notifySwitchChanges || notifyTrackChanges
    }

    private func synchronizeNotificationAuthorization(requestIfNeeded: Bool) {
        guard notificationsAreWanted else {
            notifyPermissionHint = nil
            return
        }

        Task { [weak self] in
            guard let self else { return }
            let state = await self.trackNotifier.authorizationState(requestIfNeeded: requestIfNeeded)
            guard self.notificationsAreWanted else {
                self.notifyPermissionHint = nil
                return
            }
            switch state {
            case .allowed, .notDetermined:
                self.notifyPermissionHint = nil
            case .denied:
                self.notifyPermissionHint = "Notifications are disabled in macOS."
            case .failed:
                self.notifyPermissionHint = "Couldn’t check macOS notification settings."
            }
        }
    }

    private func restoreSavedStationIfNeeded() {
        guard audioPlayer.currentChannel == nil else { return }
        guard automaticPlaybackRestorePolicy.requestRestore() else {
            log.info("restoreSavedStationIfNeeded: deferred for pending update")
            return
        }
        guard let channelId = Prefs.string(.lastStationId) else { return }
        guard let channel = channels.first(where: { $0.id == channelId }) else {
            log.warning("restoreSavedStationIfNeeded: saved station '\(channelId, privacy: .public)' not found")
            return
        }

        log.info("restoreSavedStationIfNeeded: restoring '\(channel.name, privacy: .public)'")
        startPlayback(channel)
    }
}
