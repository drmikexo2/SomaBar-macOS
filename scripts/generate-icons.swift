#!/usr/bin/env swift

import AppKit
import CoreGraphics
import CoreText
import CryptoKit
import Foundation
import ImageIO
import UniformTypeIdentifiers

private enum IconGenerator {
    static let repoRoot = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()
        .deletingLastPathComponent()
    static let fontURL = repoRoot.appendingPathComponent("scripts/icon-source/OCRA.ttf")
    static let expectedFontSHA256 = "a0f58809705d54108fe41409bae70fbb8315a64e989aaf2afa04d5cfbb94f54e"
    static let appIconDirectory = repoRoot.appendingPathComponent(
        "SomaBar/Assets.xcassets/AppIcon.appiconset"
    )
    static let menuBarIconDirectory = repoRoot.appendingPathComponent(
        "SomaBar/Assets.xcassets/MenuBarIcon.imageset"
    )

    struct Output {
        let filename: String
        let directory: URL
        let pixels: Int
        let kind: Kind

        enum Kind {
            case appIcon
            case menuBarTemplate
        }

        var url: URL { directory.appendingPathComponent(filename) }
    }

    static let outputs: [Output] = [
        Output(filename: "icon_16x16.png", directory: appIconDirectory, pixels: 16, kind: .appIcon),
        Output(filename: "icon_32x32.png", directory: appIconDirectory, pixels: 32, kind: .appIcon),
        Output(filename: "icon_64x64.png", directory: appIconDirectory, pixels: 64, kind: .appIcon),
        Output(filename: "icon_128x128.png", directory: appIconDirectory, pixels: 128, kind: .appIcon),
        Output(filename: "icon_256x256.png", directory: appIconDirectory, pixels: 256, kind: .appIcon),
        Output(filename: "icon_512x512.png", directory: appIconDirectory, pixels: 512, kind: .appIcon),
        Output(filename: "icon_1024x1024.png", directory: appIconDirectory, pixels: 1024, kind: .appIcon),
        Output(filename: "menubar_icon_18.png", directory: menuBarIconDirectory, pixels: 18, kind: .menuBarTemplate),
        Output(filename: "menubar_icon_36.png", directory: menuBarIconDirectory, pixels: 36, kind: .menuBarTemplate),
    ]

    static func run(checkOnly: Bool) throws {
        let fontData = try Data(contentsOf: fontURL)
        let digest = SHA256.hash(data: fontData).map { String(format: "%02x", $0) }.joined()
        guard digest == expectedFontSHA256 else {
            throw Failure("OCRA.ttf checksum is \(digest), expected \(expectedFontSHA256)")
        }
        guard let provider = CGDataProvider(data: fontData as CFData),
              let graphicsFont = CGFont(provider)
        else {
            throw Failure("Could not load \(fontURL.path)")
        }

        let font = CTFontCreateWithGraphicsFont(graphicsFont, 1_000, nil, nil)
        var character = Array("s".utf16)[0]
        var glyph = CGGlyph()
        guard CTFontGetGlyphsForCharacters(font, &character, &glyph, 1), glyph != 0,
              let glyphPath = CTFontCreatePathForGlyph(font, glyph, nil)
        else {
            throw Failure("OCRA.ttf does not contain the lowercase s glyph")
        }

        for output in outputs {
            let image = try render(output: output, glyphPath: glyphPath)
            let png = try pngData(from: image)
            if checkOnly {
                try check(png: png, output: output)
            } else {
                try png.write(to: output.url, options: .atomic)
                print("wrote \(output.url.path)")
            }
        }

        if checkOnly {
            print("Icon assets match the generator.")
        }
    }

    private static func render(output: Output, glyphPath: CGPath) throws -> CGImage {
        let side = output.pixels
        guard let context = CGContext(
            data: nil,
            width: side,
            height: side,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            throw Failure("Could not create a \(side)x\(side) bitmap context")
        }

        context.setShouldAntialias(true)
        context.setAllowsAntialiasing(true)
        context.clear(CGRect(x: 0, y: 0, width: side, height: side))

        let glyphHeight: CGFloat
        let glyphCenterYOffset: CGFloat
        switch output.kind {
        case .appIcon:
            // Preserve the existing macOS icon footprint: an 824px tile on a
            // 1024px transparent canvas, scaled directly for every catalog size.
            let scale = CGFloat(side) / 1_024
            let tile = CGRect(x: 100 * scale, y: 100 * scale, width: 824 * scale, height: 824 * scale)
            let tilePath = CGPath(
                roundedRect: tile,
                cornerWidth: 190 * scale,
                cornerHeight: 190 * scale,
                transform: nil
            )
            context.addPath(tilePath)
            context.setFillColor(CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 1))
            context.fillPath()
            glyphHeight = 590 * scale
            glyphCenterYOffset = 0
            context.setFillColor(CGColor(srgbRed: 1, green: 0, blue: 0, alpha: 1))

        case .menuBarTemplate:
            glyphHeight = CGFloat(side) * 12 / 18
            // Match DIBar's full 18pt menu-bar tile. Asset-catalog template
            // rendering discards RGB and uses alpha, so the filled tile adapts
            // to the current menu-bar appearance.
            // DIBar's painted tile is 18pt wide and 17.2pt tall within its
            // bitmap. Draw that actual height rather than clipping a taller
            // path so all four corners retain the same radius.
            let tileOffset = CGFloat(side) * 0.8 / 18
            glyphCenterYOffset = tileOffset / 2
            let tile = CGRect(
                x: 0,
                y: tileOffset,
                width: CGFloat(side),
                height: CGFloat(side) - tileOffset
            )
            let tilePath = CGPath(
                roundedRect: tile,
                cornerWidth: CGFloat(side) * 2.25 / 18,
                cornerHeight: CGFloat(side) * 2.25 / 18,
                transform: nil
            )
            context.addPath(tilePath)
            context.setFillColor(CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 1))
            context.fillPath()
        }

        let bounds = glyphPath.boundingBoxOfPath
        let glyphScale = glyphHeight / bounds.height
        let renderedWidth = bounds.width * glyphScale
        var transform = CGAffineTransform(
            a: glyphScale,
            b: 0,
            c: 0,
            d: glyphScale,
            tx: (CGFloat(side) - renderedWidth) / 2 - bounds.minX * glyphScale,
            ty: (CGFloat(side) - glyphHeight) / 2 - bounds.minY * glyphScale
                + glyphCenterYOffset
        )
        guard let centeredGlyph = glyphPath.copy(using: &transform) else {
            throw Failure("Could not transform the lowercase s glyph")
        }
        if case .menuBarTemplate = output.kind {
            // The menu-bar mark is the transparent part of the template tile.
            context.setBlendMode(.clear)
        }
        context.addPath(centeredGlyph)
        context.fillPath()

        guard let image = context.makeImage() else {
            throw Failure("Could not finish \(output.filename)")
        }
        return image
    }

    private static func pngData(from image: CGImage) throws -> Data {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(
            data,
            UTType.png.identifier as CFString,
            1,
            nil
        ) else {
            throw Failure("Could not create a PNG destination")
        }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else {
            throw Failure("Could not encode PNG data")
        }
        return data as Data
    }

    private static func check(png: Data, output: Output) throws {
        guard FileManager.default.fileExists(atPath: output.url.path) else {
            throw Failure("Missing \(output.url.path)")
        }
        let committed = try Data(contentsOf: output.url)
        guard committed == png else {
            throw Failure("\(output.filename) does not match scripts/generate-icons.swift")
        }
        guard let bitmap = NSBitmapImageRep(data: committed),
              bitmap.pixelsWide == output.pixels,
              bitmap.pixelsHigh == output.pixels,
              bitmap.hasAlpha
        else {
            throw Failure("\(output.filename) must be \(output.pixels)x\(output.pixels) RGBA")
        }
    }

    struct Failure: LocalizedError {
        let message: String
        init(_ message: String) { self.message = message }
        var errorDescription: String? { message }
    }
}

do {
    let arguments = Array(CommandLine.arguments.dropFirst())
    guard arguments.isEmpty || arguments == ["--check"] else {
        throw IconGenerator.Failure("usage: scripts/generate-icons.swift [--check]")
    }
    try IconGenerator.run(checkOnly: arguments == ["--check"])
} catch {
    FileHandle.standardError.write(Data("error: \(error.localizedDescription)\n".utf8))
    exit(1)
}
