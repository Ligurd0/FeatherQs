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

    readonly property bool _isVideoWallpaper: /\.(mp4|webm|mkv|avi|mov)$/i.test(Config.options.background.wallpaperPath)
    readonly property bool _shouldLive: root.forceLive || Collage.enabled || root._isVideoWallpaper
    readonly property real oversample: blurRadius * 1.5

    function requestCapture() {
        if (!root._shouldLive && root.blurSource && root.visible && root.width > 0 && root.height > 0) {
            shaderSource.scheduleUpdate();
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
    }

    Connections {
        target: GlobalStates
        function onScreenLockedChanged() {
            settleCaptureTimer.restart();
        }
    }

    layer.enabled: true
    layer.effect: OpacityMask {
        maskSource: Rectangle {
            width: root.width; height: root.height
            radius: root.cardRadius
        }
    }

    FastBlur {
        id: blur
        x: -root.oversample
        y: -root.oversample
        width: root.width + root.oversample * 2
        height: root.height + root.oversample * 2
        radius: root.blurRadius
        visible: root.blurSource !== null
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

    Rectangle {
        anchors.fill: parent
        radius: root.cardRadius
        color: root.tint
        opacity: root.tintOpacity
    }
}
