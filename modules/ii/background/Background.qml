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
        property string currentWallpaperSource: Images.displayPathForWallpaper(Config.options.background.wallpaperPath, Config.options.background.thumbnailPath)
        property string previousWallpaperSource: ""
        property bool videoRevealed: false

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
        readonly property var alphaShaderList: ["circlePit", "circleSelect", "magic", "Peel", "transition", "pixelate", "dissolve", "ripple", "shatter", "stripes"]
        property string currentShader: "pixelate"
        property string wallpaperAnimation: Config.options.background.wallpaperAnimation ?? "random"

        property list<HyprlandWorkspace> workspacesForMonitor: Hyprland.workspaces.values.filter(workspace => workspace.monitor && workspace.monitor.name == monitor.name)
        property var activeWorkspaceWithFullscreen: workspacesForMonitor.filter(workspace => ((workspace.toplevels.values.filter(window => window.wayland?.fullscreen)[0] != undefined) && workspace.active))[0]
        visible: true

        readonly property bool hiddenForFullscreen: !GlobalStates.screenLocked
            && (activeWorkspaceWithFullscreen != undefined)
            && Config?.options.background.hideWhenFullscreen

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
        readonly property bool alphaCapableShader: bgRoot.currentShader !== "Doom"
            && bgRoot.currentShader !== "crt"
            && bgRoot.currentShader !== "glitch"
        readonly property bool liveTransitionPunchThrough: bgRoot.wallpaperIsVideo
            && bgRoot.alphaCapableShader
            && !GlobalStates.screenLocked
            && !blurLoader.opaque
            && !centeredWallpaper.centeredShapeActive
            && !bgRoot.transitionPending
            && bgRoot.transitionProgress < 1.0
            && bgRoot.wallpaperAnimation !== ""
            && LiveWallpaper.available
            && !LiveWallpaper.paused
            && !LiveWallpaper.freezeStopActive
            && LiveWallpaper.activeLivePath === bgRoot.effectiveWallpaperPath
        readonly property bool liveOutgoingPunchThrough: LiveWallpaper.keepingOutgoingLive
            && bgRoot.alphaCapableShader
            && !GlobalStates.screenLocked
            && !blurLoader.opaque
            && !centeredWallpaper.centeredShapeActive
            && !bgRoot.transitionPending
            && bgRoot.transitionProgress < 1.0
            && bgRoot.wallpaperAnimation !== ""
            && LiveWallpaper.available
            && !LiveWallpaper.paused
            && !LiveWallpaper.freezeStopActive
        readonly property bool dualLiveIncomingReady: incomingLiveLoader.item !== null
            && incomingLiveLoader.item.ready
            && LiveWallpaper.dualLiveTargetPath !== ""
        readonly property bool shouldRevealVideo: bgRoot.wallpaperIsVideo
            && (!GlobalStates.screenLocked || LiveWallpaper.freezeCapturing)
            && LiveWallpaper.videoVisible
            && !LiveWallpaper.dualLiveHandoffActive
            && !LiveWallpaper.keepingOutgoingLive
            && !blurLoader.opaque
        readonly property bool showFreezeFrame: !bgRoot.videoRevealed
            && !blurLoader.opaque
            && !centeredWallpaper.centeredHidesFullWallpaper
            && !bgRoot.transitionPending
            && bgRoot.transitionProgress >= 1.0
            && LiveWallpaper.freezeFramePath !== ""
            && (!GlobalStates.screenLocked || !bgRoot.hasSeparateLockWall || Config.options.background.centeredWallpaperTransparent)

        onShowFreezeFrameChanged: {
            freezeFadeAnim.stop()
            if (bgRoot.showFreezeFrame) {
                freezeImage.opacity = 1.0
            } else if (!bgRoot.transitionPending && bgRoot.transitionProgress >= 1.0) {
                freezeFadeAnim.restart()
            } else {
                freezeImage.opacity = 0.0
            }
        }
        onTransitionPendingChanged: {
            if (bgRoot.transitionPending) {
                freezeFadeAnim.stop()
                freezeImage.opacity = 0.0
            }
        }
        onShouldRevealVideoChanged: {
            if (!bgRoot.shouldRevealVideo) {
                bgRoot.videoRevealed = false
            } else if (!bgRoot.transitionPending && !transitionAnim.running) {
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

        property real transitionProgress: 1.0
        property bool transitionPending: false

        onTransitionProgressChanged: {
            if (transitionAnim.running && bgRoot.wallpaperIsVideo && bgRoot.transitionProgress >= 0.96) {
                LiveWallpaper.preUnpauseForTransition()
            }
        }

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

        Component.onCompleted: {
            previousWallpaper.source = ""
            wallpaper.source = bgRoot.wallpaperSafetyTriggered ? "" : bgRoot.wallpaperPath
            bgRoot.currentWallpaperSource = bgRoot.wallpaperPath
            bgRoot.previousWallpaperSource = ""
            bgRoot.transitionProgress = 1.0
            if (bgRoot.wallpaperAnimation !== "") {
                bgRoot.currentShader = bgRoot.wallpaperAnimation === "random"
                    ? bgRoot.shaderList[Math.floor(Math.random() * bgRoot.shaderList.length)]
                    : bgRoot.wallpaperAnimation
            }
            bgRoot._lastEffectivePath = bgRoot.effectiveWallpaperPath
            bgRoot.videoRevealed = bgRoot.shouldRevealVideo
            bgRoot.requestWallpaperGrid()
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
            const sameVideo = bgRoot.wallpaperIsVideo && bgRoot.effectiveWallpaperPath === bgRoot._lastEffectivePath
            bgRoot._lastEffectivePath = bgRoot.effectiveWallpaperPath
            if ((isLockTransition && (centeredWallpaper.centeredWallpaperEnabled || bgRoot.lockBlurEnabled))
                || (GlobalStates.screenLocked && bgRoot.lockBlurEnabled)
                || centeredWallpaper.centeredShapeActive) {
                if (transitionAnim.running) transitionAnim.stop()
                bgRoot.transitionPending = false
                bgRoot.transitionProgress = 1.0
                previousWallpaper.source = ""
                bgRoot.previousWallpaperSource = ""
                bgRoot.currentWallpaperSource = wallpaperPath
                if (bgRoot.lockBlurEnabled && GlobalStates.screenLocked) {
                    bgRoot._lockBlurSource = wallpaperPath
                } else {
                    wallpaper.source = wallpaperPath
                }
                if (LiveWallpaper.holdingForSwitch || LiveWallpaper.waitingForTransition || LiveWallpaper.switchSourceFrame !== "") {
                    LiveWallpaper.notifyTransitionFinished()
                }
                if (!GlobalStates.screenLocked) {
                    bgRoot.videoRevealed = bgRoot.shouldRevealVideo
                }
                return
            }
            if (sameVideo && bgRoot.videoRevealed) {
                // Silent backdrop swap (e.g., toggling static averaged blur) without hiding playing video
                bgRoot.transitionPending = false
                bgRoot.currentWallpaperSource = wallpaperPath
                wallpaper.source = wallpaperPath
                return
            }
            if (sameVideo && (bgRoot.transitionPending || transitionAnim.running)) {
                // JsonAdapter updated wallpaperPath a tick before thumbnailPath during Static->Live:
                // preserve outgoing previousWallpaper and swap only the target thumbnail.
                transitionAnim.stop()
                bgRoot.transitionProgress = 1.0
                bgRoot.transitionPending = true
                bgRoot.currentWallpaperSource = wallpaperPath
                wallpaper.source = wallpaperPath
                if (wallpaper.status === Image.Ready) {
                    bgRoot.transitionPending = false
                    bgRoot.transitionProgress = 0.0
                    LiveWallpaper.notifyTransitionStarted()
                    transitionAnim.restart()
                }
                return
            }
            bgRoot.videoRevealed = false
            if (wallpaperSafetyTriggered) {
                bgRoot.transitionPending = false
                previousWallpaper.source = ""
                wallpaper.source = ""
                bgRoot.transitionProgress = 1.0
                return
            }
            if (bgRoot.wallpaperAnimation === "" || GlobalStates.startupLockPending || wallpaperPath === "") {
                bgRoot.transitionPending = false
                wallpaper.source = wallpaperPath
                previousWallpaper.source = ""
                bgRoot.currentWallpaperSource = wallpaperPath
                if (LiveWallpaper.holdingForSwitch || LiveWallpaper.waitingForTransition || LiveWallpaper.switchSourceFrame !== "") {
                    LiveWallpaper.notifyTransitionFinished()
                }
                if (!bgRoot.shouldRevealVideo) return
                bgRoot.videoRevealed = true
                return
            }

            if (transitionAnim.running) {
                transitionAnim.stop()
                bgRoot.transitionProgress = 1.0
            }
            previousWallpaper.source = LiveWallpaper.switchSourceFrame !== ""
                ? ("file://" + LiveWallpaper.switchSourceFrame)
                : bgRoot.currentWallpaperSource
            bgRoot.currentWallpaperSource = wallpaperPath
            if (bgRoot.wallpaperAnimation === "random") {
                const pool = LiveWallpaper.keepingOutgoingLive ? bgRoot.alphaShaderList : bgRoot.shaderList
                bgRoot.currentShader = pool[Math.floor(Math.random() * pool.length)]
            } else {
                bgRoot.currentShader = bgRoot.wallpaperAnimation
            }
            bgRoot.transitionPending = true
            wallpaper.source = wallpaperPath
            if (wallpaper.status === Image.Ready) {
                bgRoot.transitionPending = false
                bgRoot.transitionProgress = 0.0
                if (transitionEffect.visible) {
                    fromWallpaperSource.scheduleUpdate()
                    toWallpaperSource.scheduleUpdate()
                }
                LiveWallpaper.notifyTransitionStarted()
                transitionAnim.restart()
            }
        }

        NumberAnimation {
            id: transitionAnim
            target: bgRoot
            property: "transitionProgress"
            from: 0.0
            to: 1.0
            duration: 1000
            easing.type: Easing.InOutQuad
            onFinished: {
                if (bgRoot.transitionPending) return
                previousWallpaper.source = ""
                bgRoot.previousWallpaperSource = ""
                bgRoot.transitionProgress = 1.0
                if (LiveWallpaper.holdingForSwitch || LiveWallpaper.waitingForTransition || LiveWallpaper.switchSourceFrame !== "") {
                    LiveWallpaper.notifyTransitionFinished(
                        incomingLiveLoader.item ? incomingLiveLoader.item.positionSec : -1,
                        incomingLiveLoader.item ? incomingLiveLoader.item.durationSec : -1,
                        bgRoot.dualLiveIncomingReady
                    )
                }
                bgRoot.videoRevealed = bgRoot.shouldRevealVideo
            }
        }

        Connections {
            target: LiveWallpaper
            function onDualLiveMpvBecameReady() {
                if (incomingLiveLoader.item) {
                    LiveWallpaper.notifyDualLivePosition(Math.round(incomingLiveLoader.item.positionSec * 1000))
                }
            }
            function onDualLiveHandoffActiveChanged() {
                if (!LiveWallpaper.dualLiveHandoffActive && incomingLiveLoader.opacity > 0 && !bgRoot.liveOutgoingPunchThrough) {
                    incomingHandoffFade.restart()
                } else if (LiveWallpaper.dualLiveHandoffActive) {
                    incomingHandoffFade.stop()
                    incomingLiveLoader.opacity = 1.0
                }
            }
            function onDualLiveTargetPathChanged() {
                if (LiveWallpaper.dualLiveTargetPath !== "") {
                    incomingHandoffFade.stop()
                    incomingLiveLoader.opacity = 1.0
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

            Image {
                id: previousWallpaper
                anchors.fill: parent
                clip: true
                fillMode: Image.PreserveAspectCrop
                // Same size as `wallpaper` so this Image reuses its cached pixmap without blocking GUI thread
                sourceSize: bgRoot.wallpaperSourceSize
                asynchronous: true
                cache: !source.toString().includes("mpvpaper-freeze-")
                mipmap: true
                smooth: true
                visible: !blurLoader.opaque && !bgRoot.videoRevealed
                    && !bgRoot.liveOutgoingPunchThrough
                    && !(LiveWallpaper.keepingOutgoingLive && bgRoot.transitionPending)
                    && !LiveWallpaper.dualLiveHandoffActive
                    && !centeredWallpaper.centeredHidesFullWallpaper
                    && (bgRoot.transitionPending || bgRoot.transitionProgress < 1.0)
                    && status === Image.Ready
                opacity: 1
                onStatusChanged: {
                    if (status === Image.Ready && transitionEffect.visible) {
                        fromWallpaperSource.scheduleUpdate()
                    }
                }
            }

            // Hidden pre-baked lossless 1280px PNG blur source shared by all FastBlurred cards (0 FastBlur/FBO passes).
            Image {
                id: prebakedBlurWallpaper
                readonly property bool isPreblurred: true
                readonly property bool ready: WallpaperCache.widgetBlurReady
                    && source !== ""
                    && status === Image.Ready
                anchors.fill: parent
                fillMode: Image.PreserveAspectCrop
                sourceSize: Qt.size(1280, 800)
                cache: true
                asynchronous: true
                smooth: true
                visible: false
                source: WallpaperCache.widgetBlurReady ? ("file://" + WallpaperCache.widgetBlurPath) : ""
            }

            // Hidden temporal-average source fed ONLY to blurred desktop widgets (never shown fullscreen).
            Image {
                id: staticBlurWallpaper
                anchors.fill: parent
                fillMode: Image.PreserveAspectCrop
                sourceSize: Qt.size(1280, 800)
                cache: true
                asynchronous: true
                smooth: true
                visible: false
                source: LiveWallpaper.staticBlurActive ? ("file://" + LiveWallpaper.staticBlurImagePath) : ""
            }

            StyledImage {
                id: wallpaper
                anchors.fill: parent
                clip: true
                fillMode: Image.PreserveAspectCrop
                sourceSize: bgRoot.wallpaperSourceSize
                cache: true
                smooth: true
                mipmap: true
                asynchronous: true
                layer.enabled: !bgRoot.wallpaperIsVideo && (
                    fastBlurLoader.active
                    || (Config.options.background.widgets.blurWidgets && !prebakedBlurWallpaper.ready)
                    || Config.options.background.widgets.glass.enable
                )
                visible: !blurLoader.opaque && !bgRoot.videoRevealed
                    && !bgRoot.liveTransitionPunchThrough
                    && !(LiveWallpaper.keepingOutgoingLive && bgRoot.transitionPending)
                    && !LiveWallpaper.dualLiveHandoffActive
                    && !centeredWallpaper.centeredHidesFullWallpaper
                    && !freezeImage.visible
                    && (LiveWallpaper.freezeFramePath === "" || freezeImage.status === Image.Error)
                    && !LiveWallpaper.resumingFromFreeze
                    && (
                        bgRoot.wallpaperAnimation === ""
                        || (!bgRoot.transitionPending && bgRoot.transitionProgress >= 1.0)
                        || (bgRoot.transitionPending && !(LiveWallpaper.switchSourceFrame !== "" && previousWallpaper.status === Image.Ready))
                        || (!bgRoot.transitionPending && bgRoot.transitionProgress >= 0.5 && status === Image.Ready)
                    )
                opacity: centeredWallpaper.centeredFullWallpaperOpacity()
                onStatusChanged: {
                    if (status === Image.Ready && bgRoot.transitionPending) {
                        bgRoot.transitionPending = false
                        bgRoot.transitionProgress = 0.0
                        if (transitionEffect.visible) {
                            fromWallpaperSource.scheduleUpdate()
                            toWallpaperSource.scheduleUpdate()
                        }
                        LiveWallpaper.notifyTransitionStarted()
                        transitionAnim.restart()
                    } else if (status === Image.Error && bgRoot.transitionPending) {
                        bgRoot.transitionPending = false
                        bgRoot.transitionProgress = 1.0
                        previousWallpaper.source = ""
                        bgRoot.previousWallpaperSource = ""
                        if (LiveWallpaper.holdingForSwitch || LiveWallpaper.waitingForTransition || LiveWallpaper.switchSourceFrame !== "") {
                    LiveWallpaper.notifyTransitionFinished()
                }
                        bgRoot.videoRevealed = bgRoot.shouldRevealVideo
                    }
                }
            }

            ShaderEffectSource {
                id: fromWallpaperSource
                sourceItem: transitionEffect.visible ? previousWallpaper : null
                hideSource: bgRoot.liveTransitionPunchThrough || bgRoot.liveOutgoingPunchThrough
                live: false
                smooth: true
                onSourceItemChanged: if (sourceItem) scheduleUpdate()
            }

            ShaderEffectSource {
                id: toWallpaperSource
                sourceItem: transitionEffect.visible ? wallpaper : null
                hideSource: bgRoot.liveOutgoingPunchThrough
                live: false
                smooth: true
                onSourceItemChanged: if (sourceItem) scheduleUpdate()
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
                sourceItem: (bgRoot.liveTransitionPunchThrough || bgRoot.liveOutgoingPunchThrough) ? transparentLiveTarget : null
                textureSize: Qt.size(1, 1)
                live: false
                smooth: false
                onSourceItemChanged: if (sourceItem) scheduleUpdate()
            }

            Loader {
                id: incomingLiveLoader
                anchors.fill: parent
                active: LiveWallpaper.dualLiveTargetPath !== "" || LiveWallpaper.dualLiveHandoffActive || incomingHandoffFade.running
                opacity: 1.0
                visible: opacity > 0
                sourceComponent: IncomingLiveTransition {
                    videoPath: LiveWallpaper.dualLiveTargetPath
                    holdingForHandoff: LiveWallpaper.dualLiveHandoffActive
                    onPositionUpdated: (positionMs) => LiveWallpaper.notifyDualLivePosition(positionMs)
                }
                NumberAnimation {
                    id: incomingHandoffFade
                    target: incomingLiveLoader
                    property: "opacity"
                    to: 0.0
                    duration: 50
                    easing.type: Easing.OutCubic
                }
            }

            ShaderEffectSource {
                id: incomingLiveSource
                sourceItem: incomingLiveLoader.item ? incomingLiveLoader.item : null
                hideSource: !LiveWallpaper.dualLiveHandoffActive && !incomingHandoffFade.running
                live: bgRoot.liveOutgoingPunchThrough && transitionEffect.visible
                smooth: true
            }

            ShaderEffect {
                id: transitionEffect
                anchors.fill: parent
                visible: !blurLoader.opaque && bgRoot.wallpaperAnimation !== "" && !centeredWallpaper.centeredShapeActive && !bgRoot.videoRevealed
                    && bgRoot.transitionProgress < 1.0

                property var fromImage: bgRoot.liveOutgoingPunchThrough ? transparentLiveSource : fromWallpaperSource
                property var toImage: bgRoot.liveOutgoingPunchThrough
                    ? (bgRoot.dualLiveIncomingReady ? incomingLiveSource : toWallpaperSource)
                    : (bgRoot.liveTransitionPunchThrough ? transparentLiveSource : toWallpaperSource)
                property var source1: bgRoot.liveOutgoingPunchThrough ? transparentLiveSource : fromWallpaperSource
                property var source2: bgRoot.liveOutgoingPunchThrough
                    ? (bgRoot.dualLiveIncomingReady ? incomingLiveSource : toWallpaperSource)
                    : (bgRoot.liveTransitionPunchThrough ? transparentLiveSource : toWallpaperSource)
                property real time: 0.0
                property real progress: bgRoot.transitionProgress
                property real aspectX: width / height
                property real aspectY: 1.0
                property vector2d aspectRatio: Qt.vector2d(aspectX, aspectY)
                property vector2d origin: Qt.vector2d(0.5, 0.5)

                fragmentShader: bgRoot.wallpaperAnimation !== ""
                    ? Qt.resolvedUrl(`shaders/${bgRoot.currentShader}.frag.qsb`)
                    : ""

                Timer {
                    interval: 16
                    repeat: true
                    running: transitionEffect.visible
                    onTriggered: transitionEffect.time += interval / 1000.0
                }
                onVisibleChanged: if (!visible) transitionEffect.time = 0.0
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
                mipmap: true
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
                    if (opaque && GlobalStates.screenLocked && wallpaper.source !== bgRoot.wallpaperPath) {
                        wallpaper.source = bgRoot.wallpaperPath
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
                        source: bgRoot.wallpaperAnimation === "" || bgRoot.transitionProgress >= 1.0 ? wallpaper : transitionEffect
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
                    transitionDone: !bgRoot.transitionPending && bgRoot.transitionProgress >= 1.0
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
                                : wallpaper))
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
