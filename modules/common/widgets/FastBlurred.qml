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
    property bool forceLive: false

    readonly property bool _isVideoWallpaper: Images.isValidLiveByName(Config.options.background.wallpaperPath)
    readonly property bool _shouldLive: root.forceLive || Collage.enabled
    readonly property bool _usePreblurred: Boolean(root.blurSource?.isPreblurred) && !root._shouldLive && root.blurRadius > 0
    readonly property real oversample: blurRadius * 1.5

    clip: root.cardRadius <= 0

    function requestCapture() {
        if (!root._usePreblurred && !root._shouldLive && root.blurSource && root.visible && root.width > 0 && root.height > 0 && fallbackLoader.item) {
            fallbackLoader.item.scheduleCapture();
        }
    }

    Timer {
        id: settleCaptureTimer
        interval: 150
        repeat: false
        onTriggered: root.requestCapture()
    }

    Component.onCompleted: {
        root.requestCapture();
        settleCaptureTimer.restart();
    }
    onTrackXChanged: root.requestCapture()
    onTrackYChanged: root.requestCapture()
    onWidthChanged: root.requestCapture()
    onHeightChanged: root.requestCapture()
    onBlurRadiusChanged: root.requestCapture()
    onBlurSourceChanged: {
        root.requestCapture();
        settleCaptureTimer.restart();
    }
    onVisibleChanged: {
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

    layer.enabled: root.cardRadius > 0
    layer.effect: OpacityMask {
        maskSource: Rectangle {
            width: root.width; height: root.height
            radius: root.cardRadius
        }
    }

    // Fast path: share a single pre-baked blurred backdrop texture across all widgets (0 FastBlur/FBO passes).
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
        sourceSize: Qt.size(1280, 800)
        cache: true
        asynchronous: true
        smooth: true
    }

    // Fallback path: live FastBlur + ShaderEffectSource (for DashboardCard, Collage, glass, or cold cache miss).
    Loader {
        id: fallbackLoader
        anchors.fill: parent
        active: !root._usePreblurred && root.blurSource !== null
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
