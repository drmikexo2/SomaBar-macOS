import Foundation

/// Menu-bar label composition: which components show is governed by the
/// toggles stored on AppState; this file owns how they join and truncate.
extension AppState {
    /// "Channel · SomaFM" for the menu bar, per the component toggles; nil
    /// when idle or both components are off.
    var menuBarLine1: String? {
        guard audioPlayer.isPlaying else { return nil }
        return Self.composeMenuBarLine1(
            channel: audioPlayer.currentChannel?.name,
            showChannel: menuBarShowStation,
            showSite: menuBarShowSite
        )
    }

    /// "Artist – Song" for the menu bar, per the component toggles.
    var menuBarLine2: String? {
        guard audioPlayer.isPlaying, let track = audioPlayer.currentTrack else { return nil }
        return composedLine2(artist: track.artist, song: track.title)
    }

    /// Preview variants for the settings area: live values while playing,
    /// placeholder examples otherwise. Same joining logic as the real label.
    var menuBarPreviewLine1: String? {
        Self.composeMenuBarLine1(
            channel: audioPlayer.isPlaying ? audioPlayer.currentChannel?.name : "Groove Salad",
            showChannel: menuBarShowStation,
            showSite: menuBarShowSite
        )
    }

    var menuBarPreviewLine2: String? {
        if audioPlayer.isPlaying, let track = audioPlayer.currentTrack {
            return composedLine2(artist: track.artist, song: track.title)
        }
        return composedLine2(artist: "Boards of Canada", song: "Roygbiv")
    }

    static func composeMenuBarLine1(
        channel: String?,
        showChannel: Bool,
        showSite: Bool
    ) -> String? {
        var parts: [String] = []
        if showChannel, let channel, !channel.isEmpty {
            parts.append(channel)
        }
        if showSite {
            parts.append(SomaFM.displayName)
        }
        guard !parts.isEmpty else { return nil }
        return Self.truncateForMenuBar(parts.joined(separator: " · "))
    }

    private func composedLine2(artist: String?, song: String?) -> String? {
        var parts: [String] = []
        if menuBarShowArtist, let artist, !artist.isEmpty {
            parts.append(artist)
        }
        if menuBarShowSong, let song, !song.isEmpty, song != "Loading..." {
            parts.append(song)
        }
        guard !parts.isEmpty else { return nil }
        return Self.truncateForMenuBar(parts.joined(separator: " – "))
    }

    private static func truncateForMenuBar(_ text: String) -> String {
        text.count > 35 ? String(text.prefix(34)) + "…" : text
    }
}
