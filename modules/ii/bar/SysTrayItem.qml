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

    signal menuOpened(qsWindow: var)
    signal menuClosed()
    signal styleEditorRequested()

    hoverEnabled: true
    acceptedButtons: Qt.LeftButton | Qt.RightButton
    implicitWidth: 26
    implicitHeight: 28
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
            onMenuClosed: {
                root.menuClosed();
                menu.active = false;
            }
        }
    }

    IconImage {
        id: trayIcon
        visible: !Config.options.tray.monochromeIcons
        source: root.item.icon
        anchors.centerIn: parent
        width: 20
        height: 20
    }

    Loader {
        active: Config.options.tray.monochromeIcons
        anchors.fill: trayIcon
        sourceComponent: MultiEffect {
            source: trayIcon
            saturation: -0.8
            colorization: 0.1
            colorizationColor: Appearance.colors.colOnLayer0
        }
    }

    PopupToolTip {
        id: tooltip
        extraVisibleCondition: root.containsMouse
        alternativeVisibleCondition: extraVisibleCondition
        anchorEdges: (!Config.options.bar.bottom && !Config.options.bar.vertical) ? Edges.Bottom : Edges.Top
    }

}
