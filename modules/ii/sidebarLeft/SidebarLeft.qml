import qs
import qs.services
import qs.modules.common
import qs.modules.common.widgets
import qs.modules.common.functions
import QtQuick
import Quickshell.Io
import Quickshell
import Quickshell.Wayland
import Quickshell.Hyprland

Scope { // Scope
    id: root
    property bool detach: false
    property bool pin: false
    property Component contentComponent: SidebarLeftContent {}
    property Item sidebarContent
    readonly property bool centerOnly: Config.options.bar.layouts.leftLayout.length === 0 && Config.options.bar.layouts.rightLayout.length === 0 && !Config.options.bar.vertical
    readonly property real barCenterOnlyOffset: (Config.options.bar.centerOnlyReserveFrame && root.centerOnly)
        ? Config.options.bar.frameThickness
        : Appearance.sizes.barHeight

    function toggleDetach() {
        root.detach = !root.detach;
    }

    Process { // Dodge cursor away, pin, move cursor back
        id: pinWithFunnyHyprlandWorkaroundProc
        property var hook: null
        property int cursorX;
        property int cursorY;
        function doIt() {
            command = ["hyprctl", "cursorpos"]
            hook = (output) => {
                cursorX = parseInt(output.split(",")[0]);
                cursorY = parseInt(output.split(",")[1]);
                doIt2();
            }
            running = true;
        }
        function doIt2(output) {
            command = ["bash", "-c", "hyprctl dispatch 'hl.dsp.cursor.move({x=9999,y=9999})'"];
            hook = () => {
                doIt3();
            }
            running = true;
        }
        function doIt3(output) {
            root.pin = !root.pin;
            command = ["bash", "-c", `sleep 0.01; hyprctl dispatch 'hl.dsp.cursor.move({x=${cursorX},y=${cursorY}})'`];
            hook = null
            running = true;
        }
        stdout: StdioCollector {
            onStreamFinished: {
                pinWithFunnyHyprlandWorkaroundProc.hook(text);
            }
        }
    }

    function togglePin() {
        if (!root.pin) pinWithFunnyHyprlandWorkaroundProc.doIt()
        else root.pin = !root.pin;
    }

    property bool loaded: false

    function ensureContent() {
        if (!root.sidebarContent) {
            root.sidebarContent = contentComponent.createObject(null, {
                "scopeRoot": root,
            });
        }
        return root.sidebarContent;
    }

    function load() {
        unloadTimer.stop();
        root.loaded = true;
        if (root.detach) detachedSidebarLoader.active = true;
        else sidebarLoader.active = true;
    }

    function unload() {
        root.loaded = false;
        if (sidebarLoader.item) GlobalFocusGrab.removeDismissable(sidebarLoader.item);
        if (root.sidebarContent) {
            root.sidebarContent.parent = null;
            root.sidebarContent.destroy();
            root.sidebarContent = null;
        }
        sidebarLoader.active = false;
        detachedSidebarLoader.active = false;
    }

    Timer {
        id: prewarmTimer
        interval: 950
        repeat: false
        running: Config.ready && !root.loaded && !root.detach
        onTriggered: root.load()
    }

    Timer {
        id: unloadTimer
        interval: 60000
        onTriggered: {
            if (!GlobalStates.sidebarLeftOpen && root.sidebarContent && typeof root.sidebarContent.unloadInactivePages === "function") {
                root.sidebarContent.unloadInactivePages();
            }
        }
    }

    Connections {
        target: GlobalStates
        function onSidebarLeftOpenChanged() {
            if (GlobalStates.sidebarLeftOpen) {
                prewarmTimer.stop();
                unloadTimer.stop();
                root.load();
            } else {
                unloadTimer.restart();
            }
        }
    }

    Component.onCompleted: {
        if (GlobalStates.sidebarLeftOpen) root.load();
    }

    onDetachChanged: {
        if (!root.loaded) return;
        if (root.detach) {
            GlobalFocusGrab.removeDismissable(sidebarLoader.item) // Remove sidebar from the focus grab system
            sidebarContent.parent = null; // Detach content from sidebar
            sidebarLoader.active = false; // Unload sidebar
            detachedSidebarLoader.active = true; // Load detached window
            detachedSidebarLoader.item.contentParent.children = [sidebarContent];
        } else {
            sidebarContent.parent = null; // Detach content from window
            detachedSidebarLoader.active = false; // Unload detached window
            sidebarLoader.active = true; // Load sidebar
            sidebarLoader.item.contentParent.children = [sidebarContent];
        }
    }

    Loader {
        id: sidebarLoader
        active: false
        onLoaded: item.contentParent.children = [root.ensureContent()]
        sourceComponent: PanelWindow { // Window
            id: panelWindow

            readonly property bool useFullMask: WM.compositor !== "hyprland"
            property bool isShown: false
            readonly property real openX: Appearance.sizes.hyprlandGapsOut
            readonly property real closedX: -sidebarLeftBackground.width - Appearance.sizes.elevationMargin - 8
            visible: true

            function snapHideForLock() {
                if (!panelWindow.isShown && !openSlideAnim.running && !closeSlideAnim.running && !GlobalStates.sidebarLeftOpen) return;
                openSlideAnim.stop();
                closeSlideAnim.stop();
                GlobalFocusGrab.removeDismissable(panelWindow);
                panelWindow.isShown = false;
                sidebarLeftBackground.x = panelWindow.closedX;
            }

            function playOpen() {
                if (GlobalStates.screenLocked) return;
                closeSlideAnim.stop();
                const wasHidden = !panelWindow.isShown;
                panelWindow.isShown = true;
                GlobalFocusGrab.addDismissable(panelWindow);
                sidebarLeftBackground.forceActiveFocus();
                if (wasHidden) sidebarLeftBackground.x = panelWindow.closedX;
                openSlideAnim.restart();
            }

            function playClose() {
                if (GlobalStates.screenLocked) {
                    panelWindow.snapHideForLock();
                    return;
                }
                openSlideAnim.stop();
                GlobalFocusGrab.removeDismissable(panelWindow);
                if (panelWindow.isShown) closeSlideAnim.restart();
            }

            Component.onCompleted: {
                if (GlobalStates.sidebarLeftOpen) {
                    panelWindow.playOpen();
                } else {
                    sidebarLeftBackground.x = panelWindow.closedX;
                }
            }
            Component.onDestruction: {
                GlobalFocusGrab.removeDismissable(panelWindow);
            }

            Connections {
                target: GlobalStates
                function onSidebarLeftOpenChanged() {
                    if (GlobalStates.sidebarLeftOpen) panelWindow.playOpen();
                    else panelWindow.playClose();
                }
                function onScreenLockedChanged() {
                    if (GlobalStates.screenLocked) {
                        panelWindow.snapHideForLock();
                        if (GlobalStates.sidebarLeftOpen) {
                            GlobalStates.sidebarLeftOpen = false;
                        }
                    }
                }
            }

            property bool extend: false
            property real sidebarWidth: Math.min(
                panelWindow.extend ? Appearance.sizes.sidebarWidthExtended : Appearance.sizes.sidebarWidth,
                Math.max(320, (panelWindow.screen?.width ?? 460) - 16)
            )
            property var contentParent: sidebarLeftBackground

            function hide() {
                GlobalStates.sidebarLeftOpen = false
            }

            exclusionMode: ExclusionMode.Normal
            exclusiveZone: (root.pin && GlobalStates.sidebarLeftOpen && !GlobalStates.screenLocked) ? sidebarWidth : 0
            implicitWidth: Math.min(Appearance.sizes.sidebarWidthExtended, Math.max(320, (panelWindow.screen?.width ?? 750) - 16)) + Appearance.sizes.elevationMargin
            WlrLayershell.namespace: "quickshell:sidebarLeft"
            // Hyprland 0.49: OnDemand is Exclusive, Exclusive just breaks click-outside-to-close
            WlrLayershell.keyboardFocus: (GlobalStates.sidebarLeftOpen && !GlobalStates.screenLocked) ? WlrKeyboardFocus.OnDemand : WlrKeyboardFocus.None
            color: "transparent"

            anchors {
                top: true
                left: true
                bottom: true
            }

            margins {
                top: {
                    if (Config.options.bar.bottom) return 0;
                    if (Config?.options.bar.autoHide.enable) return 0;
                    if (!centerOnly) return 0;
                    switch (Config.options.bar.cornerStyle) {
                    case 0:
                    case 4:
                    case 6: return -root.barCenterOnlyOffset;
                    case 1: return -root.barCenterOnlyOffset + Appearance.sizes.hyprlandGapsOut;
                    case 2: return -root.barCenterOnlyOffset + Appearance.sizes.hyprlandGapsOut;
                    case 3: return -root.barCenterOnlyOffset - Appearance.sizes.hyprlandGapsOut;
                    default: return 0;
                    }
                }
                bottom: {
                    if (!Config.options.bar.bottom) return 0;
                    if (Config?.options.bar.autoHide.enable) return 0;
                    if (!centerOnly) return 0;
                    switch (Config.options.bar.cornerStyle) {
                    case 0:
                    case 4:
                    case 6: return -root.barCenterOnlyOffset;
                    case 1: return -root.barCenterOnlyOffset + Appearance.sizes.hyprlandGapsOut;
                    case 2: return -root.barCenterOnlyOffset + Appearance.sizes.hyprlandGapsOut;
                    case 3: return -root.barCenterOnlyOffset - Appearance.sizes.hyprlandGapsOut;
                    default: return 0;
                    }
                }
            }

            mask: Region {
                item: (GlobalStates.sidebarLeftOpen && !GlobalStates.screenLocked) ? (panelWindow.useFullMask ? fullMaskArea : sidebarMaskArea) : null
            }

            Item {
                id: sidebarMaskArea
                x: panelWindow.openX
                y: sidebarLeftBackground.y
                width: sidebarLeftBackground.width
                height: sidebarLeftBackground.height
            }

            Connections {
                target: GlobalFocusGrab
                function onDismissed() {
                    if (GlobalStates.sidebarLeftOpen) panelWindow.hide();
                }
            }

            // Content
            Item {
                id: fullMaskArea
                anchors.fill: parent
            }

            MouseArea {
                id: outsideClickArea
                anchors.fill: parent
                enabled: panelWindow.useFullMask && GlobalStates.sidebarLeftOpen
                visible: panelWindow.useFullMask && GlobalStates.sidebarLeftOpen
                onClicked: panelWindow.hide()
            }

            StyledRectangularShadow {
                visible: sidebarLeftBackground.visible
                target: sidebarLeftBackground
                radius: sidebarLeftBackground.radius
            }
            WindowGlass {
                visible: sidebarLeftBackground.visible
                anchors.fill: sidebarLeftBackground
                cardRadius: sidebarLeftBackground.radius
                tint: Appearance.colors.colUiBackground
            }

            NumberAnimation {
                id: openSlideAnim
                target: sidebarLeftBackground
                property: "x"
                to: panelWindow.openX
                duration: Math.round(270 / Appearance.animation.speedScale)
                easing.type: Easing.BezierSpline
                easing.bezierCurve: Appearance.animationCurves.emphasizedDecel
            }

            NumberAnimation {
                id: closeSlideAnim
                target: sidebarLeftBackground
                property: "x"
                to: panelWindow.closedX
                duration: Math.round(210 / Appearance.animation.speedScale)
                easing.type: Easing.BezierSpline
                easing.bezierCurve: Appearance.animationCurves.emphasizedAccel
                onFinished: {
                    if (!GlobalStates.sidebarLeftOpen) panelWindow.isShown = false;
                }
            }

            Rectangle {
                id: sidebarLeftBackground
                visible: !GlobalStates.screenLocked && (panelWindow.isShown || openSlideAnim.running || closeSlideAnim.running)
                anchors.top: parent.top
                anchors.topMargin: Appearance.sizes.hyprlandGapsOut
                width: panelWindow.sidebarWidth - Appearance.sizes.hyprlandGapsOut - Appearance.sizes.elevationMargin
                height: parent.height - Appearance.sizes.hyprlandGapsOut * 2
                color: Config.options.background.widgets.glass.enable ? "transparent" : Appearance.colors.colUiBackground
                border.width: 1
                border.color: ColorUtils.transparentize(Appearance.colors.colLayer0Border, 0.8) 
                radius: Appearance.rounding.screenRounding - Appearance.sizes.hyprlandGapsOut + 1

                onWidthChanged: {
                    if (!panelWindow.isShown && !openSlideAnim.running && !closeSlideAnim.running) {
                        sidebarLeftBackground.x = panelWindow.closedX;
                    }
                }

                Behavior on width {
                    animation: Appearance.animation.elementMove.numberAnimation.createObject(this)
                }

                MouseArea {
                    anchors.fill: parent
                    onClicked: (mouse) => { mouse.accepted = true }
                }

                Keys.onPressed: (event) => {
                    if (event.key === Qt.Key_Escape) {
                        panelWindow.hide();
                    }
                    if (event.modifiers === Qt.ControlModifier) {
                        if (event.key === Qt.Key_O) {
                            panelWindow.extend = !panelWindow.extend;
                        } else if (event.key === Qt.Key_D) {
                            root.toggleDetach();
                        } else if (event.key === Qt.Key_P) {
                            root.togglePin();
                        }
                        event.accepted = true;
                    }
                }
            }
        }
    }

    Loader {
        id: detachedSidebarLoader
        active: false
        onLoaded: item.contentParent.children = [root.ensureContent()]

        sourceComponent: FloatingWindow {
            id: detachedSidebarRoot
            title: "illogical-impulse Sidebar"
            property var contentParent: detachedSidebarBackground
            color: "transparent"

            visible: GlobalStates.sidebarLeftOpen
            onVisibleChanged: {
                if (!visible) GlobalStates.sidebarLeftOpen = false;
            }
            
            WindowGlass {
                anchors.fill: detachedSidebarBackground
                cardRadius: detachedSidebarBackground.radius
                tint: Appearance.colors.colUiBackground
            }

            Rectangle {
                id: detachedSidebarBackground
                anchors.fill: parent
                color: Config.options.background.widgets.glass.enable ? "transparent" : Appearance.colors.colUiBackground

                Keys.onPressed: (event) => {
                    if (event.modifiers === Qt.ControlModifier) {
                        if (event.key === Qt.Key_D) {
                            root.toggleDetach();
                        }
                        event.accepted = true;
                    }
                }
            }
        }
    }

    IpcHandler {
        target: "sidebarLeft"

        function toggle(): void {
            GlobalStates.sidebarLeftOpen = !GlobalStates.sidebarLeftOpen
        }

        function close(): void {
            GlobalStates.sidebarLeftOpen = false
        }

        function open(): void {
            GlobalStates.sidebarLeftOpen = true
        }
    }

    CompositorGlobalShortcut {
        name: "sidebarLeftToggle"
        description: "Toggles left sidebar on press"

        onPressed: {
            GlobalStates.sidebarLeftOpen = !GlobalStates.sidebarLeftOpen;
        }
    }

    CompositorGlobalShortcut {
        name: "sidebarLeftOpen"
        description: "Opens left sidebar on press"

        onPressed: {
            GlobalStates.sidebarLeftOpen = true;
        }
    }

    CompositorGlobalShortcut {
        name: "sidebarLeftClose"
        description: "Closes left sidebar on press"

        onPressed: {
            GlobalStates.sidebarLeftOpen = false;
        }
    }

    CompositorGlobalShortcut {
        name: "sidebarLeftToggleDetach"
        description: "Detach left sidebar into a window/Attach it back"

        onPressed: {
            root.detach = !root.detach;
        }
    }

}