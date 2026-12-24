import qs
import qs.services
import qs.modules.common
import qs.modules.common.widgets
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import Quickshell.Io
import Quickshell
import Quickshell.Wayland
import Quickshell.Hyprland

Scope {
    id: root
    property bool pinned: Config.options?.osk.pinnedOnStartup ?? false
    property bool panelLoaded: GlobalStates.oskOpen

    Timer {
        id: prewarmTimer
        interval: 1450
        repeat: false
        running: Config.ready && !root.panelLoaded
        onTriggered: root.panelLoaded = true
    }

    Connections {
        target: GlobalStates
        function onOskOpenChanged() {
            if (GlobalStates.oskOpen) {
                prewarmTimer.stop();
                root.panelLoaded = true;
            }
        }
    }

    component OskControlButton: GroupButton {
        baseWidth: 46
        baseHeight: 46
        clickedWidth: baseWidth
        clickedHeight: baseHeight + 6
        buttonRadius: Appearance.rounding.normal
    }

    Loader {
        id: oskLoader
        active: root.panelLoaded

        sourceComponent: PanelWindow {
            id: oskRoot
            property bool isShown: false
            readonly property real closedOffset: Math.max(200, oskBackground.height + Appearance.sizes.elevationMargin + 16)
            visible: true

            readonly property bool isPortrait: (oskRoot.screen?.height ?? 0) > (oskRoot.screen?.width ?? 0)
            readonly property real topDragExtend: 16
            readonly property real controlStripWidth: 52
            readonly property real targetOskWidth: isPortrait
                ? Math.max(360, (oskRoot.screen?.width ?? 1000) - 16)
                : Math.min((oskRoot.screen?.width ?? 1600) - 32, Math.round(Math.min((oskRoot.screen?.width ?? 1600) * 0.85, 1340)))
            readonly property string currentLayoutCode: ((WM.compositor === "niri" ? NiriXkb.currentLayoutCode : HyprlandXkb.currentLayoutCode) || "").toUpperCase()

            anchors {
                bottom: true
                left: true
                right: true
            }

            function hide(manual) {
                if (manual) TouchOsk.notifyManualHide();
                GlobalStates.oskOpen = false;
            }

            function snapHideForLock() {
                if (!oskRoot.isShown && !oskEnterAnim.running && !oskExitAnim.running && !GlobalStates.oskOpen) return;
                oskEnterAnim.stop();
                oskExitAnim.stop();
                slideBackAnim.stop();
                GlobalFocusGrab.removePersistent(oskRoot);
                oskRoot.isShown = false;
                oskBackground.opacity = 0;
                oskBackground.slideOffset = oskRoot.closedOffset;
            }

            function playOpen() {
                if (GlobalStates.screenLocked) return;
                oskExitAnim.stop();
                slideBackAnim.stop();
                const wasHidden = !oskRoot.isShown;
                oskRoot.isShown = true;
                GlobalFocusGrab.addPersistent(oskRoot);
                if (wasHidden) {
                    oskBackground.slideOffset = oskRoot.closedOffset;
                    oskBackground.opacity = 0;
                }
                oskEnterAnim.restart();
            }

            function playClose() {
                if (GlobalStates.screenLocked) {
                    oskRoot.snapHideForLock();
                    Qt.callLater(() => Ydotool.releaseAllKeys());
                    return;
                }
                oskEnterAnim.stop();
                slideBackAnim.stop();
                GlobalFocusGrab.removePersistent(oskRoot);
                if (oskRoot.isShown) oskExitAnim.restart();
                Qt.callLater(() => Ydotool.releaseAllKeys());
            }

            exclusiveZone: (root.pinned && GlobalStates.oskOpen && !GlobalStates.screenLocked) ? (oskBackground.height + Appearance.sizes.elevationMargin * 2 - Appearance.sizes.hyprlandGapsOut) : 0
            implicitWidth: oskBackground.width + Appearance.sizes.elevationMargin * 2
            implicitHeight: oskBackground.height + Appearance.sizes.elevationMargin + Math.max(Appearance.sizes.elevationMargin, oskRoot.topDragExtend)
            WlrLayershell.namespace: "quickshell:osk"
            WlrLayershell.layer: WlrLayer.Overlay
            WlrLayershell.keyboardFocus: WlrKeyboardFocus.None
            color: "transparent"

            mask: Region {
                item: (GlobalStates.oskOpen && !GlobalStates.screenLocked) ? oskInputArea : null
            }

            Item {
                id: oskInputArea
                anchors {
                    left: oskBackground.left
                    right: oskBackground.right
                    top: oskBackground.top
                    bottom: oskBackground.bottom
                    topMargin: -oskRoot.topDragExtend
                }
            }

            Component.onCompleted: {
                if (GlobalStates.oskOpen) {
                    oskRoot.playOpen();
                } else {
                    oskBackground.slideOffset = oskRoot.closedOffset;
                    oskBackground.opacity = 0;
                }
            }
            Component.onDestruction: {
                GlobalFocusGrab.removePersistent(oskRoot);
            }

            Connections {
                target: GlobalStates
                function onOskOpenChanged() {
                    if (GlobalStates.oskOpen) oskRoot.playOpen();
                    else oskRoot.playClose();
                }
                function onScreenLockedChanged() {
                    if (GlobalStates.screenLocked) {
                        oskRoot.snapHideForLock();
                        if (GlobalStates.oskOpen) {
                            GlobalStates.oskOpen = false;
                        }
                    }
                }
            }

            StyledRectangularShadow {
                visible: oskBackground.visible && opacity > 0.005
                target: oskBackground
                opacity: oskBackground.opacity * oskBackground.opacity
                transform: Translate { y: oskBackground.slideOffset }
            }

            Rectangle {
                id: oskBackground
                visible: !GlobalStates.screenLocked && (oskRoot.isShown || oskEnterAnim.running || oskExitAnim.running)
                WindowGlass {
                    visible: oskBackground.visible
                    anchors.fill: parent
                    glassEnabled: (parent?.color.a ?? 0) > 0
                    cardRadius: parent?.radius ?? 0
                    tint: parent?.color ?? "transparent"
                }
                anchors.horizontalCenter: parent.horizontalCenter
                anchors.bottom: parent.bottom
                anchors.bottomMargin: Appearance.sizes.elevationMargin
                color: Appearance.colors.colUiBackground
                radius: Appearance.rounding.windowRounding
                property real padding: 10
                width: Math.min((oskRoot.screen?.width ?? 1600) - 8, oskRoot.targetOskWidth)
                implicitHeight: oskMainColumn.implicitHeight + padding * 2

                onHeightChanged: {
                    if (!oskRoot.isShown && !oskEnterAnim.running && !oskExitAnim.running) {
                        oskBackground.slideOffset = oskRoot.closedOffset;
                    }
                }

                property real slideOffset: 0
                opacity: 0
                transform: Translate { y: oskBackground.slideOffset }

                ParallelAnimation {
                    id: oskEnterAnim
                    NumberAnimation {
                        target: oskBackground
                        property: "slideOffset"
                        to: 0
                        duration: Math.round(280 / Appearance.animation.speedScale)
                        easing.type: Easing.BezierSpline
                        easing.bezierCurve: Appearance.animationCurves.emphasizedDecel
                    }
                    NumberAnimation {
                        target: oskBackground
                        property: "opacity"
                        to: 1
                        duration: Math.round(180 / Appearance.animation.speedScale)
                        easing.type: Easing.OutCubic
                    }
                }

                ParallelAnimation {
                    id: oskExitAnim
                    NumberAnimation {
                        target: oskBackground
                        property: "slideOffset"
                        to: oskRoot.closedOffset
                        duration: Math.round(280 / Appearance.animation.speedScale)
                        easing.type: Easing.BezierSpline
                        easing.bezierCurve: Appearance.animationCurves.expressiveSmoothExit
                    }
                    NumberAnimation {
                        target: oskBackground
                        property: "opacity"
                        to: 0
                        duration: Math.round(230 / Appearance.animation.speedScale)
                        easing.type: Easing.BezierSpline
                        easing.bezierCurve: Appearance.animationCurves.expressiveSmoothExit
                    }
                    onFinished: {
                        if (!GlobalStates.oskOpen) oskRoot.isShown = false;
                    }
                }

                Keys.onPressed: (event) => {
                    if (event.key === Qt.Key_Escape) {
                        oskRoot.hide(true);
                    }
                }

                ColumnLayout {
                    id: oskMainColumn
                    anchors.fill: parent
                    anchors.margins: oskBackground.padding
                    spacing: 4

                    // Swipe-down drag handle
                    Item {
                        id: dragHandle
                        Layout.fillWidth: true
                        implicitHeight: 40

                        Rectangle {
                            anchors.centerIn: parent
                            anchors.verticalCenterOffset: -3
                            width: 64
                            height: 5
                            radius: 3
                            color: Appearance.colors.colOnSurfaceVariant
                            opacity: dragArea.dragging ? 0.85 : 0.45
                            Behavior on opacity {
                                NumberAnimation { duration: 120 }
                            }
                        }

                        NumberAnimation {
                            id: slideBackAnim
                            target: oskBackground
                            property: "slideOffset"
                            to: 0
                            duration: 160
                            easing.type: Easing.OutCubic
                        }

                        MouseArea {
                            id: dragArea
                            anchors {
                                left: parent.left
                                right: parent.right
                                top: parent.top
                                bottom: parent.bottom
                                leftMargin: -oskBackground.padding
                                rightMargin: -oskBackground.padding
                                topMargin: -(oskBackground.padding + oskRoot.topDragExtend)
                                bottomMargin: -4
                            }
                            property real startWinY: 0
                            property bool dragging: false
                            onPressed: mouse => {
                                startWinY = dragArea.mapToItem(oskRoot.contentItem, mouse.x, mouse.y).y;
                                dragging = true;
                                slideBackAnim.stop();
                            }
                            onPositionChanged: mouse => {
                                if (!dragging) return;
                                const dy = dragArea.mapToItem(oskRoot.contentItem, mouse.x, mouse.y).y - startWinY;
                                oskBackground.slideOffset = Math.max(0, dy);
                            }
                            onReleased: mouse => {
                                if (!dragging) return;
                                dragging = false;
                                const dy = dragArea.mapToItem(oskRoot.contentItem, mouse.x, mouse.y).y - startWinY;
                                if (dy >= 34) {
                                    oskRoot.hide(true);
                                } else {
                                    slideBackAnim.restart();
                                }
                            }
                            onCanceled: {
                                dragging = false;
                                slideBackAnim.restart();
                            }
                        }
                    }

                    RowLayout {
                        id: oskRowLayout
                        Layout.fillWidth: true
                        spacing: 8

                        VerticalButtonGroup {
                            Layout.alignment: Qt.AlignVCenter
                            OskControlButton {
                                toggled: root.pinned
                                downAction: () => root.pinned = !root.pinned
                                contentItem: MaterialSymbol {
                                    text: "keep"
                                    horizontalAlignment: Text.AlignHCenter
                                    verticalAlignment: Text.AlignVCenter
                                    iconSize: Appearance.font.pixelSize.larger
                                    color: root.pinned ? Appearance.m3colors.m3onPrimary : Appearance.colors.colOnLayer0
                                }
                            }
                            OskControlButton {
                                visible: WM.compositor === "niri" || HyprlandXkb.layoutCodes.length > 1
                                onClicked: () => {
                                    if (WM.compositor === "niri") NiriXkb.switchNextLayout();
                                    else HyprlandXkb.switchNextLayout();
                                }
                                contentItem: AnimatedStyledText {
                                    horizontalAlignment: Text.AlignHCenter
                                    verticalAlignment: Text.AlignVCenter
                                    text: oskRoot.currentLayoutCode
                                    font.pixelSize: Appearance.font.pixelSize.small
                                    font.weight: Font.DemiBold
                                    color: Appearance.colors.colOnLayer0
                                    animateChange: true
                                }
                            }
                            OskControlButton {
                                onClicked: () => oskRoot.hide(true)
                                contentItem: MaterialSymbol {
                                    horizontalAlignment: Text.AlignHCenter
                                    verticalAlignment: Text.AlignVCenter
                                    text: "keyboard_hide"
                                    iconSize: Appearance.font.pixelSize.larger
                                }
                            }
                        }

                        Rectangle {
                            Layout.topMargin: 12
                            Layout.bottomMargin: 12
                            Layout.fillHeight: true
                            implicitWidth: 1
                            color: Appearance.colors.colOutlineVariant
                        }

                        OskContent {
                            id: oskContent
                            Layout.fillWidth: true
                            availableWidth: Math.max(300, oskRoot.targetOskWidth - oskRoot.controlStripWidth - oskBackground.padding * 2 - 20)
                            portrait: oskRoot.isPortrait
                        }
                    }
                }
            }
        }
    }

    IpcHandler {
        target: "osk"

        function toggle(): void {
            if (GlobalStates.oskOpen) TouchOsk.notifyManualHide();
            GlobalStates.oskOpen = !GlobalStates.oskOpen;
        }

        function close(): void {
            TouchOsk.notifyManualHide();
            GlobalStates.oskOpen = false;
        }

        function open(): void {
            GlobalStates.oskOpen = true;
        }
    }

    CompositorGlobalShortcut {
        name: "oskToggle"
        description: "Toggles on screen keyboard on press"

        onPressed: {
            if (GlobalStates.oskOpen) TouchOsk.notifyManualHide();
            GlobalStates.oskOpen = !GlobalStates.oskOpen;
        }
    }

    CompositorGlobalShortcut {
        name: "oskOpen"
        description: "Opens on screen keyboard on press"

        onPressed: {
            GlobalStates.oskOpen = true;
        }
    }

    CompositorGlobalShortcut {
        name: "oskClose"
        description: "Closes on screen keyboard on press"

        onPressed: {
            TouchOsk.notifyManualHide();
            GlobalStates.oskOpen = false;
        }
    }
}
