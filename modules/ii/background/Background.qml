pragma ComponentBehavior: Bound

import qs
import qs.services
import qs.modules.common
import qs.modules.common.widgets
import qs.modules.common.widgets.widgetCanvas
import qs.modules.common.functions as CF
import QtQuick
import QtQuick.Layouts
import Qt5Compat.GraphicalEffects
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import Quickshell.Hyprland

Variants {
    id: root
    model: Quickshell.screens

    PanelWindow {
        id: bgRoot

        required property var modelData
        readonly property bool isPrimaryScreen: bgRoot.screen === Quickshell.screens[0]
        property string baseWallpaperPath: ""
        property bool videoRevealed: false

        // Parallel transition layer stack (oldest -> newest)
        property var _activeLayers: []
        property int _nextLayerId: 1
        property bool hasActiveTransitions: false
        property int activeLayerCount: 0
        readonly property int maxActiveLayers: 6
        property bool _baseCoveredByPromotedLayer: false
        property var _pinnedLiveLayer: null
        property var _handoffLiveLayer: null
        property int activeLivePlayerCount: 0
        readonly property int maxConcurrentLivePlayers: 3
        // Lightweight live-transition telemetry (zero idle cost)
        property int _statLiveLayersStarted: 0
        property int _statLiveLayersWithVideo: 0
        property int _statLastLiveReadyMs: -1
        property int _statMaxConcurrentLivePlayers: 0

        readonly property real splitFraction: {
            switch (Config.options.background.splitRatio) {
                case "25": return 0.28
                case "50": return 0.54
                default:   return 1.0
            }
        }
        readonly property bool overviewBlurActive: Config.options.overview.style === "niri" && GlobalStates.overviewOpen && Config.options.overview.enable
        readonly property bool userBlurActive: Config.options.background.showBlur && !bgRoot.wallpaperIsVideo
        readonly property bool blurFullScreen: bgRoot.overviewBlurActive || bgRoot.splitFraction >= 1.0

        property var shaderList: ["circlePit", "circleSelect", "magic", "Doom", "Peel", "transition", "pixelate", "stripes", "crt", "dissolve", "glitch", "ripple", "shatter"]
        property string currentShader: "pixelate"
        property string wallpaperAnimation: Config.options.background.wallpaperAnimation ?? "random"

        visible: true

        readonly property bool hiddenForFullscreen: {
            if (GlobalStates.screenLocked || !Config?.options.background.hideWhenFullscreen || !bgRoot.monitor)
                return false;
            const monName = bgRoot.monitor.name;
            const wsList = Hyprland.workspaces.values;
            for (let i = 0; i < wsList.length; i++) {
                const ws = wsList[i];
                if (!ws || !ws.active || !ws.monitor || ws.monitor.name !== monName) continue;
                const tls = ws.toplevels.values;
                for (let j = 0; j < tls.length; j++) {
                    if (tls[j]?.wayland?.fullscreen) return true;
                }
            }
            return false;
        }

        property HyprlandMonitor monitor: Hyprland.monitorFor(modelData)

        property string effectiveWallpaperPath: {
            if (GlobalStates.screenLocked && Config.options.background.lockWall !== "")
                return Config.options.background.lockWall;
            return Wallpapers.previewPath || Wallpapers.confirmedPath || Config.options.background.wallpaperPath;
        }

        property bool wallpaperIsVideo: Images.isValidLiveByName(bgRoot.effectiveWallpaperPath)
        // Fullscreen wallpaper stays sharp on exact freeze frame or single-frame thumbnailPath (NEVER the motion-averaged static blur image).
        property string wallpaperPath: {
            const eff = bgRoot.effectiveWallpaperPath;
            if (!Images.isValidLiveByName(eff)) return eff;
            const ff = LiveWallpaper.freezeFramePath;
            if (ff !== "" && LiveWallpaper._freezeFrameWallpaper === eff)
                return ff;
            if (Wallpapers.confirmedPath === eff && Wallpapers.confirmedThumbnailPath !== "")
                return Wallpapers.confirmedThumbnailPath;
            return Config.options.background.thumbnailPath;
        }
        property string _lastEffectivePath: ""
        property bool _lastScreenLocked: GlobalStates.screenLocked
        property string _lockBlurSource: ""
        readonly property bool hasSeparateLockWall: Config.options.background.lockWall !== ""
            && Config.options.background.lockWall !== Config.options.background.wallpaperPath
        readonly property string desktopDisplayWallpaperPath: {
            const rawDesktop = Wallpapers.previewPath || Wallpapers.confirmedPath || Config.options.background.wallpaperPath;
            if (Images.isValidLiveByName(rawDesktop)
                && LiveWallpaper.freezeFramePath !== ""
                && LiveWallpaper._freezeFrameWallpaper === rawDesktop) {
                return LiveWallpaper.freezeFramePath;
            }
            return Images.displayPathForWallpaper(rawDesktop, Config.options.background.thumbnailPath);
        }
        readonly property bool lockBlurEnabled: Config.options.lock.blur.enable
            && (!centeredWallpaper.centeredWallpaperEnabled || Config.options.background.centeredWallpaperTransparent)
            && !(bgRoot.userBlurActive || bgRoot.overviewBlurActive)
        readonly property bool keepingLiveUnderlayVisible: LiveWallpaper.keepingOutgoingLive
            && !bgRoot._baseCoveredByPromotedLayer
            && bgRoot._pinnedLiveLayer === null
            && bgRoot._handoffLiveLayer === null
            && !GlobalStates.screenLocked
            && !blurLoader.opaque
            && !centeredWallpaper.centeredShapeActive
            && LiveWallpaper.available
            && !LiveWallpaper.paused
            && !LiveWallpaper.freezeStopActive
        readonly property bool shouldRevealVideo: bgRoot.wallpaperIsVideo
            && (!GlobalStates.screenLocked || LiveWallpaper.freezeCapturing)
            && LiveWallpaper.videoVisible
            && !LiveWallpaper.dualLiveHandoffActive
            && !LiveWallpaper.keepingOutgoingLive
            && !blurLoader.opaque
        readonly property bool showFreezeFrame: !bgRoot.videoRevealed
            && !blurLoader.opaque
            && !centeredWallpaper.centeredHidesFullWallpaper
            && !bgRoot.hasActiveTransitions
            && LiveWallpaper.freezeFramePath !== ""
            && (!GlobalStates.screenLocked || !bgRoot.hasSeparateLockWall || Config.options.background.centeredWallpaperTransparent)

        onShowFreezeFrameChanged: {
            freezeFadeAnim.stop()
            if (bgRoot.showFreezeFrame) {
                freezeImage.opacity = 1.0
            } else if (!bgRoot.hasActiveTransitions) {
                freezeFadeAnim.restart()
            } else {
                freezeImage.opacity = 0.0
            }
        }
        onShouldRevealVideoChanged: {
            if (!bgRoot.shouldRevealVideo) {
                bgRoot.videoRevealed = false
            } else if (!bgRoot.hasActiveTransitions) {
                bgRoot.videoRevealed = true
            }
        }
        property bool wallpaperSafetyTriggered: {
            const enabled = Config.options.workSafety.enable.wallpaper;
            const sensitiveWallpaper = (CF.StringUtils.stringListContainsSubstring(wallpaperPath.toLowerCase(), Config.options.workSafety.triggerCondition.fileKeywords));
            const sensitiveNetwork = (CF.StringUtils.stringListContainsSubstring(Network.networkName.toLowerCase(), Config.options.workSafety.triggerCondition.networkNameKeywords));
            return enabled && sensitiveWallpaper && sensitiveNetwork;
        }

        property bool shouldBlur: (GlobalStates.screenLocked && Config.options.lock.blur.enable)
        property color dominantColor: Appearance.colors.colPrimary
        property bool dominantColorIsDark: dominantColor.hslLightness < 0.5
        property color colText: {
            if (wallpaperSafetyTriggered)
                return CF.ColorUtils.mix(Appearance.colors.colOnLayer0, Appearance.colors.colPrimary, 0.75);
            return (GlobalStates.screenLocked && shouldBlur) ? Appearance.colors.colOnLayer0 : CF.ColorUtils.colorWithLightness(Appearance.colors.colPrimary, (dominantColorIsDark ? 0.8 : 0.12));
        }
        Behavior on colText {
            animation: Appearance.animation.elementMoveFast.colorAnimation.createObject(this)
        }

        // Decode wallpapers at screen resolution. Uploading a 5K+ image and its mipmaps to the GPU
        // stalls the render thread, and the GUI thread with it while an animation is running.
        readonly property size wallpaperSourceSize: Qt.size(Math.ceil(modelData.width * modelData.devicePixelRatio),
            Math.ceil(modelData.height * modelData.devicePixelRatio))

        screen: modelData
        exclusionMode: ExclusionMode.Ignore
        WlrLayershell.layer: (GlobalStates.screenLocked && GlobalStates.sessionLockSecure && !scaleAnim.running && !centeredWallpaper.centeredAnimating) ? WlrLayer.Top : WlrLayer.Bottom
        WlrLayershell.namespace: "quickshell:background"
        WlrLayershell.keyboardFocus: GlobalStates.desktopWidgetKeyboardFocus
            ? WlrKeyboardFocus.OnDemand
            : WlrKeyboardFocus.None
        anchors {
            top: true
            bottom: true
            left: true
            right: true
        }
        color: {
            if (!bgRoot.wallpaperSafetyTriggered || bgRoot.wallpaperIsVideo)
                return "transparent";
            return CF.ColorUtils.mix(Appearance.colors.colLayer0, Appearance.colors.colPrimary, 0.75);
        }
        Behavior on color {
            animation: Appearance.animation.elementMoveFast.colorAnimation.createObject(this)
        }

        function requestWallpaperGrid() {
            const sw = bgRoot.modelData?.width ?? bgRoot.width;
            const sh = bgRoot.modelData?.height ?? bgRoot.height;
            if (Collage.enabled) {
                const layout = Collage.layout(sw, sh, Collage.barInsets(bgRoot.screen.name));
                for (let i = 0; i < layout.leaves.length; i++) {
                    const leaf = layout.leaves[i];
                    WallpaperColorSampler.request(leaf.src, leaf.w, leaf.h);
                }
            } else {
                // Never feed ephemeral tmpfs freeze-frame paths into WallpaperColorSampler.
                const samplePath = bgRoot.wallpaperIsVideo
                    ? (LiveWallpaper.effectiveBackdropPath || Config.options.background.thumbnailPath)
                    : bgRoot.wallpaperPath;
                WallpaperColorSampler.request(samplePath, sw, sh);
                if (bgRoot.hasSeparateLockWall) {
                    WallpaperColorSampler.request(Config.options.background.lockWall, sw, sh);
                }
            }
        }

        function syncLayerFlags() {
            bgRoot.activeLayerCount = bgRoot._activeLayers.length
            let liveCount = 0
            for (let i = 0; i < bgRoot._activeLayers.length; i++) {
                const l = bgRoot._activeLayers[i]
                if (l && !l.completed && l.livePlayerActive) liveCount++
            }
            if (bgRoot._pinnedLiveLayer && !bgRoot._pinnedLiveLayer.completed && bgRoot._pinnedLiveLayer.livePlayerActive) {
                liveCount++
            }
            if (bgRoot._handoffLiveLayer && !bgRoot._handoffLiveLayer.completed && bgRoot._handoffLiveLayer.livePlayerActive) {
                liveCount++
            }
            bgRoot.activeLivePlayerCount = liveCount
            if (liveCount > bgRoot._statMaxConcurrentLivePlayers) {
                bgRoot._statMaxConcurrentLivePlayers = liveCount
            }
            bgRoot.hasActiveTransitions = bgRoot._activeLayers.length > 0
        }

        function destroyPinnedLive() {
            const p = bgRoot._pinnedLiveLayer
            if (p) {
                bgRoot._pinnedLiveLayer = null
                p.cancel()
                p.destroy()
            }
        }

        function destroyHandoffLive() {
            const h = bgRoot._handoffLiveLayer
            if (h) {
                bgRoot._handoffLiveLayer = null
                h.cancel()
                h.destroy()
            }
        }

        function clearAllTransitions() {
            const list = bgRoot._activeLayers
            bgRoot._activeLayers = []
            for (let i = 0; i < list.length; i++) {
                const l = list[i]
                if (l) {
                    l.cancel()
                    l.destroy()
                }
            }
            bgRoot.destroyPinnedLive()
            bgRoot.destroyHandoffLive()
            bgRoot._baseCoveredByPromotedLayer = false
            bgRoot.syncLayerFlags()
        }

        function pickShader() {
            if (bgRoot.wallpaperAnimation === "random") {
                return bgRoot.shaderList[Math.floor(Math.random() * bgRoot.shaderList.length)]
            }
            return bgRoot.wallpaperAnimation
        }

        function promoteAndTrimTo(idx) {
            const list = bgRoot._activeLayers
            if (idx < 0 || idx >= list.length) return
            const layer = list[idx]
            const wasTopmost = (idx === list.length - 1)
            const promotedPath = layer ? layer.displayPath : ""

            // Destroy all older layers strictly below idx (they are 100% occluded).
            for (let i = 0; i < idx; i++) {
                const l = list[i]
                if (l) {
                    l.cancel()
                    l.destroy()
                }
            }
            bgRoot._activeLayers = list.slice(idx + 1)

            const keepLayerLive = layer
                && layer.usesLiveTexture
                && !GlobalStates.screenLocked
                && !LiveWallpaper.freezeStopActive
                && !blurLoader.opaque
                && !centeredWallpaper.centeredShapeActive

            if (!wasTopmost) {
                bgRoot.destroyPinnedLive()
                bgRoot.destroyHandoffLive()
                if (promotedPath !== "") {
                    bgRoot.baseWallpaperPath = promotedPath
                    baseWallpaper.source = promotedPath
                }
                if (keepLayerLive) {
                    layer.pinAsBase()
                    bgRoot._pinnedLiveLayer = layer
                } else if (layer) {
                    layer.cancel()
                    layer.destroy()
                }
                bgRoot._baseCoveredByPromotedLayer = true
                bgRoot.syncLayerFlags()
                return
            }

            // Topmost layer finished.
            bgRoot.destroyPinnedLive()
            if (keepLayerLive && LiveWallpaper.dualLiveTargetPath === layer.effectivePath) {
                bgRoot.destroyHandoffLive()
                if (promotedPath !== "") {
                    bgRoot.baseWallpaperPath = promotedPath
                    baseWallpaper.source = promotedPath
                }
                layer.pinForHandoff()
                bgRoot._handoffLiveLayer = layer
                bgRoot._baseCoveredByPromotedLayer = false
                bgRoot.syncLayerFlags()
                if (bgRoot.isPrimaryScreen) {
                    LiveWallpaper.notifyTransitionFinished(
                        layer.livePositionSec,
                        layer.liveDurationSec,
                        true
                    )
                }
                return
            }

            bgRoot.destroyHandoffLive()
            if (promotedPath !== "") {
                bgRoot.baseWallpaperPath = promotedPath
                baseWallpaper.source = promotedPath
            }
            if (layer) {
                layer.cancel()
                layer.destroy()
            }
            bgRoot._baseCoveredByPromotedLayer = false
            bgRoot.syncLayerFlags()
            if (bgRoot.isPrimaryScreen && (
                LiveWallpaper.holdingForSwitch
                || LiveWallpaper.waitingForTransition
                || LiveWallpaper.switchSourceFrame !== ""
                || LiveWallpaper.keepingOutgoingLive
                || LiveWallpaper.dualLiveTargetPath !== ""
            )) {
                LiveWallpaper.notifyTransitionFinished(-1, -1, false)
            }
            bgRoot.videoRevealed = bgRoot.shouldRevealVideo
        }

        function pushTransitionLayer(effectivePath, displayPath, isLive) {
            // If a live layer is currently pinned for handoff (or fading out), keep it playing
            // seamlessly as the pinned base underneath the new incoming layer (0 stop-frames!).
            if (bgRoot._handoffLiveLayer !== null) {
                const h = bgRoot._handoffLiveLayer
                bgRoot._handoffLiveLayer = null
                if (!h.completed) {
                    bgRoot.destroyPinnedLive()
                    h.pinAsBase()
                    bgRoot._pinnedLiveLayer = h
                    bgRoot._baseCoveredByPromotedLayer = true
                } else {
                    h.destroy()
                }
            }

            if (LiveWallpaper.switchSourceFrame !== "" && bgRoot._activeLayers.length === 0 && bgRoot._pinnedLiveLayer === null) {
                const frozenSrc = "file://" + LiveWallpaper.switchSourceFrame
                bgRoot.baseWallpaperPath = frozenSrc
                baseWallpaper.source = frozenSrc
            }

            const isVideoCodec = isLive && !/\.(gif|webp)$/i.test(effectivePath)
            const wantsLive = isVideoCodec
                && !GlobalStates.screenLocked
                && !LiveWallpaper.freezeStopActive
                && bgRoot.wallpaperAnimation !== ""

            bgRoot.syncLayerFlags()
            if (wantsLive) {
                let guard = 0
                while (bgRoot.activeLivePlayerCount >= bgRoot.maxConcurrentLivePlayers && guard++ < 8) {
                    if (bgRoot._pinnedLiveLayer !== null) {
                        const pPath = bgRoot._pinnedLiveLayer.displayPath
                        if (pPath !== "") {
                            bgRoot.baseWallpaperPath = pPath
                            baseWallpaper.source = pPath
                        }
                        bgRoot.destroyPinnedLive()
                        bgRoot.syncLayerFlags()
                        continue
                    }
                    let downgraded = false
                    for (let i = 0; i < bgRoot._activeLayers.length; i++) {
                        const existing = bgRoot._activeLayers[i]
                        if (existing && !existing.completed && existing.livePlayerActive) {
                            if (existing.started) {
                                existing.stopLivePlayer()
                            } else {
                                existing.stopLivePlayer()
                            }
                            downgraded = true
                            break
                        }
                    }
                    bgRoot.syncLayerFlags()
                    if (!downgraded) break
                }
            }

            while (bgRoot._activeLayers.length >= bgRoot.maxActiveLayers) {
                const oldest = bgRoot._activeLayers[0]
                if (oldest && oldest.started) {
                    bgRoot.promoteAndTrimTo(0)
                } else {
                    if (oldest) {
                        oldest.cancel()
                        oldest.destroy()
                    }
                    bgRoot._activeLayers = bgRoot._activeLayers.slice(1)
                    bgRoot.syncLayerFlags()
                }
            }

            const layerId = bgRoot._nextLayerId++
            const shaderName = bgRoot.pickShader()
            bgRoot.currentShader = shaderName

            const layer = transitionLayerComponent.createObject(transitionStack, {
                layerId: layerId,
                effectivePath: effectivePath,
                displayPath: displayPath,
                isLive: isLive,
                wantsLiveVideo: wantsLive,
                shaderName: shaderName,
                sourceSize: bgRoot.wallpaperSourceSize,
                transparentSource: transparentLiveSource
            })
            if (!layer) {
                bgRoot.baseWallpaperPath = displayPath
                baseWallpaper.source = displayPath
                return
            }

            layer.animationStarted.connect((startedId, usedLive) => {
                if (isVideoCodec) {
                    bgRoot._statLiveLayersStarted++
                    if (usedLive) {
                        bgRoot._statLiveLayersWithVideo++
                        bgRoot._statLastLiveReadyMs = layer.liveReadyMs
                    }
                }
                if (bgRoot.isPrimaryScreen) {
                    LiveWallpaper.notifyTransitionStarted()
                }
            })
            layer.animationFinished.connect((finishedId) => {
                const idx = bgRoot._activeLayers.findIndex(l => l && l.layerId === finishedId)
                if (idx >= 0) bgRoot.promoteAndTrimTo(idx)
            })
            layer.livePositionUpdated.connect((lid, posMs) => {
                if (bgRoot.isPrimaryScreen && bgRoot._handoffLiveLayer && bgRoot._handoffLiveLayer.layerId === lid) {
                    LiveWallpaper.notifyDualLivePosition(posMs)
                }
            })
            layer.fadeOutFinished.connect((lid) => {
                if (bgRoot._handoffLiveLayer && bgRoot._handoffLiveLayer.layerId === lid) {
                    bgRoot._handoffLiveLayer = null
                    bgRoot.syncLayerFlags()
                }
            })
            layer.loadFailed.connect((failedId) => {
                const idx = bgRoot._activeLayers.findIndex(l => l && l.layerId === failedId)
                if (idx < 0) return
                const failedLayer = bgRoot._activeLayers[idx]
                const wasOnly = (bgRoot._activeLayers.length === 1)
                if (failedLayer) {
                    failedLayer.cancel()
                    failedLayer.destroy()
                }
                bgRoot._activeLayers = bgRoot._activeLayers.slice(0, idx).concat(bgRoot._activeLayers.slice(idx + 1))
                bgRoot.syncLayerFlags()
                if (wasOnly) {
                    bgRoot._baseCoveredByPromotedLayer = false
                    if (bgRoot.isPrimaryScreen && (
                        LiveWallpaper.holdingForSwitch
                        || LiveWallpaper.waitingForTransition
                        || LiveWallpaper.switchSourceFrame !== ""
                        || LiveWallpaper.keepingOutgoingLive
                        || LiveWallpaper.dualLiveTargetPath !== ""
                    )) {
                        LiveWallpaper.notifyTransitionFinished()
                    }
                    bgRoot.videoRevealed = bgRoot.shouldRevealVideo
                }
            })

            bgRoot._activeLayers = bgRoot._activeLayers.concat([layer])
            bgRoot.syncLayerFlags()
        }

        Component.onCompleted: {
            const initial = bgRoot.wallpaperSafetyTriggered ? "" : bgRoot.wallpaperPath
            baseWallpaper.source = initial
            bgRoot.baseWallpaperPath = initial
            if (bgRoot.wallpaperAnimation !== "") {
                bgRoot.currentShader = bgRoot.pickShader()
            }
            bgRoot._lastEffectivePath = bgRoot.effectiveWallpaperPath
            bgRoot.videoRevealed = bgRoot.shouldRevealVideo
            bgRoot.requestWallpaperGrid()
        }

        Component.onDestruction: {
            bgRoot.clearAllTransitions()
        }

        onWidthChanged: bgRoot.requestWallpaperGrid()
        onHeightChanged: bgRoot.requestWallpaperGrid()

        Connections {
            target: Config
            function onReadyChanged() {
                if (Config.ready) bgRoot.requestWallpaperGrid()
            }
        }

        Connections {
            target: LiveWallpaper
            function onEffectiveBackdropPathChanged() { bgRoot.requestWallpaperGrid() }
        }

        Connections {
            target: Config.options.background
            function onLockWallChanged() { bgRoot.requestWallpaperGrid() }
        }

        Connections {
            target: Collage
            function onEnabledChanged() { bgRoot.requestWallpaperGrid() }
        }

        Connections {
            target: Config.options.background.collage
            function onTreeChanged() { bgRoot.requestWallpaperGrid() }
        }

        onWallpaperPathChanged: {
            bgRoot.requestWallpaperGrid()
            const isLockTransition = (bgRoot._lastScreenLocked !== GlobalStates.screenLocked)
            bgRoot._lastScreenLocked = GlobalStates.screenLocked
            // Read effectiveWallpaperPath/curIsVideo directly: QML may fire onWallpaperPathChanged
            // before the bound wallpaperIsVideo property finishes re-evaluating on Static <-> Live.
            const curEff = bgRoot.effectiveWallpaperPath
            const curIsVideo = Images.isValidLiveByName(curEff)
            const sameVideo = curIsVideo && curEff === bgRoot._lastEffectivePath
            bgRoot._lastEffectivePath = curEff
            if ((isLockTransition && (centeredWallpaper.centeredWallpaperEnabled || bgRoot.lockBlurEnabled))
                || (GlobalStates.screenLocked && bgRoot.lockBlurEnabled)
                || centeredWallpaper.centeredShapeActive) {
                bgRoot.clearAllTransitions()
                bgRoot.baseWallpaperPath = wallpaperPath
                if (bgRoot.lockBlurEnabled && GlobalStates.screenLocked) {
                    bgRoot._lockBlurSource = wallpaperPath
                } else {
                    baseWallpaper.source = wallpaperPath
                }
                if (bgRoot.isPrimaryScreen && (LiveWallpaper.holdingForSwitch || LiveWallpaper.waitingForTransition || LiveWallpaper.switchSourceFrame !== "")) {
                    LiveWallpaper.notifyTransitionFinished()
                }
                if (!GlobalStates.screenLocked) {
                    bgRoot.videoRevealed = bgRoot.shouldRevealVideo
                }
                return
            }
            if (sameVideo && bgRoot.videoRevealed) {
                // Silent backdrop swap (e.g., toggling static averaged blur) without hiding playing video
                bgRoot.baseWallpaperPath = wallpaperPath
                baseWallpaper.source = wallpaperPath
                return
            }
            if (sameVideo && bgRoot.hasActiveTransitions) {
                // thumbnailPath updated a tick after wallpaperPath during un-cached Static->Live:
                // update the topmost matching layer's displayPath instead of spawning a duplicate layer.
                for (let i = bgRoot._activeLayers.length - 1; i >= 0; i--) {
                    const l = bgRoot._activeLayers[i]
                    if (l && l.effectivePath === bgRoot.effectiveWallpaperPath) {
                        l.displayPath = wallpaperPath
                        return
                    }
                }
            }
            if (wallpaperSafetyTriggered) {
                bgRoot.videoRevealed = false
                bgRoot.clearAllTransitions()
                bgRoot.baseWallpaperPath = ""
                baseWallpaper.source = ""
                return
            }
            if (bgRoot.wallpaperAnimation === "" || GlobalStates.startupLockPending || wallpaperPath === "") {
                bgRoot.videoRevealed = false
                bgRoot.clearAllTransitions()
                bgRoot.baseWallpaperPath = wallpaperPath
                baseWallpaper.source = wallpaperPath
                if (bgRoot.isPrimaryScreen && (
                    LiveWallpaper.holdingForSwitch
                    || LiveWallpaper.waitingForTransition
                    || LiveWallpaper.switchSourceFrame !== ""
                    || LiveWallpaper.keepingOutgoingLive
                    || LiveWallpaper.dualLiveTargetPath !== ""
                )) {
                    LiveWallpaper.notifyTransitionFinished()
                }
                if (!bgRoot.shouldRevealVideo) return
                bgRoot.videoRevealed = true
                return
            }

            if (!LiveWallpaper.keepingOutgoingLive) {
                bgRoot.videoRevealed = false
                bgRoot._baseCoveredByPromotedLayer = false
            } else if (bgRoot._activeLayers.length === 0) {
                bgRoot._baseCoveredByPromotedLayer = false
            }
            freezeFadeAnim.stop()
            freezeImage.opacity = 0.0
            bgRoot.pushTransitionLayer(curEff, bgRoot.wallpaperPath, curIsVideo)
        }

        Connections {
            target: LiveWallpaper
            function onDualLiveMpvBecameReady() {
                if (bgRoot.isPrimaryScreen && bgRoot._handoffLiveLayer) {
                    LiveWallpaper.notifyDualLivePosition(Math.round(bgRoot._handoffLiveLayer.livePositionSec * 1000))
                }
            }
            function onDualLiveHandoffActiveChanged() {
                if (!LiveWallpaper.dualLiveHandoffActive && bgRoot._handoffLiveLayer !== null) {
                    bgRoot.videoRevealed = bgRoot.shouldRevealVideo
                    bgRoot._handoffLiveLayer.fadeOutAndDestroy()
                }
            }
        }

        Loader {
            active: bgRoot.isPrimaryScreen
            sourceComponent: IpcHandler {
                target: "wallpaperTransitions"

                function status(): string {
                    return JSON.stringify({
                        activeLayerCount: bgRoot.activeLayerCount,
                        hasActiveTransitions: bgRoot.hasActiveTransitions,
                        activeLivePlayerCount: bgRoot.activeLivePlayerCount,
                        hasPinnedLive: bgRoot._pinnedLiveLayer !== null,
                        hasHandoffLive: bgRoot._handoffLiveLayer !== null,
                        prebakedBlurReady: prebakedBlurWallpaper.ready,
                        baseWallpaperPath: bgRoot.baseWallpaperPath,
                        effectiveWallpaperPath: bgRoot.effectiveWallpaperPath,
                        wallpaperPath: bgRoot.wallpaperPath,
                        videoRevealed: bgRoot.videoRevealed,
                        keepingLiveUnderlayVisible: bgRoot.keepingLiveUnderlayVisible,
                        wallpaperAnimation: bgRoot.wallpaperAnimation,
                        stats: {
                            liveStarted: bgRoot._statLiveLayersStarted,
                            liveWithVideo: bgRoot._statLiveLayersWithVideo,
                            lastLiveReadyMs: bgRoot._statLastLiveReadyMs,
                            maxLivePlayers: bgRoot._statMaxConcurrentLivePlayers
                        }
                    })
                }

                function resetStats(): void {
                    bgRoot._statLiveLayersStarted = 0
                    bgRoot._statLiveLayersWithVideo = 0
                    bgRoot._statLastLiveReadyMs = -1
                    bgRoot._statMaxConcurrentLivePlayers = bgRoot.activeLivePlayerCount
                }
            }
        }

        Timer {
            id: wallpaperChangeTimer
            interval: Config.options.wallpaperSelector.changeInterval
            running: Config.options.wallpaperSelector.changeInterval > 0
            repeat: true
            onTriggered: {
                if (Wallpapers.folderModel.count > 0) {
                    Wallpapers.randomFromCurrentFolder()
                }
            }
        }

        Connections {
            target: GlobalStates
            function onScreenLockedChanged() {
                bgRoot._lastScreenLocked = GlobalStates.screenLocked
                if (GlobalStates.screenLocked) {
                    bgRoot._lockBlurSource = bgRoot.wallpaperPath
                }
                bgRoot.videoRevealed = bgRoot.shouldRevealVideo
            }
        }

        Item {
            anchors.fill: parent
            visible: opacity > 0
            opacity: (bgRoot.hiddenForFullscreen || GlobalStates.startupLockPending) ? 0 : 1
            enabled: !bgRoot.hiddenForFullscreen
            
            Behavior on opacity {
                NumberAnimation { duration: 150; easing.type: Easing.OutCubic }
            }

            // Pre-decode inactive separate wallpaper off the GUI thread so lock/unlock swaps hit cache in 0 ms.
            Image {
                id: inactiveWallPreload
                visible: false
                asynchronous: true
                cache: true
                sourceSize: bgRoot.wallpaperSourceSize
                source: bgRoot.hasSeparateLockWall
                    ? (GlobalStates.screenLocked ? bgRoot.desktopDisplayWallpaperPath : Config.options.background.lockWall)
                    : ""
            }

            // Hidden pre-baked lossless WebP blur source shared by all FastBlurred cards (0 FastBlur/FBO passes).
            Image {
                id: prebakedBlurWallpaper
                readonly property bool isPreblurred: true
                property bool _everReady: false
                readonly property bool ready: WallpaperCache.widgetBlurReady
                    && source !== ""
                    && (status === Image.Ready || _everReady)
                anchors.fill: parent
                fillMode: Image.PreserveAspectCrop
                retainWhileLoading: true
                cache: true
                asynchronous: true
                smooth: true
                visible: false
                source: WallpaperCache.widgetBlurReady ? ("file://" + WallpaperCache.widgetBlurPath) : ""
                onStatusChanged: {
                    if (status === Image.Ready) _everReady = true
                    else if (status === Image.Error) _everReady = false
                }
                onSourceChanged: {
                    if (source.toString() === "") _everReady = false
                }
            }

            // Hidden temporal-average source fed ONLY to blurred desktop widgets when glass/fallback needs it.
            Image {
                id: staticBlurWallpaper
                anchors.fill: parent
                fillMode: Image.PreserveAspectCrop
                cache: true
                asynchronous: true
                smooth: true
                visible: false
                source: LiveWallpaper.staticBlurActive
                    && (Config.options.background.widgets.glass.enable || !prebakedBlurWallpaper.ready)
                    ? ("file://" + LiveWallpaper.staticBlurImagePath)
                    : ""
            }

            Component {
                id: transitionLayerComponent
                WallpaperTransitionLayer {}
            }

            Item {
                id: wallpaperScene
                anchors.fill: parent

                Image {
                    id: baseWallpaper
                    anchors.fill: parent
                    clip: true
                    fillMode: Image.PreserveAspectCrop
                    sourceSize: bgRoot.wallpaperSourceSize
                    retainWhileLoading: true
                    cache: !source.toString().includes("mpvpaper-freeze-")
                    smooth: true
                    mipmap: false
                    asynchronous: true
                    layer.enabled: !bgRoot.wallpaperIsVideo && (
                        fastBlurLoader.active
                        || (Config.options.background.widgets.blurWidgets && !prebakedBlurWallpaper.ready)
                        || Config.options.background.widgets.glass.enable
                    )
                    visible: !blurLoader.opaque && !bgRoot.videoRevealed
                        && !bgRoot.keepingLiveUnderlayVisible
                        && bgRoot._pinnedLiveLayer === null
                        && bgRoot._handoffLiveLayer === null
                        && !LiveWallpaper.dualLiveHandoffActive
                        && !centeredWallpaper.centeredHidesFullWallpaper
                        && !freezeImage.visible
                        && (LiveWallpaper.freezeFramePath === "" || freezeImage.status === Image.Error)
                        && !LiveWallpaper.resumingFromFreeze
                    opacity: centeredWallpaper.centeredFullWallpaperOpacity()
                }

                Item {
                    id: transitionStack
                    anchors.fill: parent
                }
            }

            Rectangle {
                id: transparentLiveTarget
                width: 1
                height: 1
                color: "transparent"
                visible: false
            }

            ShaderEffectSource {
                id: transparentLiveSource
                sourceItem: bgRoot.hasActiveTransitions ? transparentLiveTarget : null
                textureSize: Qt.size(1, 1)
                live: false
                smooth: false
                onSourceItemChanged: if (sourceItem) scheduleUpdate()
            }

            Image {
                id: freezeImage
                anchors.fill: parent
                clip: true
                fillMode: Image.PreserveAspectCrop
                sourceSize: bgRoot.wallpaperSourceSize
                source: LiveWallpaper.freezeFramePath
                asynchronous: false
                cache: false
                mipmap: false
                smooth: true
                visible: opacity > 0 && status === Image.Ready
                opacity: 0.0
                NumberAnimation {
                    id: freezeFadeAnim
                    target: freezeImage
                    property: "opacity"
                    to: 0.0
                    duration: 50
                    easing.type: Easing.OutCubic
                }
            }

            Loader {
                id: blurLoader
                readonly property bool ready: item ? item.ready : false
                readonly property bool opaque: active && opacity >= 0.999
                // The blur is invisible while the centered wallpaper is active
                // (opaque shape + solid background cover it), so skip it to
                // save the expensive blur pass on lock/unlock.
                active: bgRoot.lockBlurEnabled
                    && (GlobalStates.screenLocked || scaleAnim.running || blurOpacityAnim.running)
                anchors.fill: parent
                opacity: (GlobalStates.screenLocked && blurLoader.ready) ? 1 : 0
                Behavior on opacity {
                    NumberAnimation {
                        id: blurOpacityAnim
                        duration: 260
                        easing.type: Easing.BezierSpline
                        easing.bezierCurve: Appearance.animationCurves.emphasizedDecel
                    }
                }
                scale: (GlobalStates.screenLocked && blurLoader.ready) ? Config.options.lock.blur.extraZoom : 1
                Behavior on scale {
                    NumberAnimation {
                        id: scaleAnim
                        duration: 300
                        easing.type: Easing.BezierSpline
                        easing.bezierCurve: Appearance.animationCurves.expressiveDefaultSpatial
                    }
                }
                onOpaqueChanged: {
                    if (opaque && GlobalStates.screenLocked && baseWallpaper.source !== bgRoot.wallpaperPath) {
                        baseWallpaper.source = bgRoot.wallpaperPath
                    }
                }
                onActiveChanged: {
                    if (!active && !GlobalStates.screenLocked) {
                        bgRoot._lockBlurSource = ""
                    }
                }
                sourceComponent: Item {
                    id: lockBlurRoot
                    anchors.fill: parent
                    readonly property bool ready: lockBlurImg.status === Image.Ready
                    readonly property int blurW: Math.min(960, Math.max(1, Math.round(bgRoot.width * 0.6)))
                    readonly property int blurH: Math.min(600, Math.max(1, Math.round(bgRoot.height * 0.6)))

                    Item {
                        anchors.fill: parent
                        layer.enabled: true
                        layer.smooth: true
                        layer.textureSize: Qt.size(lockBlurRoot.blurW, lockBlurRoot.blurH)

                        Image {
                            id: lockBlurImg
                            width: lockBlurRoot.blurW
                            height: lockBlurRoot.blurH
                            visible: false
                            fillMode: Image.PreserveAspectCrop
                            sourceSize: bgRoot.wallpaperSourceSize
                            cache: true
                            asynchronous: true
                            smooth: true
                            source: bgRoot._lockBlurSource !== "" ? bgRoot._lockBlurSource : bgRoot.wallpaperPath
                        }

                        FastBlur {
                            anchors.fill: parent
                            source: lockBlurImg
                            radius: Math.min(128, Math.max(0, Math.round((Config.options.lock.blur.radius ?? 100) * 0.5)))
                            transparentBorder: false
                        }

                        Rectangle {
                            anchors.fill: parent
                            color: CF.ColorUtils.transparentize(Appearance.colors.colLayer0, 0.7)
                        }
                    }
                }
            }

            Loader {
                id: fastBlurLoader
                active: (bgRoot.userBlurActive || bgRoot.overviewBlurActive)
                    && (!GlobalStates.screenLocked || !centeredWallpaper.centeredWallpaperEnabled || bgRoot.blurFullScreen)
                anchors.fill: parent
                
                sourceComponent: Item {
                    id: blurRoot
                    anchors.fill: parent

                    readonly property real fadeWidth: 140
                    readonly property real blurRadius: 48
                    readonly property bool alignRight: Config.options.background.splitSide === "right"
                    property real coreWidth: bgRoot.blurFullScreen ? blurRoot.width : blurRoot.width * bgRoot.splitFraction

                    Behavior on coreWidth {
                        NumberAnimation { duration: 250; easing.type: Easing.OutCubic }
                    }

                    FastBlur {
                        id: blurLayer
                        anchors.fill: parent
                        source: bgRoot.hasActiveTransitions ? wallpaperScene : baseWallpaper
                        radius: Config.options.background.blurRadius

                        layer.enabled: !bgRoot.blurFullScreen
                        layer.effect: OpacityMask {
                            maskSource: Rectangle {
                                width: blurLayer.width
                                height: blurLayer.height
                                gradient: Gradient {
                                    orientation: Gradient.Horizontal
                                    GradientStop { position: blurRoot.alignRight ? 1 - (blurRoot.coreWidth / blurRoot.width) : Math.max(0, (blurRoot.coreWidth - blurRoot.fadeWidth) / blurRoot.width); color: blurRoot.alignRight ? "transparent" : "white" }
                                    GradientStop { position: blurRoot.alignRight ? Math.min(1, 1 - (blurRoot.coreWidth - blurRoot.fadeWidth) / blurRoot.width) : Math.min(1, blurRoot.coreWidth / blurRoot.width); color: blurRoot.alignRight ? "white" : "transparent" }
                                }
                            }
                        }
                    }
                }
            }

            /* Multiple wallpapers */
            Loader {
                id: collageLoader
                anchors.fill: parent
                active: Collage.enabled
                sourceComponent: MultipleWalls {
                    screen: bgRoot.screen
                    transitionDone: !bgRoot.hasActiveTransitions
                }
            }

            /* Wallpaper Drop Area */
            WallpaperDropArea {
                anchors.fill: parent
            }

            /* Multiple wallpapers drop targets (below widgets so their drop areas win =) */
            Loader {
                anchors.fill: parent
                active: Collage.enabled && !Config.options.background.widgetsLocked && !GlobalStates.screenLocked && !!collageLoader.item
                sourceComponent: MultipleWallsDrop {
                    collage: collageLoader.item
                }
            }

            /* Centered Wallpaper */
            Binding {
                target: LiveWallpaper
                property: "unlockAnimationActive"
                when: bgRoot.screen === Quickshell.screens[0]
                value: !GlobalStates.screenLocked && (centeredWallpaper.centeredAnimating || blurLoader.active)
            }

            CenteredWallpaper {
                id: centeredWallpaper
                anchors.fill: parent
                screen: bgRoot.screen
                wallpaperPath: bgRoot.wallpaperPath
                wallpaperIsVideo: bgRoot.wallpaperIsVideo
            }

            /* Widgets Loader */
            WidgetCanvas {
                id: widgetCanvas
                anchors.fill: parent
                onDesktopLongPressed: (x, y) => {
                    GlobalStates.desktopMenuScreen = bgRoot.screen
                    GlobalStates.desktopMenuX = x
                    GlobalStates.desktopMenuY = y
                    GlobalStates.desktopMenuOpen = true
                }

                transitions: Transition {
                    PropertyAnimation {
                        properties: "width,height"
                        duration: Appearance.animation.elementMove.duration
                        easing.type: Appearance.animation.elementMove.type
                        easing.bezierCurve: Appearance.animation.elementMove.bezierCurve
                    }
                    AnchorAnimation {
                        duration: Appearance.animation.elementMove.duration
                        easing.type: Appearance.animation.elementMove.type
                        easing.bezierCurve: Appearance.animation.elementMove.bezierCurve
                    }
                }

                MouseArea {
                    id: centeredDesktopThumpArea
                    width: Math.max(1, centeredWallpaper.centeredShapeSize())
                    height: width
                    anchors.centerIn: parent
                    visible: centeredWallpaper.centeredWallpaperEnabled
                        && !GlobalStates.screenLocked
                        && (centeredWallpaper.centeredProgress < 1 || centeredWallpaper.centeredAnimating)
                    acceptedButtons: Qt.LeftButton
                    onClicked: GlobalStates.centeredWallpaperThumpRequested()
                }

                WidgetsLoader {
                    screen: bgRoot.screen
                    wallpaperItem: Collage.enabled && collageLoader.item
                        ? collageLoader.item
                        : (!Config.options.background.widgets.glass.enable && prebakedBlurWallpaper.ready
                            ? prebakedBlurWallpaper
                            : (LiveWallpaper.staticBlurActive && staticBlurWallpaper.status === Image.Ready
                                ? staticBlurWallpaper
                                : baseWallpaper))
                    wallpaperSafetyTriggered: bgRoot.wallpaperSafetyTriggered
                }
            }

            /* Multiple wallpapers editor */
            Loader {
                anchors.fill: parent
                active: Collage.enabled && !Config.options.background.widgetsLocked && !GlobalStates.screenLocked && !!collageLoader.item
                sourceComponent: MultipleWallsEditor {
                    collage: collageLoader.item
                }
            }

            /* Desktop menu */
            MouseArea {
                id: desktopRightClickArea
                anchors.fill: parent
                z: -2
                acceptedButtons: Qt.RightButton
                onClicked: (mouse) => {
                    GlobalStates.desktopMenuScreen = bgRoot.screen
                    GlobalStates.desktopMenuX = mouse.x
                    GlobalStates.desktopMenuY = mouse.y
                    GlobalStates.desktopMenuOpen = true
                }
            }
        }
    }
}
