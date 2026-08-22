import XCTest
@testable import SomaBar

final class SpeakerIndicatorTests: XCTestCase {
    func testWaveCadenceIsHalfACyclePerSecond() {
        XCTAssertEqual(NowPlayingIndicatorPresentation.waveCycleDuration, 2.0)
        XCTAssertEqual(
            NowPlayingIndicatorPresentation.waveFrameInterval,
            2.0 / 3.0,
            accuracy: 0.000_001
        )
    }

    func testInactiveIndicatorHasNoSymbol() {
        XCTAssertNil(NowPlayingIndicatorPresentation.symbolName(
            isCurrent: false,
            isAudible: true,
            waveFrame: 0
        ))
    }

    func testHoveringANonCurrentRowShowsThePlayAffordance() {
        XCTAssertEqual(
            NowPlayingIndicatorPresentation.symbolName(
                isCurrent: false,
                isAudible: false,
                waveFrame: 0,
                isHovered: true
            ),
            "play.fill"
        )
    }

    /// Hover never displaces the speaker: the current station keeps its
    /// indicator whether it is audible or paused.
    func testHoverDoesNotDisplaceTheCurrentStationIndicator() {
        XCTAssertEqual(
            NowPlayingIndicatorPresentation.symbolName(
                isCurrent: true,
                isAudible: false,
                waveFrame: 0,
                isHovered: true
            ),
            "speaker.fill"
        )
        XCTAssertEqual(
            NowPlayingIndicatorPresentation.symbolName(
                isCurrent: true,
                isAudible: true,
                waveFrame: 1,
                isHovered: true
            ),
            "speaker.wave.2.fill"
        )
    }

    func testCurrentNonAudibleIndicatorIsStaticSpeaker() {
        XCTAssertEqual(
            NowPlayingIndicatorPresentation.symbolName(
                isCurrent: true,
                isAudible: false,
                waveFrame: 3
            ),
            "speaker.fill"
        )
    }

    func testAudibleIndicatorCyclesOutwardThenLoops() {
        let symbols = (0..<6).map {
            NowPlayingIndicatorPresentation.symbolName(
                isCurrent: true,
                isAudible: true,
                waveFrame: $0
            )
        }
        XCTAssertEqual(symbols, [
            "speaker.wave.1.fill",
            "speaker.wave.2.fill",
            "speaker.wave.3.fill",
            "speaker.wave.1.fill",
            "speaker.wave.2.fill",
            "speaker.wave.3.fill",
        ])
    }

    func testReduceMotionUsesSteadyWave() {
        for frame in 0..<NowPlayingIndicatorPresentation.waveFrameCount {
            XCTAssertEqual(
                NowPlayingIndicatorPresentation.symbolName(
                    isCurrent: true,
                    isAudible: true,
                    waveFrame: frame,
                    reduceMotion: true
                ),
                "speaker.wave.2.fill"
            )
        }
    }

    func testWaveLayersKeepStableIdentities() {
        XCTAssertEqual(NowPlayingIndicatorPresentation.waveSymbols, [
            "speaker.wave.1.fill",
            "speaker.wave.2.fill",
            "speaker.wave.3.fill",
        ])
    }

    func testGlyphSizeStaysUnderCaption2() {
        XCTAssertEqual(NowPlayingIndicatorPresentation.glyphSize, 10)
    }

    /// The window between clicking a station and hearing it is a full second of
    /// network resolution plus buffering. It has to look like the station is
    /// coming up, not like it is paused.
    func testStartingLooksLiveRatherThanPaused() {
        let starting = NowPlayingIndicatorPresentation.symbolName(
            isCurrent: false,
            isAudible: false,
            waveFrame: 0,
            isStarting: true
        )
        XCTAssertEqual(starting, NowPlayingIndicatorPresentation.steadyWaveSymbol)
        XCTAssertNotEqual(starting, "speaker.fill", "reads as paused")
    }

    /// Resolution finishes before audio does, so the row is briefly both
    /// current and starting. It must not flash the paused speaker in between.
    func testStartingOutranksTheStaticSpeakerOnceCurrent() {
        XCTAssertEqual(
            NowPlayingIndicatorPresentation.symbolName(
                isCurrent: true,
                isAudible: false,
                waveFrame: 0,
                isStarting: true
            ),
            NowPlayingIndicatorPresentation.steadyWaveSymbol
        )
    }

    /// ...but once sound is actually coming out, the live waves win.
    func testAudibleOutranksStarting() {
        XCTAssertEqual(
            NowPlayingIndicatorPresentation.symbolName(
                isCurrent: true,
                isAudible: true,
                waveFrame: 2,
                isStarting: true
            ),
            "speaker.wave.3.fill"
        )
    }

    /// A hovered row that isn't starting anything keeps its play affordance.
    func testStartingDoesNotLeakOntoOtherRows() {
        XCTAssertEqual(
            NowPlayingIndicatorPresentation.symbolName(
                isCurrent: false,
                isAudible: false,
                waveFrame: 0,
                isHovered: true,
                isStarting: false
            ),
            "play.fill"
        )
    }

    func testWaveIndexWrapsNegativeFrames() {
        let count = NowPlayingIndicatorPresentation.waveFrameCount
        XCTAssertEqual(
            (0..<(count * 2)).map {
                NowPlayingIndicatorPresentation.waveIndex(
                    waveFrame: $0,
                    reduceMotion: false
                )
            },
            Array(0..<count) + Array(0..<count)
        )
        XCTAssertEqual(
            NowPlayingIndicatorPresentation.waveIndex(waveFrame: -1, reduceMotion: false),
            count - 1
        )
    }

    /// Marks are centered in the run-up to the text column, which puts every
    /// one of them — the narrow play triangle included — on the panel's own
    /// left margin rather than stranded against the panel edge.
    func testIconSlotCentersOnThePanelMargin() {
        XCTAssertEqual(PanelMetrics.textColumn, 32)
        XCTAssertEqual(PanelMetrics.iconSlot, PanelMetrics.textColumn)
        XCTAssertEqual(PanelMetrics.iconSlot / 2, PanelMetrics.margin)
    }

    /// The numeral slot is a hard width, so a value wider than it truncates
    /// rather than pushing the glyph out of column. "1.9k" is the widest the
    /// abbreviation can produce; this fails loudly if that ever stops being
    /// true — a five-character value, or a locale whose decimal separator is
    /// wider than a period.
    func testListenerSlotHoldsTheWidestValueAndTheGlyphClears() {
        let descriptor = NSFont.systemFont(ofSize: 10).fontDescriptor
            .addingAttributes([
                .featureSettings: [[
                    NSFontDescriptor.FeatureKey.typeIdentifier: kNumberSpacingType,
                    NSFontDescriptor.FeatureKey.selectorIdentifier: kMonospacedNumbersSelector,
                ]],
            ])
        let font = NSFont(descriptor: descriptor, size: 10)!
        // "999" is the widest grouped form reachable — abbreviated() switches
        // to tenths-plus-k at exactly 1000, so no separator ever renders.
        for value in ["1.9k", "999", "54", "9"] {
            let width = (value as NSString).size(withAttributes: [.font: font]).width
            XCTAssertLessThanOrEqual(width, PanelMetrics.listenerSlot, value)
        }
        // Whatever is left after the numeral has to seat the 3pt gap and the
        // 8pt headphones glyph, or the glyph clips instead of the number.
        XCTAssertGreaterThanOrEqual(
            PanelMetrics.listenerColumn - PanelMetrics.listenerSlot,
            11
        )
    }

    func testSpeakerClockOnlyRunsForVisibleAudibleMotion() {
        XCTAssertTrue(SpeakerAnimationPolicy.shouldRun(
            isPanelVisible: true,
            isAudiblyPlaying: true,
            reduceMotion: false
        ))
        XCTAssertFalse(SpeakerAnimationPolicy.shouldRun(
            isPanelVisible: false,
            isAudiblyPlaying: true,
            reduceMotion: false
        ))
        XCTAssertFalse(SpeakerAnimationPolicy.shouldRun(
            isPanelVisible: true,
            isAudiblyPlaying: false,
            reduceMotion: false
        ))
        XCTAssertFalse(SpeakerAnimationPolicy.shouldRun(
            isPanelVisible: true,
            isAudiblyPlaying: true,
            reduceMotion: true
        ))
    }
}

final class BrandAssetTests: XCTestCase {
    func testApplicationAndTemplateMenuBarIconsLoadFromTheAssetCatalog() {
        XCTAssertNotNil(NSImage(named: "AppIcon"))

        let menuBarIcon = NSImage(named: "MenuBarIcon")
        XCTAssertNotNil(menuBarIcon)
        XCTAssertTrue(menuBarIcon?.isTemplate == true)
    }
}

final class UpdateReminderTests: XCTestCase {
    func testScheduledUpdateOnlyLetsSparkleStealFocusAtOpportuneTime() {
        XCTAssertTrue(UpdateReminderPolicy.shouldLetSparklePresent(immediateFocus: true))
        XCTAssertFalse(UpdateReminderPolicy.shouldLetSparklePresent(immediateFocus: false))
    }

    func testBadgeOnlyAppearsForDeferredScheduledUpdate() {
        XCTAssertTrue(UpdateReminderPolicy.shouldShowBadge(
            handleShowingUpdate: false,
            userInitiated: false
        ))
        XCTAssertFalse(UpdateReminderPolicy.shouldShowBadge(
            handleShowingUpdate: true,
            userInitiated: false
        ))
        XCTAssertFalse(UpdateReminderPolicy.shouldShowBadge(
            handleShowingUpdate: false,
            userInitiated: true
        ))
    }

    func testResumesWhenAStagedUpdateIsNotTheRunningVersion() {
        XCTAssertTrue(PendingUpdatePolicy.shouldResume(
            pendingBuild: "10",
            pendingVersion: "1.4.2",
            runningBuild: "9",
            runningVersion: "1.4.1",
            attempts: 0
        ))
    }

    func testDoesNotResumeWhenNothingIsStaged() {
        XCTAssertFalse(PendingUpdatePolicy.shouldResume(
            pendingBuild: nil,
            pendingVersion: nil,
            runningBuild: "9",
            runningVersion: "1.4.1",
            attempts: 0
        ))
        XCTAssertFalse(PendingUpdatePolicy.shouldResume(
            pendingBuild: nil,
            pendingVersion: "",
            runningBuild: "9",
            runningVersion: "1.4.1",
            attempts: 0
        ))
    }

    func testDoesNotResumeOnceTheStagedVersionIsRunning() {
        XCTAssertFalse(PendingUpdatePolicy.shouldResume(
            pendingBuild: "10",
            pendingVersion: "1.4.2",
            runningBuild: "10",
            runningVersion: "1.4.2",
            attempts: 0
        ))
        XCTAssertTrue(PendingUpdatePolicy.didInstall(
            pendingBuild: "10",
            pendingVersion: "1.4.2",
            runningBuild: "10",
            runningVersion: "1.4.2"
        ))
        XCTAssertFalse(PendingUpdatePolicy.didInstall(
            pendingBuild: "10",
            pendingVersion: "1.4.2",
            runningBuild: "9",
            runningVersion: "1.4.2"
        ))
        XCTAssertTrue(PendingUpdatePolicy.didInstall(
            pendingBuild: nil,
            pendingVersion: "1.4.2",
            runningBuild: "10",
            runningVersion: "1.4.2"
        ))
        XCTAssertFalse(PendingUpdatePolicy.didInstall(
            pendingBuild: nil,
            pendingVersion: nil,
            runningBuild: "10",
            runningVersion: "1.4.2"
        ))
    }

    func testGivesUpAfterRepeatedFailedAttempts() {
        let last = PendingUpdatePolicy.maxAttempts - 1
        XCTAssertTrue(PendingUpdatePolicy.shouldResume(
            pendingBuild: "10",
            pendingVersion: "1.4.2",
            runningBuild: "9",
            runningVersion: "1.4.1",
            attempts: last
        ))
        XCTAssertFalse(PendingUpdatePolicy.shouldResume(
            pendingBuild: "10",
            pendingVersion: "1.4.2",
            runningBuild: "9",
            runningVersion: "1.4.1",
            attempts: PendingUpdatePolicy.maxAttempts
        ))
    }

    func testUpToDateIsNotReportedAsAFailure() {
        // SUNoUpdateError; Sparkle routes the ordinary up-to-date result
        // through the same abort callback as real failures.
        XCTAssertFalse(PendingUpdatePolicy.isReportableFailure(errorCode: 1001))
        XCTAssertTrue(PendingUpdatePolicy.isReportableFailure(errorCode: 4001))
    }

    func testPresentationStateShowsAndClearsAvailableVersion() async {
        await MainActor.run {
            let state = UpdatePresentationState()
            XCTAssertNil(state.phase)
            state.showAvailable(version: "1.4")
            XCTAssertEqual(state.phase, .available(version: "1.4"))
            state.showReady(version: "1.4")
            state.clearAvailable()
            XCTAssertEqual(state.phase, .ready(version: "1.4"))
            state.clear()
            XCTAssertNil(state.phase)
        }
    }

    func testAutomaticInstallRequiresNoPlaybackOrVisibleUI() {
        XCTAssertTrue(UpdateInstallPolicy.canInstallAutomatically(
            isPlaying: false,
            isPanelVisible: false,
            isSettingsVisible: false,
            isHistoryVisible: false
        ))
        XCTAssertFalse(UpdateInstallPolicy.canInstallAutomatically(
            isPlaying: true,
            isPanelVisible: false,
            isSettingsVisible: false,
            isHistoryVisible: false
        ))
        XCTAssertFalse(UpdateInstallPolicy.canInstallAutomatically(
            isPlaying: false,
            isPanelVisible: true,
            isSettingsVisible: false,
            isHistoryVisible: false
        ))
        XCTAssertFalse(UpdateInstallPolicy.canInstallAutomatically(
            isPlaying: false,
            isPanelVisible: false,
            isSettingsVisible: true,
            isHistoryVisible: false
        ))
        XCTAssertFalse(UpdateInstallPolicy.canInstallAutomatically(
            isPlaying: false,
            isPanelVisible: false,
            isSettingsVisible: false,
            isHistoryVisible: true
        ))
    }

    func testUpdateBadgePreservesMenuBarLabelDimensions() async {
        await MainActor.run {
            let regular = MenuBarLabelRenderer.labelImage(
                line1: "Artist",
                line2: "Song",
                glyph: .playing
            )
            let badged = MenuBarLabelRenderer.labelImage(
                line1: "Artist",
                line2: "Song",
                glyph: .playing,
                showsUpdateBadge: true
            )

            XCTAssertEqual(regular.size, badged.size)
            XCTAssertNotEqual(regular.tiffRepresentation, badged.tiffRepresentation)
        }
    }
}

final class AutomaticPlaybackRestorePolicyTests: XCTestCase {
    func testPendingUpdateDefersAndReleasesAutoplayOnce() {
        var policy = AutomaticPlaybackRestorePolicy(isSuppressed: true)

        XCTAssertFalse(policy.requestRestore())
        XCTAssertTrue(policy.restoreWasDeferred)
        XCTAssertTrue(policy.release())
        XCTAssertFalse(policy.release())
        XCTAssertTrue(policy.requestRestore())
    }

    func testExplicitPlaybackSupersedesDeferredAutoplay() {
        var policy = AutomaticPlaybackRestorePolicy(isSuppressed: true)

        XCTAssertFalse(policy.requestRestore())
        policy.noteExplicitPlayback()
        XCTAssertFalse(policy.release())
    }

    func testLateSuppressionStillGatesUpcomingAutoplay() {
        var policy = AutomaticPlaybackRestorePolicy()

        policy.suppress()
        XCTAssertFalse(policy.requestRestore())
        XCTAssertTrue(policy.release())
    }
}

final class ArtCacheTests: XCTestCase {
    func testCacheUsesBoundedDecodedMemoryBudget() async {
        await MainActor.run {
            XCTAssertEqual(ArtCache.countLimit, 48)
            XCTAssertEqual(ArtCache.totalCostLimit, 16 * 1024 * 1024)
            XCTAssertEqual(
                ArtCache.imageCost(
                    pixelWidth: 300,
                    pixelHeight: 300,
                    downloadedByteCount: 24_000
                ),
                360_000
            )
        }
    }

    func testImageCostFallsBackToDownloadedBytes() async {
        await MainActor.run {
            XCTAssertEqual(
                ArtCache.imageCost(
                    pixelWidth: 0,
                    pixelHeight: 300,
                    downloadedByteCount: 24_000
                ),
                24_000
            )
            XCTAssertEqual(
                ArtCache.imageCost(
                    pixelWidth: Int.max,
                    pixelHeight: Int.max,
                    downloadedByteCount: 24_000
                ),
                24_000
            )
        }
    }

    func testArtworkSessionDoesNotDuplicateURLCache() async {
        await MainActor.run {
            let configuration = ArtCache.makeSessionConfiguration()
            XCTAssertNil(configuration.urlCache)
            XCTAssertEqual(
                configuration.requestCachePolicy,
                .reloadIgnoringLocalCacheData
            )
        }
    }
}
