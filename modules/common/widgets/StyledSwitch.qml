import qs.modules.common
import QtQuick
import QtQuick.Controls

Switch {
    id: root
    property real scale: 0.75
    property bool _ready: false
    implicitHeight: 30 * root.scale
    implicitWidth: 52 * root.scale

    Component.onCompleted: Qt.callLater(() => { if (root) root._ready = true; })

    property color activeColor: Appearance?.colors.colPrimaryContainer ?? "#cbc4cb"
    property color inactiveColor: Appearance?.m3colors.m3surfaceBright ?? "#3a3939"

    PointingHandInteraction {}

    background: Rectangle {
        width: parent.width
        height: parent.height
        radius: Appearance?.rounding.full ?? 9999
        color: root.checked ? root.activeColor : root.inactiveColor

        Rectangle {
            anchors.fill: parent
            radius: parent.radius
            color: "transparent"
            border.width: 1
            border.color: Qt.rgba(1, 1, 1, 0.06)
        }

        Behavior on color {
            ColorAnimation {
                duration: Appearance.animation.elementMoveFast.duration
                easing.type: Appearance.animation.elementMoveFast.type
                easing.bezierCurve: Appearance.animation.elementMoveFast.bezierCurve
            }
        }
    }

    indicator: Rectangle {
        readonly property real thumbSize: 26 * root.scale
        readonly property real pad: 2 * root.scale
        readonly property real stretchExtra: 4 * root.scale

        width: (root.pressed || root.down)
            ? thumbSize + stretchExtra
            : thumbSize
        height: thumbSize
        radius: Appearance.rounding.full
        scale: (root.checked || root.pressed || root.down) ? 1.0 : 0.84

        color: Appearance.colors.colPrimary

        Behavior on scale {
            enabled: root._ready && root.visible
            NumberAnimation {
                duration: Appearance.animation.elementMoveSmall.duration
                easing.type: Appearance.animation.elementMoveSmall.type
                easing.bezierCurve: Appearance.animation.elementMoveSmall.bezierCurve
            }
        }

        MaterialSymbol {
            anchors.centerIn: parent
            text: "check"
            iconSize: Math.max(10, Math.round(15 * root.scale))
            fill: 1
            color: Appearance.colors.colOnPrimary
            opacity: root.checked ? 1.0 : 0.0
            scale: root.checked ? 1.0 : 0.4
            visible: opacity > 0.01

            Behavior on opacity {
                enabled: root._ready && root.visible
                NumberAnimation { duration: 140 }
            }
            Behavior on scale {
                enabled: root._ready && root.visible
                NumberAnimation {
                    duration: Appearance.animation.elementMoveSmall.duration
                    easing.type: Appearance.animation.elementMoveSmall.type
                    easing.bezierCurve: Appearance.animation.elementMoveSmall.bezierCurve
                }
            }
        }

        Rectangle {
            z: -1
            width: parent.width
            height: parent.height
            y: 1.5
            radius: parent.radius
            color: Qt.rgba(0, 0, 0, 0.28)
        }

        anchors.verticalCenter: parent.verticalCenter
        anchors.left: parent.left
        anchors.leftMargin: root.checked
            ? ((root.pressed || root.down)
                ? parent.width - width - pad - stretchExtra
                : parent.width - width - pad)
            : pad

        Behavior on anchors.leftMargin {
            NumberAnimation {
                duration: 320
                easing.type: Easing.BezierSpline
                easing.bezierCurve: [0.42, 1.5, 0.28, 0.95, 1, 1]
            }
        }
        Behavior on width {
            NumberAnimation {
                duration: 160
                easing.type: Easing.BezierSpline
                easing.bezierCurve: [0.42, 1.5, 0.28, 0.95, 1, 1]
            }
        }
    }
}
