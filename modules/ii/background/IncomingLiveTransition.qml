import QtQuick
import QtMultimedia

Item {
    id: root

    required property string videoPath
    property bool holdingForHandoff: false

    property string _readyPath: ""
    property string _currentSourceUrl: ""
    property bool _hasFirstFrame: false
    property bool playbackPaused: false
    property int _lastPosMs: 0
    property double _lastPosWallMs: 0

    readonly property bool ready: root.videoPath !== ""
        && root._readyPath === root.videoPath
        && (root._hasFirstFrame || (player.hasVideo && player.position > 0))
    readonly property real positionSec: player.position / 1000.0
    readonly property real durationSec: player.duration / 1000.0

    function accuratePositionMs() {
        const base = root._lastPosWallMs > 0 ? root._lastPosMs : player.position
        if (player.playbackState === MediaPlayer.PlayingState && root._lastPosWallMs > 0) {
            const elapsed = Math.max(0, Math.min(250, Date.now() - root._lastPosWallMs))
            const est = base + elapsed
            return (player.duration > 0 && est >= player.duration) ? (est % player.duration) : est
        }
        return base
    }

    signal positionUpdated(int positionMs)
    signal failed()

    function pausePlayback() {
        if (!root.playbackPaused) {
            root.playbackPaused = true
            player.pause()
        }
    }

    function _syncSource() {
        const targetUrl = root.videoPath !== "" ? ("file://" + root.videoPath) : ""
        if (root._currentSourceUrl === targetUrl) return
        root._readyPath = ""
        root._hasFirstFrame = false
        root.playbackPaused = false
        root._lastPosMs = 0
        root._lastPosWallMs = 0
        root._currentSourceUrl = targetUrl
        player.stop()
        player.source = targetUrl
        if (targetUrl !== "") {
            player.play()
        }
    }

    function _updateReady() {
        if (root.videoPath === "") {
            root._readyPath = ""
            return
        }
        const expected = "file://" + root.videoPath
        if (player.source.toString() === expected
            && (root._hasFirstFrame || (player.hasVideo && player.position > 0))) {
            root._readyPath = root.videoPath
        }
    }

    onVideoPathChanged: root._syncSource()
    Component.onCompleted: root._syncSource()

    Connections {
        target: (!root._hasFirstFrame && root.videoPath !== "") ? videoOut.videoSink : null
        function onVideoFrameChanged() {
            root._hasFirstFrame = true
            root._updateReady()
        }
    }

    MediaPlayer {
        id: player
        loops: MediaPlayer.Infinite
        videoOutput: videoOut
        autoPlay: true
        audioOutput: null
        onHasVideoChanged: root._updateReady()
        onPlaybackStateChanged: root._updateReady()
        onMediaStatusChanged: root._updateReady()
        onPositionChanged: (position) => {
            root._lastPosMs = position
            root._lastPosWallMs = Date.now()
            root._updateReady()
            if (root.ready) {
                root.positionUpdated(position)
            }
        }
        onErrorOccurred: (error, errorString) => {
            console.warn("[IncomingLiveTransition]", error, errorString)
            root._readyPath = ""
            root._hasFirstFrame = false
            root.failed()
        }
    }

    VideoOutput {
        id: videoOut
        anchors.fill: parent
        fillMode: VideoOutput.PreserveAspectCrop
    }

    Component.onDestruction: {
        root._readyPath = ""
        root._hasFirstFrame = false
        root.playbackPaused = false
        root._lastPosMs = 0
        root._lastPosWallMs = 0
        player.stop()
        player.source = ""
    }
}
