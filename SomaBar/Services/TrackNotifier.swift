import AppKit
import Observation
import UserNotifications
import os

private let log = Logger(subsystem: "com.somabar", category: "TrackNotifier")

enum NotificationAuthorizationState: Equatable {
    case allowed
    case notDetermined
    case denied
    case failed
}

/// Posts a macOS notification when the song changes, by diffing a
/// once-per-second snapshot of the player's public state — the same passive
/// pattern as HistoryRecorder, no hooks in the timing engine.
@MainActor
final class TrackNotifier: NSObject {
    private let player: AudioPlayer
    private var timer: Timer?
    private var enabled = false
    private var isStarted = false

    /// Set from the app delegate so no banner fires while the popover is open.
    var popoverIsVisible = false

    private var lastIdentityToken: String?
    private var lastChannelId: String?
    private var channelSwitchedAt: Date?
    private var sessionHasNotifiableTrack = false
    private var pendingPost: Task<Void, Never>?
    private var pendingAnnounce: Task<Void, Never>?
    private var pendingAuthorizationRequest: Task<NotificationAuthorizationState, Never>?

    init(player: AudioPlayer) {
        self.player = player
        super.init()
        UNUserNotificationCenter.current().delegate = self
    }

    func start() {
        guard !isStarted else { return }
        isStarted = true
        syncTimerToPlayback()
        observePlayback()
    }

    func setEnabled(_ isEnabled: Bool) {
        guard enabled != isEnabled else { return }
        enabled = isEnabled
        if isEnabled {
            // Seed the diff state so enabling mid-song never fires a stale
            // notification for changes that happened while disabled.
            lastChannelId = player.currentChannel?.id
            lastIdentityToken = player.currentTrackIdentityToken
        } else {
            pendingPost?.cancel()
            pendingPost = nil
        }
        syncTimerToPlayback()
    }

    /// The song-change diff only matters while notifications are enabled and
    /// the player is playing; otherwise the timer goes quiet. Channel-switch
    /// announcements are task-driven and unaffected.
    private func observePlayback() {
        withObservationTracking {
            _ = player.isPlaying
        } onChange: { [weak self] in
            Task { @MainActor in
                guard let self else { return }
                self.syncTimerToPlayback()
                self.observePlayback()
            }
        }
    }

    private func syncTimerToPlayback() {
        guard isStarted else { return }
        if enabled && player.isPlaying {
            guard timer == nil else { return }
            timer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
                Task { @MainActor in self?.tick() }
            }
            timer?.tolerance = 0.3
        } else {
            timer?.invalidate()
            timer = nil
        }
    }

    /// Reads the system's current notification state, requesting permission
    /// only when explicitly asked and the user has not made a choice yet.
    /// Concurrent callers share one request so a second call cannot mistake
    /// an in-flight prompt for a denial.
    func authorizationState(requestIfNeeded: Bool) async -> NotificationAuthorizationState {
        let center = UNUserNotificationCenter.current()
        let current = Self.authorizationState(from: await center.notificationSettings())
        guard current == .notDetermined, requestIfNeeded else { return current }

        if let pendingAuthorizationRequest {
            return await pendingAuthorizationRequest.value
        }

        let request = Task { @MainActor in
            do {
                _ = try await center.requestAuthorization(options: [.alert])
                return Self.authorizationState(from: await center.notificationSettings())
            } catch {
                log.error("notification authorization request failed: \(error.localizedDescription)")
                return .failed
            }
        }
        pendingAuthorizationRequest = request
        let resolved = await request.value
        pendingAuthorizationRequest = nil
        return resolved
    }

    nonisolated static func authorizationState(from settings: UNNotificationSettings) -> NotificationAuthorizationState {
        authorizationState(for: settings.authorizationStatus)
    }

    nonisolated static func authorizationState(for status: UNAuthorizationStatus) -> NotificationAuthorizationState {
        switch status {
        case .authorized, .provisional, .ephemeral:
            return .allowed
        case .notDetermined:
            return .notDetermined
        case .denied:
            return .denied
        @unknown default:
            return .failed
        }
    }

    nonisolated static func notificationSettingsURL(bundleIdentifier: String?) -> URL {
        let base = "x-apple.systempreferences:com.apple.Notifications-Settings.extension"
        guard let bundleIdentifier,
              !bundleIdentifier.isEmpty,
              let encoded = bundleIdentifier.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed),
              let url = URL(string: "\(base)?id=\(encoded)")
        else {
            return URL(string: base)!
        }
        return url
    }

    // MARK: - Tick

    private func tick() {
        let channelId = player.currentChannel?.id
        let token = player.currentTrackIdentityToken

        if channelId != lastChannelId {
            // New channel session: never notify for the track already playing
            // when the user just picked the station (they're looking at it).
            lastChannelId = channelId
            channelSwitchedAt = Date()
            sessionHasNotifiableTrack = false
            pendingPost?.cancel()
            pendingPost = nil
            lastIdentityToken = token
            return
        }

        guard token != lastIdentityToken else { return }
        let previousToken = lastIdentityToken
        lastIdentityToken = token

        // Reconnects and quality restarts reset the token to nil and re-seed;
        // treat nil→token like a session start, not a song change.
        guard token != nil else { return }
        if previousToken == nil, !sessionHasNotifiableTrack {
            sessionHasNotifiableTrack = true
            return
        }
        sessionHasNotifiableTrack = true

        guard enabled, player.isPlaying else { return }
        if let switchedAt = channelSwitchedAt, Date().timeIntervalSince(switchedAt) < 10 { return }
        if popoverIsVisible { return }

        // Settle before posting: rapid ICY flaps cancel the previous post, and
        // the delay gives the artwork a chance to arrive for the attachment.
        pendingPost?.cancel()
        pendingPost = Task { [weak self] in
            try? await Task.sleep(for: .seconds(2))
            guard let self, !Task.isCancelled else { return }
            await self.postCurrentTrack()
        }
    }

    // MARK: - Channel-switch announcements

    /// Banner for a hotkey-driven channel switch: the channel name plus
    /// the playing song. Streams deliver ICY metadata a beat after the switch,
    /// so wait briefly for it; post without the song after ~4s. Gated by its
    /// own Settings toggle in AppState, independent of `enabled`.
    func announceSwitch() {
        log.info("announceSwitch: scheduled")
        pendingAnnounce?.cancel()
        pendingAnnounce = Task { [weak self] in
            for _ in 0..<8 {
                guard let self, !Task.isCancelled else { return }
                if self.realTrackParts != nil { break }
                try? await Task.sleep(for: .milliseconds(500))
            }
            guard let self, !Task.isCancelled else {
                log.info("announceSwitch: cancelled before post")
                return
            }
            await self.postSwitchBanner()
        }
    }

    private func postSwitchBanner() async {
        // No popover gate: this is feedback for an explicit user action
        guard let channel = player.currentChannel else {
            log.info("announceSwitch: skipped, no channel loaded")
            return
        }
        log.info("announceSwitch: posting \(channel.name, privacy: .public) (track: \(self.realTrackParts != nil, privacy: .public))")

        let content = UNMutableNotificationContent()
        content.title = channel.name
        if let parts = realTrackParts {
            content.subtitle = TrackDisplay.artistTitle(parts.artist, parts.title)
        }
        content.sound = nil
        if let attachment = await artworkAttachment() {
            content.attachments = [attachment]
        }

        let center = UNUserNotificationCenter.current()
        center.removeAllDeliveredNotifications()
        try? await center.add(UNNotificationRequest(
            identifier: "switch-\(UUID().uuidString)",
            content: content,
            trigger: nil
        ))
    }

    /// The current track's trimmed artist/title, or nil while the stream is
    /// still warming up (placeholder or empty metadata).
    private var realTrackParts: (artist: String, title: String)? {
        guard let track = player.currentTrack else { return nil }
        let artist = track.artist.trimmingCharacters(in: .whitespaces)
        let title = track.title.trimmingCharacters(in: .whitespaces)
        guard !(artist.isEmpty && title.isEmpty), title != "Loading..." else { return nil }
        return (artist, title)
    }

    private func postCurrentTrack() async {
        guard enabled, player.isPlaying, !popoverIsVisible,
              let track = player.currentTrack
        else { return }
        let artist = track.artist.trimmingCharacters(in: .whitespaces)
        let title = track.title.trimmingCharacters(in: .whitespaces)
        guard !(artist.isEmpty && title.isEmpty), title != "Loading..." else { return }

        let content = UNMutableNotificationContent()
        content.title = title.isEmpty ? artist : title
        if !artist.isEmpty, !title.isEmpty {
            content.subtitle = artist
        }
        if let channel = player.currentChannel {
            content.body = channel.name
        }
        content.sound = nil

        if let attachment = await artworkAttachment() {
            content.attachments = [attachment]
        }

        let center = UNUserNotificationCenter.current()
        // Radio would otherwise pile a notification per song into Notification
        // Center — keep only the current one around.
        center.removeAllDeliveredNotifications()
        try? await center.add(UNNotificationRequest(
            identifier: "track-\(UUID().uuidString)",
            content: content,
            trigger: nil
        ))
    }

    private func artworkAttachment() async -> UNNotificationAttachment? {
        guard let tiff = player.currentArtImage?.tiffRepresentation else { return nil }
        // JPEG compression and the temp-file write are the expensive part —
        // keep them off the main actor.
        return await Task.detached(priority: .utility) {
            guard let rep = NSBitmapImageRep(data: tiff),
                  let jpeg = rep.representation(using: .jpeg, properties: [.compressionFactor: 0.85])
            else { return nil }
            let url = FileManager.default.temporaryDirectory
                .appendingPathComponent("somabar-art-\(UUID().uuidString).jpg")
            do {
                try jpeg.write(to: url)
                // The attachment takes ownership of (moves) the file — no cleanup.
                return try UNNotificationAttachment(identifier: "artwork", url: url)
            } catch {
                log.error("artwork attachment failed: \(error.localizedDescription)")
                return nil
            }
        }.value
    }
}

extension TrackNotifier: UNUserNotificationCenterDelegate {
    /// Banners must show even when SomaBar is the active app — as an agent app
    /// it frequently is, whenever the panel has key status.
    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        completionHandler([.banner])
    }
}
