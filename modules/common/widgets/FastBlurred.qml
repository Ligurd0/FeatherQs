import QtQuick
import Qt5Compat.GraphicalEffects
import qs
import qs.services
import qs.modules.common

Item {
    id: root
    required property Item blurSource
    property real cardRadius: 30
    property color tint: "white"
    property real tintOpacity: 0.15
    property real blurRadius: Config.options.background.widgets.blurRadius ?? 32
    property real trackX: 0
    property real trackY: 0
    property real trackScale: 1
    property bool forceLive: false
    property bool registerNativeRegion: true
    property int _nativeRegionId: -1
    property var _registeredSource: null

    readonly property bool _isVideoWallpaper: Images.isValidLiveByName(Config.options.background.wallpaperPath)
    readonly property bool _shouldLive: root.forceLive || Collage.enabled
    readonly property bool _useNativeLiveBlur: Boolean(root.blurSource?.isNativeLiveBlur) && !Collage.enabled && root.blurRadius > 0
    readonly property bool _usePreblurred: !root._useNativeLiveBlur && Boolean(root.blurSource?.isPreblurred) && !root._shouldLive && root.blurRadius > 0
    readonly property bool _wantTransitionOverlay: Boolean(root.blurSource?.transitionBlurShown)
        && root.blurRadius > 0
        && !Collage.enabled
        && root.width > 0 && root.height > 0
    property real _transitionOverlayOpacity: root._wantTransitionOverlay ? 1.0 : 0.0
    Behavior on _transitionOverlayOpacity {
        NumberAnimation { duration: 220; easing.type: Easing.OutCubic }
    }
    readonly property bool _transitionOverlayActive: root._wantTransitionOverlay || root._transitionOverlayOpacity > 0.001
    property url _prevPreblurUrl: ""
    property url _lastReadyPreblurUrl: ""
    readonly property real oversample: blurRadius * 1.5

    clip: root.cardRadius <= 0

    function _clearNativeRegion() {
        if (root._registeredSource && root._nativeRegionId > 0 && typeof root._registeredSource.removeRegion === "function") {
            root._registeredSource.removeRegion(root._nativeRegionId);
        }
        root._registeredSource = null;
    }

    function _syncNativeRegion() {
        if (!root._useNativeLiveBlur || !root.registerNativeRegion || !root.visible || root.width <= 0 || root.height <= 0 || !root.blurSource) {
            root._clearNativeRegion();
            return;
        }
        if (root._registeredSource !== root.blurSource) {
            root._clearNativeRegion();
            if (typeof root.blurSource.allocateRegionId === "function") {
                root._nativeRegionId = root.blurSource.allocateRegionId();
                root._registeredSource = root.blurSource;
            }
        }
        if (!root._registeredSource || root._nativeRegionId <= 0) return;
        const p0 = root.mapToItem(root.blurSource, 0, 0);
        const p1 = root.mapToItem(root.blurSource, root.width, root.height);
        root._registeredSource.updateRegion(root._nativeRegionId, p0.x, p0.y, p1.x - p0.x, p1.y - p0.y, root.cardRadius, "rect", null);
    }

    function requestCapture() {
        if (!root._useNativeLiveBlur && !root._usePreblurred && !root._shouldLive && root.blurSource && root.visible && root.width > 0 && root.height > 0 && fallbackLoader.item) {
            fallbackLoader.item.scheduleCapture();
        }
    }

    Timer {
        id: settleCaptureTimer
        interval: 150
        repeat: false
        onTriggered: {
            root.requestCapture();
            root._syncNativeRegion();
        }
    }

    Component.onCompleted: {
        root.requestCapture();
        root._syncNativeRegion();
        Qt.callLater(() => { if (root) root._syncNativeRegion(); });
        settleCaptureTimer.restart();
    }
    Component.onDestruction: root._clearNativeRegion()
    onTrackXChanged: { root.requestCapture(); root._syncNativeRegion(); }
    onTrackYChanged: { root.requestCapture(); root._syncNativeRegion(); }
    onTrackScaleChanged: root._syncNativeRegion()
    onXChanged: root._syncNativeRegion()
    onYChanged: root._syncNativeRegion()
    onWidthChanged: { root.requestCapture(); root._syncNativeRegion(); }
    onHeightChanged: { root.requestCapture(); root._syncNativeRegion(); }
    onCardRadiusChanged: root._syncNativeRegion()
    onBlurRadiusChanged: Qt.callLater(() => { if (root) root.requestCapture(); })
    onRegisterNativeRegionChanged: root._syncNativeRegion()
    on_UseNativeLiveBlurChanged: root._syncNativeRegion()
    onBlurSourceChanged: {
        root.requestCapture();
        root._syncNativeRegion();
        settleCaptureTimer.restart();
    }
    onVisibleChanged: {
        root._syncNativeRegion();
        if (root.visible) {
            root.requestCapture();
            settleCaptureTimer.restart();
        }
    }
    on_ShouldLiveChanged: {
        if (!root._shouldLive) {
            root.requestCapture();
            settleCaptureTimer.restart();
        }
    }

    Connections {
        target: root.blurSource
        ignoreUnknownSignals: true
        function onSourceChanged() {
            root.requestCapture();
            settleCaptureTimer.restart();
        }
        function onStatusChanged() {
            root.requestCapture();
            settleCaptureTimer.restart();
        }
        function onVisibleChanged() {
            root.requestCapture();
            settleCaptureTimer.restart();
        }
        function onWidthChanged() {
            root.requestCapture();
            settleCaptureTimer.restart();
        }
        function onHeightChanged() {
            root.requestCapture();
            settleCaptureTimer.restart();
        }
    }

    Connections {
        target: Config.options.background
        function onWallpaperPathChanged() {
            settleCaptureTimer.restart();
        }
        function onThumbnailPathChanged() {
            settleCaptureTimer.restart();
        }
    }

    Connections {
        target: LiveWallpaper
        function onEffectiveBackdropPathChanged() {
            settleCaptureTimer.restart();
        }
    }

    Connections {
        target: GlobalStates
        function onScreenLockedChanged() {
            settleCaptureTimer.restart();
        }
    }

    on_UsePreblurredChanged: {
        if (!root._usePreblurred) {
            preblurFadeAnim.stop();
            preblurredImg.opacity = 1.0;
            prevPreblurredImg.opacity = 0.0;
            root._prevPreblurUrl = "";
        }
    }

    layer.enabled: (!root._useNativeLiveBlur || root._transitionOverlayActive) && root.cardRadius > 0
    layer.effect: OpacityMask {
        maskSource: Rectangle {
            width: root.width; height: root.height
            radius: root.cardRadius
        }
    }

    // Fast path: share a single pre-baked blurred backdrop texture across all widgets with smooth crossfade.
    Image {
        id: prevPreblurredImg
        visible: root._usePreblurred && opacity > 0 && source.toString() !== ""
        x: preblurredImg.x
        y: preblurredImg.y
        width: preblurredImg.width
        height: preblurredImg.height
        fillMode: Image.PreserveAspectCrop
        source: root._prevPreblurUrl
        cache: true
        asynchronous: true
        smooth: true
        opacity: 0.0
    }

    Image {
        id: preblurredImg
        visible: root._usePreblurred
        readonly property point originOffset: {
            var _fx = root.trackX;
            var _fy = root.trackY;
            var _rx = root.x;
            var _ry = root.y;
            var _rw = root.width;
            var _rh = root.height;
            var _rv = root.visible;
            if (!root._usePreblurred || !root.blurSource) return Qt.point(0, 0);
            var _bw = root.blurSource.width;
            var _bh = root.blurSource.height;
            return root.mapToItem(root.blurSource, 0, 0);
        }
        x: -originOffset.x
        y: -originOffset.y
        width: root.blurSource ? root.blurSource.width : 0
        height: root.blurSource ? root.blurSource.height : 0
        fillMode: Image.PreserveAspectCrop
        source: root._usePreblurred && root.blurSource ? (root.blurSource.source ?? "") : ""
        retainWhileLoading: true
        cache: true
        asynchronous: true
        smooth: true
        opacity: 1.0

        onSourceChanged: {
            const nextStr = source.toString();
            const prevStr = root._lastReadyPreblurUrl.toString();
            if (root._usePreblurred && prevStr !== "" && nextStr !== "" && prevStr !== nextStr) {
                preblurFadeAnim.stop();
                root._prevPreblurUrl = root._lastReadyPreblurUrl;
                prevPreblurredImg.opacity = 1.0;
                opacity = 0.0;
                if (status === Image.Ready) {
                    root._lastReadyPreblurUrl = source;
                    preblurFadeAnim.restart();
                }
            }
        }
        onStatusChanged: {
            if (status === Image.Ready) {
                root._lastReadyPreblurUrl = source;
                if (root._usePreblurred && opacity < 1.0) {
                    preblurFadeAnim.restart();
                }
            }
        }
    }

    NumberAnimation {
        id: preblurFadeAnim
        target: preblurredImg
        property: "opacity"
        from: 0.0
        to: 1.0
        duration: 220
        easing.type: Easing.OutCubic
        onFinished: {
            prevPreblurredImg.opacity = 0.0;
            root._prevPreblurUrl = "";
        }
    }

    // Fallback path: live FastBlur + ShaderEffectSource (for DashboardCard, Collage, glass, or cold cache miss).
    Loader {
        id: fallbackLoader
        anchors.fill: parent
        active: !root._useNativeLiveBlur && !root._usePreblurred && root.blurSource !== null
        sourceComponent: Item {
            anchors.fill: parent

            function scheduleCapture() {
                if (!root._shouldLive) {
                    shaderSource.scheduleUpdate();
                }
            }

            FastBlur {
                id: blur
                x: -root.oversample
                y: -root.oversample
                width: root.width + root.oversample * 2
                height: root.height + root.oversample * 2
                radius: root.blurRadius
                source: root.blurSource ? shaderSource : null

                ShaderEffectSource {
                    id: shaderSource
                    sourceItem: root.blurSource
                    sourceRect: {
                        var _fx = root.trackX
                        var _fy = root.trackY
                        if (!root.blurSource) return Qt.rect(0, 0, 0, 0)
                        var pt = root.mapToItem(root.blurSource, -root.oversample, -root.oversample)
                        return Qt.rect(pt.x, pt.y, blur.width, blur.height)
                    }
                    hideSource: false
                    live: root._shouldLive
                    textureSize: root.blurRadius >= 16
                        ? Qt.size(Math.max(1, Math.ceil(blur.width * 0.5)), Math.max(1, Math.ceil(blur.height * 0.5)))
                        : Qt.size(0, 0)

                    function _queueCapture() {
                        if (!root._shouldLive && sourceItem) {
                            Qt.callLater(() => {
                                if (shaderSource && shaderSource.sourceItem) {
                                    shaderSource.scheduleUpdate();
                                }
                            });
                        }
                    }

                    Component.onCompleted: _queueCapture()
                    onSourceItemChanged: _queueCapture()
                    onSourceRectChanged: _queueCapture()
                    onTextureSizeChanged: _queueCapture()
                }
            }
        }
    }

    // Lightweight smooth transition blur overlay (shares one 400x250 texture, 0 FastBlur per widget, unloaded after fade-out).
    Loader {
        id: transitionOverlayLoader
        anchors.fill: parent
        active: root._transitionOverlayActive && Boolean(root.blurSource?.transitionBlur?.textureItem)
        sourceComponent: ShaderEffectSource {
            id: transTex
            anchors.fill: parent
            opacity: root._transitionOverlayOpacity
            sourceItem: root.blurSource?.transitionBlur?.textureItem ?? null
            live: false
            smooth: true
            sourceRect: {
                var _fx = root.trackX;
                var _fy = root.trackY;
                var _rx = root.x;
                var _ry = root.y;
                var _rw = root.width;
                var _rh = root.height;
                const tb = root.blurSource?.transitionBlur;
                if (!tb || !root.blurSource) return Qt.rect(0, 0, 0, 0);
                const pt = root.mapToItem(root.blurSource, 0, 0);
                const sx = tb.width / tb.screenW;
                const sy = tb.height / tb.screenH;
                return Qt.rect(pt.x * sx, pt.y * sy, root.width * sx, root.height * sy);
            }

            function _capture() {
                if (sourceItem && sourceRect.width > 0 && sourceRect.height > 0) {
                    Qt.callLater(() => {
                        if (transTex && transTex.sourceItem) transTex.scheduleUpdate();
                    });
                }
            }

            Component.onCompleted: _capture()
            onSourceItemChanged: _capture()
            onSourceRectChanged: _capture()

            Connections {
                target: root.blurSource?.transitionBlur ?? null
                function onRevisionChanged() {
                    transTex._capture();
                }
            }
        }
    }

    Rectangle {
        anchors.fill: parent
        radius: root.cardRadius
        color: root.tint
        opacity: root.tintOpacity
    }
}
