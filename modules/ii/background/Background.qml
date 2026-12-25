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

    Scope {
        id: screenScope
        required property var modelData

        PanelWindow {
            id: blurUnderlay
            screen: screenScope.modelData
            visible: true
            exclusionMode: ExclusionMode.Ignore
            WlrLayershell.layer: WlrLayer.Bottom
            WlrLayershell.namespace: "quickshell:backgroundBlur"
            WlrLayershell.keyboardFocus: WlrKeyboardFocus.None
            mask: Region {}
            color: "transparent"
            anchors {
                top: true
                left: true
            }
            margins {
                left: bgRoot.nativeBlurUnderlayActive ? bgRoot._blurBoxX : 0
                top: bgRoot.nativeBlurUnderlayActive ? bgRoot._blurBoxY : 0
            }
            implicitWidth: bgRoot.nativeBlurUnderlayActive ? Math.max(1, bgRoot._blurBoxW) : 1
            implicitHeight: bgRoot.nativeBlurUnderlayActive ? Math.max(1, bgRoot._blurBoxH) : 1

            Loader {
                anchors.fill: parent
                active: bgRoot.nativeBlurUnderlayActive
                sourceComponent: Item {
                    x: -bgRoot._blurBoxX
                    y: -bgRoot._blurBoxY
                    width: bgRoot.width
                    height: bgRoot.height

                    Loader {
                        anchors.fill: parent
                        active: bgRoot.nativeWallBlurActive
                        sourceComponent: Item {
                            anchors.fill: parent
                            readonly property bool alignRight: Config.options.background.splitSide === "right"
                            property real coreWidth: bgRoot.blurFullScreen ? width : width * bgRoot.splitFraction

                            Behavior on coreWidth {
                                NumberAnimation { duration: 250; easing.type: Easing.OutCubic }
                            }

                            Rectangle {
                                x: parent.alignRight ? (parent.width - parent.coreWidth) : 0
                                y: 0
                                width: parent.coreWidth
                                height: parent.height
                                color: Qt.rgba(0, 0, 0, 0.008)
                            }
                        }
                    }

                    Repeater {
                        model: (bgRoot.nativeWidgetBlurActive && !(bgRoot.nativeWallBlurActive && bgRoot.blurFullScreen))
                            ? nativeLiveBlurSource.regions
                            : []
                        delegate: Item {
                            id: maskEntry
                            required property var modelData
                            x: maskEntry.modelData.x
                            y: maskEntry.modelData.y
                            width: maskEntry.modelData.w
                            height: maskEntry.modelData.h

                            Rectangle {
                                anchors.fill: parent
                                visible: maskEntry.modelData.shape === "rect"
                                radius: maskEntry.modelData.r
                                color: Qt.rgba(0, 0, 0, 0.008)
                            }

                            Loader {
                                anchors.fill: parent
                                active: maskEntry.modelData.shape === "cookie"
                                sourceComponent: Item {
                                    anchors.fill: parent
                                    rotation: maskEntry.modelData.extra?.rotation ?? 0

                                    Loader {
                                        anchors.fill: parent
                                        active: Boolean(maskEntry.modelData.extra?.useSine)
                                        sourceComponent: SineCookie {
                                            implicitSize: Math.min(maskEntry.width, maskEntry.height)
                                            sides: maskEntry.modelData.extra?.sides ?? 5
                                            color: Qt.rgba(0, 0, 0, 0.008)
                                        }
                                    }
                                    Loader {
                                        anchors.fill: parent
                                        active: !Boolean(maskEntry.modelData.extra?.useSine)
                                        sourceComponent: MaterialCookie {
                                            implicitSize: Math.min(maskEntry.width, maskEntry.height)
                                            sides: maskEntry.modelData.extra?.sides ?? 5
                                            color: Qt.rgba(0, 0, 0, 0.008)
                                        }
                                    }
                                }
                            }

                            Loader {
                                anchors.fill: parent
                                active: maskEntry.modelData.shape === "glyph"
                                sourceComponent: Text {
                                    anchors.fill: parent
                                    text: maskEntry.modelData.extra?.text ?? ""
                                    renderType: Text.CurveRendering
                                    font {
                                        family: "Google Sans Flex"
                                        weight: 1000
                                        bold: true
                                        pixelSize: maskEntry.modelData.extra?.pixelSize ?? 120
                                        variableAxes: ({ "wght": 1000 })
                                    }
                                    horizontalAlignment: Text.AlignHCenter
                                    verticalAlignment: Text.AlignVCenter
                                    color: Qt.rgba(0, 0, 0, 0.008)
                                }
                            }
                        }
                    }
                }
            }
        }

        PanelWindow {
            id: bgRoot

            readonly property var modelData: screenScope.modelData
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
        property bool _preserveNativeBlurForHandoff: false
        property int activeLivePlayerCount: 0
        readonly property int maxConcurrentLivePlayers: 2
        // Lightweight live-transition telemetry (zero idle cost)
        property int _statLiveLayersStarted: 0
        property int _statLiveLayersWithVideo: 0
        property int _statLastLiveReadyMs: -1
        property int _statMaxConcurrentLivePlayers: 0
        property string _activeLiveTransitionThumb: ""
        property var _pendingLiveLayer: null

        Timer {
            id: liveSpamCoalesceTimer
            interval: 170
            repeat: false
            onTriggered: {
                const pending = bgRoot._pendingLiveLayer
                bgRoot._pendingLiveLayer = null
                if (pending) {
                    bgRoot.pushTransitionLayer(pending.effectivePath, pending.displayPath, true)
                } else {
                    bgRoot.syncLayerFlags()
                }
            }
        }

        readonly property bool _inBlurTransitionWindow: bgRoot.hasActiveTransitions || bgRoot._handoffLiveLayer !== null
        readonly property bool _needTransitionBlurBackdrop: Config.options.background.widgets.blurWidgets
            && !Config.options.background.widgets.glass.enable
            && !Collage.enabled
            && !GlobalStates.screenLocked
            && (bgRoot._inBlurTransitionWindow || transitionBlurHoldTimer.running)
            && ((bgRoot.wallpaperIsVideo && !LiveWallpaper.staticBlurEnabled)
                || !prebakedBlurWallpaper.ready)

        on_InBlurTransitionWindowChanged: {
            if (!bgRoot._inBlurTransitionWindow) {
                transitionBlurHoldTimer.restart();
            } else {
                transitionBlurHoldTimer.stop();
            }
        }

        Timer {
            id: transitionBlurHoldTimer
            interval: 280
            repeat: false
        }

        property var _pendingStaticLayer: null
        Timer {
            id: staticSpamCoalesceTimer
            interval: 160
            repeat: false
            onTriggered: {
                const pending = bgRoot._pendingStaticLayer
                bgRoot._pendingStaticLayer = null
                if (pending) {
                    bgRoot.pushTransitionLayer(pending.effectivePath, pending.displayPath, false)
                }
            }
        }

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
        readonly property bool nativeWidgetBlurActive: WM.compositor === "hyprland"
            && bgRoot.wallpaperIsVideo
            && (bgRoot.videoRevealed || bgRoot.keepingLiveUnderlayVisible || (bgRoot._handoffLiveLayer !== null && bgRoot._preserveNativeBlurForHandoff))
            && !LiveWallpaper.staticBlurEnabled
            && !LiveWallpaper.freezeStopActive
            && !GlobalStates.screenLocked
            && !Collage.enabled
            && !Config.options.background.widgets.glass.enable
            && Config.options.background.widgets.blurWidgets
            && (Config.options.background.widgets.blurRadius ?? 32) > 0
            && (Config.options.hyprland?.decoration?.blur?.enabled ?? true)
            && !centeredWallpaper.centeredShapeActive
        readonly property bool nativeWallBlurActive: WM.compositor === "hyprland"
            && bgRoot.wallpaperIsVideo
            && (bgRoot.videoRevealed || bgRoot.keepingLiveUnderlayVisible || (bgRoot._handoffLiveLayer !== null && bgRoot._preserveNativeBlurForHandoff))
            && !LiveWallpaper.staticBlurEnabled
            && !LiveWallpaper.freezeStopActive
            && !GlobalStates.screenLocked
            && !Collage.enabled
            && Config.options.background.showBlur
            && (Config.options.background.blurRadius ?? 32) > 0
            && (Config.options.hyprland?.decoration?.blur?.enabled ?? true)
            && (!centeredWallpaper.centeredWallpaperEnabled || bgRoot.blurFullScreen)
        readonly property bool widgetsOccludedByWindow: {
            if (WM.compositor !== "hyprland" || bgRoot.nativeWallBlurActive) return false;
            if (nativeLiveBlurSource.bboxW <= 0 || nativeLiveBlurSource.bboxH <= 0) return false;
            if (GlobalStates.overviewOpen || GlobalStates.screenLocked || GlobalStates.wallpaperSelectorOpen) return false;
            if (Config.options?.appearance?.transparency?.enable ?? false) return false;
            if ((Config.options?.hyprland?.decoration?.activeOpacity ?? 1.0) < 0.999) return false;
            const focusedAddr = HyprlandData.focusedWindowAddress;
            if (!focusedAddr) return false;
            const monName = bgRoot.monitor?.name ?? bgRoot.modelData?.name ?? "";
            const mons = HyprlandData.monitors;
            if (!Array.isArray(mons) || !monName) return false;
            let monObj = null;
            for (let i = 0; i < mons.length; i++) {
                if (mons[i]?.name === monName) { monObj = mons[i]; break; }
            }
            if (!monObj) return false;
            if ((monObj.specialWorkspace?.name ?? "") !== "") return false;
            const activeWsId = monObj.activeWorkspace?.id;
            if (!(activeWsId > 0)) return false;
            const wins = HyprlandData.windowList;
            if (!Array.isArray(wins) || wins.length === 0) return false;
            let tiledCount = 0;
            let singleTiled = null;
            let fsFocused = null;
            for (let i = 0; i < wins.length; i++) {
                const w = wins[i];
                if (!w || w.workspace?.id !== activeWsId || w.mapped === false || w.hidden) continue;
                if (w.fullscreen >= 1 && w.address === focusedAddr) {
                    fsFocused = w;
                    break;
                }
                if (!w.floating) {
                    tiledCount++;
                    singleTiled = w;
                }
            }
            const occ = fsFocused ?? ((tiledCount === 1 && singleTiled && singleTiled.address === focusedAddr) ? singleTiled : null);
            if (!occ) return false;
            if (/^(kitty|foot|footclient|Alacritty|org\.wezfurlong\.wezterm|com\.mitchellh\.ghostty|konsole|terminator|tilix|URxvt|xterm)$/i.test(occ.class ?? "")) {
                return false;
            }
            const wx0 = (occ.at?.[0] ?? 0) - (monObj.x ?? 0);
            const wy0 = (occ.at?.[1] ?? 0) - (monObj.y ?? 0);
            const wx1 = wx0 + (occ.size?.[0] ?? 0);
            const wy1 = wy0 + (occ.size?.[1] ?? 0);
            const r = (occ.fullscreen >= 1) ? 0 : Math.max(0, (Config.options?.hyprland?.decoration?.rounding ?? 22) + 2);
            const bx0 = nativeLiveBlurSource.rawMinX - 4;
            const by0 = nativeLiveBlurSource.rawMinY - 4;
            const bx1 = nativeLiveBlurSource.rawMaxX + 4;
            const by1 = nativeLiveBlurSource.rawMaxY + 4;
            if (bx0 < wx0 || by0 < wy0 || bx1 > wx1 || by1 > wy1) return false;
            if (r > 0) {
                const r2 = r * r;
                const corners = [[bx0, by0], [bx1, by0], [bx0, by1], [bx1, by1]];
                for (let i = 0; i < 4; i++) {
                    const cx = corners[i][0];
                    const cy = corners[i][1];
                    const dx = cx < wx0 + r ? (wx0 + r - cx) : (cx > wx1 - r ? (cx - (wx1 - r)) : 0);
                    const dy = cy < wy0 + r ? (wy0 + r - cy) : (cy > wy1 - r ? (cy - (wy1 - r)) : 0);
                    if (dx * dx + dy * dy > r2) return false;
                }
            }
            return true;
        }
        readonly property bool hasNativeBlurTargets: bgRoot.nativeWallBlurActive
            || (bgRoot.nativeWidgetBlurActive && nativeLiveBlurSource.bboxW > 0 && !bgRoot.widgetsOccludedByWindow)
        readonly property bool nativeBlurUnderlayActive: bgRoot.hasNativeBlurTargets
            && !bgRoot.hiddenForFullscreen
            && !GlobalStates.startupLockPending
        readonly property var _blurBox: {
            const sw = Math.max(1, Math.ceil(bgRoot.width));
            const sh = Math.max(1, Math.ceil(bgRoot.height));
            if (bgRoot.nativeWallBlurActive) {
                if (bgRoot.blurFullScreen) return [0, 0, sw, sh];
                const cw = Math.ceil(sw * bgRoot.splitFraction);
                const pad = 24;
                const alignRight = Config.options.background.splitSide === "right";
                let x0 = alignRight ? Math.max(0, sw - cw - pad) : 0;
                let y0 = 0;
                let x1 = alignRight ? sw : Math.min(sw, cw + pad);
                let y1 = sh;
                if (bgRoot.nativeWidgetBlurActive && nativeLiveBlurSource.bboxW > 0) {
                    x0 = Math.min(x0, nativeLiveBlurSource.bboxX);
                    y0 = Math.min(y0, nativeLiveBlurSource.bboxY);
                    x1 = Math.max(x1, nativeLiveBlurSource.bboxX + nativeLiveBlurSource.bboxW);
                    y1 = Math.max(y1, nativeLiveBlurSource.bboxY + nativeLiveBlurSource.bboxH);
                }
                return [x0, y0, Math.max(1, x1 - x0), Math.max(1, y1 - y0)];
            }
            return [nativeLiveBlurSource.bboxX, nativeLiveBlurSource.bboxY, nativeLiveBlurSource.bboxW, nativeLiveBlurSource.bboxH];
        }
        readonly property int _blurBoxX: bgRoot._blurBox[0]
        readonly property int _blurBoxY: bgRoot._blurBox[1]
        readonly property int _blurBoxW: bgRoot._blurBox[2]
        readonly property int _blurBoxH: bgRoot._blurBox[3]

        onNativeBlurUnderlayActiveChanged: {
            LiveWallpaper.setScreenNativeBlurDemand(bgRoot.modelData?.name ?? "", bgRoot.nativeBlurUnderlayActive)
        }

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
                if (l && !l.completed && l.liveDecodingActive) liveCount++
            }
            if (bgRoot._pinnedLiveLayer && !bgRoot._pinnedLiveLayer.completed && bgRoot._pinnedLiveLayer.liveDecodingActive) {
                liveCount++
            }
            if (bgRoot._handoffLiveLayer && !bgRoot._handoffLiveLayer.completed && bgRoot._handoffLiveLayer.liveDecodingActive) {
                liveCount++
            }
            bgRoot.activeLivePlayerCount = liveCount
            if (liveCount > bgRoot._statMaxConcurrentLivePlayers) {
                bgRoot._statMaxConcurrentLivePlayers = liveCount
            }
            bgRoot.hasActiveTransitions = bgRoot._activeLayers.length > 0
            if (bgRoot.isPrimaryScreen) {
                Wallpapers.staticTransitionActive = bgRoot.hasActiveTransitions && !bgRoot.wallpaperIsVideo
                Wallpapers.liveTransitionActive = bgRoot.wallpaperIsVideo && (bgRoot.hasActiveTransitions || bgRoot._handoffLiveLayer !== null || bgRoot._pendingLiveLayer !== null)
            }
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
            bgRoot._preserveNativeBlurForHandoff = false
            const h = bgRoot._handoffLiveLayer
            if (h) {
                bgRoot._handoffLiveLayer = null
                h.cancel()
                h.destroy()
            }
        }

        function clearAllTransitions() {
            staticSpamCoalesceTimer.stop()
            bgRoot._pendingStaticLayer = null
            liveSpamCoalesceTimer.stop()
            bgRoot._pendingLiveLayer = null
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
            bgRoot._preserveNativeBlurForHandoff = false
            bgRoot._baseCoveredByPromotedLayer = false
            bgRoot.syncLayerFlags()
        }

        function pickShader() {
            if (bgRoot.wallpaperAnimation === "random") {
                return bgRoot.shaderList[Math.floor(Math.random() * bgRoot.shaderList.length)]
            }
            return bgRoot.wallpaperAnimation
        }

        function _promoteLayerToPinnedBase(idx) {
            const list = bgRoot._activeLayers
            if (idx < 0 || idx >= list.length) return
            const layer = list[idx]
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
        }

        function promoteAndTrimTo(idx) {
            const list = bgRoot._activeLayers
            if (idx < 0 || idx >= list.length) return
            const layer = list[idx]
            const wasTopmost = (idx === list.length - 1)
            const promotedPath = layer ? layer.displayPath : ""

            if (!wasTopmost || bgRoot._pendingLiveLayer !== null) {
                bgRoot._promoteLayerToPinnedBase(idx)
                if (wasTopmost && bgRoot._pendingLiveLayer !== null) {
                    liveSpamCoalesceTimer.stop()
                    const nextLive = bgRoot._pendingLiveLayer
                    bgRoot._pendingLiveLayer = null
                    bgRoot.pushTransitionLayer(nextLive.effectivePath, nextLive.displayPath, true)
                }
                return
            }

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

            // Topmost layer finished.
            bgRoot.destroyPinnedLive()
            if (keepLayerLive && LiveWallpaper.dualLiveTargetPath === layer.effectivePath) {
                const keepNativeBlur = bgRoot.nativeWidgetBlurActive || bgRoot.nativeWallBlurActive
                bgRoot.destroyHandoffLive()
                bgRoot._preserveNativeBlurForHandoff = keepNativeBlur
                bgRoot._handoffLiveLayer = layer
                layer.pinForHandoff()
                if (promotedPath !== "") {
                    bgRoot.baseWallpaperPath = promotedPath
                    baseWallpaper.source = promotedPath
                }
                bgRoot._baseCoveredByPromotedLayer = false
                bgRoot.syncLayerFlags()
                if (bgRoot.isPrimaryScreen) {
                    const exactPosMs = layer.accurateLivePositionMs()
                    LiveWallpaper.notifyTransitionFinished(
                        exactPosMs >= 0 ? exactPosMs / 1000.0 : layer.livePositionSec,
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

            if (isLive) {
                bgRoot._activeLiveTransitionThumb = displayPath
                if (bgRoot._activeLayers.length > 0) {
                    const top = bgRoot._activeLayers[bgRoot._activeLayers.length - 1]
                    if (top && !top.completed && top.effectivePath === effectivePath) {
                        top.displayPath = displayPath
                        return
                    }
                }
                // 1) Cancel superseded unstarted live layers before MediaPlayer decodes a frame.
                const keptLive = []
                for (let i = 0; i < bgRoot._activeLayers.length; i++) {
                    const existing = bgRoot._activeLayers[i]
                    if (existing && existing.isLive && !existing.started) {
                        existing.cancel()
                        existing.destroy()
                    } else if (existing) {
                        keptLive.push(existing)
                    }
                }
                if (keptLive.length !== bgRoot._activeLayers.length) {
                    bgRoot._activeLayers = keptLive
                    bgRoot.syncLayerFlags()
                }

                // 2) Promote any live layer already >= 88% through (>= 97% InOutQuad -> seamless base).
                for (let i = bgRoot._activeLayers.length - 1; i >= 0; i--) {
                    const existing = bgRoot._activeLayers[i]
                    if (existing && existing.isLive && existing.started && existing.progress >= 0.88) {
                        bgRoot._promoteLayerToPinnedBase(i)
                        break
                    }
                }

                // 3) If >= 2 live layers active, replace a barely-started live layer (progress <= 0.18).
                if (bgRoot._activeLayers.length >= 2) {
                    for (let i = bgRoot._activeLayers.length - 1; i >= 0; i--) {
                        const existing = bgRoot._activeLayers[i]
                        if (existing && existing.isLive && existing.progress <= 0.18) {
                            existing.cancel()
                            existing.destroy()
                            bgRoot._activeLayers = bgRoot._activeLayers.slice(0, i).concat(bgRoot._activeLayers.slice(i + 1))
                            bgRoot.syncLayerFlags()
                            break
                        }
                    }
                }

                // 4) Hard cap active live layers at 3.
                while (bgRoot._activeLayers.length >= 3 && bgRoot._activeLayers[0]?.isLive) {
                    const oldest = bgRoot._activeLayers[0]
                    if (oldest && oldest.started) {
                        bgRoot._promoteLayerToPinnedBase(0)
                    } else {
                        if (oldest) {
                            oldest.cancel()
                            oldest.destroy()
                        }
                        bgRoot._activeLayers = bgRoot._activeLayers.slice(1)
                        bgRoot.syncLayerFlags()
                    }
                }
            }

            bgRoot.syncLayerFlags()
            if (wantsLive) {
                let guard = 0
                while (bgRoot.activeLivePlayerCount >= bgRoot.maxConcurrentLivePlayers && guard++ < 8) {
                    if (bgRoot._pinnedLiveLayer !== null && bgRoot._pinnedLiveLayer.liveDecodingActive) {
                        bgRoot._pinnedLiveLayer.pauseLivePlayer()
                        bgRoot.syncLayerFlags()
                        continue
                    }
                    let downgraded = false
                    for (let i = 0; i < bgRoot._activeLayers.length; i++) {
                        const existing = bgRoot._activeLayers[i]
                        if (existing && !existing.completed && existing.liveDecodingActive) {
                            existing.stopLivePlayer()
                            downgraded = true
                            break
                        }
                    }
                    bgRoot.syncLayerFlags()
                    if (!downgraded) break
                }
            }

            if (!isLive) {
                // 1) Immediately cancel superseded unstarted static decodes (never drawn on screen -> 0 visual change).
                const kept = []
                for (let i = 0; i < bgRoot._activeLayers.length; i++) {
                    const existing = bgRoot._activeLayers[i]
                    if (existing && !existing.isLive && !existing.started) {
                        existing.cancel()
                        existing.destroy()
                    } else if (existing) {
                        kept.push(existing)
                    }
                }
                if (kept.length !== bgRoot._activeLayers.length) {
                    bgRoot._activeLayers = kept
                    bgRoot.syncLayerFlags()
                }

                // 2) Promote any static layer already >= 88% through (>= 97% InOutQuad -> seamless promote).
                for (let i = bgRoot._activeLayers.length - 1; i >= 0; i--) {
                    const existing = bgRoot._activeLayers[i]
                    if (existing && !existing.isLive && existing.started && existing.progress >= 0.88) {
                        bgRoot.promoteAndTrimTo(i)
                        break
                    }
                }

                // 3) If >= 3 static layers active, replace the newest barely-started layer (progress <= 0.18, < 6.5% eased -> zero snap).
                if (bgRoot._activeLayers.length >= 3) {
                    for (let i = bgRoot._activeLayers.length - 1; i >= 0; i--) {
                        const existing = bgRoot._activeLayers[i]
                        if (existing && !existing.isLive && existing.progress <= 0.18) {
                            existing.cancel()
                            existing.destroy()
                            bgRoot._activeLayers = bgRoot._activeLayers.slice(0, i).concat(bgRoot._activeLayers.slice(i + 1))
                            bgRoot.syncLayerFlags()
                            break
                        }
                    }
                }

                // 4) Hard cap static shaders at 4 (down from 6) so peak GPU fillrate stays bounded during rapid spam.
                while (bgRoot._activeLayers.length >= 4 && !bgRoot._activeLayers[0]?.isLive) {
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
                    bgRoot._preserveNativeBlurForHandoff = false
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
            LiveWallpaper.setScreenNativeBlurDemand(bgRoot.modelData?.name ?? "", bgRoot.nativeBlurUnderlayActive)
        }

        Component.onDestruction: {
            if (bgRoot.isPrimaryScreen) {
                Wallpapers.staticTransitionActive = false
                Wallpapers.liveTransitionActive = false
            }
            LiveWallpaper.setScreenNativeBlurDemand(bgRoot.modelData?.name ?? "", false)
            bgRoot.clearAllTransitions()
        }

        onWidthChanged: {
            nativeLiveBlurSource._recomputeBbox()
            bgRoot.requestWallpaperGrid()
        }
        onHeightChanged: {
            nativeLiveBlurSource._recomputeBbox()
            bgRoot.requestWallpaperGrid()
        }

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
            if (!curIsVideo && bgRoot._activeLayers.length > 0 && bgRoot._activeLayers[0] && !bgRoot._activeLayers[0].isLive) {
                liveSpamCoalesceTimer.stop()
                bgRoot._pendingLiveLayer = null
                bgRoot._pendingStaticLayer = { effectivePath: curEff, displayPath: bgRoot.wallpaperPath }
                staticSpamCoalesceTimer.restart()
                return
            }
            staticSpamCoalesceTimer.stop()
            bgRoot._pendingStaticLayer = null
            if (curIsVideo && bgRoot._activeLayers.some(l => l && l.isLive && !l.completed)) {
                const top = bgRoot._activeLayers[bgRoot._activeLayers.length - 1]
                if (top && !top.completed && top.effectivePath === curEff && top.started) {
                    liveSpamCoalesceTimer.stop()
                    bgRoot._pendingLiveLayer = null
                    top.displayPath = bgRoot.wallpaperPath
                    bgRoot.syncLayerFlags()
                    return
                }
                bgRoot._pendingLiveLayer = { effectivePath: curEff, displayPath: bgRoot.wallpaperPath }
                liveSpamCoalesceTimer.restart()
                bgRoot.syncLayerFlags()
                return
            }
            liveSpamCoalesceTimer.stop()
            bgRoot._pendingLiveLayer = null
            bgRoot.pushTransitionLayer(curEff, bgRoot.wallpaperPath, curIsVideo)
        }

        Connections {
            target: LiveWallpaper
            function onDualLiveMpvBecameReady() {
                if (bgRoot.isPrimaryScreen && bgRoot._handoffLiveLayer) {
                    LiveWallpaper.notifyDualLivePosition(bgRoot._handoffLiveLayer.accurateLivePositionMs())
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
                        transitionBlurLoaderActive: transitionBlurLoader.active,
                        nativeWidgetBlurActive: bgRoot.nativeWidgetBlurActive,
                        nativeWallBlurActive: bgRoot.nativeWallBlurActive,
                        nativeBlurUnderlayActive: bgRoot.nativeBlurUnderlayActive,
                        widgetsOccludedByWindow: bgRoot.widgetsOccludedByWindow,
                        blurBox: [bgRoot._blurBoxX, bgRoot._blurBoxY, bgRoot._blurBoxW, bgRoot._blurBoxH],
                        nativeBlurRegionCount: nativeLiveBlurSource.regions.length,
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

            // Single shared low-res blurred incoming backdrop used ONLY during wallpaper transitions
            // when live/uncached widget blur would otherwise lag or snap; unloaded 280ms after settle (0 idle cost).
            Loader {
                id: transitionBlurLoader
                active: bgRoot._needTransitionBlurBackdrop
                sourceComponent: Item {
                    id: tbRoot
                    width: Math.max(1, Math.round(bgRoot.width * 0.25))
                    height: Math.max(1, Math.round(bgRoot.height * 0.25))
                    visible: false

                    property int revision: 0
                    readonly property bool ready: tbImg.status === Image.Ready && revision > 0
                    readonly property Item textureItem: tbTex
                    readonly property real screenW: Math.max(1, bgRoot.width)
                    readonly property real screenH: Math.max(1, bgRoot.height)

                    Image {
                        id: tbImg
                        anchors.fill: parent
                        fillMode: Image.PreserveAspectCrop
                        asynchronous: true
                        cache: false
                        sourceSize: Qt.size(parent.width, parent.height)
                        source: (bgRoot.wallpaperIsVideo && bgRoot._activeLiveTransitionThumb !== "")
                            ? bgRoot._activeLiveTransitionThumb
                            : bgRoot.wallpaperPath
                        onStatusChanged: {
                            if (status === Image.Ready) {
                                Qt.callLater(() => {
                                    if (tbRoot && tbTex && tbImg.status === Image.Ready) {
                                        tbTex.scheduleUpdate();
                                        tbRoot.revision++;
                                    }
                                });
                            }
                        }
                    }

                    FastBlur {
                        id: tbBlur
                        anchors.fill: parent
                        source: tbImg
                        radius: Math.max(2, Math.min(32, Math.round((Config.options.background.widgets.blurRadius ?? 32) * 0.5)))
                        transparentBorder: false
                        onRadiusChanged: {
                            if (tbImg.status === Image.Ready) {
                                Qt.callLater(() => {
                                    if (tbRoot && tbTex) {
                                        tbTex.scheduleUpdate();
                                        tbRoot.revision++;
                                    }
                                });
                            }
                        }
                    }

                    ShaderEffectSource {
                        id: tbTex
                        anchors.fill: parent
                        sourceItem: tbBlur
                        live: false
                        smooth: true
                        hideSource: true
                    }
                }
            }

            // Registry for live compositor blur silhouettes rendered on blurUnderlay below bgRoot.
            Item {
                id: nativeLiveBlurSource
                readonly property bool isNativeLiveBlur: true
                readonly property var transitionBlur: transitionBlurLoader.item
                readonly property bool transitionBlurShown: bgRoot._inBlurTransitionWindow && transitionBlurLoader.item !== null && transitionBlurLoader.item.ready
                anchors.fill: parent
                visible: false

                property var _regionMap: ({})
                property var regions: []
                property int _nextRegionId: 1
                property int rawMinX: 0
                property int rawMinY: 0
                property int rawMaxX: 0
                property int rawMaxY: 0
                property int bboxX: 0
                property int bboxY: 0
                property int bboxW: 0
                property int bboxH: 0

                function _recomputeBbox() {
                    const list = regions;
                    if (!list || list.length === 0) {
                        rawMinX = 0; rawMinY = 0; rawMaxX = 0; rawMaxY = 0;
                        bboxX = 0; bboxY = 0; bboxW = 0; bboxH = 0;
                        return;
                    }
                    let minX = list[0].x;
                    let minY = list[0].y;
                    let maxX = list[0].x + list[0].w;
                    let maxY = list[0].y + list[0].h;
                    for (let i = 1; i < list.length; i++) {
                        const r = list[i];
                        if (r.x < minX) minX = r.x;
                        if (r.y < minY) minY = r.y;
                        if (r.x + r.w > maxX) maxX = r.x + r.w;
                        if (r.y + r.h > maxY) maxY = r.y + r.h;
                    }
                    rawMinX = minX;
                    rawMinY = minY;
                    rawMaxX = maxX;
                    rawMaxY = maxY;
                    const blurRad = Config.options?.background?.widgets?.blurRadius ?? 32;
                    const pad = Math.max(24, Math.min(64, Math.ceil(blurRad * 0.9)));
                    const sw = Math.max(1, Math.ceil(bgRoot.width));
                    const sh = Math.max(1, Math.ceil(bgRoot.height));
                    const x0 = Math.max(0, minX - pad);
                    const y0 = Math.max(0, minY - pad);
                    const x1 = Math.min(sw, maxX + pad);
                    const y1 = Math.min(sh, maxY + pad);
                    bboxX = x0;
                    bboxY = y0;
                    bboxW = Math.max(0, x1 - x0);
                    bboxH = Math.max(0, y1 - y0);
                }

                function allocateRegionId() {
                    return _nextRegionId++;
                }

                function updateRegion(id, x, y, w, h, radius, shape, extra) {
                    if (w <= 0 || h <= 0) {
                        removeRegion(id);
                        return;
                    }
                    const rx = Math.round(x);
                    const ry = Math.round(y);
                    const rw = Math.round(w);
                    const rh = Math.round(h);
                    const rr = Math.round(radius || 0);
                    const sh = shape || "rect";
                    const ex = extra || null;
                    const extraKey = ex ? (ex.key ?? "") : "";
                    const prev = _regionMap[id];
                    if (prev && prev.x === rx && prev.y === ry && prev.w === rw && prev.h === rh && prev.r === rr && prev.shape === sh && prev.extraKey === extraKey) {
                        return;
                    }
                    _regionMap[id] = { id: id, x: rx, y: ry, w: rw, h: rh, r: rr, shape: sh, extra: ex, extraKey: extraKey };
                    regions = Object.values(_regionMap);
                    _recomputeBbox();
                }

                function removeRegion(id) {
                    if (!Object.prototype.hasOwnProperty.call(_regionMap, id)) return;
                    delete _regionMap[id];
                    regions = Object.values(_regionMap);
                    _recomputeBbox();
                }

                Connections {
                    target: Config.options.background.widgets
                    function onBlurRadiusChanged() {
                        nativeLiveBlurSource._recomputeBbox();
                    }
                }
            }

            // Hidden pre-baked lossless WebP blur source shared by all FastBlurred cards (0 FastBlur/FBO passes).
            Image {
                id: prebakedBlurWallpaper
                readonly property bool isPreblurred: true
                readonly property var transitionBlur: transitionBlurLoader.item
                readonly property bool transitionBlurShown: bgRoot._inBlurTransitionWindow && bgRoot.wallpaperIsVideo && !LiveWallpaper.staticBlurEnabled && transitionBlurLoader.item !== null && transitionBlurLoader.item.ready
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
                readonly property var transitionBlur: transitionBlurLoader.item
                readonly property bool transitionBlurShown: bgRoot._inBlurTransitionWindow && transitionBlurLoader.item !== null && transitionBlurLoader.item.ready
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
                    readonly property var transitionBlur: transitionBlurLoader.item
                    readonly property bool transitionBlurShown: bgRoot._inBlurTransitionWindow && transitionBlurLoader.item !== null && transitionBlurLoader.item.ready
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
                cache: true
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
                        : (bgRoot.nativeWidgetBlurActive
                            ? nativeLiveBlurSource
                            : (freezeImage.visible && !LiveWallpaper.staticBlurActive
                                ? freezeImage
                                : (!Config.options.background.widgets.glass.enable && prebakedBlurWallpaper.ready
                                    ? prebakedBlurWallpaper
                                    : (LiveWallpaper.staticBlurActive && staticBlurWallpaper.status === Image.Ready
                                        ? staticBlurWallpaper
                                        : baseWallpaper))))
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
}
