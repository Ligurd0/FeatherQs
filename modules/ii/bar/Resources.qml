import qs.services
import qs.modules.common
import qs.modules.common.widgets
import QtQuick
import QtQuick.Layouts

BarWidgetSwitcherArea {
    id: root
    property color contentColor: Appearance.colors.colOnSecondaryContainer
    property bool contentColorOverridden: false
    property bool alwaysShowAllResources: false
    property bool compact: false
    horizontalExtraPadding: root.compact ? 4 : 12
    leftExtraPadding: Config.options.bar.resources.style === "text" ? 4 : 0

    hoverEnabled: !Config.options.bar.tooltips.clickToShow

    readonly property bool needsNetwork: (Config.options.bar.resources.alwaysShowNetwork && !root.compact)
        || (resourcesPopup.active && (Config.options.bar.resources.popupCards ?? []).includes("network"))
    readonly property bool needsTemp: resourcesPopup.active && (Config.options.bar.resources.popupCards ?? []).includes("cpu")
    property bool _netClaimed: false
    property bool _tempClaimed: false

    Connections {
        target: resourcesPopup
        function onActiveChanged() {
            if (resourcesPopup.active) {
                ResourceUsage.refreshDiskIfNeeded();
            }
        }
    }

    function syncNetworkClaim() {
        if (root.needsNetwork && !root._netClaimed) {
            ResourceUsage.networkConsumers++;
            root._netClaimed = true;
        } else if (!root.needsNetwork && root._netClaimed) {
            ResourceUsage.networkConsumers = Math.max(0, ResourceUsage.networkConsumers - 1);
            root._netClaimed = false;
        }
    }

    function syncTempClaim() {
        if (root.needsTemp && !root._tempClaimed) {
            ResourceUsage.tempConsumers++;
            root._tempClaimed = true;
        } else if (!root.needsTemp && root._tempClaimed) {
            ResourceUsage.tempConsumers = Math.max(0, ResourceUsage.tempConsumers - 1);
            root._tempClaimed = false;
        }
    }

    onNeedsNetworkChanged: syncNetworkClaim()
    onNeedsTempChanged: syncTempClaim()
    Component.onCompleted: {
        ResourceUsage.consumers++;
        syncNetworkClaim();
        syncTempClaim();
    }
    Component.onDestruction: {
        ResourceUsage.consumers = Math.max(0, ResourceUsage.consumers - 1);
        if (root._netClaimed) {
            ResourceUsage.networkConsumers = Math.max(0, ResourceUsage.networkConsumers - 1);
            root._netClaimed = false;
        }
        if (root._tempClaimed) {
            ResourceUsage.tempConsumers = Math.max(0, ResourceUsage.tempConsumers - 1);
            root._tempClaimed = false;
        }
    }

    TextMetrics {
        id: netRateMetrics
        text: "99.9 MB/s"
        font.pixelSize: Appearance.font.pixelSize.smallest
        font.weight: Font.Medium
    }

    component BarNetSpeed: ColumnLayout {
        id: barNet
        property bool vertical: false
        spacing: -3

        RowLayout {
            spacing: barNet.vertical ? 1 : 3

            MaterialSymbol {
                text: "arrow_upward"
                iconSize: barNet.vertical
                    ? Appearance.font.pixelSize.smallest
                    : Appearance.font.pixelSize.smaller
                color: root.contentColorOverridden ? root.contentColor : Appearance.colors.colTertiary
                opacity: ResourceUsage.netUploadSpeed > 0 ? 1 : 0.45

                Behavior on opacity {
                    NumberAnimation {
                        duration: Appearance.animation.elementMoveFast.duration
                        easing.type: Appearance.animation.elementMoveFast.type
                        easing.bezierCurve: Appearance.animation.elementMoveFast.bezierCurve
                    }
                }
            }

            StyledText {
                Layout.preferredWidth: barNet.vertical ? -1 : netRateMetrics.width
                horizontalAlignment: Text.AlignRight
                text: ResourceUsage.formatNetRate(ResourceUsage.netUploadSpeed, barNet.vertical)
                color: root.contentColor
                font.pixelSize: Appearance.font.pixelSize.smallest
                font.weight: Font.Medium
                font.features: { "tnum": 1 }
            }
        }

        RowLayout {
            spacing: barNet.vertical ? 1 : 3

            MaterialSymbol {
                text: "arrow_downward"
                iconSize: barNet.vertical
                    ? Appearance.font.pixelSize.smallest
                    : Appearance.font.pixelSize.smaller
                color: root.contentColorOverridden ? root.contentColor : Appearance.colors.colPrimary
                opacity: ResourceUsage.netDownloadSpeed > 0 ? 1 : 0.45

                Behavior on opacity {
                    NumberAnimation {
                        duration: Appearance.animation.elementMoveFast.duration
                        easing.type: Appearance.animation.elementMoveFast.type
                        easing.bezierCurve: Appearance.animation.elementMoveFast.bezierCurve
                    }
                }
            }

            StyledText {
                Layout.preferredWidth: barNet.vertical ? -1 : netRateMetrics.width
                horizontalAlignment: Text.AlignRight
                text: ResourceUsage.formatNetRate(ResourceUsage.netDownloadSpeed, barNet.vertical)
                color: root.contentColor
                font.pixelSize: Appearance.font.pixelSize.smallest
                font.weight: Font.Medium
                font.features: { "tnum": 1 }
            }
        }
    }

    rowDefault: Component {
        RowLayout {
            spacing: 0
            Resource {
                contentColor: root.contentColor
                contentColorOverridden: root.contentColorOverridden
                iconName: "memory"
                label: "RAM"
                shown: Config.options.bar.resources.alwaysShowRam
                percentage: ResourceUsage.memoryUsedPercentage
                warningThreshold: Config.options.bar.resources.memoryWarningThreshold
            }
            Resource {
                contentColor: root.contentColor
                contentColorOverridden: root.contentColorOverridden
                iconName: "planner_review"
                label: "CPU"
                shown: Config.options.bar.resources.alwaysShowCpu
                percentage: ResourceUsage.cpuUsage
                Layout.leftMargin: shown ? (root.compact ? 3 : 6) : 0
                warningThreshold: Config.options.bar.resources.cpuWarningThreshold
            }
            Resource {
                contentColor: root.contentColor
                contentColorOverridden: root.contentColorOverridden
                iconName: "thermostat"
                label: "TMP"
                shown: Config.options.bar.resources.alwaysShowCpuTemp
                percentage: ResourceUsage.cpuTemp / 100
                Layout.leftMargin: shown ? (root.compact ? 3 : 6) : 0
            }
            Resource {
                contentColor: root.contentColor
                contentColorOverridden: root.contentColorOverridden
                iconName: "hard_drive"
                label: "DSK"
                shown: Config.options.bar.resources.alwaysShowDisk
                percentage: ResourceUsage.diskUsedPercentage
                Layout.leftMargin: shown ? (root.compact ? 3 : 6) : 0
            }
            Resource {
                contentColor: root.contentColor
                contentColorOverridden: root.contentColorOverridden
                iconName: "swap_horiz"
                label: "SWP"
                shown: Config.options.bar.resources.alwaysShowSwap
                percentage: ResourceUsage.swapUsedPercentage
                Layout.leftMargin: shown ? (root.compact ? 3 : 6) : 0
                warningThreshold: Config.options.bar.resources.swapWarningThreshold
            }
            Loader {
                active: Config.options.bar.resources.alwaysShowNetwork && !root.compact
                visible: active
                Layout.leftMargin: visible ? (root.compact ? 3 : 6) : 0
                Layout.alignment: Qt.AlignVCenter
                sourceComponent: BarNetSpeed {}
            }
        }
    }

    rowMaterial: Component {
        RowLayout {
            spacing: 0
            Resource {
                contentColor: root.contentColor
                contentColorOverridden: root.contentColorOverridden
                iconName: "memory"
                label: "RAM"
                shown: Config.options.bar.resources.alwaysShowRam
                percentage: ResourceUsage.memoryUsedPercentage
                warningThreshold: Config.options.bar.resources.memoryWarningThreshold
            }
            Resource {
                contentColor: root.contentColor
                contentColorOverridden: root.contentColorOverridden
                iconName: "planner_review"
                label: "CPU"
                shown: Config.options.bar.resources.alwaysShowCpu
                percentage: ResourceUsage.cpuUsage
                Layout.leftMargin: shown ? (root.compact ? 3 : 6) : 0
                warningThreshold: Config.options.bar.resources.cpuWarningThreshold
            }
            Resource {
                contentColor: root.contentColor
                contentColorOverridden: root.contentColorOverridden
                iconName: "thermostat"
                label: "TMP"
                shown: Config.options.bar.resources.alwaysShowCpuTemp
                percentage: ResourceUsage.cpuTemp / 100
                Layout.leftMargin: shown ? (root.compact ? 3 : 6) : 0
            }
            Resource {
                contentColor: root.contentColor
                contentColorOverridden: root.contentColorOverridden
                iconName: "hard_drive"
                label: "DSK"
                shown: Config.options.bar.resources.alwaysShowDisk
                percentage: ResourceUsage.diskUsedPercentage
                Layout.leftMargin: shown ? (root.compact ? 3 : 6) : 0
            }
            Resource {
                contentColor: root.contentColor
                contentColorOverridden: root.contentColorOverridden
                iconName: "swap_horiz"
                label: "SWP"
                shown: Config.options.bar.resources.alwaysShowSwap
                percentage: ResourceUsage.swapUsedPercentage
                Layout.leftMargin: shown ? (root.compact ? 3 : 6) : 0
                warningThreshold: Config.options.bar.resources.swapWarningThreshold
            }
            Loader {
                active: Config.options.bar.resources.alwaysShowNetwork && !root.compact
                visible: active
                Layout.leftMargin: visible ? (root.compact ? 3 : 6) : 0
                Layout.alignment: Qt.AlignVCenter
                sourceComponent: BarNetSpeed {}
            }
        }
    }

    colDefault: Component {
        ColumnLayout {
            spacing: 7
            Resource {
                contentColor: root.contentColor
                contentColorOverridden: root.contentColorOverridden
                Layout.alignment: Qt.AlignHCenter
                iconName: "memory"
                label: "RAM"
                vertical: true
                visible: Config.options.bar.resources.alwaysShowRam
                percentage: ResourceUsage.memoryUsedPercentage
                warningThreshold: Config.options.bar.resources.memoryWarningThreshold
            }
            Resource {
                contentColor: root.contentColor
                contentColorOverridden: root.contentColorOverridden
                Layout.alignment: Qt.AlignHCenter
                iconName: "planner_review"
                label: "CPU"
                vertical: true
                visible: Config.options.bar.resources.alwaysShowCpu
                percentage: ResourceUsage.cpuUsage
                warningThreshold: Config.options.bar.resources.cpuWarningThreshold
            }
            Resource {
                contentColor: root.contentColor
                contentColorOverridden: root.contentColorOverridden
                Layout.alignment: Qt.AlignHCenter
                iconName: "thermostat"
                label: "TMP"
                vertical: true
                visible: Config.options.bar.resources.alwaysShowCpuTemp
                percentage: ResourceUsage.cpuTemp / 100
            }
            Resource {
                contentColor: root.contentColor
                contentColorOverridden: root.contentColorOverridden
                Layout.alignment: Qt.AlignHCenter
                iconName: "hard_drive"
                label: "DSK"
                vertical: true
                visible: Config.options.bar.resources.alwaysShowDisk
                percentage: ResourceUsage.diskUsedPercentage
            }
            Resource {
                contentColor: root.contentColor
                contentColorOverridden: root.contentColorOverridden
                Layout.alignment: Qt.AlignHCenter
                iconName: "swap_horiz"
                label: "SWP"
                vertical: true
                visible: Config.options.bar.resources.alwaysShowSwap
                percentage: ResourceUsage.swapUsedPercentage
                warningThreshold: Config.options.bar.resources.swapWarningThreshold
            }
            Loader {
                active: Config.options.bar.resources.alwaysShowNetwork
                visible: active
                Layout.alignment: Qt.AlignHCenter
                sourceComponent: BarNetSpeed { vertical: true }
            }
        }
    }

    colMaterial: Component {
        ColumnLayout {
            spacing: 7
            Resource {
                contentColor: root.contentColor
                contentColorOverridden: root.contentColorOverridden
                Layout.alignment: Qt.AlignHCenter
                iconName: "memory"
                label: "RAM"
                vertical: true
                visible: Config.options.bar.resources.alwaysShowRam
                percentage: ResourceUsage.memoryUsedPercentage
                warningThreshold: Config.options.bar.resources.memoryWarningThreshold
            }
            Resource {
                contentColor: root.contentColor
                contentColorOverridden: root.contentColorOverridden
                Layout.alignment: Qt.AlignHCenter
                iconName: "planner_review"
                label: "CPU"
                vertical: true
                visible: Config.options.bar.resources.alwaysShowCpu
                percentage: ResourceUsage.cpuUsage
                warningThreshold: Config.options.bar.resources.cpuWarningThreshold
            }
            Resource {
                contentColor: root.contentColor
                contentColorOverridden: root.contentColorOverridden
                Layout.alignment: Qt.AlignHCenter
                iconName: "thermostat"
                label: "TMP"
                vertical: true
                visible: Config.options.bar.resources.alwaysShowCpuTemp
                percentage: ResourceUsage.cpuTemp / 100
            }
            Resource {
                contentColor: root.contentColor
                contentColorOverridden: root.contentColorOverridden
                Layout.alignment: Qt.AlignHCenter
                iconName: "hard_drive"
                label: "DSK"
                vertical: true
                visible: Config.options.bar.resources.alwaysShowDisk
                percentage: ResourceUsage.diskUsedPercentage
            }
            Resource {
                contentColor: root.contentColor
                contentColorOverridden: root.contentColorOverridden
                Layout.alignment: Qt.AlignHCenter
                iconName: "swap_horiz"
                label: "SWP"
                vertical: true
                visible: Config.options.bar.resources.alwaysShowSwap
                percentage: ResourceUsage.swapUsedPercentage
                warningThreshold: Config.options.bar.resources.swapWarningThreshold
            }
            Loader {
                active: Config.options.bar.resources.alwaysShowNetwork
                visible: active
                Layout.alignment: Qt.AlignHCenter
                sourceComponent: BarNetSpeed { vertical: true }
            }
        }
    }

    ResourcesPopup {
        id: resourcesPopup
        hoverTarget: (Config.options.bar.resources.popupCards ?? ["ram", "swap", "cpu", "disk"]).length > 0 ? root : null
    }
}
