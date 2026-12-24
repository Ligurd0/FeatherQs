//@ pragma Env QS_NO_RELOAD_POPUP=1
//@ pragma Env QT_QUICK_CONTROLS_STYLE=Basic
//@ pragma Env QT_QUICK_FLICKABLE_WHEEL_DECELERATION=10000
import Quickshell.Io
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import Quickshell
import Quickshell.Wayland
import Quickshell.Hyprland
import qs
import qs.services
import qs.modules.common
import qs.modules.common.widgets
import qs.modules.common.functions as CF

Scope {
    id: root

    readonly property real sizeScale: Config.options.settings.style === "minimal" ? 0.75 : 1.0
    property bool isMinimal: Config.options.settings.style === "minimal"
    readonly property bool isPanelStyle: Config.options.settings.style !== "dashboard"
    readonly property bool panelRequested: GlobalStates.settingsOpen && isPanelStyle
    property bool panelLoaded: false
    property int idleUnloadMs: 300000

    QtObject {
        id: settingsViewState
        property int currentPage: 0
        property bool showingProfile: false
        property var scrollY: ({})
    }

    Component.onCompleted: {
        GlobalStates.settingsOpen = false;
    }

    Timer {
        id: prewarmTimer
        interval: 1200
        repeat: false
        running: Config.ready && root.isPanelStyle && !root.panelLoaded
        onTriggered: {
            if (root.isPanelStyle && !root.panelLoaded) {
                root.panelLoaded = true;
                if (!root.panelRequested) idleUnloadTimer.restart();
            }
        }
    }

    // Plays the close animation, then hides inner items (zero GPU draws / 0% idle CPU)
    // while keeping the PanelWindow surface mapped for instant 1-frame reopen.
    Timer {
        id: closeAnimTimer
        interval: 170
        onTriggered: {
            if (!root.panelRequested) {
                if (panelLoader.item) panelLoader.item.contentShown = false;
                idleUnloadTimer.restart();
            }
        }
    }

    // Reclaims all RAM/VRAM after being closed idle for idleUnloadMs.
    Timer {
        id: idleUnloadTimer
        interval: root.idleUnloadMs
        onTriggered: {
            if (!root.panelRequested) {
                root.panelLoaded = false;
                Qt.callLater(() => gc());
            }
        }
    }

    onPanelRequestedChanged: {
        if (panelRequested) {
            prewarmTimer.stop();
            closeAnimTimer.stop();
            idleUnloadTimer.stop();
            if (!panelLoaded) {
                panelLoaded = true;
            }
        } else if (!isPanelStyle) {
            prewarmTimer.stop();
            closeAnimTimer.stop();
            idleUnloadTimer.stop();
            panelLoaded = false;
        } else if (panelLoaded) {
            TouchOsk.suppressBriefly(700);
            closeAnimTimer.restart();
        }
    }

    onIsPanelStyleChanged: {
        if (!isPanelStyle) {
            prewarmTimer.stop();
            closeAnimTimer.stop();
            idleUnloadTimer.stop();
            panelLoaded = false;
        }
    }

    Loader {
        active: !root.isPanelStyle
        sourceComponent: Dashboard {}
    }

    Loader {
        id: panelLoader
        active: root.panelLoaded

        sourceComponent: PanelWindow {
            id: panelWindow

            property bool animOpen: false
            property bool contentShown: false
            visible: true

            function hide() {
                GlobalStates.settingsOpen = false;
            }

            function syncOpenState(fromCompleted) {
                if (root.panelRequested && !GlobalStates.screenLocked) {
                    panelWindow.contentShown = true;
                    GlobalFocusGrab.addDismissable(panelWindow);
                    settingsWindow.userMoved = false;
                    if (fromCompleted) {
                        Qt.callLater(() => {
                            if (panelWindow && root.panelRequested && !GlobalStates.screenLocked) {
                                panelWindow.animOpen = true;
                            }
                        });
                    } else {
                        panelWindow.animOpen = true;
                    }
                } else {
                    panelWindow.animOpen = false;
                    GlobalFocusGrab.removeDismissable(panelWindow);
                }
            }

            Component.onCompleted: syncOpenState(true)
            Component.onDestruction: GlobalFocusGrab.removeDismissable(panelWindow)

            Connections {
                target: root
                function onPanelRequestedChanged() {
                    panelWindow.syncOpenState(false);
                }
            }

            Connections {
                target: GlobalStates
                function onScreenLockedChanged() {
                    if (GlobalStates.screenLocked) {
                        if (!panelWindow.contentShown && !panelWindow.animOpen && !closeAnimTimer.running && !root.panelRequested) return;
                        closeAnimTimer.stop();
                        GlobalFocusGrab.removeDismissable(panelWindow);
                        panelWindow.animOpen = false;
                        panelWindow.contentShown = false;
                        if (root.panelRequested) {
                            panelWindow.hide();
                        }
                    }
                }
            }

            exclusiveZone: 0
            WlrLayershell.namespace: "quickshell:settings"
            WlrLayershell.layer: WlrLayer.Overlay
            WlrLayershell.keyboardFocus: (root.panelRequested && !GlobalStates.screenLocked) ? WlrKeyboardFocus.OnDemand : WlrKeyboardFocus.None
            color: "transparent"

            anchors {
                top: true
                bottom: true
                left: true
                right: true
            }

            mask: Region {
                item: (root.panelRequested && !GlobalStates.screenLocked) ? fullMaskArea : null
            }

            Item {
                id: fullMaskArea
                anchors.fill: parent
            }

            Connections {
                target: GlobalFocusGrab
                function onDismissed() {
                    if (root.panelRequested) panelWindow.hide();
                }
            }

            Rectangle {
                id: backdropRect
                anchors.fill: parent
                color: "transparent"
                visible: !GlobalStates.screenLocked && (panelWindow.contentShown || opacity > 0.005)
                opacity: panelWindow.animOpen ? 1 : 0
                z: 0
                Behavior on opacity {
                    NumberAnimation { duration: 160; easing.type: Easing.OutCubic }
                }
                MouseArea {
                    anchors.fill: parent
                    enabled: root.panelRequested
                    propagateComposedEvents: false
                    onClicked: panelWindow.hide()
                }
            }

            Rectangle {
                id: settingsWindow
                focus: root.panelRequested && !GlobalStates.screenLocked
                visible: !GlobalStates.screenLocked && (panelWindow.contentShown || opacity > 0.005)

                WindowGlass {
                    anchors.fill: parent
                    glassEnabled: (parent?.color.a ?? 0) > 0
                    cardRadius: parent?.radius ?? 0
                    tint: parent?.color ?? "transparent"
                }
                readonly property real _availW: parent.width >= 600 ? parent.width : (panelWindow.screen?.width ?? 1600)
                readonly property real _availH: parent.height >= 400 ? parent.height : (panelWindow.screen?.height ?? 1000)
                width: Math.min(_availW - (_availW <= 1050 ? 28 : (Config.options.settings.style === "minimal" ? 70 : 80)), 980 * sizeScale)
                height: Math.min(_availH - (_availH > _availW ? 90 : 80), (_availH > _availW ? 920 : 665) * sizeScale)
                color: Appearance.colors.colUiBackground
                border.width: Config.options.settings.borderSize
                border.color: CF.ColorUtils.transparentize(Appearance.getColorFromName(Config.options.settings.borderColor), 0.8)
                radius: !isMinimal ? Appearance.rounding.screenRounding - Appearance.sizes.hyprlandGapsOut + 5 : Appearance.rounding.screenRounding + 5
                z: 1

                property bool userMoved: false
                anchors.centerIn: userMoved ? undefined : parent

                opacity: panelWindow.animOpen ? 1 : 0
                scale: panelWindow.animOpen ? 1 : 0.96

                Behavior on opacity {
                    NumberAnimation { duration: 160; easing.type: Easing.OutCubic }
                }
                Behavior on scale {
                    NumberAnimation { duration: 160; easing.type: Easing.OutCubic }
                }

                Keys.onTabPressed: (event) => {
                    const count = settingsContent.pages.length;
                    settingsContent.currentPage = (settingsContent.currentPage + 1) % count;
                    settingsContent.showingProfile = false;
                    event.accepted = true;
                }

                Keys.onBacktabPressed: (event) => {
                    const count = settingsContent.pages.length;
                    settingsContent.currentPage = (settingsContent.currentPage - 1 + count) % count;
                    settingsContent.showingProfile = false;
                    event.accepted = true;
                }

                Keys.onPressed: (event) => {
                    if ((event.key === Qt.Key_F && (event.modifiers & Qt.ControlModifier)) || event.key === Qt.Key_Slash) {
                        settingsContent.focusSearch();
                        event.accepted = true;
                        return;
                    }

                    if (event.key === Qt.Key_Escape) {
                        if (settingsContent.closeSearchIfOpen()) {
                            event.accepted = true;
                            return;
                        }
                        panelWindow.hide();
                        event.accepted = true;
                        return;
                    }

                    if (event.key === Qt.Key_Down || event.key === Qt.Key_Up) {
                        if (settingsContent.searchOpen) {
                            settingsContent.moveSearchSelection(event.key === Qt.Key_Down ? 1 : -1);
                            event.accepted = true;
                            return;
                        }
                        const instance = GlobalStates.currentPageInstance;
                        if (instance && instance.contentY !== undefined) {
                            const step = 60;
                            const delta = event.key === Qt.Key_Down ? step : -step;
                            const maxY = Math.max(0, (instance.contentHeight ?? 0) - instance.height);
                            instance.contentY = Math.max(0, Math.min(maxY, instance.contentY + delta));
                        }
                        event.accepted = true;
                        return;
                    }
                }

                MouseArea {
                    id: bgDragHandle
                    anchors.top: parent.top
                    anchors.left: parent.left
                    anchors.right: parent.right
                    height: 44
                    z: 0
                    cursorShape: Qt.SizeAllCursor
                    drag.target: settingsWindow
                    drag.axis: Drag.XAndYAxis
                    onPressed: settingsWindow.userMoved = true
                    onDoubleClicked: settingsWindow.userMoved = false
                }

                Rectangle {
                    id: dragHandle
                    anchors.top: parent.top
                    anchors.left: parent.left
                    anchors.right: parent.right
                    height: 12
                    color: "transparent"
                    z: 2

                    MouseArea {
                        anchors.fill: parent
                        cursorShape: Qt.SizeAllCursor
                        drag.target: settingsWindow
                        drag.axis: Drag.XAndYAxis
                        onPressed: settingsWindow.userMoved = true
                        onDoubleClicked: settingsWindow.userMoved = false
                    }
                }

                SettingsContent {
                    id: settingsContent
                    anchors.fill: parent
                    z: 1
                    viewState: settingsViewState
                    panelActive: root.panelRequested
                }
            }
        }
    }

    IpcHandler {
        target: "settings"
        function toggle(): void { GlobalStates.settingsOpen = !GlobalStates.settingsOpen; }
        function open(): void   { GlobalStates.settingsOpen = true; }
        function close(): void  { GlobalStates.settingsOpen = false; }
    }

    CompositorGlobalShortcut {
        name: "settingsToggle"
        description: "Toggles settings panel"
        onPressed: GlobalStates.settingsOpen = !GlobalStates.settingsOpen;
    }
}
