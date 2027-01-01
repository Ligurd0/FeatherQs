pragma ComponentBehavior: Bound

import qs.services
import qs.modules.common
import qs.modules.common.widgets
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import Quickshell

PopupWindow {
    id: root
    required property QsMenuHandle trayItemMenuHandle
    property string trayItemId: ""
    property real popupBackgroundMargin: 0

    signal menuClosed(qsWindow: var)
    signal menuOpened(qsWindow: var) // Correct type is QsWindow, but QML does not like that

    readonly property bool barVertical: Config.options.bar.vertical
    readonly property string barEdge: !barVertical
        ? (Config.options.bar.bottom ? "bottom" : "top")
        : (Config.options.bar.bottom ? "right" : "left")
    property bool isClosing: false

    color: "transparent"
    property real padding: Appearance.sizes.elevationMargin + 6

    readonly property list<real> m3MenuSpring: [0.24, 1.24, 0.20, 1.00, 1, 1]
    readonly property list<real> m3MenuExit: [0.38, 0.00, 0.20, 1.00, 1, 1]
    readonly property real closedScaleX: root.barVertical ? 0.72 : 0.88
    readonly property real closedScaleY: root.barVertical ? 0.88 : 0.72
    readonly property real closedSlideX: root.barEdge === "left" ? -10 : (root.barEdge === "right" ? 10 : 0)
    readonly property real closedSlideY: root.barEdge === "top" ? -10 : (root.barEdge === "bottom" ? 10 : 0)
    readonly property real settledRadius: Appearance.rounding.windowRounding
    readonly property real closedRadius: Appearance.rounding.windowRounding + 10
    property real animRadius: closedRadius

    implicitHeight: {
        let result = 0;
        for (let child of stackView.children) {
            result = Math.max(child.implicitHeight, result);
        }
        return result + popupBackground.padding * 2 + root.padding * 2;
    }
    implicitWidth: {
        let result = 0;
        for (let child of stackView.children) {
            result = Math.max(child.implicitWidth, result);
        }
        return result + popupBackground.padding * 2 + root.padding * 2;
    }

    function open() {
        root.isClosing = false;
        closeAnim.stop();
        menuWrap.opacity = 0.01;
        menuScale.xScale = root.closedScaleX;
        menuScale.yScale = root.closedScaleY;
        menuSlide.x = root.closedSlideX;
        menuSlide.y = root.closedSlideY;
        root.animRadius = root.closedRadius;
        root.visible = true;
        openAnim.restart();
        root.menuOpened(root);
    }

    function close(immediate) {
        if (Boolean(immediate)) {
            openAnim.stop();
            closeAnim.stop();
            root.isClosing = false;
            root.visible = false;
            while (stackView.depth > 1)
                stackView.pop(null, StackView.Immediate);
            root.menuClosed(root);
            return;
        }
        if (root.isClosing || !root.visible) return;
        root.isClosing = true;
        openAnim.stop();
        closeAnim.restart();
    }

    ParallelAnimation {
        id: openAnim
        NumberAnimation {
            target: menuScale
            property: root.barVertical ? "xScale" : "yScale"
            to: 1.0
            duration: Math.round(280 / Appearance.animation.speedScale)
            easing.type: Easing.BezierSpline
            easing.bezierCurve: root.m3MenuSpring
        }
        NumberAnimation {
            target: menuScale
            property: root.barVertical ? "yScale" : "xScale"
            to: 1.0
            duration: Math.round(300 / Appearance.animation.speedScale)
            easing.type: Easing.BezierSpline
            easing.bezierCurve: Appearance.animationCurves.expressiveDefaultSpatial
        }
        NumberAnimation {
            target: menuSlide
            property: "x"
            to: 0
            duration: Math.round(280 / Appearance.animation.speedScale)
            easing.type: Easing.BezierSpline
            easing.bezierCurve: root.m3MenuSpring
        }
        NumberAnimation {
            target: menuSlide
            property: "y"
            to: 0
            duration: Math.round(280 / Appearance.animation.speedScale)
            easing.type: Easing.BezierSpline
            easing.bezierCurve: root.m3MenuSpring
        }
        NumberAnimation {
            target: root
            property: "animRadius"
            to: root.settledRadius
            duration: Math.round(260 / Appearance.animation.speedScale)
            easing.type: Easing.BezierSpline
            easing.bezierCurve: Appearance.animationCurves.expressiveEffects
        }
        NumberAnimation {
            target: menuWrap
            property: "opacity"
            to: 1.0
            duration: Math.round(85 / Appearance.animation.speedScale)
            easing.type: Easing.BezierSpline
            easing.bezierCurve: Appearance.animationCurves.expressiveEffects
        }
    }

    ParallelAnimation {
        id: closeAnim
        onFinished: {
            root.visible = false;
            while (stackView.depth > 1)
                stackView.pop(null, StackView.Immediate);
            root.isClosing = false;
            root.menuClosed(root);
        }
        NumberAnimation {
            target: menuScale
            property: "xScale"
            to: root.closedScaleX
            duration: Math.round(160 / Appearance.animation.speedScale)
            easing.type: Easing.BezierSpline
            easing.bezierCurve: root.m3MenuExit
        }
        NumberAnimation {
            target: menuScale
            property: "yScale"
            to: root.closedScaleY
            duration: Math.round(160 / Appearance.animation.speedScale)
            easing.type: Easing.BezierSpline
            easing.bezierCurve: root.m3MenuExit
        }
        NumberAnimation {
            target: menuSlide
            property: "x"
            to: root.closedSlideX
            duration: Math.round(160 / Appearance.animation.speedScale)
            easing.type: Easing.BezierSpline
            easing.bezierCurve: root.m3MenuExit
        }
        NumberAnimation {
            target: menuSlide
            property: "y"
            to: root.closedSlideY
            duration: Math.round(160 / Appearance.animation.speedScale)
            easing.type: Easing.BezierSpline
            easing.bezierCurve: root.m3MenuExit
        }
        NumberAnimation {
            target: root
            property: "animRadius"
            to: root.closedRadius
            duration: Math.round(150 / Appearance.animation.speedScale)
            easing.type: Easing.BezierSpline
            easing.bezierCurve: root.m3MenuExit
        }
        NumberAnimation {
            target: menuWrap
            property: "opacity"
            to: 0.0
            duration: Math.round(140 / Appearance.animation.speedScale)
            easing.type: Easing.InCubic
        }
    }

    MouseArea {
        anchors.fill: parent
        enabled: !root.isClosing
        acceptedButtons: Qt.BackButton | Qt.RightButton
        onPressed: event => {
            if ((event.button === Qt.BackButton || event.button === Qt.RightButton) && stackView.depth > 1)
                stackView.pop();
        }

        Item {
            id: menuWrap
            anchors.fill: parent
            opacity: 0
            transform: [
                Scale {
                    id: menuScale
                    origin.x: root.barEdge === "left"
                        ? popupBackground.x
                        : (root.barEdge === "right" ? (popupBackground.x + popupBackground.width) : (popupBackground.x + popupBackground.width / 2))
                    origin.y: root.barEdge === "top"
                        ? popupBackground.y
                        : (root.barEdge === "bottom" ? (popupBackground.y + popupBackground.height) : (popupBackground.y + popupBackground.height / 2))
                    xScale: root.closedScaleX
                    yScale: root.closedScaleY
                },
                Translate {
                    id: menuSlide
                    x: root.closedSlideX
                    y: root.closedSlideY
                }
            ]

            StyledRectangularShadow {
                target: popupBackground
            }

            Rectangle {
                id: popupBackground
                WindowGlass {
                    anchors.fill: parent
                    glassEnabled: (parent?.color.a ?? 0) > 0
                    cardRadius: parent?.radius ?? 0
                    tint: parent?.color ?? 'transparent'
                }
                readonly property real padding: 4
                anchors {
                    left: parent.left
                    right: parent.right
                    verticalCenter: Config.options.bar.vertical ? parent.verticalCenter : undefined
                    top: Config.options.bar.vertical ? undefined : Config.options.bar.bottom ? undefined : parent.top
                    bottom: Config.options.bar.vertical ? undefined : Config.options.bar.bottom ? parent.bottom : undefined
                    margins: root.padding
                }

                color: Appearance.colors.colLayer0
                radius: Math.min(root.animRadius, Math.min(width, height) / 2)
                border.width: 1
                border.color: Appearance.colors.colLayer0Border
                clip: true

                implicitWidth: stackView.implicitWidth + popupBackground.padding * 2
                implicitHeight: stackView.implicitHeight + popupBackground.padding * 2

                Behavior on implicitHeight {
                    animation: Appearance.animation.elementResize.numberAnimation.createObject(this)
                }
                Behavior on implicitWidth {
                    animation: Appearance.animation.elementResize.numberAnimation.createObject(this)
                }

                StackView {
                    id: stackView
                    anchors {
                        fill: parent
                        margins: popupBackground.padding
                    }
                    pushEnter: Transition {
                        ParallelAnimation {
                            NumberAnimation {
                                property: "x"
                                from: 24
                                to: 0
                                duration: Math.round(210 / Appearance.animation.speedScale)
                                easing.type: Easing.BezierSpline
                                easing.bezierCurve: Appearance.animationCurves.standard
                            }
                            NumberAnimation {
                                property: "opacity"
                                from: 0
                                to: 1
                                duration: Math.round(180 / Appearance.animation.speedScale)
                                easing.type: Easing.BezierSpline
                                easing.bezierCurve: Appearance.animationCurves.standard
                            }
                        }
                    }
                    pushExit: Transition {
                        ParallelAnimation {
                            NumberAnimation {
                                property: "x"
                                from: 0
                                to: -18
                                duration: Math.round(210 / Appearance.animation.speedScale)
                                easing.type: Easing.BezierSpline
                                easing.bezierCurve: Appearance.animationCurves.standard
                            }
                            NumberAnimation {
                                property: "opacity"
                                from: 1
                                to: 0
                                duration: Math.round(150 / Appearance.animation.speedScale)
                                easing.type: Easing.BezierSpline
                                easing.bezierCurve: Appearance.animationCurves.standard
                            }
                        }
                    }
                    popEnter: Transition {
                        ParallelAnimation {
                            NumberAnimation {
                                property: "x"
                                from: -18
                                to: 0
                                duration: Math.round(210 / Appearance.animation.speedScale)
                                easing.type: Easing.BezierSpline
                                easing.bezierCurve: Appearance.animationCurves.standard
                            }
                            NumberAnimation {
                                property: "opacity"
                                from: 0
                                to: 1
                                duration: Math.round(180 / Appearance.animation.speedScale)
                                easing.type: Easing.BezierSpline
                                easing.bezierCurve: Appearance.animationCurves.standard
                            }
                        }
                    }
                    popExit: Transition {
                        ParallelAnimation {
                            NumberAnimation {
                                property: "x"
                                from: 0
                                to: 24
                                duration: Math.round(210 / Appearance.animation.speedScale)
                                easing.type: Easing.BezierSpline
                                easing.bezierCurve: Appearance.animationCurves.standard
                            }
                            NumberAnimation {
                                property: "opacity"
                                from: 1
                                to: 0
                                duration: Math.round(150 / Appearance.animation.speedScale)
                                easing.type: Easing.BezierSpline
                                easing.bezierCurve: Appearance.animationCurves.standard
                            }
                        }
                    }

                    implicitWidth: currentItem ? currentItem.implicitWidth : 0
                    implicitHeight: currentItem ? currentItem.implicitHeight : 0

                    initialItem: SubMenu {
                        handle: root.trayItemMenuHandle
                    }
                }
            }
        }
    }

    component SubMenu: ColumnLayout {
        id: submenu
        required property QsMenuHandle handle
        property bool isSubMenu: false

        StackView.onRemoved: destroy()

        QsMenuOpener {
            id: menuOpener
            menu: submenu.handle
        }

        spacing: 0

        Loader {
            Layout.fillWidth: true
            visible: submenu.isSubMenu
            active: visible
            sourceComponent: RippleButton {
                id: backButton
                buttonRadius: popupBackground.radius - popupBackground.padding
                horizontalPadding: 12
                implicitWidth: contentItem.implicitWidth + horizontalPadding * 2
                implicitHeight: 36

                downAction: () => stackView.pop()

                contentItem: RowLayout {
                    anchors {
                        verticalCenter: parent.verticalCenter
                        left: parent.left
                        right: parent.right
                        leftMargin: backButton.horizontalPadding
                        rightMargin: backButton.horizontalPadding
                    }
                    spacing: 8
                    MaterialSymbol {
                        iconSize: 20
                        text: "chevron_left"
                    }
                    StyledText {
                        Layout.fillWidth: true
                        text: Translation.tr("Back")
                    }
                }
            }
        }
        RippleButton {
            id: pinEntry
            buttonRadius: popupBackground.radius - popupBackground.padding
            horizontalPadding: 12
            implicitWidth: contentItem.implicitWidth + horizontalPadding * 2
            implicitHeight: 36
            Layout.topMargin: 0
            Layout.bottomMargin: 0
            Layout.fillWidth: true

            visible: root.trayItemId !== undefined && root.trayItemId.length > 0 && stackView.depth === 1
            releaseAction: () => TrayService.togglePin(root.trayItemId);

            contentItem: RowLayout {
                anchors {
                    verticalCenter: parent.verticalCenter
                    left: parent.left
                    right: parent.right
                    leftMargin: pinEntry.horizontalPadding
                    rightMargin: pinEntry.horizontalPadding
                }
                spacing: 8

                MaterialSymbol {
                    iconSize: 18
                    text: "push_pin"
                }

                StyledText {
                    Layout.fillWidth: true
                    text: TrayService.isPinned(root.trayItemId) ? Translation.tr("Unpin") : Translation.tr("Pin")
                }
            }
        }

        Rectangle {
            Layout.fillWidth: true
            implicitHeight: 1
            color: Appearance.colors.colSubtext
            Layout.topMargin: 4
            Layout.bottomMargin: 4
        }

        Repeater {
            id: menuEntriesRepeater
            property bool iconColumnNeeded: {
                for (let i = 0; i < menuOpener.children.values.length; i++) {
                    if (menuOpener.children.values[i].icon.length > 0)
                        return true;
                }
                return false;
            }
            property bool specialInteractionColumnNeeded: {
                for (let i = 0; i < menuOpener.children.values.length; i++) {
                    if (menuOpener.children.values[i].buttonType !== QsMenuButtonType.None)
                        return true;
                }
                return false;
            }
            model: menuOpener.children
            delegate: SysTrayMenuEntry {
                required property QsMenuEntry modelData
                forceIconColumn: menuEntriesRepeater.iconColumnNeeded
                forceSpecialInteractionColumn: menuEntriesRepeater.specialInteractionColumnNeeded
                menuEntry: modelData

                buttonRadius: popupBackground.radius - popupBackground.padding

                onDismiss: root.close()
                onOpenSubmenu: handle => {
                    stackView.push(subMenuComponent.createObject(null, {
                        handle: handle,
                        isSubMenu: true
                    }));
                }
            }
        }
    }

    Component {
        id: subMenuComponent
        SubMenu {}
    }
}
