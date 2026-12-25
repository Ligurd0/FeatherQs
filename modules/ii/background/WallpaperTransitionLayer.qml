pragma ComponentBehavior: Bound

import QtQuick

Item {
    id: layerRoot

    required property int layerId
    required property string effectivePath
    required property string displayPath
    required property bool isLive
    required property string shaderName
    required property size sourceSize
    required property var transparentSource

    property bool wantsLiveVideo: false
    property bool pinned: false
    property bool isHandoffLayer: false
    property real progress: 0.0
    property bool started: false
    property bool completed: false
    property bool _animDone: false
    property bool _liveFallbackElapsed: false
    property bool _lockedLiveForShader: false
    property double _createdAtMs: Date.now()
    property int liveReadyMs: -1

    readonly property bool useSimpleFadeFastPath: layerRoot.shaderName === "transition" && !layerRoot.wantsLiveVideo
    readonly property bool livePlayerActive: livePlayerLoader.active
    readonly property bool livePaused: livePlayerLoader.item !== null && livePlayerLoader.item.playbackPaused
    readonly property bool liveDecodingActive: layerRoot.livePlayerActive && !layerRoot.livePaused
    readonly property bool liveReady: livePlayerLoader.item !== null && livePlayerLoader.item.ready
    readonly property real livePositionSec: livePlayerLoader.item ? livePlayerLoader.item.positionSec : -1
    readonly property real liveDurationSec: livePlayerLoader.item ? livePlayerLoader.item.durationSec : -1
    function accurateLivePositionMs() {
        return livePlayerLoader.item ? livePlayerLoader.item.accuratePositionMs() : -1
    }
    readonly property bool usesLiveTexture: layerRoot.wantsLiveVideo
        && layerRoot.liveReady
        && livePlayerLoader.item !== null
    readonly property bool needsShaderTime: layerRoot.shaderName === "glitch"

    signal animationStarted(int layerId, bool usedLiveVideo)
    signal animationFinished(int layerId)
    signal loadFailed(int layerId)
    signal livePositionUpdated(int layerId, int positionMs)
    signal fadeOutFinished(int layerId)

    anchors.fill: parent
    z: (layerRoot.pinned || layerRoot.isHandoffLayer) ? 0 : layerRoot.layerId
    visible: (layerRoot.started || layerRoot.pinned || layerRoot.isHandoffLayer)
        && !layerRoot.completed
        && opacity > 0

    function startIfReady() {
        if (layerRoot.started || layerRoot.completed || layerRoot.pinned) return
        if (layerRoot.wantsLiveVideo) {
            if (layerRoot.usesLiveTexture) {
                if (layerRoot.liveReadyMs < 0) {
                    layerRoot.liveReadyMs = Math.max(0, Math.round(Date.now() - layerRoot._createdAtMs))
                }
            } else if (!layerRoot._liveFallbackElapsed) {
                // Wait briefly for live video frame 0 so the transition begins moving immediately.
                return
            } else if (layerImage.status !== Image.Ready) {
                return
            }
        } else if (layerImage.status !== Image.Ready) {
            return
        }

        loadTimeout.stop()
        liveReadyFallbackTimer.stop()
        layerRoot._lockedLiveForShader = layerRoot.usesLiveTexture
        layerRoot.started = true
        if (!layerRoot.useSimpleFadeFastPath && layerImage.status === Image.Ready) {
            toTexture.scheduleUpdate()
        }
        layerRoot.animationStarted(layerRoot.layerId, layerRoot.usesLiveTexture)
        progressAnim.restart()
    }

    function pinAsBase() {
        loadTimeout.stop()
        liveReadyFallbackTimer.stop()
        progressAnim.stop()
        handoffFadeAnim.stop()
        layerRoot.opacity = 1.0
        layerRoot.isHandoffLayer = false
        layerRoot.pinned = true
        layerRoot.started = true
        layerRoot.progress = 1.0
    }

    function pinForHandoff() {
        loadTimeout.stop()
        liveReadyFallbackTimer.stop()
        progressAnim.stop()
        handoffFadeAnim.stop()
        layerRoot.opacity = 1.0
        layerRoot.pinned = true
        layerRoot.isHandoffLayer = true
        layerRoot.started = true
        layerRoot.progress = 1.0
    }

    function fadeOutAndDestroy() {
        loadTimeout.stop()
        liveReadyFallbackTimer.stop()
        progressAnim.stop()
        layerRoot.isHandoffLayer = false
        layerRoot.pinned = true
        handoffFadeAnim.restart()
    }

    function pauseLivePlayer() {
        if (livePlayerLoader.item && !livePlayerLoader.item.playbackPaused) {
            if (!layerRoot.pinned && !layerRoot.isHandoffLayer) {
                liveTexture.scheduleUpdate()
            }
            livePlayerLoader.item.pausePlayback()
        }
    }

    function stopLivePlayer() {
        if (layerRoot.started && layerRoot._lockedLiveForShader) {
            layerRoot.pauseLivePlayer()
            return
        }
        layerRoot.wantsLiveVideo = false
        if (!layerRoot.started && !layerRoot.completed && layerImage.status === Image.Ready) {
            layerRoot.startIfReady()
        }
    }

    function cancel() {
        loadTimeout.stop()
        liveReadyFallbackTimer.stop()
        progressAnim.stop()
        handoffFadeAnim.stop()
        layerRoot.pinned = false
        layerRoot.isHandoffLayer = false
        layerRoot.completed = true
    }

    onUsesLiveTextureChanged: {
        if (layerRoot.usesLiveTexture && !layerRoot.started) {
            layerRoot.startIfReady()
        }
    }

    Component.onCompleted: {
        layerRoot.startIfReady()
    }

    Loader {
        id: livePlayerLoader
        anchors.fill: parent
        active: layerRoot.wantsLiveVideo && !layerRoot.completed
        sourceComponent: IncomingLiveTransition {
            videoPath: layerRoot.effectivePath
            holdingForHandoff: layerRoot.isHandoffLayer
            onPositionUpdated: (posMs) => {
                if (layerRoot.isHandoffLayer) {
                    layerRoot.livePositionUpdated(layerRoot.layerId, posMs)
                }
            }
            onFailed: () => {
                layerRoot.wantsLiveVideo = false
                if (!layerRoot.started && layerImage.status === Image.Ready) {
                    layerRoot.startIfReady()
                }
            }
        }
    }

    ShaderEffectSource {
        id: liveTexture
        sourceItem: (livePlayerLoader.item && !layerRoot.pinned && !layerRoot.isHandoffLayer)
            ? livePlayerLoader.item
            : null
        textureSize: Qt.size(Math.max(1, Math.round(layerRoot.width)), Math.max(1, Math.round(layerRoot.height)))
        hideSource: !layerRoot.pinned && !layerRoot.isHandoffLayer
        live: layerRoot.started
            && !layerRoot.pinned
            && !layerRoot.isHandoffLayer
            && !layerRoot.completed
            && layerRoot._lockedLiveForShader
            && !layerRoot.livePaused
        smooth: true
    }

    Image {
        id: layerImage
        anchors.fill: parent
        clip: true
        fillMode: Image.PreserveAspectCrop
        // Lazy-load the static JPEG fallback ONLY if this is not a live video layer or live fell back.
        source: (!layerRoot.wantsLiveVideo || layerRoot._liveFallbackElapsed) ? layerRoot.displayPath : ""
        sourceSize: layerRoot.sourceSize
        asynchronous: true
        cache: !layerRoot.displayPath.includes("mpvpaper-freeze-")
        mipmap: false
        smooth: true
        opacity: layerRoot.useSimpleFadeFastPath ? layerRoot.progress : 1.0
        visible: layerRoot.useSimpleFadeFastPath
            ? layerRoot.started
            : (toTexture.sourceItem === layerImage)

        onStatusChanged: {
            if (status === Image.Ready) {
                if (!layerRoot.started) {
                    layerRoot.startIfReady()
                } else if (!layerRoot.useSimpleFadeFastPath && !layerRoot.pinned) {
                    toTexture.scheduleUpdate()
                }
            } else if (status === Image.Error && !layerRoot.usesLiveTexture && !layerRoot.completed && !layerRoot.pinned) {
                loadTimeout.stop()
                liveReadyFallbackTimer.stop()
                layerRoot.completed = true
                layerRoot.loadFailed(layerRoot.layerId)
            }
        }
    }

    ShaderEffectSource {
        id: toTexture
        sourceItem: (!layerRoot.useSimpleFadeFastPath
            && !layerRoot.pinned
            && !layerRoot.isHandoffLayer
            && layerImage.source.toString() !== "")
            ? layerImage
            : null
        textureSize: !layerRoot.isLive
            ? Qt.size(Math.max(1, Math.round(layerRoot.width)), Math.max(1, Math.round(layerRoot.height)))
            : Qt.size(0, 0)
        hideSource: true
        live: false
        smooth: true
        onSourceItemChanged: if (sourceItem) scheduleUpdate()
    }

    Loader {
        id: shaderLoader
        anchors.fill: parent
        active: !layerRoot.useSimpleFadeFastPath
            && layerRoot.started
            && !layerRoot.pinned
            && !layerRoot.isHandoffLayer
            && !layerRoot.completed
        sourceComponent: ShaderEffect {
            anchors.fill: parent

            property var fromImage: layerRoot.transparentSource
            property var toImage: layerRoot._lockedLiveForShader ? liveTexture : toTexture
            property var source1: layerRoot.transparentSource
            property var source2: layerRoot._lockedLiveForShader ? liveTexture : toTexture
            property real time: layerRoot.needsShaderTime ? layerRoot.progress : 0.0
            property real progress: layerRoot.progress
            property real aspectX: width / Math.max(1, height)
            property real aspectY: 1.0
            property vector2d aspectRatio: Qt.vector2d(aspectX, aspectY)
            property vector2d origin: Qt.vector2d(0.5, 0.5)

            fragmentShader: Qt.resolvedUrl(`shaders/${layerRoot.shaderName}.frag.qsb`)
        }
    }

    NumberAnimation {
        id: progressAnim
        target: layerRoot
        property: "progress"
        from: 0.0
        to: 1.0
        duration: 1000
        easing.type: Easing.InOutQuad
        onFinished: {
            if (!layerRoot.completed && !layerRoot._animDone && !layerRoot.pinned) {
                layerRoot._animDone = true
                layerRoot.animationFinished(layerRoot.layerId)
            }
        }
    }

    NumberAnimation {
        id: handoffFadeAnim
        target: layerRoot
        property: "opacity"
        to: 0.0
        duration: 110
        easing.type: Easing.OutCubic
        onFinished: {
            layerRoot.completed = true
            layerRoot.fadeOutFinished(layerRoot.layerId)
            layerRoot.destroy()
        }
    }

    Timer {
        id: liveReadyFallbackTimer
        interval: 1200
        repeat: false
        running: layerRoot.wantsLiveVideo && !layerRoot.started && !layerRoot.completed && !layerRoot.pinned
        onTriggered: {
            layerRoot._liveFallbackElapsed = true
            layerRoot.startIfReady()
        }
    }

    Timer {
        id: loadTimeout
        interval: 4000
        repeat: false
        running: !layerRoot.started && !layerRoot.completed && !layerRoot.pinned
        onTriggered: {
            if (!layerRoot.started && !layerRoot.completed && !layerRoot.pinned) {
                layerRoot.completed = true
                layerRoot.loadFailed(layerRoot.layerId)
            }
        }
    }
}
