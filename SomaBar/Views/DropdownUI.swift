import AppKit
import SwiftUI

extension Color {
    /// The favorite star. systemYellow is tuned for filled controls and washes
    /// out to nothing as a small glyph on a light panel — measured against the
    /// panel material it lands at 1.35:1, and the 0.65 opacity this replaces
    /// took it to 1.14:1.
    ///
    /// Light mode therefore needs a darker gold, but darkness is also what
    /// makes a yellow read as brown, and the green channel is the dial: at
    /// green/red 0.66 the glyph goes amber. Holding that ratio at 0.75 keeps it
    /// gold and lands 2.12:1 against the panel (1.95:1 over a selected row, the
    /// darkest background it has to clear) — under the 3:1 non-text guideline,
    /// but still well above what it replaces, and hue was worth more than the
    /// last stops of contrast here.
    ///
    /// Dark mode, where the glyph was already legible, only loses the opacity
    /// and warms slightly. Both are fully saturated, so neither goes lemon.
    static let favoriteStar = Color(nsColor: NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            ? NSColor(srgbRed: 1.00, green: 0.78, blue: 0.09, alpha: 1)
            : NSColor(srgbRed: 0.831, green: 0.627, blue: 0.00, alpha: 1)
    })
}

/// Shared chrome for the custom dropdown popovers (NetworkPicker,
/// OutputDevicePicker, SleepTimerView, SongActionsMenu). Native Menu can't
/// right-justify icons or color individual rows, so these popovers are hand
/// built — this file keeps them pixel-identical to each other.

/// The popover shell: left-aligned zero-spacing column, 4pt vertical inset,
/// fixed width.
struct DropdownContainer<Content: View>: View {
    let width: CGFloat
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            content()
        }
        .padding(.vertical, 4)
        .frame(width: width)
    }
}

/// One tappable row: plain button, hover highlight, standard 12/5 padding.
struct DropdownRow<Content: View>: View {
    var spacing: CGFloat? = 4
    let action: () -> Void
    @ViewBuilder let content: () -> Content
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: spacing) {
                content()
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 5)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .background(isHovered ? Color.primary.opacity(0.06) : Color.clear)
        .onHover { isHovered = $0 }
    }
}

/// Fixed-width leading checkmark slot so labels align whether selected or not.
struct DropdownCheckmark: View {
    let isVisible: Bool

    var body: some View {
        Group {
            if isVisible {
                Image(systemName: "checkmark")
                    .font(.system(size: 10, weight: .semibold))
            } else {
                Color.clear
            }
        }
        .frame(width: 16, height: 14)
    }
}

/// Playing-station text treatment: the system accent as-is in light mode, but
/// slightly lightened in dark mode — Night Shift filters out blue light, so
/// pure accent blue on a dark background turns unreadably muddy. Built from
/// live Color.accentColor plus a brightness filter (not a pre-blended
/// NSColor) so the text follows accent-color changes instantly.
private struct PlayingHighlight: ViewModifier {
    @Environment(\.colorScheme) private var colorScheme
    let isPlaying: Bool

    func body(content: Content) -> some View {
        content
            .foregroundStyle(isPlaying ? Color.accentColor : Color.primary)
            .brightness(isPlaying && colorScheme == .dark ? 0.1 : 0)
    }
}

extension View {
    /// Colors a station-name label for its playing state (accent when
    /// playing, primary otherwise), dark-mode-brightness-corrected.
    func playingHighlight(_ isPlaying: Bool) -> some View {
        modifier(PlayingHighlight(isPlaying: isPlaying))
    }
}

/// The panel's two-column grid. Icons — the search magnifier, a row's playback
/// mark — hang on the icon column; every piece of list text starts on the text
/// column. Section headers, station names and the search placeholder all share
/// that one text inset, so nothing in the list is left hanging over dead space.
enum PanelMetrics {
    /// The panel's own left margin — player controls and footer — and the
    /// center line the list's icon column is balanced on.
    static let margin: CGFloat = 16
    /// Where all list text starts: headers, station names, search placeholder.
    static let textColumn: CGFloat = 32
    /// Leading slot for a row's playback mark and the search magnifier. It runs
    /// the full width up to the text column and centers its mark, so the mark
    /// gets matching air on both sides instead of hugging the panel edge with a
    /// cramped gap to the text.
    static var iconSlot: CGFloat { textColumn }
    static let slotHeight: CGFloat = 14
    /// Right-aligned slot for a row's listener number. Sized to the widest
    /// value the feed can produce ("1.9k", 21.5pt in monospaced digits at
    /// 10pt) so the ones digit stacks down the list and the glyph after it
    /// never moves.
    static let listenerSlot: CGFloat = 24
    /// The numeral slot plus its gap and trailing glyph. Reserved on every row,
    /// count or no count, so a channel with no reading can't shift the star.
    static let listenerColumn: CGFloat = 37
    /// Air between the listener glyph and the favorite star. The two are
    /// unrelated — one is a live reading, the other an action — and proximity is
    /// the only cue separating them, so this has to beat the star's own edge
    /// clearance (8pt of row padding plus ~3pt of slack inside its 16pt slot).
    /// At 8 the star had equal air on both sides and read as part of the count's
    /// cluster rather than as the trailing action column.
    static let listenerStarGap: CGFloat = 16
}

/// Pure presentation mapping for NowPlayingIndicator, kept separate so the
/// stepped animation can be tested without instantiating SwiftUI views.
enum NowPlayingIndicatorPresentation {
    static let steadyWaveSymbol = "speaker.wave.2.fill"
    static let waveSymbols = [
        "speaker.wave.1.fill",
        steadyWaveSymbol,
        "speaker.wave.3.fill",
    ]
    static var waveFrameCount: Int { waveSymbols.count }
    static let waveCycleDuration: TimeInterval = 2.0
    static var waveFrameInterval: TimeInterval {
        waveCycleDuration / Double(waveFrameCount)
    }

    /// Point size for the mark. A notch under .caption2 (11pt), which keeps the
    /// widest wave frame narrow enough to keep the text column tight.
    static let glyphSize: CGFloat = 10

    /// The symbol for the leading slot, or nil to leave it empty. A row that
    /// isn't the current station borrows the slot for a play affordance while
    /// hovered — the cue that the row is clickable — so the slot only ever
    /// changes on hover when it would otherwise be blank.
    ///
    /// `isStarting` outranks the paused speaker: a station that is resolving or
    /// buffering has to look like it is coming up, not like it is paused,
    /// because that window is the whole second between click and audio.
    static func symbolName(
        isCurrent: Bool,
        isAudible: Bool,
        waveFrame: Int,
        reduceMotion: Bool = false,
        isHovered: Bool = false,
        isStarting: Bool = false
    ) -> String? {
        if isCurrent && isAudible {
            return waveSymbol(waveFrame: waveFrame, reduceMotion: reduceMotion)
        }
        if isStarting { return steadyWaveSymbol }
        if isCurrent { return "speaker.fill" }
        return isHovered ? "play.fill" : nil
    }

    static func waveSymbol(waveFrame: Int, reduceMotion: Bool) -> String {
        guard !reduceMotion else { return steadyWaveSymbol }
        return waveSymbols[waveIndex(waveFrame: waveFrame, reduceMotion: false)]
    }

    static func waveIndex(waveFrame: Int, reduceMotion: Bool) -> Int {
        guard !reduceMotion else { return 1 }
        return ((waveFrame % waveSymbols.count) + waveSymbols.count) % waveSymbols.count
    }
}

/// The station row's leading slot: low-rate stepped accent waves while audible,
/// a muted speaker while current-but-paused, a play affordance while a
/// non-current row is hovered, empty otherwise.
///
/// All instances share the panel's isolated clock; there is deliberately no
/// symbolEffect, interpolated transition, or changing Image identity here.
/// Only opacity flips between the three pre-built wave layers. That is
/// load-bearing, not stylistic — the panel is NSVisualEffectView-backed, so any
/// per-frame animation over it recomposites the blurred backdrop at display
/// rate. Measured on a 5K display, panel open with a station playing:
///
///     stepped opacity (this)         ~3%   ← panel-open baseline is ~2.8%
///     .animation on frame(height:)  ~19%
///     .animation on scaleEffect(y:) ~15%
///
/// The transform variant being barely cheaper than the layout one is the tell:
/// the cost is compositing, not layout, so making the animation "cheaper"
/// cannot recover it.
struct NowPlayingIndicator: View {
    @Environment(PanelPresentationState.self) private var panelPresentation
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let isCurrent: Bool
    let isAudible: Bool
    /// Rows that own their hover state pass it in to light up the play cue.
    var isHovered: Bool = false
    /// Set while the station is resolving or buffering — see symbolName.
    var isStarting: Bool = false

    var body: some View {
        Group {
            if isCurrent && isAudible {
                // Leading alignment is what keeps the three speaker bodies
                // coincident so only the waves change from step to step. The
                // ZStack's own width is constant — every layer is always laid
                // out, only opacity flips — so centering it below is safe.
                ZStack(alignment: .leading) {
                    waveLayer(symbol: "speaker.wave.1.fill", index: 0)
                    waveLayer(symbol: "speaker.wave.2.fill", index: 1)
                    waveLayer(symbol: "speaker.wave.3.fill", index: 2)
                }
            } else if isStarting {
                glyph(
                    NowPlayingIndicatorPresentation.steadyWaveSymbol,
                    tint: AnyShapeStyle(Color.accentColor)
                )
            } else if isCurrent {
                glyph("speaker.fill")
            } else if isHovered {
                glyph("play.fill")
            } else {
                Color.clear
            }
        }
        // Each mark centers on the icon column's center line. Sizing the slot
        // to the widest wave frame instead would strand the much narrower play
        // triangle against the left edge.
        .frame(
            width: PanelMetrics.iconSlot,
            height: PanelMetrics.slotHeight,
            alignment: .center
        )
    }

    private func glyph(
        _ symbol: String,
        tint: AnyShapeStyle = AnyShapeStyle(.secondary)
    ) -> some View {
        Image(systemName: symbol)
            .font(.system(size: NowPlayingIndicatorPresentation.glyphSize))
            .foregroundStyle(tint)
    }

    private func waveLayer(symbol: String, index: Int) -> some View {
        Image(systemName: symbol)
            .font(.system(size: NowPlayingIndicatorPresentation.glyphSize))
            .foregroundStyle(Color.accentColor)
            .opacity(activeWaveIndex == index ? 1 : 0)
    }

    private var activeWaveIndex: Int {
        NowPlayingIndicatorPresentation.waveIndex(
            waveFrame: panelPresentation.speakerWaveFrame,
            reduceMotion: reduceMotion
        )
    }
}
