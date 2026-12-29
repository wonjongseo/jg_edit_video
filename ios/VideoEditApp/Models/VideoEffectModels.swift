import Foundation
import CoreMedia
import AVFoundation

// 효과 ID는 프로젝트 파일에 저장되므로 이름/카테고리가 바뀌어도 동일하게 유지합니다.
enum VideoEffectCatalog {
    enum Category: String, CaseIterable {
        case motion
        case film
        case light
        case color
        case distortion
        case blur
        case digital
        case art
        case mirror
        case frame
        var titleKey: AppString {
            switch self {
            case .motion: return .motion
            case .film: return .film
            case .light: return .lightLighting
            case .color: return .colorTone
            case .distortion: return .distortion
            case .blur: return .blur_5f7710
            case .digital: return .digital
            case .art: return .art
            case .mirror: return .splitMirror
            case .frame: return .framesOverlays
            }
        }
        var displayKey: String { titleKey.rawValue }
    }

    struct Entry: Identifiable, Equatable {
        let id: String
        let title: String
        let detail: String
        let icon: String
        let animated: Bool
        let category: Category
    }

    static let entries: [Entry] = [
        Entry(id: "zoom_in", title: AppString.slowZoomIn.rawValue, detail: AppString.theImageSlowlyZoomsIn.rawValue, icon: "plus.magnifyingglass", animated: true, category: .motion),
        Entry(id: "zoom_out", title: AppString.slowZoomOut.rawValue, detail: AppString.theImageSlowlyZoomsOut.rawValue, icon: "minus.magnifyingglass", animated: true, category: .motion),
        Entry(id: "pulse_zoom", title: AppString.beatZoom.rawValue, detail: AppString.theImageBouncesToTheRhythm.rawValue, icon: "waveform.path", animated: true, category: .motion),
        Entry(id: "shake", title: AppString.shake_32bf4b.rawValue, detail: AppString.theCameraShakesRapidly.rawValue, icon: "camera.viewfinder", animated: true, category: .motion),
        Entry(id: "flash", title: AppString.flash.rawValue, detail: AppString.brightLightFlashesPeriodically.rawValue, icon: "bolt.fill", animated: true, category: .motion),
        Entry(id: "flicker", title: AppString.filmFlicker.rawValue, detail: AppString.brightnessFluctuatesLikeAgedFilm.rawValue, icon: "bolt", animated: true, category: .motion),
        Entry(id: "beat", title: AppString.beatBrightness.rawValue, detail: AppString.brightnessPulsesToABeat.rawValue, icon: "waveform", animated: true, category: .motion),
        Entry(id: "sway", title: AppString.gentleShake.rawValue, detail: AppString.theImageGentlyTiltsFromSideToSide.rawValue, icon: "wind", animated: true, category: .motion),
        Entry(id: "handheld", title: AppString.handheld.rawValue, detail: AppString.shakesLikeAHandheldCamera.rawValue, icon: "hand.raised", animated: true, category: .motion),
        Entry(id: "impact_zoom", title: AppString.impactZoom.rawValue, detail: AppString.zoomsInSharplyForAnInstant.rawValue, icon: "scope", animated: true, category: .motion),
        Entry(id: "breathing_zoom", title: AppString.breathingZoom.rawValue, detail: AppString.slowlyZoomsInAndOutLikeBreathing.rawValue, icon: "lungs", animated: true, category: .motion),
        Entry(id: "pendulum", title: AppString.horizontalPendulum.rawValue, detail: AppString.movesSideToSideLikeAPendulum.rawValue, icon: "arrow.left.and.right", animated: true, category: .motion),
        Entry(id: "vertical_drift", title: AppString.verticalDrift.rawValue, detail: AppString.movesGentlyUpAndDown.rawValue, icon: "arrow.up.and.down", animated: true, category: .motion),
        Entry(id: "orbit", title: AppString.orbit.rawValue, detail: AppString.movesInACircleAroundTheCenter.rawValue, icon: "arrow.triangle.2.circlepath", animated: true, category: .motion),
        Entry(id: "elastic_zoom", title: AppString.elasticZoom.rawValue, detail: AppString.zoomsAndStretchesElastically.rawValue, icon: "arrow.up.left.and.down.right.magnifyingglass", animated: true, category: .motion),
        Entry(id: "noise", title: AppString.filmGrain.rawValue, detail: AppString.addsSubtleFilmGrain.rawValue, icon: "circle.grid.3x3.fill", animated: true, category: .film),
        Entry(id: "retro", title: AppString.retroDv.rawValue, detail: AppString.oldLowResolutionVideoLook.rawValue, icon: "tv", animated: true, category: .film),
        Entry(id: "vhs", title: AppString.vhs.rawValue, detail: AppString.videotapeNoiseAndStripes.rawValue, icon: "film", animated: true, category: .film),
        Entry(id: "camcorder_vhs", title: AppString.camcorderVHS.rawValue, detail: AppString.camcorderVHSDetail.rawValue, icon: "video.fill", animated: true, category: .film),
        Entry(id: "vignette", title: AppString.vignette_bf6eae.rawValue, detail: AppString.darkensTheEdgesForEmphasis.rawValue, icon: "circle.dashed", animated: false, category: .film),
        Entry(id: "sepia", title: AppString.sepia.rawValue, detail: AppString.brownTonesLikeOldPhotographs.rawValue, icon: "circle.lefthalf.filled", animated: false, category: .film),
        Entry(id: "mono", title: AppString.blackWhite.rawValue, detail: AppString.removesColorForABlackAndWhiteLook.rawValue, icon: "circle.lefthalf.filled", animated: false, category: .film),
        Entry(id: "noir", title: AppString.noir_5c12f6.rawValue, detail: AppString.dramaticHighContrastBlackAndWhite.rawValue, icon: "circle.lefthalf.filled", animated: false, category: .film),
        Entry(id: "fade", title: AppString.fadedFilm.rawValue, detail: AppString.softlyFadedFilmTones.rawValue, icon: "circle.lefthalf.filled", animated: false, category: .film),
        Entry(id: "film_dust", title: AppString.filmDust.rawValue, detail: AppString.tinyFilmDustParticlesAppear.rawValue, icon: "sparkles", animated: true, category: .film),
        Entry(id: "film_scratches", title: AppString.filmScratches.rawValue, detail: AppString.dustAndVerticalScratchesPassBy.rawValue, icon: "line.3.horizontal", animated: true, category: .film),
        Entry(id: "super8", title: AppString.super8Mm.rawValue, detail: AppString.vintage8MmFilmTexture.rawValue, icon: "film", animated: true, category: .film),
        Entry(id: "washed_90s", title: AppString.value90sFilm.rawValue, detail: AppString.fadedColorOf1990sPhotos.rawValue, icon: "camera", animated: false, category: .film),
        Entry(id: "matte_film", title: AppString.matteFilm.rawValue, detail: AppString.lowContrastMatteFilmLook.rawValue, icon: "camera.aperture", animated: false, category: .film),
        Entry(id: "film_burn", title: AppString.filmBurn.rawValue, detail: AppString.redLightSpreadsAsIfFilmWereBurning.rawValue, icon: "flame.fill", animated: true, category: .film),
        Entry(id: "dream", title: AppString.dreamy_18a45b.rawValue, detail: AppString.softDreamyLightDiffusion.rawValue, icon: "cloud.moon.fill", animated: false, category: .light),
        Entry(id: "bloom", title: AppString.lightBloom.rawValue, detail: AppString.brightAreasGlowOutward.rawValue, icon: "sparkles", animated: false, category: .light),
        Entry(id: "light_leak", title: AppString.lightLeak.rawValue, detail: AppString.redLightBleedsInAlongTheEdges.rawValue, icon: "sun.horizon.fill", animated: true, category: .light),
        Entry(id: "golden_flare", title: AppString.goldenFlare.rawValue, detail: AppString.warmGoldenLensFlare.rawValue, icon: "sun.max.fill", animated: true, category: .light),
        Entry(id: "blue_flare", title: AppString.blueFlare.rawValue, detail: AppString.coolBlueLightSpreadsOutward.rawValue, icon: "sun.max", animated: true, category: .light),
        Entry(id: "soft_spotlight", title: AppString.spotlight.rawValue, detail: AppString.aMovingLightIlluminatesOneArea.rawValue, icon: "flashlight.on.fill", animated: true, category: .light),
        Entry(id: "rainbow_leak", title: AppString.rainbowLight.rawValue, detail: AppString.rainbowLightSpreadsIntoMultipleColors.rawValue, icon: "rainbow", animated: true, category: .light),
        Entry(id: "neon_glow", title: AppString.neonGlow.rawValue, detail: AppString.intenseColorAndNeonLikeGlowingLights.rawValue, icon: "sparkle", animated: true, category: .light),
        Entry(id: "soft_halo", title: AppString.softHalo.rawValue, detail: AppString.aSubtleHaloAppearsInTheCenter.rawValue, icon: "circle.circle", animated: false, category: .light),
        Entry(id: "duotone_light", title: AppString.twoToneLighting.rawValue, detail: AppString.pinkAndBlueLightIlluminateOppositeSides.rawValue, icon: "lightbulb.fill", animated: true, category: .light),
        Entry(id: "light_sweep", title: AppString.lightSweep.rawValue, detail: AppString.lightSweepsAcrossTheImage.rawValue, icon: "arrow.right", animated: true, category: .light),
        Entry(id: "prism_light", title: AppString.prismLight.rawValue, detail: AppString.makesLightAppearSplitIntoColors.rawValue, icon: "triangle", animated: true, category: .light),
        Entry(id: "warm", title: AppString.warmLight.rawValue, detail: AppString.warmOrangeTintedMood.rawValue, icon: "sun.max.fill", animated: false, category: .color),
        Entry(id: "cool", title: AppString.coolLight.rawValue, detail: AppString.coolAndRefreshingColorMood.rawValue, icon: "snowflake", animated: false, category: .color),
        Entry(id: "vivid", title: AppString.vividColors.rawValue, detail: AppString.colorsBecomeClearAndVivid.rawValue, icon: "paintpalette.fill", animated: false, category: .color),
        Entry(id: "teal_orange", title: AppString.cinematicTealAndOrange.rawValue, detail: AppString.cinematicTealAndOrangeColors.rawValue, icon: "film", animated: false, category: .color),
        Entry(id: "pastel", title: AppString.pastel.rawValue, detail: AppString.softAndBrightPastelTones.rawValue, icon: "paintbrush", animated: false, category: .color),
        Entry(id: "sakura", title: AppString.cherryBlossomPink.rawValue, detail: AppString.subtleCherryBlossomPinkTones.rawValue, icon: "heart", animated: false, category: .color),
        Entry(id: "ocean", title: AppString.oceanBlue.rawValue, detail: AppString.refreshingBlueOceanTones.rawValue, icon: "drop.fill", animated: false, category: .color),
        Entry(id: "earth", title: AppString.earthTones.rawValue, detail: AppString.naturalMutedEarthTones.rawValue, icon: "leaf.fill", animated: false, category: .color),
        Entry(id: "moonlight", title: AppString.moonlight.rawValue, detail: AppString.darkBluishTonesLikeMoonlight.rawValue, icon: "moon.stars.fill", animated: false, category: .color),
        Entry(id: "golden_hour", title: AppString.goldenHour.rawValue, detail: AppString.warmGoldenLightAtSunset.rawValue, icon: "sunset.fill", animated: false, category: .color),
        Entry(id: "lavender", title: AppString.lavender_c7b3fa.rawValue, detail: AppString.subtleAtmosphericVioletTones.rawValue, icon: "moon", animated: false, category: .color),
        Entry(id: "high_contrast", title: AppString.highContrast.rawValue, detail: AppString.increasesContrastBetweenLightAndDarkAreas.rawValue, icon: "circle.lefthalf.filled", animated: false, category: .color),
        Entry(id: "hue_cycle", title: AppString.colorCycle.rawValue, detail: AppString.colorsShiftContinuouslyInACycle.rawValue, icon: "paintpalette", animated: true, category: .color),
        Entry(id: "swirl", title: AppString.vortexDistortion.rawValue, detail: AppString.theCenterTwistsLikeAVortex.rawValue, icon: "hurricane", animated: true, category: .distortion),
        Entry(id: "crystal", title: AppString.crystal.rawValue, detail: AppString.splitsTheImageLikeCrystalFragments.rawValue, icon: "diamond.fill", animated: false, category: .distortion),
        Entry(id: "fisheye", title: AppString.fisheyeLens.rawValue, detail: AppString.bulgesTheCenterLikeAFisheyeLens.rawValue, icon: "eye", animated: false, category: .distortion),
        Entry(id: "pinch", title: AppString.pinchDistortion.rawValue, detail: AppString.theCenterIsDistortedInward.rawValue, icon: "arrow.down.right.and.arrow.up.left", animated: false, category: .distortion),
        Entry(id: "ripple", title: AppString.waveDistortion.rawValue, detail: AppString.theImageRipplesLikeWaves.rawValue, icon: "water.waves", animated: true, category: .distortion),
        Entry(id: "vortex", title: AppString.swirl.rawValue, detail: AppString.theImageTwistsLikeAWhirlpool.rawValue, icon: "tornado", animated: true, category: .distortion),
        Entry(id: "torus", title: AppString.ringLens.rawValue, detail: AppString.refractsLikeARingShapedLens.rawValue, icon: "circle.circle", animated: false, category: .distortion),
        Entry(id: "stretch_h", title: AppString.horizontalStretch.rawValue, detail: AppString.theImageStretchesHorizontally.rawValue, icon: "arrow.left.and.right", animated: false, category: .distortion),
        Entry(id: "stretch_v", title: AppString.verticalStretch.rawValue, detail: AppString.theImageStretchesVertically.rawValue, icon: "arrow.up.and.down", animated: false, category: .distortion),
        Entry(id: "circular_wrap", title: AppString.circularDistortion.rawValue, detail: AppString.wrapsTheImageAroundACircle.rawValue, icon: "circle", animated: false, category: .distortion),
        Entry(id: "glass_blocks", title: AppString.glassBlocks.rawValue, detail: AppString.makesTheImageLookLikeSquareGlassBlocks.rawValue, icon: "square.grid.3x3", animated: false, category: .distortion),
        Entry(id: "hex_glass", title: AppString.hexagonalGlass.rawValue, detail: AppString.rendersTheImageInHexagonalPieces.rawValue, icon: "hexagon", animated: false, category: .distortion),
        Entry(id: "wobble", title: AppString.jellyLens.rawValue, detail: AppString.theImageWobblesLikeJelly.rawValue, icon: "waveform.path", animated: true, category: .distortion),
        Entry(id: "blur", title: AppString.softBlur.rawValue, detail: AppString.softlyBlursTheWholeImage.rawValue, icon: "aqi.medium", animated: false, category: .blur),
        Entry(id: "motion_blur", title: AppString.motionBlur.rawValue, detail: AppString.afterimagesSuggestingHorizontalMovement.rawValue, icon: "wind", animated: false, category: .blur),
        Entry(id: "zoom_blur", title: AppString.zoomBlur.rawValue, detail: AppString.zoomTrailsRadiatingFromTheCenter.rawValue, icon: "scope", animated: false, category: .blur),
        Entry(id: "vertical_blur", title: AppString.verticalBlur.rawValue, detail: AppString.createsALongVerticalBlur.rawValue, icon: "arrow.up.and.down", animated: false, category: .blur),
        Entry(id: "diagonal_blur", title: AppString.diagonalBlur.rawValue, detail: AppString.createsDiagonalAfterimages.rawValue, icon: "arrow.up.right", animated: false, category: .blur),
        Entry(id: "disc_blur", title: AppString.lensBlur.rawValue, detail: AppString.outOfFocusLensLook.rawValue, icon: "circle.dotted", animated: false, category: .blur),
        Entry(id: "soft_focus", title: AppString.softFocus.rawValue, detail: AppString.softMistLikeFocus.rawValue, icon: "camera.aperture", animated: false, category: .blur),
        Entry(id: "tilt_shift", title: AppString.miniature.rawValue, detail: AppString.focusesOnJustOneArea.rawValue, icon: "camera.viewfinder", animated: false, category: .blur),
        Entry(id: "radial_focus", title: AppString.centerFocus.rawValue, detail: AppString.theCenterStaysSharpWhileTheEdgesBlur.rawValue, icon: "scope", animated: false, category: .blur),
        Entry(id: "blur_pulse", title: AppString.blurPulse.rawValue, detail: AppString.alternatesBetweenBlurredAndSharp.rawValue, icon: "waveform.path", animated: true, category: .blur),
        Entry(id: "glitch", title: AppString.glitch.rawValue, detail: AppString.theImageGlitchesBrieflyLikeADigitalError.rawValue, icon: "waveform.path.ecg", animated: true, category: .digital),
        Entry(id: "rgb_split", title: AppString.rgbSplit.rawValue, detail: AppString.redAndCyanColorChannelsShiftApart.rawValue, icon: "square.on.square", animated: false, category: .digital),
        Entry(id: "mosaic", title: AppString.mosaic.rawValue, detail: AppString.dividesTheImageIntoLargePixels.rawValue, icon: "square.grid.3x3.fill", animated: false, category: .digital),
        Entry(id: "scanlines", title: AppString.scanlines.rawValue, detail: AppString.fineLinesLikeAnOldMonitor.rawValue, icon: "line.3.horizontal", animated: true, category: .digital),
        Entry(id: "crt_green", title: AppString.greenCrt.rawValue, detail: AppString.greenCrtMonitorColorsAndScanlines.rawValue, icon: "tv", animated: true, category: .digital),
        Entry(id: "pixel_wave", title: AppString.pixelWave.rawValue, detail: AppString.pixelSizeChangesRhythmically.rawValue, icon: "square.grid.3x3", animated: true, category: .digital),
        Entry(id: "rgb_wave", title: AppString.rgbWave.rawValue, detail: AppString.theSpacingBetweenColorChannelsShifts.rawValue, icon: "waveform", animated: true, category: .digital),
        Entry(id: "signal_shift", title: AppString.signalShift.rawValue, detail: AppString.horizontalBandsShiftLikeADisplacedSignal.rawValue, icon: "rectangle.split.3x1", animated: true, category: .digital),
        Entry(id: "datamosh_style", title: AppString.dataBlocks.rawValue, detail: AppString.digitalBlocksShiftIrregularly.rawValue, icon: "square.stack", animated: true, category: .digital),
        Entry(id: "pixel_sort_style", title: AppString.stripGlitch.rawValue, detail: AppString.thinImageStripsShiftSideways.rawValue, icon: "rectangle.split.3x1", animated: true, category: .digital),
        Entry(id: "digital_grid", title: AppString.digitalGrid.rawValue, detail: AppString.aDigitalGridPatternAppears.rawValue, icon: "grid", animated: false, category: .digital),
        Entry(id: "blueprint_screen", title: AppString.blueprintScreen.rawValue, detail: AppString.blueBlueprintLikeImageAndLines.rawValue, icon: "square.grid.3x3", animated: false, category: .digital),
        Entry(id: "invert", title: AppString.negative.rawValue, detail: AppString.invertsOriginalColorsForANegativeLook.rawValue, icon: "circle.righthalf.filled", animated: false, category: .art),
        Entry(id: "poster", title: AppString.poster.rawValue, detail: AppString.reducesColorLevelsForAPosterLook.rawValue, icon: "rectangle.on.rectangle", animated: false, category: .art),
        Entry(id: "comic", title: AppString.comic.rawValue, detail: AppString.emphasizesOutlinesAndColorsLikeAComic.rawValue, icon: "bubble.left.fill", animated: false, category: .art),
        Entry(id: "edges", title: AppString.outlines.rawValue, detail: AppString.highlightsOutlinesWithBrightness.rawValue, icon: "rectangle.dashed", animated: false, category: .art),
        Entry(id: "ink", title: AppString.inkDrawing.rawValue, detail: AppString.blackInkLinesOnWhitePaper.rawValue, icon: "pencil.tip", animated: false, category: .art),
        Entry(id: "pencil", title: AppString.pencilSketch.rawValue, detail: AppString.blackAndWhitePencilSketchLook.rawValue, icon: "pencil", animated: false, category: .art),
        Entry(id: "halftone", title: AppString.halftone.rawValue, detail: AppString.coloredDotPatternLikePrintedMaterial.rawValue, icon: "circle.grid.3x3.fill", animated: false, category: .art),
        Entry(id: "pointillism", title: AppString.pointillism.rawValue, detail: AppString.aPaintingMadeOfTinyDots.rawValue, icon: "circle.dotted", animated: false, category: .art),
        Entry(id: "woodcut", title: AppString.engraving.rawValue, detail: AppString.createsHatchingAndShadingLikeAnEngraving.rawValue, icon: "line.3.horizontal", animated: false, category: .art),
        Entry(id: "pop_art", title: AppString.popArt.rawValue, detail: AppString.vividSimplifiedPopArt.rawValue, icon: "paintpalette.fill", animated: false, category: .art),
        Entry(id: "mirror", title: AppString.flipHorizontally.rawValue, detail: AppString.flipsTheImageHorizontally.rawValue, icon: "arrow.left.and.right", animated: false, category: .mirror),
        Entry(id: "mirror_vertical", title: AppString.flipVertically.rawValue, detail: AppString.flipsTheImageVertically.rawValue, icon: "arrow.up.and.down", animated: false, category: .mirror),
        Entry(id: "mirror_left", title: AppString.leftMirror.rawValue, detail: AppString.mirrorsTheImageFromTheLeft.rawValue, icon: "rectangle.split.2x1", animated: false, category: .mirror),
        Entry(id: "mirror_right", title: AppString.rightMirror.rawValue, detail: AppString.mirrorsTheImageFromTheRight.rawValue, icon: "rectangle.split.2x1", animated: false, category: .mirror),
        Entry(id: "mirror_top", title: AppString.topMirror.rawValue, detail: AppString.mirrorsTheImageFromTheTop.rawValue, icon: "rectangle.split.1x2", animated: false, category: .mirror),
        Entry(id: "mirror_bottom", title: AppString.bottomMirror.rawValue, detail: AppString.mirrorsTheImageFromTheBottom.rawValue, icon: "rectangle.split.1x2", animated: false, category: .mirror),
        Entry(id: "split_two", title: AppString.twoPanels.rawValue, detail: AppString.twoCopiesOfTheSameImageSideBySide.rawValue, icon: "rectangle.split.2x1", animated: false, category: .mirror),
        Entry(id: "split_four", title: AppString.fourPanels.rawValue, detail: AppString.repeatsTheSameImageInFourPanels.rawValue, icon: "square.split.2x2", animated: false, category: .mirror),
        Entry(id: "kaleidoscope", title: AppString.kaleidoscope.rawValue, detail: AppString.rotatingSymmetricalKaleidoscope.rawValue, icon: "hexagon", animated: true, category: .mirror),
        Entry(id: "triangle_tile", title: AppString.triangleTiles.rawValue, detail: AppString.aRepeatingTrianglePatternRotates.rawValue, icon: "triangle", animated: true, category: .mirror),
        Entry(id: "cinema_bars", title: AppString.cinemaWidescreen.rawValue, detail: AppString.widescreenCinemaLookWithBlackBars.rawValue, icon: "rectangle", animated: false, category: .frame),
        Entry(id: "white_border", title: AppString.whiteFrame.rawValue, detail: AppString.cleanWhiteBorder.rawValue, icon: "rectangle", animated: false, category: .frame),
        Entry(id: "black_border", title: AppString.blackFrame.rawValue, detail: AppString.cleanBlackBorder.rawValue, icon: "rectangle", animated: false, category: .frame),
        Entry(id: "film_frame", title: AppString.filmBorder.rawValue, detail: AppString.vintageBorderWithFilmPerforations.rawValue, icon: "film", animated: false, category: .frame),
        Entry(id: "viewfinder", title: AppString.viewfinder.rawValue, detail: AppString.displaysCameraShootingGuides.rawValue, icon: "camera.viewfinder", animated: false, category: .frame),
        Entry(id: "letterbox_pulse", title: AppString.animatedLetterbox.rawValue, detail: AppString.theTopAndBottomBlackBarsChangeThickness.rawValue, icon: "rectangle.split.1x2", animated: true, category: .frame),
        Entry(id: "confetti", title: AppString.colorConfetti.rawValue, detail: AppString.colorfulConfettiScattersAround.rawValue, icon: "party.popper", animated: true, category: .frame),
        Entry(id: "snow_overlay", title: AppString.snowfall.rawValue, detail: AppString.snowflakesDriftDownSlowly.rawValue, icon: "snowflake", animated: true, category: .frame),
        Entry(id: "rain_overlay", title: AppString.rainStreaks.rawValue, detail: AppString.rainStreaksFallAcrossTheImage.rawValue, icon: "cloud.rain", animated: true, category: .frame),
        Entry(id: "floating_bokeh", title: AppString.bokehParticles.rawValue, detail: AppString.glowingCircularParticlesFloatAround.rawValue, icon: "circle.hexagongrid.fill", animated: true, category: .frame),
        Entry(id: "sparkle_overlay", title: AppString.twinklingStars.rawValue, detail: AppString.tinyStarsTwinkleOnTheImage.rawValue, icon: "sparkles", animated: true, category: .frame),
    ]

    // Existing IDs and render behavior stay intact; only new-item browsing changes.
    static let timedColorIDs: Set<String> = ["mono", "noir", "fade", "warm", "cool", "sepia", "vivid"]
    static func browsable(_ entry: Entry, timedColor: Bool) -> Bool { timedColorIDs.contains(entry.id) == timedColor }
    static let byID = Dictionary(uniqueKeysWithValues: entries.map { ($0.id, $0) })
    static let popularIDs = ["glitch", "shake", "pulse_zoom", "vhs", "camcorder_vhs", "bloom", "rgb_split", "dream", "motion_blur",
                             "noise", "light_leak", "teal_orange", "impact_zoom", "kaleidoscope", "floating_bokeh", "cinema_bars"]
    static let categories = [AppString.popular.rawValue, AppString.recentlyUsed.rawValue, AppString.all.rawValue] + Category.allCases.map(\.displayKey)

    static func entries(in category: String, search: String = "", recent: [String] = []) -> [Entry] {
        let category = FrameLocalization.canonicalKey(for: category)
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        if !query.isEmpty {
            // 검색은 카테고리와 무관하게 이름, 영문 ID, 카테고리를 모두 대상으로 합니다.
            return entries.filter {
                FrameLocalization.catalogMatches(query, fields: [$0.title, $0.id, $0.id.replacingOccurrences(of: "_", with: " "), $0.category.displayKey, $0.detail])
            }
        }
        if category == AppString.recentlyUsed.rawValue { return EditorRecentUsage.ordered(entries, ids: recent, id: \.id) }
        if category == AppString.popular.rawValue { return popularIDs.compactMap { byID[$0] } }
        if category == AppString.all.rawValue { return entries }
        return entries.filter { $0.category.displayKey == category }
    }
}

// A timestamp belongs to the effect, not the device clock during rendering.
struct CamcorderVHSSettings: Codable, Equatable {
    var showREC = true
    var showDate = true
    var showTime = true
    var showFrame = true
    var noise = 0.65
    var timestamp: Date = Date()
    var timeZoneID: String = TimeZone.current.identifier

    static let sample = CamcorderVHSSettings(timestamp: Date(timeIntervalSince1970: 946728000), timeZoneID: "UTC")

    var timeZone: TimeZone { TimeZone(identifier: timeZoneID) ?? TimeZone(secondsFromGMT: 0)! }
    var noiseAmount: Double { noise.isFinite ? min(1, max(0, noise)) : 0.65 }

    var stampLines: [String] {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let parts = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: timestamp)
        let hour = parts.hour ?? 0
        let months = ["JAN", "FEB", "MAR", "APR", "MAY", "JUN", "JUL", "AUG", "SEP", "OCT", "NOV", "DEC"]
        var lines: [String] = []
        if showTime {
            lines.append(String(format: "%@ %02d:%02d", hour < 12 ? "AM" : "PM", hour % 12 == 0 ? 12 : hour % 12, parts.minute ?? 0))
        }
        if showDate {
            let month = months[min(11, max(0, (parts.month ?? 1) - 1))]
            lines.append(String(format: "%@. %02d %04d", month, parts.day ?? 1, parts.year ?? 2000))
        }
        return lines
    }
}

struct ClipEffect: Identifiable, Codable, Equatable {
    var id = UUID()
    var kind: String
    var start: Double = 0
    var end: Double
    var intensity: Double = 1
    var camcorder: CamcorderVHSSettings? = nil

    func slice(_ segment: Range<Double>) -> ClipEffect? {
        let lower = max(start, segment.lowerBound), upper = min(end, segment.upperBound)
        guard upper > lower else { return nil }
        var result = self
        result.start = lower - segment.lowerBound
        result.end = upper - segment.lowerBound
        return result
    }
}
