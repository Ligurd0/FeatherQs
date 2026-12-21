#pragma ComponentBehavior: Bound
import qs.modules.common
import qs.modules.common.functions
import qs.modules.common.widgets
import qs.services
import Quickshell
import QtQuick
import QtQuick.Layouts

MouseArea {
    id: root
    property color contentColor: Appearance.colors.colOnLayer1
    property bool contentColorOverridden: false
    signal styleEditorRequested()
    property bool hovered: false
    property bool vertical: Config.options.bar.vertical
    property bool isMaterial: Config.options.bar.cornerStyle === 3 || Config.options.bar.cornerStyle === 4

    implicitWidth: vertical ? 32 : isMaterial ? (contentLoader.item?.implicitWidth ?? 0) : (contentLoader.item?.implicitWidth + 8 ?? 0)
    implicitHeight: vertical ? (contentLoader.item?.implicitHeight ?? 0) : Appearance.sizes.barHeight

    acceptedButtons: Qt.LeftButton | Qt.RightButton
    hoverEnabled: !Config.options.bar.tooltips.clickToShow

    onClicked: (mouse) => {
        if (mouse.button === Qt.RightButton) {
            Weather.getData();
            Quickshell.execDetached(["notify-send",
                Translation.tr("Weather"),
                Translation.tr("Refreshing (manually triggered)"),
                "-a", "Shell"
            ])
        }
    }

    onPressAndHold: (mouse) => {
        if (mouse.button === Qt.RightButton) root.styleEditorRequested()
    }

    Loader {
        id: contentLoader
        anchors.centerIn: parent
        sourceComponent: root.vertical ? colContent : rowContent
    }

    Component {
        id: rowContent
        RowLayout {
            spacing: 6

            MaterialSymbol {
                visible: !root.isMaterial
                fill: 0
                text: Icons.getWeatherIcon(Weather.data.wCode) ?? "cloud"
                iconSize: Appearance.font.pixelSize.large
                color: root.contentColor
                Layout.alignment: Qt.AlignVCenter
            }

            StyledText {
                id: tempRowNormal
                visible: !root.isMaterial && Weather.loaded
                font.pixelSize: Appearance.font.pixelSize.small
                color: root.contentColor
                text: Weather.data?.temp ?? "--°"
                Layout.alignment: Qt.AlignVCenter
            }

            TextPlaceholder {
                target: tempRowNormal
                visible: !root.isMaterial && !Weather.loaded
                animated: Weather.loadingActive
                placeholderWidth: 32
                color: ColorUtils.applyAlpha(root.contentColor, 0.28)
                Layout.alignment: Qt.AlignVCenter
            }

            StyledText {
                id: tempRowMat
                visible: root.isMaterial && Weather.loaded
                font.pixelSize: Appearance.font.pixelSize.small
                color: Appearance.colors.colOnLayer0
                text: Weather.data?.temp ?? "--°"
                Layout.alignment: Qt.AlignVCenter
                leftPadding: 5
            }

            TextPlaceholder {
                target: tempRowMat
                visible: root.isMaterial && !Weather.loaded
                animated: Weather.loadingActive
                placeholderWidth: 32
                color: ColorUtils.applyAlpha(Appearance.colors.colOnLayer0, 0.28)
                Layout.alignment: Qt.AlignVCenter
                Layout.leftMargin: 5
            }

            Rectangle {
                visible: root.isMaterial
                width: 25
                height: 25
                radius: Appearance.rounding.full
                color: Appearance.colors.colPrimary

                MaterialSymbol {
                    anchors.centerIn: parent
                    fill: 0
                    text: Icons.getWeatherIcon(Weather.data.wCode) ?? "cloud"
                    iconSize: Appearance.font.pixelSize.normal
                    color: Appearance.colors.colOnPrimary
                }
            }
        }
    }

    Component {
        id: colContent
        ColumnLayout {
            spacing: root.isMaterial ? 2 : 0

            MaterialSymbol {
                visible: !root.isMaterial
                fill: 0
                text: Icons.getWeatherIcon(Weather.data.wCode) ?? "cloud"
                iconSize: Appearance.font.pixelSize.large
                color: root.contentColor
                Layout.alignment: Qt.AlignHCenter
            }

            StyledText {
                id: tempColNormal
                visible: !root.isMaterial && Weather.loaded
                font.pixelSize: Appearance.font.pixelSize.small
                color: root.contentColor
                text: (Weather.data?.temp ?? "--°").replace(/[CF]$/, "")
                Layout.alignment: Qt.AlignHCenter
            }

            TextPlaceholder {
                target: tempColNormal
                visible: !root.isMaterial && !Weather.loaded
                animated: Weather.loadingActive
                placeholderWidth: 22
                color: ColorUtils.applyAlpha(root.contentColor, 0.28)
                Layout.alignment: Qt.AlignHCenter
            }

            StyledText {
                id: tempColMat
                visible: root.isMaterial && Weather.loaded
                font.pixelSize: Appearance.font.pixelSize.small
                color: Appearance.colors.colPrimary
                text: (Weather.data?.temp ?? "--°").replace(/[CF]$/, "")
                Layout.alignment: Qt.AlignHCenter
                Layout.topMargin: 3
            }

            TextPlaceholder {
                target: tempColMat
                visible: root.isMaterial && !Weather.loaded
                animated: Weather.loadingActive
                placeholderWidth: 22
                color: ColorUtils.applyAlpha(Appearance.colors.colPrimary, 0.28)
                Layout.alignment: Qt.AlignHCenter
                Layout.topMargin: 3
            }

            Rectangle {
                visible: root.isMaterial
                width: 25
                height: 25
                radius: Appearance.rounding.full
                color: Appearance.colors.colPrimary
                Layout.alignment: Qt.AlignHCenter

                MaterialSymbol {
                    anchors.centerIn: parent
                    fill: 0
                    text: Icons.getWeatherIcon(Weather.data.wCode) ?? "cloud"
                    iconSize: Appearance.font.pixelSize.normal
                    color: Appearance.colors.colOnPrimary
                }
            }
        }
    }

    WeatherPopup {
        id: weatherPopup
        hoverTarget: root
    }
}