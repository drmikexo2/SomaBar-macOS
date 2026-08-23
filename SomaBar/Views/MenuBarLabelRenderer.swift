import AppKit

/// Composes the status item label (icon + optional play/pause glyph or
/// one/two text lines) into a single template image.
enum MenuBarLabelRenderer {
    enum PlaybackGlyph: String {
        case none, playing, paused, buffering, muted

        var symbolName: String? {
            switch self {
            case .none: return nil
            case .playing: return "play.fill"
            case .paused: return "pause.fill"
            case .buffering: return "arrow.triangle.2.circlepath"
            case .muted: return "speaker.slash.fill"
            }
        }
    }

    private static let height: CGFloat = 22
    // Matches the optical size of system status items (Weather, Focus), which
    // sit noticeably inside the 22pt bar rather than filling it.
    private static let iconSide: CGFloat = 16
    // Optically even, not metrically even: the text is a dense two-line block
    // and the transport glyph a sparse triangle, so the icon needs a hair more
    // room on the text side to sit centered between them.
    private static let gap: CGFloat = 6
    private static let symbolGap: CGFloat = 5
    /// How much empty space to discount on each side of the icon, in points.
    ///
    /// Here is the whole problem in plain English. The "S" artwork is a square
    /// picture, but the S drawn inside it does not reach the edges — there is a
    /// transparent margin baked in, like a photo matted inside a picture frame.
    /// When we butt that picture up against the text, the space you actually
    /// see is our gap *plus* that invisible frame. So `gap` and `symbolGap`
    /// above were lying: ask for 4pt and your eye gets 6pt.
    ///
    /// The fix is to measure the frame and subtract it, so the constants above
    /// describe the distance to the visible ink of the S — which is the only
    /// thing anyone's eye is actually judging.
    ///
    /// (DIBar shares this renderer but its artwork runs edge to edge, so over
    /// there the frame is zero and this subtracts nothing. Same code, both
    /// behave correctly, which is the point.)
    private static let iconSideBearing: CGFloat = iconSide * measuredIconSideBearingRatio()

    @MainActor
    static func glyph(for player: AudioPlayer) -> PlaybackGlyph {
        switch player.phase {
        case .buffering, .reconnecting: return .buffering
        default: break
        }
        if player.isPlaying, player.isMuted { return .muted }
        if player.isPlaying { return .playing }
        if player.currentChannel != nil { return .paused }
        return .none
    }

    static func labelImage(
        line1: String?,
        line2: String?,
        glyph: PlaybackGlyph,
        showsUpdateBadge: Bool = false
    ) -> NSImage {
        // Layout: [symbol][symbolGap][icon][gap][text lines]
        var symbol: NSImage?
        if let symbolName = glyph.symbolName {
            symbol = NSImage(systemSymbolName: symbolName, accessibilityDescription: glyph.rawValue)?
                .withSymbolConfiguration(.init(pointSize: 9, weight: .semibold))
        }
        let symbolLeading = symbol.map { $0.size.width + symbolGap - iconSideBearing } ?? 0
        let iconX = symbolLeading

        // (text, drawing origin in points, unflipped coordinates)
        var texts: [(NSAttributedString, NSPoint)] = []
        let textX = iconX + iconSide - iconSideBearing + gap

        switch (line1, line2) {
        case (let l1?, let l2?):
            let t1 = NSAttributedString(string: l1, attributes: [
                .font: NSFont.systemFont(ofSize: 9, weight: .semibold),
                .foregroundColor: NSColor.black,
            ])
            let t2 = NSAttributedString(string: l2, attributes: [
                .font: NSFont.systemFont(ofSize: 9),
                .foregroundColor: NSColor.black,
            ])
            texts = [(t1, NSPoint(x: textX, y: 11)), (t2, NSPoint(x: textX, y: 0.5))]
        case (let single?, nil), (nil, let single?):
            let t = NSAttributedString(string: single, attributes: [
                .font: NSFont.systemFont(ofSize: 11),
                .foregroundColor: NSColor.black,
            ])
            texts = [(t, NSPoint(x: textX, y: (height - t.size().height) / 2))]
        case (nil, nil):
            break
        }

        let textBlockWidth = texts.map { $0.0.size().width + gap }.max() ?? 0
        let width = ceil(
            symbolLeading + iconSide + textBlockWidth
                - (texts.isEmpty ? 0 : iconSideBearing)
                + (texts.isEmpty ? 0 : 1)
        )

        let scale: CGFloat = 2
        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: Int(width * scale),
            pixelsHigh: Int(height * scale),
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ) else { return NSImage(size: NSSize(width: width, height: height)) }

        NSGraphicsContext.saveGraphicsState()
        if let context = NSGraphicsContext(bitmapImageRep: rep) {
            NSGraphicsContext.current = context
            let transform = NSAffineTransform()
            transform.scale(by: scale)
            transform.concat()

            // Transport glyph leads, icon follows: [symbol][gap][icon][text]
            if let symbol {
                let symbolSize = symbol.size
                symbol.draw(in: NSRect(
                    x: 0,
                    y: (height - symbolSize.height) / 2,
                    width: symbolSize.width,
                    height: symbolSize.height
                ))
            }
            if let icon = NSImage(named: "MenuBarIcon") {
                icon.draw(in: NSRect(x: iconX, y: (height - iconSide) / 2, width: iconSide, height: iconSide))
            }
            if showsUpdateBadge {
                let badgeRect = NSRect(
                    x: iconX + iconSide - 5,
                    y: (height + iconSide) / 2 - 5,
                    width: 5,
                    height: 5
                )
                // Punch out a one-point halo so the template badge remains
                // legible even when it overlaps an opaque part of the icon.
                context.compositingOperation = .clear
                NSBezierPath(ovalIn: badgeRect.insetBy(dx: -1, dy: -1)).fill()
                context.compositingOperation = .sourceOver
                NSColor.black.setFill()
                NSBezierPath(ovalIn: badgeRect).fill()
            }
            for (text, point) in texts {
                text.draw(at: point)
            }
            context.flushGraphics()
        }
        NSGraphicsContext.restoreGraphicsState()

        rep.size = NSSize(width: width, height: height)
        let image = NSImage(size: NSSize(width: width, height: height))
        image.addRepresentation(rep)
        // Template rendering keeps only the alpha channel, adapting to the
        // menu bar's light/dark appearance like any status item icon.
        image.isTemplate = true
        return image
    }

    /// Looks at the icon artwork and reports how wide its empty side margin is,
    /// as a fraction of the whole picture's width (so it holds at any size we
    /// choose to draw it).
    ///
    /// Why measure instead of just writing down the number? Because nobody ever
    /// chose that number. scripts/generate-icons.swift picks the glyph's
    /// *height* — 16/18 of the canvas — and the width is simply however wide
    /// OCR-A's lowercase "s" happens to be. The side margin is a leftover, not
    /// a decision. Hardcode a leftover and it goes stale the moment someone
    /// changes the font, the glyph, or that 16/18, and nothing would fail; the
    /// spacing would just quietly drift. Measuring cannot go stale.
    ///
    /// Runs once, the first time anything asks for it, and the answer is reused
    /// forever after.
    private static func measuredIconSideBearingRatio() -> CGFloat {
        guard let icon = NSImage(named: "MenuBarIcon") else { return 0 }
        var proposed = NSRect(origin: .zero, size: icon.size)
        guard let cgImage = icon.cgImage(forProposedRect: &proposed, context: nil, hints: nil),
              cgImage.width > 0, cgImage.height > 0
        else { return 0 }

        // Redraw the artwork somewhere we're allowed to read individual pixels.
        let width = cgImage.width
        let height = cgImage.height
        let bytesPerPixel = 4
        let pixels = UnsafeMutablePointer<UInt8>.allocate(capacity: width * height * bytesPerPixel)
        pixels.initialize(repeating: 0, count: width * height * bytesPerPixel)
        defer { pixels.deallocate() }

        guard let context = CGContext(
            data: pixels,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * bytesPerPixel,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return 0 }
        context.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))

        // Scan for the leftmost and rightmost columns that contain any ink.
        //
        // The threshold matters more than it looks. Antialiasing feathers the
        // glyph's edge out into pixels that are a percent or two opaque —
        // technically painted, but invisible. Counting those as "the edge"
        // makes the 2x artwork measure a hair wider than the 1x artwork and
        // shifts the S by a fraction of a point. Ignoring the faintest few
        // percent makes both sizes agree exactly, and matches where a person
        // would say the letter stops.
        let inkThreshold: UInt8 = 8
        var firstInkColumn = width
        var lastInkColumn = -1
        for y in 0..<height {
            let rowStart = y * width * bytesPerPixel
            for x in 0..<width where pixels[rowStart + x * bytesPerPixel + 3] > inkThreshold {
                firstInkColumn = min(firstInkColumn, x)
                lastInkColumn = max(lastInkColumn, x)
            }
        }
        guard lastInkColumn >= firstInkColumn else { return 0 }

        // The generator centers the glyph, so the two margins should match;
        // average them anyway so a stray pixel on one side can't skew things.
        let leadingMargin = CGFloat(firstInkColumn)
        let trailingMargin = CGFloat(width - 1 - lastInkColumn)
        return ((leadingMargin + trailingMargin) / 2) / CGFloat(width)
    }
}
