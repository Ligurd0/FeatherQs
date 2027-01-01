import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Hyprland
import Quickshell.Services.SystemTray
import qs
import qs.services
import qs.modules.common
import qs.modules.common.widgets

Item {
    id: root
    property color contentColor: Appearance.colors.colOnLayer2
    property bool contentColorOverridden: false
    signal styleEditorRequested()
    property bool vertical: false
    property bool compact: false
    property bool invertSide: false
    readonly property string _screenName: root.QsWindow?.window?.screen?.name ?? ""
    property string _registeredAnchorScreen: ""
    readonly property bool trayOverflowOpen: root.showOverflowMenu
        && GlobalStates.trayOverflowOpen
        && (GlobalStates.trayOverflowScreen === "" || GlobalStates.trayOverflowScreen === root._screenName)
    readonly property bool activeHighlight: root.trayOverflowOpen
    readonly property bool buttonPressed: trayOverflowArea.pressed
    readonly property bool buttonHovered: trayOverflowArea.containsMouse
    signal pressRippleRequested(real localX, real localY)
    signal pressRippleReleased()
    property bool showSeparator: true
    property bool showOverflowMenu: true
    property var activeMenu: null
    readonly property bool isOnLeft: Config.options.bar.layouts.leftLayout.includes("sysTray")
    readonly property bool isMaterial: Config.options.bar.cornerStyle === 3 || Config.options.bar.cornerStyle === 4

    visible: SystemTray.items.values.length > 0
    implicitWidth: vertical ? Appearance.sizes.verticalBarWidth : (isMaterial ? pill.implicitWidth - 4 : gridLayout.implicitWidth)
    implicitHeight: vertical ? gridLayout.implicitHeight + 6 : Appearance.sizes.barHeight

    property list<var> pinnedItems: TrayService.pinnedItems
    property list<var> unpinnedItems: TrayService.unpinnedItems

    function _syncTrayAnchor() {
        const target = (root.showOverflowMenu && root._screenName.length > 0) ? root._screenName : ""
        if (root._registeredAnchorScreen === target) return
        if (root._registeredAnchorScreen.length > 0) {
            GlobalStates.unregisterTrayAnchor(root._registeredAnchorScreen, trayOverflowButton)
            root._registeredAnchorScreen = ""
        }
        if (target.length > 0) {
            GlobalStates.registerTrayAnchor(target, trayOverflowButton)
            root._registeredAnchorScreen = target
        }
    }
    on_ScreenNameChanged: root._syncTrayAnchor()
    onShowOverflowMenuChanged: root._syncTrayAnchor()
    Component.onCompleted: root._syncTrayAnchor()
    Component.onDestruction: {
        if (root._registeredAnchorScreen.length > 0) {
            GlobalStates.unregisterTrayAnchor(root._registeredAnchorScreen, trayOverflowButton)
            root._registeredAnchorScreen = ""
        }
    }

    function grabFocus() { focusGrab.active = true }
    function setExtraWindowAndGrabFocus(window) {
        if (root.activeMenu && root.activeMenu !== window) {
            if (typeof root.activeMenu.close === "function")
                root.activeMenu.close(true)
            root.activeMenu = null
        }
        root.activeMenu = window
        root.grabFocus()
    }
    function releaseFocus(closedWindow) {
        if (!closedWindow || root.activeMenu === closedWindow)
            root.activeMenu = null
        if (!root.activeMenu)
            focusGrab.active = false
    }

    HyprlandFocusGrab {
        id: focusGrab
        active: false
        windows: [root.activeMenu]
        onCleared: {
            if (root.activeMenu) {
                const m = root.activeMenu
                root.activeMenu = null
                if (typeof m.close === "function")
                    m.close()
            }
        }
    }

    Rectangle {
        id: pill
        visible: false
        anchors.centerIn: parent
        color: "transparent"
        radius: Appearance.rounding.full
        implicitWidth: root.vertical ? 32 : gridLayout.implicitWidth
        implicitHeight: root.vertical ? gridLayout.implicitHeight + 12 : 32
    }

    GridLayout {
        id: gridLayout
        columns: root.vertical ? 1 : -1
        anchors.centerIn: parent
        rowSpacing: 4
        columnSpacing: root.compact ? -4 : -6

        Item {
            id: trayOverflowButton
            visible: root.showOverflowMenu && root.unpinnedItems.length > 0
            Layout.alignment: Qt.AlignVCenter | Qt.AlignHCenter
            implicitWidth: Math.max(35, trayChevron.implicitWidth + 13)
            implicitHeight: Math.max(24, trayChevron.implicitHeight + 9)

            MouseArea {
                id: trayOverflowArea
                anchors.fill: parent
                anchors.leftMargin: root.pinnedItems.length === 0 ? -(root.compact ? 2 : 5) : -2
                anchors.rightMargin: root.pinnedItems.length === 0 ? -(root.compact ? 2 : 5) : -2
                anchors.topMargin: -4
                anchors.bottomMargin: -4
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                acceptedButtons: Qt.LeftButton | Qt.RightButton

                onPressed: (event) => {
                    if (event.button === Qt.LeftButton) {
                        const pt = root.mapFromItem(trayOverflowArea, event.x, event.y)
                        root.pressRippleRequested(pt.x, pt.y)
                        if (root.trayOverflowOpen) {
                            GlobalStates.trayOverflowOpen = false
                        } else {
                            GlobalStates.trayOverflowScreen = root._screenName
                            GlobalStates.trayOverflowOpen = true
                        }
                    }
                    event.accepted = true
                }
                onReleased: (event) => {
                    if (event.button === Qt.LeftButton)
                        root.pressRippleReleased()
                }
                onCanceled: root.pressRippleReleased()
                onPressAndHold: (event) => {
                    if (event.button === Qt.RightButton)
                        root.styleEditorRequested()
                }
            }

            MaterialSymbol {
                id: trayChevron
                anchors.centerIn: parent
                iconSize: Appearance.font.pixelSize.huge
                text: Config.options.bar.bottom ? "keyboard_arrow_up" : "keyboard_arrow_down"
                horizontalAlignment: Text.AlignHCenter
                color: root.trayOverflowOpen ? Appearance.colors.colOnPrimary : root.contentColor
                Behavior on color {
                    ColorAnimation {
                        duration: Math.round(200 / Appearance.animation.speedScale)
                        easing.type: Easing.OutCubic
                    }
                }
                rotation: (root.trayOverflowOpen ? 180 : 0) - (90 * root.vertical) + (180 * root.invertSide)
                Behavior on rotation {
                    NumberAnimation {
                        duration: Math.round(320 / Appearance.animation.speedScale)
                        easing.type: Easing.BezierSpline
                        easing.bezierCurve: Appearance.animationCurves.expressiveDefaultSpatial
                    }
                }
            }
        }

        Repeater {
            model: ScriptModel { values: root.pinnedItems }
            delegate: SysTrayItem {
                required property SystemTrayItem modelData
                item: modelData
                iconTint: root.trayOverflowOpen ? Appearance.colors.colOnPrimary : Appearance.colors.colOnLayer0
                Layout.alignment: Qt.AlignVCenter | Qt.AlignHCenter
                Layout.fillHeight: !root.vertical
                Layout.fillWidth: root.vertical
                Layout.leftMargin:  root.compact ? 3 : 6
                Layout.rightMargin: root.compact ? 3 : 6
                onMenuClosed: (win) => root.releaseFocus(win)
                onMenuOpened: (qsWindow) => root.setExtraWindowAndGrabFocus(qsWindow)
                onStyleEditorRequested: root.styleEditorRequested()
            }
        }
    }
}
