pragma ComponentBehavior: Bound
import QtQuick

/**
 * Pure QtQuick Material 3 Expressive straight seek slider (0 Canvas/CPU repaints).
 * Matches Mornye's desktop seek bar: thin rounded active/inactive tracks, vertical
 * pill thumb with clean 3px gap on both sides, and 3px end stop dot.
 */
Item {
    id: root

    property real value: 0
    property bool canSeek: true
    property color primaryColor: "#ffffff"
    property color trackColor: Qt.rgba(1, 1, 1, 0.22)

    readonly property bool scrubbing: dragArea.pressed
    property real previewValue: 0
    readonly property real effectiveValue: {
        const raw = root.scrubbing ? root.previewValue : root.value
        if (isNaN(raw) || !isFinite(raw)) return 0
        return Math.max(0, Math.min(1, raw))
    }

    signal seekCommitted(real normalizedValue)

    implicitHeight: 22

    readonly property real padX: 2
    readonly property real trackH: 4
    readonly property real thumbGap: 3.5
    readonly property real thumbWidth: root.scrubbing ? 2.5 : 4
    readonly property real thumbHeight: dragArea.containsMouse || root.scrubbing ? 20 : 16
    readonly property real usableWidth: Math.max(0, root.width - root.padX * 2)
    readonly property real thumbCenterX: root.padX + root.usableWidth * root.effectiveValue
    readonly property real thumbLeft: root.thumbCenterX - root.thumbWidth / 2
    readonly property real thumbRight: root.thumbCenterX + root.thumbWidth / 2

    // Active left track
    Rectangle {
        id: activeTrack
        x: root.padX
        anchors.verticalCenter: parent.verticalCenter
        height: root.trackH
        radius: height / 2
        width: Math.max(0, root.thumbLeft - root.thumbGap - root.padX)
        visible: width > 0.5
        color: root.primaryColor
    }

    // Inactive right track
    Rectangle {
        id: inactiveTrack
        x: root.thumbRight + root.thumbGap
        anchors.verticalCenter: parent.verticalCenter
        height: root.trackH
        radius: height / 2
        width: Math.max(0, (root.width - root.padX) - x)
        visible: width > 0.5
        color: root.trackColor
    }

    // End stop indicator dot
    Rectangle {
        anchors.verticalCenter: parent.verticalCenter
        anchors.right: parent.right
        anchors.rightMargin: root.padX + 0.5
        width: 3
        height: 3
        radius: 1.5
        visible: root.effectiveValue < 0.985
        color: root.primaryColor
        opacity: 0.72
    }

    // Vertical pill thumb
    Rectangle {
        id: thumb
        x: root.thumbLeft
        anchors.verticalCenter: parent.verticalCenter
        width: root.thumbWidth
        height: root.thumbHeight
        radius: width / 2
        color: root.primaryColor

        Behavior on width {
            NumberAnimation { duration: 140; easing.type: Easing.OutCubic }
        }
        Behavior on height {
            NumberAnimation { duration: 160; easing.type: Easing.OutCubic }
        }
    }

    MouseArea {
        id: dragArea
        anchors.fill: parent
        enabled: root.canSeek
        hoverEnabled: true
        cursorShape: root.canSeek ? (pressed ? Qt.ClosedHandCursor : Qt.PointingHandCursor) : Qt.ArrowCursor
        preventStealing: true

        function updateFromX(px) {
            if (root.usableWidth <= 0) return 0
            return Math.max(0, Math.min(1, (px - root.padX) / root.usableWidth))
        }

        onPressed: mouse => {
            root.previewValue = updateFromX(mouse.x)
        }
        onPositionChanged: mouse => {
            if (!pressed) return
            root.previewValue = updateFromX(mouse.x)
        }
        onReleased: mouse => {
            const finalVal = updateFromX(mouse.x)
            root.previewValue = finalVal
            root.seekCommitted(finalVal)
        }
        onCanceled: {
            root.previewValue = root.value
        }
    }
}
