import AppKit
import Foundation

// MARK: - Stream Quality

/// The quality setting is intent-based, not a raw SomaFM tier. SomaFM's mp3
/// "highest" tier varies per channel (128k on most, 256/320k on flagships)
/// and 128k MP3 is strictly worse than 128k AAC — so `.best` resolves
/// per-channel to the high-bitrate MP3 where it exists and 128k AAC
/// otherwise, and no setting can ever land on 128k MP3.
enum StreamQuality: String, CaseIterable, Identifiable, Codable {
    case best
    case aacHighest = "aac_highest"
    case aacpHigh = "aacp_high"

    var id: String { rawValue }

    /// Stored-pref reader with legacy migration: earlier builds stored the
    /// raw tiers "mp3_highest" (now the auto mode) and "aacp_low" (dropped).
    static func fromStored(_ raw: String?) -> StreamQuality? {
        guard let raw else { return nil }
        switch raw {
        case "mp3_highest": return .best
        case "aacp_low": return .aacpHigh
        default: return StreamQuality(rawValue: raw)
        }
    }

    /// Menu item label.
    var menuTitle: String {
        switch self {
        case .best: "High: 256k+ MP3 where available; otherwise 128k AAC"
        case .aacHighest: "Medium: 128k AAC"
        case .aacpHigh: "Data saver: 64k AAC"
        }
    }

    /// Collapsed picker label.
    var shortTitle: String {
        switch self {
        case .best: "High"
        case .aacHighest: "Medium"
        case .aacpHigh: "Data saver"
        }
    }

    /// The concrete channels.json playlist tier, nil for the auto mode
    /// (which decides after resolving what the mp3 tier actually serves).
    var tier: (format: String, quality: String)? {
        switch self {
        case .best: nil
        case .aacHighest: ("aac", "highest")
        case .aacpHigh: ("aacp", "high")
        }
    }
}

// MARK: - SomaFM constants

enum SomaFM {
    static let displayName = "SomaFM"
    /// Stored in the history DB's network column; the schema keeps the
    /// dimension so rows stay self-describing.
    static let networkTag = "somafm"
    static let channelsURL = URL(string: "https://somafm.com/channels.json")!
    static let supportURL = URL(string: "https://somafm.com/support/")!
    static func songsURL(channelId: String) -> URL? {
        URL(string: "https://somafm.com/songs/\(channelId).json")
    }
}

// MARK: - Channel

/// One entry in the recently-played MRU list.
struct RecentStation: Codable, Identifiable, Equatable {
    let channelId: String
    let name: String

    var id: String { channelId }
}

/// One channel from channels.json. Every scalar in the feed is a JSON string,
/// including numbers ("listeners": "1971") — decode accordingly.
struct Channel: Codable, Identifiable, Hashable {
    let id: String
    let title: String
    let description: String?
    let dj: String?
    /// Pipe-delimited multi-value ("ambient|electronic").
    let genre: String?
    let image: String?
    let largeimage: String?
    let xlimage: String?
    let listeners: String?
    let lastPlaying: String?
    let playlists: [Playlist]

    struct Playlist: Codable, Hashable {
        let url: String
        let format: String
        let quality: String
    }

    enum CodingKeys: String, CodingKey {
        case id, title, description, dj, genre
        case image, largeimage, xlimage
        case listeners, lastPlaying, playlists
    }

    /// Aliases keep call sites that predate the SomaFM port unchanged:
    /// `name` was the display name, `key` the stream identifier. Every display
    /// site reads `name` rather than `title`, so trimming here covers them all —
    /// the feed does not sanitize its string fields (see descriptionText).
    var name: String { title.trimmingCharacters(in: .whitespacesAndNewlines) }
    var key: String { id }

    var listenerCount: Int { listeners.flatMap(Int.init) ?? 0 }

    /// Each entry trimmed, and blanks dropped — the field is pipe-delimited, so
    /// an unsanitized "ambient | electronic" or a trailing "|" would otherwise
    /// become a leading space in the row's genre or an empty dot-separated slot
    /// in the tooltip's.
    var genres: [String] {
        (genre ?? "")
            .split(separator: "|")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }

    /// The one-word genre label somafm.com leads with — the first entry of
    /// the pipe-delimited list. Channels without a genre group under "Other".
    var primaryGenre: String {
        genres.first.map(Self.displayGenre) ?? "Other"
    }

    /// Every genre the feed lists, dot-joined — "Ambient · Electronic". The
    /// row has room for primaryGenre only; the tooltip shows all of them.
    /// Empty for an ungenred channel.
    var genresDisplay: String {
        genres.map(Self.displayGenre).joined(separator: " · ")
    }

    /// Uppercases the first character only when it is a letter — String's
    /// `capitalized` turns "70s" into "70S".
    private static func displayGenre(_ raw: String) -> String {
        guard let first = raw.first, first.isLetter else { return raw }
        return first.uppercased() + raw.dropFirst()
    }

    /// The live listener count when the feed actually reports one. Missing,
    /// non-numeric, and zero readings all come back nil: an offline channel
    /// reports 0, and showing that verbatim would read as a measurement
    /// rather than as "no data".
    var reportedListenerCount: Int? {
        guard let count = listeners.flatMap(Int.init), count > 0 else { return nil }
        return count
    }

    /// The feed's description with its edges trimmed. SomaFM does not sanitize
    /// this field — five channels ship a trailing space today, and trailing
    /// newlines turn up too, which `.help` renders verbatim as blank lines
    /// hanging off the bottom of the tooltip. nil once nothing is left, so a
    /// whitespace-only description drops the section rather than leaving the
    /// blank separator line stranded.
    var descriptionText: String? {
        guard let trimmed = description?
            .trimmingCharacters(in: .whitespacesAndNewlines),
            !trimmed.isEmpty
        else { return nil }
        return trimmed
    }

    /// Listener count as it appears in the station row subtitle — "796
    /// listeners", "1 listener", "1.9k listeners". nil when the feed reports
    /// nothing, so callers can drop the whole clause instead of substituting
    /// a placeholder.
    var listenersLabel: String? { listenersPhrase(abbreviated: true) }

    /// The same phrase at full precision — "1,199 listeners". The row shows the
    /// abbreviation; the tooltip is where someone has stopped on one station,
    /// so it gets the exact reading.
    var listenersLabelExact: String? { listenersPhrase(abbreviated: false) }

    private func listenersPhrase(abbreviated: Bool) -> String? {
        guard let count = reportedListenerCount else { return nil }
        let number = abbreviated
            ? Self.abbreviated(count)
            : count.formatted(.number.grouping(.automatic))
        return "\(number) \(count == 1 ? "listener" : "listeners")"
    }

    /// Just the number, abbreviated — "796", "1.9k". The row pairs this with a
    /// headphones glyph standing in for the unit; listenersLabel carries the
    /// spoken form for VoiceOver, where the glyph doesn't exist.
    var listenersCompact: String? {
        guard let count = reportedListenerCount else { return nil }
        return Self.abbreviated(count)
    }

    /// Locale-aware short form: the plain grouped number below 1000, tenths
    /// plus "k" at or above it. Tenths truncate rather than round so the
    /// label never overstates the audience (1971 → "1.9k", not "2.0k").
    private static func abbreviated(_ count: Int) -> String {
        guard count >= 1000 else {
            return count.formatted(.number.grouping(.automatic))
        }
        let thousands = Double(count / 100) / 10
        return "\(thousands.formatted(.number.precision(.fractionLength(1))))k"
    }

    /// The row's hover help: name, one dot-joined metadata line, then the
    /// description. `.help` renders plain text — no weight, no color — so the
    /// hierarchy has to come from ordering and the blank line, which is why the
    /// metadata collapses into a single interpunct run rather than a labelled
    /// list. Each of the three parts drops out cleanly when its data is absent.
    ///
    ///     Groove Salad
    ///     Ambient · Electronic · 1,199 listeners
    ///
    ///     A nicely chilled plate of ambient/downtempo beats and grooves.
    var tooltipText: String {
        var lines = [name]
        let meta = [genresDisplay, listenersLabelExact ?? ""].filter { !$0.isEmpty }
        if !meta.isEmpty { lines.append(meta.joined(separator: " · ")) }
        if let descriptionText {
            lines.append("")
            lines.append(Self.wrappedTooltipDescription(descriptionText))
        }
        return lines.joined(separator: "\n")
    }

    /// AppKit sizes a tooltip before applying its automatic word wrapping. For
    /// some descriptions (notably Drone Zone), that estimate reserves one more
    /// line than the rendered text uses and leaves a blank line at the bottom.
    /// Supplying the same wraps explicitly keeps its height tied to the lines
    /// that are actually drawn. 255pt is AppKit's usable tooltip text width.
    private static func wrappedTooltipDescription(_ text: String) -> String {
        let font = NSFont.toolTipsFont(ofSize: 0)
        let attributes: [NSAttributedString.Key: Any] = [.font: font]

        return text.components(separatedBy: .newlines).map { paragraph in
            let words = paragraph.split(whereSeparator: \Character.isWhitespace).map(String.init)
            guard var line = words.first else { return "" }
            var wrapped: [String] = []

            for word in words.dropFirst() {
                let candidate = "\(line) \(word)"
                let width = (candidate as NSString).size(withAttributes: attributes).width
                if width <= 255 {
                    line = candidate
                } else {
                    wrapped.append(line)
                    line = word
                }
            }

            wrapped.append(line)
            return wrapped.joined(separator: "\n")
        }.joined(separator: "\n")
    }

    /// 256px channel logo — the artwork size the panel displays.
    var logoURL: URL? {
        Self.firstURL(largeimage, xlimage, image)
    }

    /// 512px logo for notification attachments and expanded artwork.
    var xlLogoURL: URL? {
        Self.firstURL(xlimage, largeimage, image)
    }

    /// The feed uses "" rather than null for missing images.
    private static func firstURL(_ candidates: String?...) -> URL? {
        for candidate in candidates {
            if let candidate, !candidate.isEmpty, let url = URL(string: candidate) {
                return url
            }
        }
        return nil
    }

    static func == (lhs: Channel, rhs: Channel) -> Bool {
        lhs.id == rhs.id
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(id)
    }
}

struct ChannelsResponse: Codable {
    let channels: [Channel]
}

// MARK: - Recent Songs (songs/{id}.json)

/// One entry of the 17-track rolling history. All values are strings;
/// `date` is Unix epoch seconds (start of play). `albumArt` is empty in
/// practice — the channel logo is the artwork.
struct SomaSong: Codable {
    let title: String?
    let artist: String?
    let album: String?
    let albumArt: String?
    let date: String?
}

struct SongsResponse: Codable {
    let id: String?
    let songs: [SomaSong]
}

// MARK: - Resolved Stream

/// Output of the .pls resolution: the redundant ice servers in playlist
/// order. Servers are load-balancer assignments, not stable hosts — callers
/// re-resolve rather than caching across reconnect cycles.
struct ResolvedStream: Equatable {
    let playlistURL: URL
    let servers: [URL]

    /// The actual bitrate and codec being played, parsed from the server URL
    /// (`{channel}-{kbps}-{codec}`, e.g. "groovesalad-256-mp3"). This is the
    /// only honest source: the quality *tier* hides that SomaFM's MP3
    /// "highest" varies per channel (128k on most, 256/320k on flagships),
    /// and the .pls filename suffix lies (groovesalad130.pls serves 128k).
    struct StreamInfo: Equatable {
        let kbps: Int
        let codec: String

        var displayText: String { "\(kbps) kbps \(codec)" }
    }

    var streamInfo: StreamInfo? {
        guard let name = servers.first?.lastPathComponent else { return nil }
        let parts = name.split(separator: "-")
        guard parts.count >= 3, let kbps = Int(parts[parts.count - 2]) else { return nil }
        let codec: String
        switch parts.last?.lowercased() {
        case "mp3": codec = "MP3"
        case "aac", "aacp": codec = "AAC"
        default: return nil
        }
        return StreamInfo(kbps: kbps, codec: codec)
    }
}

// MARK: - Track / Now Playing

/// Shared display formatting for song metadata — the one place that decides
/// how "Artist – Title" joins and how durations render.
enum TrackDisplay {
    /// "Artist – Title" (en dash), degrading to whichever side is present.
    static func artistTitle(_ artist: String, _ title: String) -> String {
        if artist.isEmpty { return title }
        if title.isEmpty { return artist }
        return "\(artist) – \(title)"
    }

    /// "m:ss"
    static func formatTime(_ seconds: Int) -> String {
        String(format: "%d:%02d", seconds / 60, seconds % 60)
    }
}

struct NowPlaying: Equatable {
    let channelName: String
    let artist: String
    let title: String
    let album: String?
    let artURL: URL?
    let duration: Int
    let startedAt: Date?
    let elapsedOverride: Int?

    var displayText: String {
        if artist.isEmpty && title.isEmpty { return channelName }
        return TrackDisplay.artistTitle(artist, title)
    }

    /// Seconds into the track: the frozen override when the timing engine set
    /// one, else wall clock since the anchored start.
    func elapsedSeconds(at now: Date = Date()) -> Int? {
        if let elapsedOverride { return max(elapsedOverride, 0) }
        guard let startedAt else { return nil }
        return max(Int(now.timeIntervalSince(startedAt)), 0)
    }

    static func formatTime(_ seconds: Int) -> String {
        TrackDisplay.formatTime(seconds)
    }
}

/// Artwork is channel logos on SomaFM's own hosts, stored as full URLs.
/// (The AudioAddict-era CDN-relative storage and server-side thumbnailing
/// are gone; logos are small enough to use as-is.)
enum TrackArt {
    static func storagePath(from url: URL?) -> String? {
        url?.absoluteString
    }

    static func url(fromStored stored: String?) -> URL? {
        guard let stored, !stored.isEmpty else { return nil }
        return URL(string: stored)
    }
}
