pragma ComponentBehavior: Bound
import QtQuick
import Quickshell
import Quickshell.Services.SystemTray
import Quickshell.Widgets
import QtQuick.Effects
import qs.services
import qs.modules.common
import qs.modules.common.widgets
import qs.modules.common.functions

MouseArea {
    id: root
    required property SystemTrayItem item
    property bool targetMenuOpen: false
    property bool inOverflow: false
    property color iconTint: Appearance.colors.colOnLayer0

    signal menuOpened(qsWindow: var)
    signal menuClosed(qsWindow: var)
    signal styleEditorRequested()

    hoverEnabled: true
    acceptedButtons: Qt.LeftButton | Qt.RightButton
    implicitWidth: root.inOverflow ? 40 : 26
    implicitHeight: root.inOverflow ? 40 : 28
    property bool _touchMenuPending: false
    property bool _touchLongPressed: false

    Timer {
        id: touchMenuTimer
        interval: 500
        repeat: false
        onTriggered: {
            if (root._touchMenuPending && root.item.hasMenu) {
                root._touchMenuPending = false;
                root._touchLongPressed = true;
                if (menu.active && menu.item && typeof menu.item.close === "function")
                    menu.item.close();
                else
                    menu.open();
            }
        }
    }

    onPressed: (event) => {
        if (event.button === Qt.LeftButton) {
            if (TouchOsk.wasRecentTouch(700) && root.item.hasMenu) {
                root._touchMenuPending = true;
                root._touchLongPressed = false;
                touchMenuTimer.restart();
            } else {
                item.activate();
            }
        }
        event.accepted = true;
    }
    onReleased: (event) => {
        if (event.button === Qt.LeftButton && root._touchMenuPending) {
            touchMenuTimer.stop();
            root._touchMenuPending = false;
            if (!root._touchLongPressed) {
                item.activate();
            }
            root._touchLongPressed = false;
        }
    }
    onCanceled: {
        touchMenuTimer.stop();
        root._touchMenuPending = false;
        root._touchLongPressed = false;
    }
    onClicked: (event) => {
        if (event.button !== Qt.RightButton || !item.hasMenu) return;
        if (menu.active && menu.item && typeof menu.item.close === "function")
            menu.item.close();
        else
            menu.open();
    }
    onPressAndHold: (event) => {
        if (event.button === Qt.RightButton) root.styleEditorRequested();
    }
    onEntered: {
        tooltip.text = TrayService.getTooltipForItem(root.item);
    }

    Loader {
        id: menu
        function open() {
            menu.active = true;
        }
        active: false
        sourceComponent: SysTrayMenu {
            Component.onCompleted: this.open();
            trayItemMenuHandle: root.item.menu
            trayItemId: root.item.id
            anchor {
                window: root.QsWindow.window
                item: root
                gravity: Config.options.bar.vertical
                    ? (Config.options.bar.bottom ? Edges.Left : Edges.Right)
                    : (Config.options.bar.bottom ? Edges.Top : Edges.Bottom)
                edges: Config.options.bar.vertical
                    ? (Config.options.bar.bottom ? Edges.Left : Edges.Right)
                    : (Config.options.bar.bottom ? Edges.Top : Edges.Bottom)
            }
            onMenuOpened: (window) => root.menuOpened(window);
            onMenuClosed: (window) => {
                root.menuClosed(window);
                menu.active = false;
            }
        }
    }

    Rectangle {
        id: tileBg
        visible: root.inOverflow
        anchors.fill: parent
        radius: root.pressed ? 10 : ((root.containsMouse || menu.active) ? 12 : 20)
        antialiasing: true
        color: menu.active
            ? Appearance.colors.colPrimaryContainer
            : (root.pressed
                ? Appearance.colors.colSecondaryContainerActive
                : (root.containsMouse
                    ? Appearance.colors.colSecondaryContainer
                    : ColorUtils.transparentize(Appearance.colors.colLayer2, 0.48)))
        border.width: 1
        border.color: (root.containsMouse || menu.active)
            ? ColorUtils.transparentize(Appearance.colors.colOutlineVariant, 0.45)
            : ColorUtils.transparentize(Appearance.colors.colOutlineVariant, 0.78)
        scale: root.pressed ? 0.90 : 1.0
        Behavior on radius {
            NumberAnimation {
                duration: Math.round(260 / Appearance.animation.speedScale)
                easing.type: Easing.BezierSpline
                easing.bezierCurve: Appearance.animationCurves.expressiveFastSpatial
            }
        }
        Behavior on scale {
            NumberAnimation {
                duration: Math.round(180 / Appearance.animation.speedScale)
                easing.type: Easing.BezierSpline
                easing.bezierCurve: Appearance.animationCurves.expressiveFastSpatial
            }
        }
        Behavior on color {
            ColorAnimation {
                duration: 150
                easing.type: Easing.OutCubic
            }
        }
        Behavior on border.color {
            ColorAnimation {
                duration: 150
                easing.type: Easing.OutCubic
            }
        }
    }

    Item {
        id: iconWrap
        anchors.centerIn: parent
        width: 20
        height: 20
        scale: root.pressed ? 0.84 : ((root.containsMouse || menu.active) ? 1.12 : 1.0)
        Behavior on scale {
            NumberAnimation {
                duration: Math.round(220 / Appearance.animation.speedScale)
                easing.type: Easing.BezierSpline
                easing.bezierCurve: Appearance.animationCurves.expressiveFastSpatial
            }
        }

        IconImage {
            id: trayIcon
            visible: !Config.options.tray.monochromeIcons
            source: root.item.icon
            anchors.fill: parent
        }

        Loader {
            active: Config.options.tray.monochromeIcons
            anchors.fill: trayIcon
            sourceComponent: MultiEffect {
                source: trayIcon
                saturation: -0.8
                colorization: 0.1
                colorizationColor: root.iconTint
            }
        }
    }

    PopupToolTip {
        id: tooltip
        extraVisibleCondition: root.containsMouse && !menu.active
        alternativeVisibleCondition: extraVisibleCondition
        anchorEdges: (!Config.options.bar.bottom && !Config.options.bar.vertical) ? Edges.Bottom : Edges.Top
    }

}
