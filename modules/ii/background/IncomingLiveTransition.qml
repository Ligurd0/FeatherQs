import QtQuick
import QtMultimedia

Item {
    id: root

    required property string videoPath
    property bool holdingForHandoff: false

    readonly property bool ready: player.hasVideo
        && (player.position > 0 || player.playbackState === MediaPlayer.PlayingState)
    readonly property real positionSec: player.position / 1000.0
    readonly property real durationSec: player.duration / 1000.0

    signal positionUpdated(int positionMs)
    signal failed()

    MediaPlayer {
        id: player
        source: root.videoPath !== "" ? ("file://" + root.videoPath) : ""
        loops: MediaPlayer.Infinite
        videoOutput: videoOut
        autoPlay: true
        audioOutput: null
        onPositionChanged: (position) => root.positionUpdated(position)
        onErrorOccurred: (error, errorString) => {
            console.warn("[IncomingLiveTransition]", error, errorString)
            root.failed()
        }
    }

    VideoOutput {
        id: videoOut
        anchors.fill: parent
        fillMode: VideoOutput.PreserveAspectCrop
    }

    Component.onDestruction: {
        player.stop()
        player.source = ""
    }
}
