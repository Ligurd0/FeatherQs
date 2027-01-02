import qs.modules.common
import qs.modules.common.widgets
import qs.services
import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Services.Pipewire
import Qt5Compat.GraphicalEffects

Item {
    id: root
    required property PwNode node
    readonly property bool nodeReady: (root.node?.ready ?? false) && Number.isFinite(root.node?.audio?.volume)
    readonly property real nodeVolume: root.nodeReady ? root.node.audio.volume : 0
    property bool _volumeSynced: false

    function scheduleVolumeAnimEnable() {
        if (!root.nodeReady || root._volumeSynced) return;
        Qt.callLater(() => {
            if (root && root.nodeReady) root._volumeSynced = true;
        });
    }

    Component.onCompleted: scheduleVolumeAnimEnable()
    onNodeChanged: {
        root._volumeSynced = false;
        scheduleVolumeAnimEnable();
    }
    onNodeReadyChanged: scheduleVolumeAnimEnable()

    PwObjectTracker {
        objects: root.node ? [root.node] : []
    }

    implicitHeight: rowLayout.implicitHeight

    RowLayout {
        id: rowLayout
        anchors.fill: parent
        spacing: 6

        MouseArea {
            property real size: 36
            Layout.alignment: Qt.AlignHCenter | Qt.AlignVCenter
            Layout.preferredWidth: size
            Layout.preferredHeight: size

            cursorShape: Qt.PointingHandCursor
            onClicked: if (root.node?.audio) root.node.audio.muted = !root.node.audio.muted

            hoverEnabled: true
            property bool hovered: containsMouse
            StyledToolTip {
                text: (root.node?.audio?.muted ?? false) ? Translation.tr("Click to unmute") : Translation.tr("Click to mute")
            }

            Image {
                id: iconImg
                anchors.fill: parent
                visible: false
                sourceSize.width: parent.size
                sourceSize.height: parent.size
                source: {
                    let icon;
                    icon = AppSearch.guessIcon(root.node?.properties?.["application.icon-name"] ?? "");
                    if (AppSearch.iconExists(icon))
                        return SystemAppearance.iconPath(icon, "image-missing");
                    icon = AppSearch.guessIcon(root.node?.properties?.["node.name"] ?? "");
                    return SystemAppearance.iconPath(icon, "image-missing");
                }
            }

            Desaturate {
                anchors.fill: iconImg
                source: iconImg
                desaturation: (root.node?.audio?.muted ?? false) ? 1.0 : 0.0
                visible: iconImg.source !== ""
                opacity: (root.node?.audio?.muted ?? false) ? 0.4 : 1.0

                Behavior on opacity {
                    enabled: root.visible && root._volumeSynced
                    NumberAnimation {
                        duration: 150
                    }
                }
                Behavior on desaturation {
                    enabled: root.visible && root._volumeSynced
                    NumberAnimation {
                        duration: 150
                    }
                }
            }

            MaterialSymbol {
                anchors.centerIn: parent
                visible: root.node?.audio?.muted ?? false
                text: root.node?.isSink ? "volume_off" : "mic_off"
                iconSize: 22
                color: Appearance.colors.colOnLayer1
            }
        }

        ColumnLayout {
            Layout.fillWidth: true
            spacing: -4

            StyledText {
                Layout.fillWidth: true
                font.pixelSize: Appearance.font.pixelSize.small
                color: Appearance.colors.colSubtext
                elide: Text.ElideRight
                text: {
                    // application.name -> description -> name
                    const app = Audio.appNodeDisplayName(root.node);
                    const media = root.node?.properties?.["media.name"];
                    return media != undefined ? `${app} • ${media}` : app;
                }
            }

            StyledSlider {
                id: slider
                animateValue: root._volumeSynced
                value: root.nodeVolume
                onMoved: {
                    if (root.node?.audio) root.node.audio.volume = value;
                }
                configuration: StyledSlider.Configuration.S
            }

            Binding {
                target: slider
                property: "value"
                value: root.nodeVolume
                when: root.nodeReady && !slider.pressed
                restoreMode: Binding.RestoreNone
            }
        }
    }
}
