import qs.modules.common
import qs.modules.common.functions
import QtQuick
import QtQuick.Controls

/**
 * Material 3 styled SpinBox component.
 */
SpinBox {
    id: root

    property real baseHeight: 35
    property real radius: Appearance.rounding.small
    property real innerButtonRadius: Appearance.rounding.unsharpen
    editable: true
    padding: 0
    leftPadding: root.baseHeight
    rightPadding: root.baseHeight
    implicitHeight: root.baseHeight
    implicitWidth: Math.max((contentItem ? contentItem.implicitWidth : 40) + leftPadding + rightPadding, root.baseHeight * 2 + 44)

    property bool _ready: false
    readonly property bool atMin: root.value <= root.from
    readonly property bool atMax: root.value >= root.to
    property real _nudgeDir: -1

    function triggerBoundaryNudge(dir) {
        if (!root.visible) return;
        root._nudgeDir = dir < 0 ? -1 : 1;
        boundaryNudgeAnim.restart();
    }

    Component.onCompleted: Qt.callLater(() => { root._ready = true; })

    onValueChanged: {
        if (root._ready && root.visible) {
            valuePopAnim.restart();
        }
    }

    transform: Translate { id: boundaryNudge; x: 0 }

    SequentialAnimation {
        id: boundaryNudgeAnim
        NumberAnimation { target: boundaryNudge; property: "x"; to: 5 * root._nudgeDir; duration: 45; easing.type: Easing.OutQuad }
        NumberAnimation { target: boundaryNudge; property: "x"; to: -3.5 * root._nudgeDir; duration: 55; easing.type: Easing.InOutQuad }
        NumberAnimation { target: boundaryNudge; property: "x"; to: 2 * root._nudgeDir; duration: 50; easing.type: Easing.InOutQuad }
        NumberAnimation { target: boundaryNudge; property: "x"; to: 0; duration: 55; easing.type: Easing.OutQuad }
    }

    SequentialAnimation {
        id: valuePopAnim
        NumberAnimation {
            target: labelText
            property: "scale"
            to: 1.12
            duration: 75
            easing.type: Easing.BezierSpline
            easing.bezierCurve: Appearance.animationCurves.expressiveFastSpatial
        }
        NumberAnimation {
            target: labelText
            property: "scale"
            to: 1.0
            duration: 120
            easing.type: Easing.BezierSpline
            easing.bezierCurve: Appearance.animationCurves.expressiveDefaultSpatial
        }
    }

    opacity: root.enabled ? 1 : 0.4

    MouseArea {
        id: minBoundaryCatch
        x: 0
        y: 0
        width: root.baseHeight
        height: root.baseHeight
        z: 5
        enabled: root.enabled && root.atMin
        cursorShape: Qt.PointingHandCursor
        onPressed: root.triggerBoundaryNudge(-1)
    }

    MouseArea {
        id: maxBoundaryCatch
        x: Math.max(0, root.width - width)
        y: 0
        width: root.baseHeight
        height: root.baseHeight
        z: 5
        enabled: root.enabled && root.atMax
        cursorShape: Qt.PointingHandCursor
        onPressed: root.triggerBoundaryNudge(1)
    }

    background: Rectangle {
        color: Appearance.colors.colLayer2
        radius: root.radius
    }

    contentItem: Item {
        implicitHeight: root.baseHeight
        implicitWidth: Math.max(labelText.implicitWidth + 12, 44)

        StyledTextInput {
            id: labelText
            anchors.centerIn: parent
            horizontalAlignment: Text.AlignHCenter
            text: root.value // displayText would make the numbers weird like 1,000 instead of 1000
            color: Appearance.colors.colOnLayer2
            font.family: Appearance.font.family.numbers
            font.variableAxes: Appearance.font.variableAxes.numbers
            font.pixelSize: Appearance.font.pixelSize.small
            validator: root.validator
            onTextChanged: {
                const parsed = parseFloat(text);
                if (!isNaN(parsed)) root.value = parsed;
            }
            onEditingFinished: {
                const parsed = parseFloat(text);
                if (!isNaN(parsed)) {
                    if (parsed < root.from) root.triggerBoundaryNudge(-1);
                    else if (parsed > root.to) root.triggerBoundaryNudge(1);
                }
                text = String(root.value);
            }
            Keys.onDownPressed: event => {
                if (root.atMin) {
                    root.triggerBoundaryNudge(-1);
                    event.accepted = true;
                } else {
                    event.accepted = false;
                }
            }
            Keys.onUpPressed: event => {
                if (root.atMax) {
                    root.triggerBoundaryNudge(1);
                    event.accepted = true;
                } else {
                    event.accepted = false;
                }
            }
        }
    }

    down.indicator: Rectangle {
        anchors {
            verticalCenter: parent.verticalCenter
            left: parent.left
        }
        implicitHeight: root.baseHeight
        implicitWidth: root.baseHeight
        readonly property bool isPressed: root.down.pressed && !root.atMin
        topLeftRadius: isPressed ? Appearance.rounding.verysmall : root.radius
        bottomLeftRadius: isPressed ? Appearance.rounding.verysmall : root.radius
        topRightRadius: root.innerButtonRadius
        bottomRightRadius: root.innerButtonRadius

        color: root.atMin ? ColorUtils.transparentize(Appearance.colors.colLayer2) :
            root.down.pressed ? Appearance.colors.colLayer2Active : 
            root.down.hovered ? Appearance.colors.colLayer2Hover : 
            ColorUtils.transparentize(Appearance.colors.colLayer2)
        Behavior on color {
            enabled: root._ready && root.visible
            ColorAnimation {
                duration: Appearance.animation.elementMoveFast.duration
                easing.type: Appearance.animation.elementMoveFast.type
                easing.bezierCurve: Appearance.animation.elementMoveFast.bezierCurve
            }
        }
        Behavior on topLeftRadius {
            enabled: root._ready && root.visible
            NumberAnimation {
                duration: Appearance.animation.elementMoveSmall.duration
                easing.type: Appearance.animation.elementMoveSmall.type
                easing.bezierCurve: Appearance.animation.elementMoveSmall.bezierCurve
            }
        }
        Behavior on bottomLeftRadius {
            enabled: root._ready && root.visible
            NumberAnimation {
                duration: Appearance.animation.elementMoveSmall.duration
                easing.type: Appearance.animation.elementMoveSmall.type
                easing.bezierCurve: Appearance.animation.elementMoveSmall.bezierCurve
            }
        }

        HoverHandler {
            cursorShape: Qt.PointingHandCursor
        }

        MaterialSymbol {
            anchors.centerIn: parent
            text: "remove"
            iconSize: 20
            color: Appearance.colors.colOnLayer2
            opacity: root.atMin ? 0.34 : 1.0
            scale: (root.down.pressed && !root.atMin) ? 0.84 : 1.0

            Behavior on opacity {
                enabled: root._ready && root.visible
                NumberAnimation { duration: Appearance.animation.elementMoveFast.duration }
            }
            Behavior on scale {
                enabled: root._ready && root.visible
                NumberAnimation {
                    duration: Appearance.animation.clickBounce.duration
                    easing.type: Appearance.animation.clickBounce.type
                    easing.bezierCurve: Appearance.animation.clickBounce.bezierCurve
                }
            }
        }
    }

    up.indicator: Rectangle {
        anchors {
            verticalCenter: parent.verticalCenter
            right: parent.right
        }
        implicitHeight: root.baseHeight
        implicitWidth: root.baseHeight
        readonly property bool isPressed: root.up.pressed && !root.atMax
        topRightRadius: isPressed ? Appearance.rounding.verysmall : root.radius
        bottomRightRadius: isPressed ? Appearance.rounding.verysmall : root.radius
        topLeftRadius: root.innerButtonRadius
        bottomLeftRadius: root.innerButtonRadius

        color: root.atMax ? ColorUtils.transparentize(Appearance.colors.colLayer2) :
            root.up.pressed ? Appearance.colors.colLayer2Active : 
            root.up.hovered ? Appearance.colors.colLayer2Hover : 
            ColorUtils.transparentize(Appearance.colors.colLayer2)
        Behavior on color {
            enabled: root._ready && root.visible
            ColorAnimation {
                duration: Appearance.animation.elementMoveFast.duration
                easing.type: Appearance.animation.elementMoveFast.type
                easing.bezierCurve: Appearance.animation.elementMoveFast.bezierCurve
            }
        }
        Behavior on topRightRadius {
            enabled: root._ready && root.visible
            NumberAnimation {
                duration: Appearance.animation.elementMoveSmall.duration
                easing.type: Appearance.animation.elementMoveSmall.type
                easing.bezierCurve: Appearance.animation.elementMoveSmall.bezierCurve
            }
        }
        Behavior on bottomRightRadius {
            enabled: root._ready && root.visible
            NumberAnimation {
                duration: Appearance.animation.elementMoveSmall.duration
                easing.type: Appearance.animation.elementMoveSmall.type
                easing.bezierCurve: Appearance.animation.elementMoveSmall.bezierCurve
            }
        }

        HoverHandler {
            cursorShape: Qt.PointingHandCursor
        }

        MaterialSymbol {
            anchors.centerIn: parent
            text: "add"
            iconSize: 20
            color: Appearance.colors.colOnLayer2
            opacity: root.atMax ? 0.34 : 1.0
            scale: (root.up.pressed && !root.atMax) ? 0.84 : 1.0

            Behavior on opacity {
                enabled: root._ready && root.visible
                NumberAnimation { duration: Appearance.animation.elementMoveFast.duration }
            }
            Behavior on scale {
                enabled: root._ready && root.visible
                NumberAnimation {
                    duration: Appearance.animation.clickBounce.duration
                    easing.type: Appearance.animation.clickBounce.type
                    easing.bezierCurve: Appearance.animation.clickBounce.bezierCurve
                }
            }
        }
    }
}
