import qs
import qs.services
import qs.modules.common
import qs.modules.common.widgets
import qs.modules.common.functions as CF
import QtQuick
import Qt5Compat.GraphicalEffects

Item {
    id: root

    required property var screen
    required property string wallpaperPath
    required property bool wallpaperIsVideo

    readonly property bool centeredWallpaperConfigEnabled: Config.options.background.centeredWallpaper
    property bool centeredWallpaperEnabled: false
    property bool centeredWallpaperPendingDisable: false
    property bool centeredOnlyWhenLocked: Config.options.background.centeredWallpaperOnlyWhenLocked
    property int centeredWallpaperShape: CF.ShapeUtils.getShape(Config.options.background.centeredWallpaperShape)
    property int centeredWallpaperSize: Config.options.background.centeredWallpaperSize
    readonly property bool collageMode: Collage.enabled
    readonly property string shapeImagePath: root.collageMode && Config.options.background.centeredWallpaperImage !== ""
        ? Config.options.background.centeredWallpaperImage
        : root.wallpaperPath
    property color centeredWallpaperColor: Appearance.getColorFromName(Config.options.background.centeredWallpaperColor)

    onCenteredOnlyWhenLockedChanged: root.syncProgress()

    onCenteredWallpaperConfigEnabledChanged: {
        if (root.centeredWallpaperConfigEnabled) {
            centeredAnim.stop()
            root.centeredWallpaperPendingDisable = false
            root.centeredProgress = root.targetProgress()
            root.centeredWallpaperEnabled = true
        } else if (root.centeredProgress === 1 && !centeredAnim.running) {
            root.centeredWallpaperEnabled = false
        } else {
            root.centeredWallpaperPendingDisable = true
        }
        root.syncProgress()
    }

    // Size the shape (with the wallpaper inside) must reach so its masked
    // area fully covers the screen; the shape then leaves the screen.
    // The shape item is rendered at this fixed size and only transformed
    // (scaled) during the transition, so the 2D canvas + mask are painted
    // once instead of re-rasterized every frame at a changing size.
    property real centeredShapeMax: Math.max(1, Math.ceil(
        Math.hypot(root.screen.width / 2, root.screen.height / 2)
        / CF.ShapeUtils.centeredShapeMinBoundaryRadius(root.centeredWallpaperShape) * 1.02))
    // Pixel size the shape item/layer is rendered at. Kept at roughly the
    // screen diagonal instead of centeredShapeMax (which can be 2.5x that)
    // so the layer + OpacityMask + 2D canvases are ~6x cheaper per frame;
    // the scale below compensates, so the silhouette and the picture inside
    // stay identical (edges soften only while the shape outgrows the layer).
    property real centeredShapeRenderSize: Math.max(1, Math.ceil(
        Math.hypot(root.screen.width, root.screen.height)))
    readonly property real _dpr: root.screen?.devicePixelRatio || 1
    readonly property real centeredMaskRenderSize: Math.min(Math.ceil(1024 / root._dpr), root.centeredShapeRenderSize)
    readonly property int centeredMaskTexturePx: Math.min(1024, Math.ceil(root.centeredMaskRenderSize * root._dpr))
    readonly property int centeredLayerTexturePx: Math.min(2048, Math.ceil(root.centeredShapeRenderSize * root._dpr))
    readonly property real _holePad: 1.06
    readonly property bool transparentBg: Config.options.background.centeredWallpaperTransparent ?? false
    readonly property bool _useInvertedMatte: !root.transparentBg && !root.collageMode && !(root.wallpaperIsVideo && !root.centeredOnlyWhenLocked)
    readonly property bool liveVideoUnderlayReady: root.wallpaperIsVideo
        && !GlobalStates.screenLocked
        && LiveWallpaper.videoVisible
        && !root.collageMode
    property real _liveRevealOpacity: 1.0
    onLiveVideoUnderlayReadyChanged: {
        liveRevealAnim.stop()
        if (root.liveVideoUnderlayReady) {
            liveRevealAnim.restart()
        } else {
            root._liveRevealOpacity = 1.0
        }
    }
    NumberAnimation {
        id: liveRevealAnim
        target: root
        property: "_liveRevealOpacity"
        to: 0.0
        duration: 80
        easing.type: Easing.OutCubic
    }

    // Single animated matte color so the inverted cutout and outer strips never drift during theme switches.
    property color matteColor: root.centeredWallpaperColor
    Behavior on matteColor {
        ColorAnimation { duration: 280; easing.type: Easing.OutCubic }
    }

    // Shared thump zoom state for both native-res inverted-matte and positive-mask fallback paths.
    property real _shapeZoom: 1
    property real _imageZoom: 1

    SequentialAnimation {
        id: shapeZoomAnim
        NumberAnimation { target: root; property: "_shapeZoom"; to: 1.06; duration: 300; easing.type: Easing.OutQuad }
        NumberAnimation { target: root; property: "_shapeZoom"; to: 1.0;  duration: 500; easing.type: Easing.InOutQuad }
    }
    SequentialAnimation {
        id: imageFollowAnim
        PauseAnimation { duration: 200 }
        NumberAnimation { target: root; property: "_imageZoom"; to: 1.08; duration: 250; easing.type: Easing.OutQuad }
        NumberAnimation { target: root; property: "_imageZoom"; to: 1.0;  duration: 350; easing.type: Easing.InOutQuad }
    }
    function thump() {
        if (shapeZoomAnim.running || imageFollowAnim.running) return
        shapeZoomAnim.restart()
        imageFollowAnim.restart()
    }

    Connections {
        target: GlobalStates
        function onCenteredWallpaperThumpRequested() {
            root.thump()
        }
    }

    // Smooth crossfade state for switching between separate desktop and lockscreen wallpapers.
    property string _currentImagePath: ""
    property string _outgoingImagePath: ""
    property real _crossfadeOpacity: 0.0
    property bool _pendingCrossfade: false

    onShapeImagePathChanged: {
        const isLiveFreezeSwap = root.wallpaperIsVideo
            && (root._currentImagePath.includes("mpvpaper-freeze-") || root.shapeImagePath.includes("mpvpaper-freeze-"))
        if (!root.centeredWallpaperEnabled || !root.centeredAnimationReady || GlobalStates.startupLockPending
            || !root.centeredShapeActive
            || isLiveFreezeSwap
            || root._currentImagePath === "" || root._currentImagePath === root.shapeImagePath) {
            imageCrossfadeAnim.stop()
            root._pendingCrossfade = false
            root._crossfadeOpacity = 0.0
            root._outgoingImagePath = ""
            root._currentImagePath = root.shapeImagePath
            return
        }
        imageCrossfadeAnim.stop()
        root._outgoingImagePath = root._currentImagePath
        root._currentImagePath = root.shapeImagePath
        root._crossfadeOpacity = 1.0
        root._pendingCrossfade = true
        const curStatus = root._useInvertedMatte
            ? (directInvertedLoader.item ? directInvertedLoader.item.imageStatus : Image.Null)
            : (positiveMaskLoader.item ? positiveMaskLoader.item.imageStatus : Image.Null)
        if (curStatus === Image.Ready) {
            root._pendingCrossfade = false
            imageCrossfadeAnim.restart()
        }
    }

    NumberAnimation {
        id: imageCrossfadeAnim
        target: root
        property: "_crossfadeOpacity"
        from: 1.0
        to: 0.0
        duration: GlobalStates.screenLocked ? 240 : 170
        easing.type: Easing.OutCubic
        onFinished: root._outgoingImagePath = ""
    }

    // 0 = locked (wallpaper rests centered inside the shape), 1 = unlocked
    // (wallpaper fills the screen). This is the only animated driver: the
    // mappings below derive every size/opacity from it, so no secondary
    // animations fight and the transition cannot blink.
    property bool centeredAnimationReady: false
    property bool centeredAnimating: false
    property real centeredProgress: 1
    // The centered shape is actually shown on screen only while the
    // progress has not reached the desktop end (locked state + transitions).
    readonly property bool centeredShapeActive: root.centeredWallpaperEnabled
        && (root.centeredProgress < 1 || root.centeredAnimating)
    property bool _prewarmDone: false
    readonly property bool _prewarming: !root._prewarmDone
        && Config.ready
        && root.centeredWallpaperEnabled
        && root._useInvertedMatte
        && !root.centeredShapeActive
        && !GlobalStates.startupLockPending

    Timer {
        id: prewarmSafetyTimer
        interval: 1500
        running: root._prewarming
        repeat: false
        onTriggered: root._prewarmDone = true
    }

    Timer {
        id: prewarmSettleTimer
        interval: 50
        repeat: false
        onTriggered: root._prewarmDone = true
    }

    function targetProgress() {
        if (!root.centeredWallpaperConfigEnabled) return 1
        return GlobalStates.screenLocked ? 0 : (root.centeredOnlyWhenLocked ? 1 : 0)
    }

    function syncProgress() {
        root.setCenteredProgress(root.targetProgress())
    }

    function setCenteredProgress(value) {
        if (!root.centeredWallpaperEnabled || !Config.ready || !root.centeredAnimationReady || GlobalStates.startupLockPending) {
            centeredAnim.stop()
            root.centeredProgress = value
            if (Config.ready) root.centeredAnimationReady = true
            root.finishPendingDisable()
            return
        }
        if (centeredAnim.running && centeredAnim.to === value) return
        centeredAnim.stop()
        if (value === root.centeredProgress) {
            root.finishPendingDisable()
            return
        }
        centeredAnim.duration = value > root.centeredProgress ? 800 : 650
        centeredAnim.to = value
        centeredAnim.start()
    }

    function finishPendingDisable() {
        if (root.centeredWallpaperPendingDisable && root.centeredProgress === 1) {
            root.centeredWallpaperPendingDisable = false
            root.centeredWallpaperEnabled = false
        }
    }

    NumberAnimation {
        id: centeredAnim
        target: root
        property: "centeredProgress"
        easing.type: Easing.BezierSpline
        easing.bezierCurve: Appearance.animationCurves.expressiveDefaultSpatial
        onRunningChanged: {
            root.centeredAnimating = running
            if (!running) root.finishPendingDisable()
        }
    }

    // The full-screen wallpaper must stay rendered while it is visible
    // (fading in/out, desktop); only turn it off once fully transparent.
    readonly property bool centeredHidesFullWallpaper: root.centeredWallpaperEnabled
        && root.centeredFullWallpaperOpacity() <= 0

    property real centeredFade: 0.05
    readonly property real _shapeSize: root.centeredWallpaperEnabled
        ? (root.centeredWallpaperSize + root.centeredProgress * (root.centeredShapeMax - root.centeredWallpaperSize))
        : 1

    // Size of the centered shape: grows from centeredWallpaperSize to
    // centeredShapeMax as the progress goes 0 (locked) -> 1 (unlocked).
    function centeredShapeSize() {
        return root._shapeSize
    }
    function centeredImageScale() {
        if (!root.centeredWallpaperEnabled) return 1
        const minDim = Math.min(root.screen.width, root.screen.height)
        const size = root._shapeSize
        const overscan = size >= minDim ? 1
            : 1.08 - 0.08 * (size - root.centeredWallpaperSize) / Math.max(1, minDim - root.centeredWallpaperSize)
        return overscan * root.centeredShapeRenderSize
            / Math.max(size, minDim)
    }
    function centeredDirectImageScale() {
        if (!root.centeredWallpaperEnabled) return 1
        const minDim = Math.min(root.screen.width, root.screen.height)
        const size = root._shapeSize
        if (size >= minDim) return 1
        const overscan = 1.08 - 0.08 * (size - root.centeredWallpaperSize) / Math.max(1, minDim - root.centeredWallpaperSize)
        return overscan * (size / Math.max(1, minDim))
    }
    function centeredFullWallpaperOpacity() {
        if (!root.centeredWallpaperEnabled || root.transparentBg) return 1
        if (!root.wallpaperIsVideo && !root.collageMode) {
            return root.centeredProgress <= (1 - root.centeredFade) ? 0 : 1
        }
        return Math.max(0, Math.min(1,
            (root.centeredProgress - (1 - root.centeredFade)) / root.centeredFade))
    }
    function centeredBgOpacity() {
        if (!root.centeredWallpaperEnabled || root.transparentBg) return 0
        if (root.collageMode) return 0
        if (root.wallpaperIsVideo && !root.centeredOnlyWhenLocked && !root.centeredAnimating) return 0
        return Math.max(0, Math.min(1, (1 - root.centeredProgress) / root.centeredFade))
    }

    Component.onCompleted: {
        root._currentImagePath = root.shapeImagePath
        root.centeredProgress = root.targetProgress()
        root.centeredWallpaperEnabled = root.centeredWallpaperConfigEnabled
        root._liveRevealOpacity = root.liveVideoUnderlayReady ? 0.0 : 1.0
        root.syncProgress()
        if (Config.ready)
            root.centeredAnimationReady = true
    }

    Connections {
        target: Config
        function onReadyChanged() {
            if (!Config.ready) return
            root.syncProgress()
            root.centeredAnimationReady = true
        }
    }

    Connections {
        target: GlobalStates
        function onScreenLockedChanged() {
            root.syncProgress()
        }
    }

    // Fast native-resolution path: draw wallpaper directly at full screen resolution (no FBO downscaling),
    // masked by a once-baked inverted MaterialShape cutout plus 4 non-overlapping outer matte strips.
    Loader {
        id: directInvertedLoader
        anchors.fill: parent
        active: root.centeredWallpaperEnabled && root._useInvertedMatte
        sourceComponent: Item {
            anchors.fill: parent
            readonly property int imageStatus: directWallpaperImage.status

            Component.onCompleted: finishPrewarmIfReady()
            Connections {
                target: root
                function on_PrewarmingChanged() {
                    finishPrewarmIfReady()
                }
            }

            function finishPrewarmIfReady() {
                if (!root._prewarming) return
                if (!holeCutout._maskPainted) return
                if (directWallpaperImage.status === Image.Ready || directWallpaperImage.status === Image.Error) {
                    if (!prewarmSettleTimer.running) prewarmSettleTimer.start()
                }
            }

            Item {
                id: directWallpaperLayer
                anchors.fill: parent
                clip: true
                visible: (root._prewarming || root.centeredShapeActive) && root._useInvertedMatte
                    && (root._liveRevealOpacity > 0 || (root._outgoingImagePath !== "" && root._crossfadeOpacity > 0))
                    && (!root.wallpaperIsVideo || directWallpaperImage.status === Image.Ready || root._outgoingImagePath !== "")

                Image {
                    id: directWallpaperImage
                    anchors.fill: parent
                    source: (root._useInvertedMatte && (root._prewarming || root.centeredShapeActive || GlobalStates.screenLocked || !root.centeredOnlyWhenLocked)) ? root._currentImagePath : ""
                    opacity: root._prewarming && !root.centeredShapeActive ? 0.001 : root._liveRevealOpacity
                    visible: opacity > 0
                    fillMode: Image.PreserveAspectCrop
                    asynchronous: !(root.wallpaperIsVideo && (GlobalStates.screenLocked || root.centeredShapeActive || root._currentImagePath.includes("mpvpaper-freeze-")))
                    retainWhileLoading: true
                    cache: true
                    smooth: true
                    mipmap: false
                    antialiasing: true
                    sourceSize: Qt.size(Math.ceil(root.screen.width * root._dpr),
                        Math.ceil(root.screen.height * root._dpr))
                    scale: root.centeredDirectImageScale() * root._imageZoom
                    onStatusChanged: {
                        if (root._useInvertedMatte && root._pendingCrossfade && (status === Image.Ready || status === Image.Error)) {
                            root._pendingCrossfade = false
                            imageCrossfadeAnim.restart()
                        }
                        finishPrewarmIfReady()
                    }
                }

                Image {
                    id: directOutgoingImage
                    anchors.fill: parent
                    source: root._useInvertedMatte ? root._outgoingImagePath : ""
                    visible: root._useInvertedMatte && root._outgoingImagePath !== "" && root._crossfadeOpacity > 0
                    opacity: root._crossfadeOpacity
                    fillMode: Image.PreserveAspectCrop
                    asynchronous: true
                    cache: true
                    smooth: true
                    mipmap: false
                    antialiasing: true
                    sourceSize: Qt.size(Math.ceil(root.screen.width * root._dpr),
                        Math.ceil(root.screen.height * root._dpr))
                    scale: directWallpaperImage.scale
                }
            }

            Item {
                id: matteContainer
                anchors.fill: parent
                visible: (root._prewarming || (root.centeredShapeActive && opacity > 0 && holeCutout._maskPainted)) && root._useInvertedMatte
                opacity: root._prewarming && !root.centeredShapeActive ? 0.001 : root.centeredBgOpacity()
                layer.enabled: root.matteColor.a < 0.999

                readonly property real halfBox: Math.max(0, (root.centeredShapeSize() * root._holePad * root._shapeZoom) / 2 - 2)
                readonly property real leftEdge: Math.max(0, Math.min(root.width, root.width / 2 - halfBox))
                readonly property real rightEdge: Math.max(0, Math.min(root.width, root.width / 2 + halfBox))
                readonly property real topEdge: Math.max(0, Math.min(root.height, root.height / 2 - halfBox))
                readonly property real bottomEdge: Math.max(0, Math.min(root.height, root.height / 2 + halfBox))

                Rectangle {
                    x: 0; y: 0; width: parent.width; height: parent.topEdge
                    color: root.matteColor
                    visible: height > 0
                }
                Rectangle {
                    x: 0; y: parent.bottomEdge; width: parent.width; height: parent.height - parent.bottomEdge
                    color: root.matteColor
                    visible: height > 0
                }
                Rectangle {
                    x: 0; y: parent.topEdge; width: parent.leftEdge; height: parent.bottomEdge - parent.topEdge
                    color: root.matteColor
                    visible: width > 0 && height > 0
                }
                Rectangle {
                    x: parent.rightEdge; y: parent.topEdge; width: parent.width - parent.rightEdge; height: parent.bottomEdge - parent.topEdge
                    color: root.matteColor
                    visible: width > 0 && height > 0
                }

                Item {
                    id: holeCutout
                    property bool _maskPainted: false
                    anchors.centerIn: parent
                    width: root.centeredMaskRenderSize
                    height: root.centeredMaskRenderSize
                    transformOrigin: Item.Center
                    scale: (root.centeredShapeSize() * root._holePad / root.centeredMaskRenderSize) * root._shapeZoom

                    layer.enabled: true
                    layer.smooth: true
                    layer.textureSize: Qt.size(root.centeredMaskTexturePx, root.centeredMaskTexturePx)
                    layer.effect: OpacityMask {
                        invert: true
                        maskSource: Item {
                            width: root.centeredMaskRenderSize
                            height: root.centeredMaskRenderSize
                            MaterialShape {
                                anchors.centerIn: parent
                                width: Math.round(root.centeredMaskRenderSize / root._holePad)
                                height: width
                                shape: root.centeredWallpaperShape
                                renderStrategy: Canvas.Immediate
                                onPainted: {
                                    holeCutout._maskPainted = true
                                    finishPrewarmIfReady()
                                }
                            }
                        }
                    }

                    Rectangle {
                        anchors.fill: parent
                        color: root.matteColor
                    }
                }
            }
        }
    }

    MouseArea {
        id: directShapeInteractArea
        anchors.centerIn: parent
        z: 1
        width: Math.max(1, root.centeredShapeSize())
        height: width
        visible: root.centeredShapeActive && root._useInvertedMatte && !GlobalStates.screenLocked
        acceptedButtons: Qt.LeftButton
        onClicked: root.thump()
        onWheel: (wheel) => {
            if (!Config.options.background.centeredWallpaperShapeCycle) return
            if (directShapeCycleCooldown.running) return
            GlobalStates.cycleCenteredWallpaperShape(wheel.angleDelta.y > 0 ? 1 : -1)
            directShapeCycleCooldown.restart()
            wheel.accepted = true
        }
        Timer {
            id: directShapeCycleCooldown
            interval: 400
        }
    }

    // Fallback positive-mask path only for collage mode or always-centered shape over a live video wallpaper
    // (where the surrounding area must remain transparent).
    Loader {
        id: positiveMaskLoader
        anchors.fill: parent
        active: root.centeredWallpaperEnabled && !root._useInvertedMatte
        sourceComponent: Item {
            anchors.fill: parent
            readonly property int imageStatus: fallbackCenteredImage.status

            Item {
                id: centeredWallpaperShapeItem
                anchors.centerIn: parent
                width: root.centeredShapeRenderSize
                height: root.centeredShapeRenderSize
                transformOrigin: Item.Center
                visible: root.centeredShapeActive
                opacity: root.transparentBg
                    ? Math.max(0, Math.min(1, (0.98 - root.centeredProgress) / 0.18)) * root._liveRevealOpacity
                    : 1
                scale: (root.centeredShapeSize() / root.centeredShapeRenderSize) * root._shapeZoom

                layer.enabled: true
                layer.smooth: true
                layer.textureSize: Qt.size(root.centeredLayerTexturePx, root.centeredLayerTexturePx)
                layer.effect: OpacityMask {
                    maskSource: MaterialShape {
                        width: root.centeredMaskRenderSize
                        height: root.centeredMaskRenderSize
                        shape: root.centeredWallpaperShape
                    }
                }

                Rectangle {
                    anchors.fill: parent
                    color: (root.transparentBg || root.wallpaperIsVideo || root.collageMode) ? "transparent" : root.matteColor
                    visible: color.a > 0
                }

                Image {
                    id: fallbackCenteredImage
                    width: root.width
                    height: root.height
                    anchors.centerIn: parent
                    source: (!root.wallpaperIsVideo || root.centeredShapeActive || GlobalStates.screenLocked || !root.centeredOnlyWhenLocked) ? root._currentImagePath : ""
                    fillMode: Image.PreserveAspectCrop
                    asynchronous: !(root.wallpaperIsVideo && (GlobalStates.screenLocked || root.centeredShapeActive || root._currentImagePath.includes("mpvpaper-freeze-")))
                    retainWhileLoading: true
                    cache: true
                    smooth: true
                    mipmap: true
                    antialiasing: true
                    sourceSize: Qt.size(Math.ceil(root.screen.width * root._dpr),
                        Math.ceil(root.screen.height * root._dpr))
                    scale: root.centeredImageScale() * (1 / root._shapeZoom) * root._imageZoom
                    onStatusChanged: {
                        if (root._pendingCrossfade && (status === Image.Ready || status === Image.Error)) {
                            root._pendingCrossfade = false
                            imageCrossfadeAnim.restart()
                        }
                    }
                }

                Image {
                    width: root.width
                    height: root.height
                    anchors.centerIn: parent
                    source: root._outgoingImagePath
                    visible: root._outgoingImagePath !== "" && root._crossfadeOpacity > 0
                    opacity: root._crossfadeOpacity
                    fillMode: Image.PreserveAspectCrop
                    asynchronous: true
                    cache: true
                    smooth: true
                    mipmap: true
                    antialiasing: true
                    sourceSize: Qt.size(Math.ceil(root.screen.width * root._dpr),
                        Math.ceil(root.screen.height * root._dpr))
                    scale: fallbackCenteredImage.scale
                }

                MouseArea {
                    anchors.fill: parent
                    z: 1
                    acceptedButtons: Qt.LeftButton
                    onClicked: root.thump()
                    onWheel: (wheel) => {
                        if (!Config.options.background.centeredWallpaperShapeCycle) return
                        if (shapeCycleCooldown.running) return
                        GlobalStates.cycleCenteredWallpaperShape(wheel.angleDelta.y > 0 ? 1 : -1)
                        shapeCycleCooldown.restart()
                        wheel.accepted = true
                    }
                    Timer {
                        id: shapeCycleCooldown
                        interval: 400
                    }
                }
            }
        }
    }

    DropArea {
        id: shapeDropArea
        anchors.centerIn: parent
        width: Math.max(1, root.centeredShapeSize())
        height: width
        keys: ["text/uri-list"]
        enabled: root.collageMode && root.centeredShapeActive && !GlobalStates.screenLocked
        onEntered: drag => { drag.accepted = drag.hasUrls && drag.urls.length === 1 }
        onDropped: drop => {
            drop.accepted = Collage.dropShapeImage(drop.urls)
        }

        Loader {
            anchors.fill: parent
            active: shapeDropArea.containsDrag
            sourceComponent: MaterialShape {
                shape: root.centeredWallpaperShape
                color: CF.ColorUtils.transparentize(Appearance.colors.colPrimary, 0.55)

                MaterialSymbol {
                    anchors.centerIn: parent
                    text: "add_photo_alternate"
                    iconSize: 48
                    color: Appearance.colors.colOnPrimary
                }
            }
        }
    }
}
