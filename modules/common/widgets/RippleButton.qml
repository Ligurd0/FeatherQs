import qs.modules.common
import qs.modules.common.widgets
import qs.modules.common.functions
import Qt5Compat.GraphicalEffects
import QtQuick
import QtQuick.Controls

/**
 * A button with ripple effect similar to in Material Design.
 */
Button {
    id: root
    property bool toggled
    property string buttonText
    property bool pointingHandCursor: true
    property real buttonRadius: Appearance?.rounding?.small ?? 4
    property real buttonRadiusPressed: buttonRadius
    property real buttonEffectiveRadius: root.down ? root.buttonRadiusPressed : root.buttonRadius
    property int rippleDuration: 1200
    property bool rippleEnabled: true
    property var downAction // When left clicking (down)
    property var releaseAction // When left clicking (release)
    property var cancelAction // When pointer drag/touch cancels press
    property var altAction // When right clicking
    property var middleClickAction // When middle clicking
    property var altLongPressAction
    property bool altLongPressed: false
    property bool border: false
    property bool glass: false
    readonly property bool glassActive: glass && !toggled && (Config.options?.background.widgets.glass.enable ?? false)
    property real borderWidth: 1
    property color colBorder: Config.options.background.widgets.glass.enable
        ? ColorUtils.transparentize(Appearance?.colors.colOutlineVariant ?? "#79747E", 0.55)
        : (Appearance?.colors.colOutlineVariant ?? "#79747E")

    property color colBackground: ColorUtils.transparentize(Appearance?.colors.colLayer1Hover, 1) || "transparent"
    property color colBackgroundHover: Appearance?.colors.colLayer1Hover ?? "#E5DFED"
    property color colBackgroundToggled: Appearance?.colors.colPrimary ?? "#65558F"
    property color colBackgroundToggledHover: Appearance?.colors.colPrimaryHover ?? "#77699C"
    property color colRipple: Appearance?.colors.colLayer1Active ?? "#D6CEE2"
    property color colRippleToggled: Appearance?.colors.colPrimaryActive ?? "#D6CEE2"

    opacity: root.enabled ? 1 : 0.4
    property color buttonColor: ColorUtils.transparentize(root.toggled ? 
        (root.hovered ? colBackgroundToggledHover : 
            colBackgroundToggled) :
        (root.hovered ? (root.glassActive ? ColorUtils.transparentize(colBackgroundHover, 0.6) : colBackgroundHover) : 
            (root.glassActive ? "transparent" : colBackground)), root.enabled ? 0 : 1)
    property color rippleColor: root.toggled ? colRippleToggled : colRipple

    property bool _rippleUsed: false

    function startRipple(x, y) {
        if (!root.rippleEnabled) return;
        root._rippleUsed = true;
        const w = buttonBackground.width;
        const h = buttonBackground.height;
        const sy = buttonBackground.y;
        if (rippleLoader.item) {
            rippleLoader.item.start(x, y, w, h, sy);
        } else {
            Qt.callLater(() => {
                if (rippleLoader.item) rippleLoader.item.start(x, y, buttonBackground.width, buttonBackground.height, buttonBackground.y);
            });
        }
    }

    component RippleAnim: NumberAnimation {
        duration: rippleDuration
        easing.type: Appearance?.animation.elementMoveEnter.type
        easing.bezierCurve: Appearance?.animationCurves.standardDecel
    }

    MouseArea {
        anchors.fill: parent
        cursorShape: root.pointingHandCursor ? Qt.PointingHandCursor : Qt.ArrowCursor
        acceptedButtons: Qt.LeftButton | Qt.RightButton | Qt.MiddleButton
        onPressed: (event) => { 
            if(event.button === Qt.RightButton) {
                root.altLongPressed = false
                if (root.altAction && !root.altLongPressAction) root.altAction(event);
                return;
            }
            if(event.button === Qt.MiddleButton) {
                if (root.middleClickAction) root.middleClickAction();
                return;
            }
            root.down = true
            if (root.downAction) root.downAction();
            if (!root.rippleEnabled) return;
            const {x,y} = event
            startRipple(x, y)
        }
        onPressAndHold: (event) => {
            if (event.button !== Qt.RightButton || !root.altLongPressAction) return;
            root.altLongPressed = true
            root.altLongPressAction();
        }
        onReleased: (event) => {
            root.down = false
            if (event.button === Qt.RightButton && root.altLongPressAction && !root.altLongPressed) {
                if (root.altAction) root.altAction(event);
                return;
            }
            if (event.button != Qt.LeftButton) return;
            if (root.releaseAction) root.releaseAction();
            root.click() // Because the MouseArea already consumed the event
            if (!root.rippleEnabled) return;
            if (rippleLoader.item) rippleLoader.item.fadeOut();
        }
        onCanceled: (event) => {
            root.down = false
            if (root.cancelAction) root.cancelAction();
            if (!root.rippleEnabled) return;
            if (rippleLoader.item) rippleLoader.item.fadeOut();
        }
    }

    background: Rectangle {
        id: buttonBackground
        radius: root.buttonEffectiveRadius
        implicitHeight: 30

        color: root.buttonColor
        border.width: root.border ? root.borderWidth : 0
        border.color: root.colBorder
        Behavior on color {
            ColorAnimation {
                duration: Appearance?.animation.elementMoveFast.duration ?? 200
                easing.type: Appearance?.animation.elementMoveFast.type ?? Easing.BezierSpline
                easing.bezierCurve: Appearance?.animation.elementMoveFast.bezierCurve ?? [0.34, 0.80, 0.34, 1.00, 1, 1]
            }
        }

        layer.enabled: root._rippleUsed && (rippleLoader.item?.rippleActive ?? false)
        layer.effect: OpacityMask {
            maskSource: Rectangle {
                width: buttonBackground.width
                height: buttonBackground.height
                radius: root.buttonEffectiveRadius
            }
        }

        Loader {
            anchors.fill: parent
            active: root.glassActive
            sourceComponent: WindowGlass {
                glassEnabled: true
                cardRadius: root.buttonEffectiveRadius
            }
        }

        Loader {
            id: rippleLoader
            anchors.fill: parent
            active: root.rippleEnabled && root._rippleUsed
            asynchronous: false
            sourceComponent: Item {
                readonly property bool rippleActive: ripple.opacity > 0

                function start(x, y, w, h, stateY) {
                    rippleAnim.x = x;
                    rippleAnim.y = y - stateY;
                    const dist = (ox, oy) => ox * ox + oy * oy;
                    const stateEndY = stateY + h;
                    rippleAnim.radius = Math.sqrt(Math.max(dist(0, stateY), dist(0, stateEndY), dist(w, stateY), dist(w, stateEndY)));
                    rippleFadeAnim.complete();
                    rippleAnim.restart();
                }

                function fadeOut() {
                    rippleFadeAnim.restart();
                }

                RippleAnim {
                    id: rippleFadeAnim
                    duration: root.rippleDuration * 2
                    target: ripple
                    property: "opacity"
                    to: 0
                }

                SequentialAnimation {
                    id: rippleAnim

                    property real x
                    property real y
                    property real radius

                    PropertyAction {
                        target: ripple
                        property: "x"
                        value: rippleAnim.x
                    }
                    PropertyAction {
                        target: ripple
                        property: "y"
                        value: rippleAnim.y
                    }
                    PropertyAction {
                        target: ripple
                        property: "opacity"
                        value: 1
                    }
                    ParallelAnimation {
                        RippleAnim {
                            target: ripple
                            properties: "implicitWidth,implicitHeight"
                            from: 0
                            to: rippleAnim.radius * 2
                        }
                    }
                }

                Item {
                    id: ripple
                    width: ripple.implicitWidth
                    height: ripple.implicitHeight
                    opacity: 0
                    visible: opacity > 0 && width > 0 && height > 0

                    property real implicitWidth: 0
                    property real implicitHeight: 0

                    Behavior on opacity {
                        NumberAnimation {
                            duration: Appearance?.animation.elementMoveFast.duration ?? 200
                            easing.type: Appearance?.animation.elementMoveFast.type ?? Easing.BezierSpline
                            easing.bezierCurve: Appearance?.animation.elementMoveFast.bezierCurve ?? [0.34, 0.80, 0.34, 1.00, 1, 1]
                        }
                    }

                    RadialGradient {
                        anchors.fill: parent
                        visible: root.down || ripple.opacity > 0
                        gradient: Gradient {
                            GradientStop { position: 0.0; color: root.rippleColor }
                            GradientStop { position: 0.3; color: root.rippleColor }
                            GradientStop { position: 0.5; color: Qt.rgba(root.rippleColor.r, root.rippleColor.g, root.rippleColor.b, 0) }
                        }
                    }

                    transform: Translate {
                        x: -ripple.width / 2
                        y: -ripple.height / 2
                    }
                }
            }
        }
    }

    contentItem: StyledText {
        text: root.buttonText
    }
}
