import qs.modules.common
import qs.modules.common.widgets
import qs.services
import QtQuick
import QtQuick.Layouts

StyledPopup {
    id: root

    readonly property var validIds: ["ram", "swap", "cpu", "disk", "network"]
    readonly property var activeCards: {
        const list = Config.options.bar.resources.popupCards ?? ["ram", "swap", "cpu", "disk"]
        return list.filter(id => validIds.includes(id))
    }

    function formatKB(kb) {
        return (kb / (1024 * 1024)).toFixed(1) + " GB"
    }

    readonly property string networkTitle: {
        if (Network.ethernet)
            return Network.networkName || Translation.tr("Ethernet")
        if (Network.wifiStatus === "connected")
            return Network.active?.ssid || Network.networkName || Translation.tr("Wi-Fi")
        return Translation.tr("Not connected")
    }

    readonly property Component ramCard: Component {
        ResourceCard {
            label: "RAM"
            iconText: "memory"
            iconShape: MaterialShape.Shape.Clover4Leaf
            value: ResourceUsage.memoryUsed / ResourceUsage.memoryTotal
            sublabel: root.formatKB(ResourceUsage.memoryUsed) + " / " + root.formatKB(ResourceUsage.memoryTotal)
        }
    }

    readonly property Component swapCard: Component {
        ResourceCard {
            label: "Swap"
            iconText: "swap_horiz"
            iconShape: MaterialShape.Shape.Bun
            value: ResourceUsage.swapUsedPercentage
            sublabel: root.formatKB(ResourceUsage.swapUsed) + " / " + root.formatKB(ResourceUsage.swapTotal)
        }
    }

    readonly property Component cpuCard: Component {
        ResourceCard {
            label: "CPU"
            iconText: "planner_review"
            iconShape: MaterialShape.Shape.Gem
            value: ResourceUsage.cpuUsage
            sublabel: `${Math.round(ResourceUsage.cpuTemp)}°C`
            sublabelColor: ResourceUsage.cpuTemp > 80 ? Appearance.colors.colError
                : ResourceUsage.cpuTemp > 60 ? Appearance.m3colors.m3tertiary
                : Appearance.colors.colOnLayer1
        }
    }

    readonly property Component diskCard: Component {
        ResourceCard {
            label: "Disk"
            iconText: "hard_drive"
            iconShape: MaterialShape.Shape.Circle
            value: ResourceUsage.diskUsedPercentage
            sublabel: root.formatKB(ResourceUsage.diskUsed) + " / " + root.formatKB(ResourceUsage.diskTotal)
        }
    }

    readonly property Component networkCard: Component {
        Rectangle {
            width: 150
            height: 96
            radius: 16
            color: Appearance.colors.colSurfaceContainerLow

            ColumnLayout {
                anchors.fill: parent
                anchors.margins: 12
                spacing: 4

                RowLayout {
                    Layout.fillWidth: true
                    Layout.topMargin: -4
                    spacing: 6

                    MaterialShapeWrappedMaterialSymbol {
                        shape: MaterialShape.Shape.Puffy
                        text: Network.materialSymbol
                        iconSize: Appearance.font.pixelSize.huge
                        implicitSize: 28
                        color: "transparent"
                        colSymbol: Appearance.colors.colPrimary
                        Layout.alignment: Qt.AlignVCenter
                    }

                    StyledText {
                        text: Translation.tr("Network")
                        font.pixelSize: Appearance.font.pixelSize.small
                        font.weight: Font.Medium
                        color: Appearance.colors.colOnSurface
                        Layout.fillWidth: true
                        elide: Text.ElideRight
                        Layout.alignment: Qt.AlignVCenter
                    }
                }

                ColumnLayout {
                    Layout.fillWidth: true
                    spacing: 1

                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 3

                        MaterialSymbol {
                            text: "arrow_downward"
                            iconSize: Appearance.font.pixelSize.smaller
                            color: Appearance.colors.colPrimary
                        }

                        StyledText {
                            text: ResourceUsage.formatNetRate(ResourceUsage.netDownloadSpeed, false)
                            font.pixelSize: Appearance.font.pixelSize.smaller
                            font.weight: Font.DemiBold
                            font.features: { "tnum": 1 }
                            color: Appearance.colors.colOnSurface
                        }

                        Item { Layout.fillWidth: true }

                        StyledText {
                            text: ResourceUsage.formatBytes(ResourceUsage.netDownloadedBytes, "")
                            font.pixelSize: Appearance.font.pixelSize.smallest || 10
                            font.features: { "tnum": 1 }
                            color: Appearance.colors.colOnSurfaceVariant
                            opacity: 0.65
                        }
                    }

                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 3

                        MaterialSymbol {
                            text: "arrow_upward"
                            iconSize: Appearance.font.pixelSize.smaller
                            color: Appearance.colors.colTertiary
                        }

                        StyledText {
                            text: ResourceUsage.formatNetRate(ResourceUsage.netUploadSpeed, false)
                            font.pixelSize: Appearance.font.pixelSize.smaller
                            font.weight: Font.DemiBold
                            font.features: { "tnum": 1 }
                            color: Appearance.colors.colOnSurface
                        }

                        Item { Layout.fillWidth: true }

                        StyledText {
                            text: ResourceUsage.formatBytes(ResourceUsage.netUploadedBytes, "")
                            font.pixelSize: Appearance.font.pixelSize.smallest || 10
                            font.features: { "tnum": 1 }
                            color: Appearance.colors.colOnSurfaceVariant
                            opacity: 0.65
                        }
                    }
                }

                StyledText {
                    text: root.networkTitle
                    font.pixelSize: Appearance.font.pixelSize.smallest || 10
                    color: Appearance.colors.colOnSurfaceVariant
                    opacity: 0.65
                    Layout.fillWidth: true
                    elide: Text.ElideRight
                }
            }
        }
    }

    Grid {
        columns: root.activeCards.length <= 1 ? 1 : 2
        rowSpacing: 5
        columnSpacing: 5

        Repeater {
            model: root.activeCards
            delegate: Loader {
                required property string modelData
                width: 150
                height: 96
                sourceComponent: {
                    switch (modelData) {
                    case "ram": return root.ramCard
                    case "swap": return root.swapCard
                    case "cpu": return root.cpuCard
                    case "disk": return root.diskCard
                    case "network": return root.networkCard
                    default: return null
                    }
                }
            }
        }
    }
}
