import qs.modules.common.widgets
import qs.modules.common
import QtQuick
import QtQuick.Layouts
import qs.services

RowLayout {
    id: root
    opacity: root.enabled ? 1 : 0.4
    spacing: 10

    property string text: ""
    property string description: ""
    property string buttonIcon: ""
    property alias value: slider.value
    property alias tooltipContent: slider.tooltipContent
    property alias stopIndicatorValues: slider.stopIndicatorValues
    property alias stepSize: slider.stepSize
    readonly property alias pressed: slider.pressed
    signal moved()

    function _notifySection() {
        let p = root.parent;
        while (p) {
            if (typeof p.notifySettingChanged === "function") { p.notifySettingChanged(); return; }
            p = p.parent;
        }
    }
    property bool usePercentTooltip: true
    property real from: slider.from
    property real to: slider.to
    property real textWidth: 165
    property bool showLabel: true

    RowLayout {
        id: row
        visible: root.showLabel
        spacing: 10
        Layout.fillWidth: false
        Layout.preferredWidth: root.textWidth
        Layout.minimumWidth: root.textWidth
        Layout.maximumWidth: root.textWidth

        OptionalMaterialSymbol {
            id: iconWidget
            icon: root.buttonIcon
            iconSize: Appearance.font.pixelSize.larger
        }
        ColumnLayout {
            Layout.fillWidth: true
            Layout.minimumWidth: 0
            spacing: 0
            StyledText {
                id: labelWidget
                Layout.fillWidth: true
                wrapMode: Text.Wrap
                text: root.text
                color: Appearance.colors.colOnSecondaryContainer
            }
            StyledText {
                Layout.fillWidth: true
                visible: root.description.length > 0
                text: root.description
                font.pixelSize: Appearance.font.pixelSize.smaller
                color: Appearance.colors.colSubtext
                wrapMode: Text.Wrap
            }
        }
    }
    StyledSlider {
        id: slider
        Layout.fillWidth: true
        Layout.minimumWidth: 140
        configuration: StyledSlider.Configuration.XS
        usePercentTooltip: root.usePercentTooltip
        value: root.value
        from: root.from
        to: root.to
        onMoved: {
            root.moved();
            root._notifySection();
        }
    }
}