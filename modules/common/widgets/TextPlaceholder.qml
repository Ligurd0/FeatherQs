import QtQuick
import qs.services
import qs.modules.common
import qs.modules.common.functions

Item {
    id: root

    property Text target: null
    property real placeholderWidth: 64
    property real barHeight: root.target
        ? Math.max(8, Math.round(root.target.font.pixelSize * 0.72))
        : root.placeholderHeight
    property real placeholderHeight: root.target
        ? Math.max(root.barHeight, root.target.implicitHeight)
        : 14
    property real radius: Math.min(root.barHeight / 2, 10)
    property color color: ColorUtils.applyAlpha(Appearance.colors.colOnPrimaryContainer, 0.26)
    property bool animated: true
    property real revealDistanceY: 6
    property int revealDuration: 220
    property bool _translateAttached: false

    readonly property bool _sleeping: (SleepTransition.isDimmed ?? false) || (SleepTransition.awaitingResume ?? false)

    implicitWidth: root.placeholderWidth
    implicitHeight: root.placeholderHeight

    Translate {
        id: revealTranslate
        y: 0
    }

    ParallelAnimation {
        id: revealAnim
        NumberAnimation {
            target: root.target
            property: "opacity"
            from: 0
            to: 1
            duration: root.revealDuration
            easing.type: Easing.OutCubic
        }
        NumberAnimation {
            target: revealTranslate
            property: "y"
            from: root.revealDistanceY
            to: 0
            duration: root.revealDuration
            easing.type: Easing.OutCubic
        }
    }

    Connections {
        target: root.target
        function onVisibleChanged() {
            if (!root.target) return;
            revealAnim.stop();
            if (root.target.visible) {
                if (root._sleeping) {
                    root.target.opacity = 1;
                    revealTranslate.y = 0;
                    return;
                }
                if (!root._translateAttached && root.target.transform.length === 0) {
                    root.target.transform = [revealTranslate];
                    root._translateAttached = true;
                }
                root.target.opacity = 0;
                revealTranslate.y = root.revealDistanceY;
                revealAnim.start();
            } else {
                root.target.opacity = 1;
                revealTranslate.y = 0;
            }
        }
    }

    Component.onDestruction: {
        if (root._translateAttached && root.target) {
            root.target.transform = [];
        }
    }

    Rectangle {
        id: bar
        anchors.verticalCenter: parent.verticalCenter
        anchors.left: parent.left
        width: parent.width
        height: root.target ? Math.min(parent.height, root.barHeight) : parent.height
        radius: root.radius
        color: root.color

        onVisibleChanged: {
            if (bar.visible) bar.opacity = 1.0;
        }

        SequentialAnimation on opacity {
            running: root.visible && root.animated && !root._sleeping
            loops: Animation.Infinite
            NumberAnimation {
                from: 1.0
                to: 0.45
                duration: 850
                easing.type: Easing.InOutSine
            }
            NumberAnimation {
                from: 0.45
                to: 1.0
                duration: 850
                easing.type: Easing.InOutSine
            }
        }
    }
}
