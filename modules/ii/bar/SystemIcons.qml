import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Services.UPower
import qs
import qs.services
import qs.modules.common
import qs.modules.common.widgets
import qs.modules.common.functions

Item {
    id: root
    property color contentColor: Appearance.colors.colOnLayer1
    property bool contentColorOverridden: false
    property bool borderless: Config.options.bar.borderless
    property bool showDate: Config.options.bar.verbose
    property bool vertical: Config.options.bar.vertical
    property bool compact: false
    property bool isMaterial: Config.options.bar.cornerStyle === 3 || Config.options.bar.cornerStyle === 4
    property bool isDi: GlobalStates.dynamicIslandEnabled && Config.options.bar.dynamicIsland.rightWidget === "systemIcons" 

    readonly property color iconColor: root.contentColorOverridden ? root.contentColor : (root.isDi ? Appearance.colors.colOnLayer1 : (root.isMaterial ? (Config.options.background.widgets.glass.enable ? Appearance.colors.colOnLayer0 : Appearance.colors.colOnPrimary) : Appearance.colors.colOnLayer1))
    readonly property bool hasStandaloneXkb:
        (Config.options.bar.layouts.leftLayout ?? []).includes("hyprlandXkbIndicator")
        || (Config.options.bar.layouts.middleLayout ?? []).includes("hyprlandXkbIndicator")
        || (Config.options.bar.layouts.rightLayout ?? []).includes("hyprlandXkbIndicator")

    implicitWidth: root.vertical ? 32 : flow.implicitWidth + (root.isMaterial ? (root.compact ? 8 : 12) : 4)
    implicitHeight: root.vertical ? flow.implicitHeight + 4 : Math.max(32, Appearance.sizes.barHeight - 8)

    MouseArea {
        anchors.fill: parent
        onPressed: {
            GlobalStates.sidebarRightOpen = !GlobalStates.sidebarRightOpen;
        }
    }

    Flow {
        id: flow
        anchors.centerIn: parent
        flow: root.vertical ? Flow.TopToBottom : Flow.LeftToRight
        spacing: isMaterial ? 2 : root.vertical ? 6 : 10

        Revealer {
            reveal: true
            Item {
                id: volumeItem
                implicitWidth: root.vertical ? volumeColLayout.implicitWidth : volumeRowLayout.implicitWidth
                implicitHeight: root.vertical ? volumeColLayout.implicitHeight : volumeRowLayout.implicitHeight
                property bool hovered: false

                RowLayout {
                    id: volumeRowLayout
                    visible: !root.vertical
                    anchors.centerIn: parent
                    spacing: 3

                    MaterialSymbol {
                        Layout.alignment: Qt.AlignVCenter
                        text: {
                            if (Audio.sink?.audio?.muted) return "volume_off"
                            return "volume_up";
                        }
                        iconSize: Appearance.font.pixelSize.larger
                        color: root.iconColor
                    }

                    StyledText {
                        Layout.alignment: Qt.AlignVCenter
                        visible: false
                        font.pixelSize: Appearance.font.pixelSize.small
                        font.features: { "tnum": 1 }
                        color: root.iconColor
                        text: `${Math.round((Audio.sink?.audio?.volume ?? 0) * 100)}`
                    }
                }

                ColumnLayout {
                    id: volumeColLayout
                    visible: root.vertical
                    anchors.centerIn: parent
                    spacing: 1

                    MaterialSymbol {
                        Layout.alignment: Qt.AlignHCenter
                        text: {
                            if (Audio.sink?.audio?.muted) return "volume_off";
                            return "volume_up";
                        }
                        iconSize: Appearance.font.pixelSize.larger
                        color: root.iconColor
                    }

                    StyledText {
                        Layout.alignment: Qt.AlignHCenter
                        visible: false
                        font.pixelSize: Appearance.font.pixelSize.smallest
                        font.features: { "tnum": 1 }
                        color: root.iconColor
                        text: `${Math.round((Audio.sink?.audio?.volume ?? 0) * 100)}`
                    }
                }

                MouseArea {
                    anchors.fill: parent
                    acceptedButtons: Qt.LeftButton
                    hoverEnabled: true
                    onEntered: volumeItem.hovered = true
                    onExited: volumeItem.hovered = false
                    onWheel: wheel => {
                        if (wheel.angleDelta.y > 0) {
                            Audio.incrementVolume();
                        } else if (wheel.angleDelta.y < 0) {
                            Audio.decrementVolume();
                        }
                    }
                    onPressed: mouse => {
                        GlobalStates.sidebarRightOpen = !GlobalStates.sidebarRightOpen;
                    }
                }
            }
        }
        Revealer {
            reveal: Audio.source?.audio?.muted ?? false
            MaterialSymbol {
                text: "mic_off"
                iconSize: Appearance.font.pixelSize.larger
                color: root.iconColor
            }
        }
        Loader {
            active: !root.hasStandaloneXkb
            visible: active
            source: "HyprlandXkbIndicator.qml"
            onLoaded: {
                item.interactive = false;
                item.contentColor = Qt.binding(() => root.iconColor);
                item.contentColorOverridden = true;
            }
        }
        MaterialSymbol {
            text: Network.materialSymbol
            iconSize: Appearance.font.pixelSize.larger
            color: root.iconColor
        }
        MaterialSymbol {
            visible: BluetoothStatus.available
            text: BluetoothStatus.connected ? "bluetooth_connected" : BluetoothStatus.enabled ? "bluetooth" : "bluetooth_disabled"
            iconSize: Appearance.font.pixelSize.larger
            color: root.iconColor
        }
        Repeater {
            model: ScriptModel {
                values: PeripheralBattery.lowDevices
                objectProp: "nativePath"
            }
            delegate: MaterialSymbol {
                id: peripheralIcon
                required property var modelData
                readonly property bool critical: PeripheralBattery.isCritical(modelData)
                property bool hovered: peripheralMouse.containsMouse
                text: {
                    switch (modelData.type) {
                    case UPowerDeviceType.Mouse: return "mouse";
                    case UPowerDeviceType.Keyboard: return "keyboard";
                    case UPowerDeviceType.Headset:
                    case UPowerDeviceType.Headphones: return "headphones";
                    case UPowerDeviceType.GamingInput: return "sports_esports";
                    case UPowerDeviceType.Phone: return "smartphone";
                    default: return "battery_alert";
                    }
                }
                iconSize: Appearance.font.pixelSize.larger
                color: critical ? Appearance.colors.colError : root.iconColor
                fill: 1

                MouseArea {
                    id: peripheralMouse
                    anchors.fill: parent
                    hoverEnabled: true
                    acceptedButtons: Qt.NoButton
                }

                StyledToolTip {
                    text: `${modelData.model || Translation.tr("Device")} • ${Math.round(modelData.percentage * 100)}%`
                }
            }
        }
        Loader {
            id: notifLoader
            active: Notifications.silent || Notifications.unread > 0
            visible: active
            source: "NotificationUnreadCount.qml"
        }
    }
}