import QtQuick
import QtQuick.Layouts
import qs
import qs.services
import qs.modules.common
import qs.modules.common.functions
import qs.modules.common.widgets
import qs.modules.common.widgets.widgetCanvas
import qs.modules.ii.background.widgets

AbstractBackgroundWidget {
    Component.onCompleted: ResourceUsage.consumers++
    Component.onDestruction: ResourceUsage.consumers--
    id: root
    configEntryName: "resources"
    hoverEnabled: true

    property real widgetWidth: 420
    property real cardSpacing: 12
    property real cardHeight: 120
    property real cardWidth: (widgetWidth - cardSpacing * 2) / 3
    property bool isVertical: root.configEntry.vertical ?? false
    property bool hasBattery: Battery.available

    implicitWidth: root.isVertical ? root.cardWidth : root.widgetWidth
    implicitHeight: root.isVertical ? (root.cardHeight * 3 + root.cardSpacing * 2) : root.cardHeight

    component StatCard: WidgetCard {
        id: statCard
        property string icon: ""
        property string value: ""
        property string label: ""
        property bool loading: false
        property int shape: MaterialShape.Shape.Cookie12Sided
        property color bgColor: Appearance.colors.colPrimaryContainer
        property color onBgColor: Appearance.colors.colOnPrimaryContainer
        property color shapeColor: Appearance.colors.colPrimary
        property color onShapeColor: Appearance.colors.colOnPrimary

        implicitWidth: root.cardWidth
        implicitHeight: root.cardHeight
        widget: root
        surfaceColor: statCard.bgColor
        onContainerColor: statCard.onBgColor
        accentColor: statCard.shapeColor
        onAccentColor: statCard.onShapeColor

        ColumnLayout {
            anchors {
                fill: parent
                margins: 14
            }
            spacing: -4

            MaterialShapeWrappedMaterialSymbol {
                Layout.alignment: Qt.AlignRight
                shape: statCard.shape
                color: statCard.colBadgeBg
                colSymbol: statCard.colBadgeFg
                text: statCard.icon
                iconSize: 18
                fill: 1
                padding: 6
                implicitWidth: 34
                implicitHeight: 34
            }

            Item { Layout.fillHeight: true }

            StyledText {
                id: valueText
                visible: !statCard.loading
                text: statCard.value
                font.pixelSize: Appearance.font.pixelSize.hugeass
                font.weight: Font.Bold
                color: statCard.colText
            }

            TextPlaceholder {
                target: valueText
                visible: statCard.loading
                placeholderWidth: 56
                color: statCard.colSkeleton
            }

            StyledText {
                text: statCard.label
                font.pixelSize: Appearance.font.pixelSize.small
                color: statCard.colTextMuted
            }
        }
    }

    Grid {
        id: row
        columns: root.isVertical ? 1 : 3
        rows: root.isVertical ? 3 : 1
        spacing: root.cardSpacing

        Behavior on columns {
            NumberAnimation { duration: 300; easing.type: Easing.OutCubic }
        }

        StatCard {
            icon: "planner_review"
            value: Math.round(ResourceUsage.cpuUsage * 100) + "%"
            label: "CPU"
            loading: !ResourceUsage.cpuLoaded
            shape: MaterialShape.Shape.Gem
        }
        StatCard {
            icon: "memory"
            value: Math.round(ResourceUsage.memoryUsedPercentage * 100) + "%"
            label: "RAM"
            loading: !ResourceUsage.memoryLoaded
            shape: MaterialShape.Shape.Cookie4Sided
            bgColor: Appearance.colors.colSecondaryContainer
            onBgColor: Appearance.colors.colOnSecondaryContainer
            shapeColor: Appearance.colors.colSecondary
            onShapeColor: Appearance.colors.colOnSecondary
        }
        StatCard {
            icon: root.hasBattery ? "battery_full" : "storage"
            value: root.hasBattery
                ? Math.round(Battery.percentage * 100) + "%"
                : Math.round(ResourceUsage.diskUsedPercentage * 100) + "%"
            label: root.hasBattery ? "Battery" : "Disk"
            loading: !root.hasBattery && !ResourceUsage.diskLoaded
            shape: MaterialShape.Shape.Cookie12Sided
            bgColor: Appearance.colors.colTertiaryContainer
            onBgColor: Appearance.colors.colOnTertiaryContainer
            shapeColor: Appearance.colors.colTertiary
            onShapeColor: Appearance.colors.colOnTertiary
        }
    }
    WidgetFlipHandle {
        anchorItem: root
        hoverActive: root.containsMouse
        locked: Config.options.background.widgetsLocked
        onClicked: {
            root.isVertical = !root.isVertical
            root.configEntry.vertical = root.isVertical
        }
    }
}
