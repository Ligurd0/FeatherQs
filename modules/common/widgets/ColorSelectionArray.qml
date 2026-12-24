import QtQuick
import QtQuick.Layouts
import qs.modules.common
import qs.modules.common.widgets
import qs.modules.common.functions

// Plain Item root (no GridLayout) to prevent recursive rearrange & squished swatch rows.
Item {
    id: root
    opacity: root.enabled ? 1 : 0.4
    Layout.fillWidth: true
    Layout.leftMargin: 8
    Layout.rightMargin: 8
    implicitWidth: !root.showLabel ? Math.ceil(root.naturalSwatchesWidth) : 0

    property string icon: "palette"
    property string text: "Color"
    property string currentValue: ""
    property var options: ["primary", "secondary", "tertiary", "primaryContainer", "secondaryContainer", "tertiaryContainer", "layer1", "layer0"]
    property bool showLabel: true
    property real itemSpacing: 10
    property bool showTooltip: false
    readonly property real naturalSwatchesWidth: options.length * 40 + Math.max(0, options.length - 1) * itemSpacing
    readonly property real naturalLabelWidth: root.showLabel ? (iconSymbol.implicitWidth + 10 + labelMetrics.advanceWidth) : 0
    property bool shouldStack: false
    property bool _alive: true

    signal selected(string newValue)

    implicitHeight: !root.showLabel
        ? swatchesFlow.implicitHeight
        : (root.shouldStack
            ? (labelRow.implicitHeight + 8 + swatchesFlow.implicitHeight)
            : Math.max(labelRow.implicitHeight, swatchesFlow.implicitHeight))

    function _updateStackMode() {
        if (!root._alive) return;
        if (!root.showLabel || root.width <= 0) {
            root.shouldStack = false;
            return;
        }
        root.shouldStack = (root.naturalLabelWidth + 16 + root.naturalSwatchesWidth) > root.width;
    }

    function _safeUpdateStack() {
        if (root && root._alive && typeof root._updateStackMode === "function") root._updateStackMode();
    }

    Component.onDestruction: root._alive = false
    onWidthChanged: _updateStackMode()
    onShowLabelChanged: _updateStackMode()
    onOptionsChanged: _updateStackMode()
    Component.onCompleted: {
        _updateStackMode();
        Qt.callLater(root._safeUpdateStack);
    }

    TextMetrics {
        id: labelMetrics
        font: labelWidget.font
        text: root.text
        onAdvanceWidthChanged: root._safeUpdateStack()
    }

    Row {
        id: labelRow
        visible: root.showLabel
        x: 0
        y: root.shouldStack ? 0 : Math.max(0, (root.height - height) / 2)
        width: root.shouldStack ? root.width : Math.max(0, root.width - swatchesFlow.width - 12)
        spacing: 10

        MaterialSymbol {
            id: iconSymbol
            text: root.icon
            iconSize: Appearance.font.pixelSize.normal + 5
            color: Appearance.colors.colOnLayer0
            anchors.verticalCenter: parent.verticalCenter
        }

        StyledText {
            id: labelWidget
            width: Math.max(0, labelRow.width - iconSymbol.implicitWidth - labelRow.spacing)
            wrapMode: Text.Wrap
            text: root.text
            color: Appearance.colors.colOnLayer0
            anchors.verticalCenter: parent.verticalCenter
        }
    }

    Flow {
        id: swatchesFlow
        x: (root.shouldStack || !root.showLabel) ? 0 : Math.max(0, root.width - width)
        y: (root.shouldStack && root.showLabel) ? (labelRow.implicitHeight + 8) : Math.max(0, (root.height - height) / 2)
        width: (root.shouldStack || !root.showLabel)
            ? root.width
            : Math.min(root.width, Math.ceil(root.naturalSwatchesWidth))
        spacing: root.itemSpacing

        Repeater {
            model: root.options
            delegate: Item {
                id: slot
                required property string modelData
                readonly property bool isSelected: root.currentValue === modelData

                implicitWidth: 40
                implicitHeight: 40

                Rectangle {
                    id: ring
                    anchors.centerIn: parent
                    width: slot.isSelected ? parent.width : parent.width - 8
                    height: slot.isSelected ? parent.height : parent.height - 8
                    radius: slot.isSelected ? Appearance.rounding.normal : width / 2
                    color: "transparent"
                    border.width: slot.isSelected ? 2 : 0
                    border.color: Appearance.colors.colOnLayer0

                    Behavior on radius {
                        NumberAnimation {
                            alwaysRunToEnd: true
                            duration: Appearance.animation.elementMoveFast.duration
                            easing.type: Appearance.animation.elementMoveFast.type
                            easing.bezierCurve: Appearance.animation.elementMoveFast.bezierCurve
                        }
                    }
                    Behavior on width {
                        NumberAnimation {
                            alwaysRunToEnd: true
                            duration: Appearance.animation.elementMoveFast.duration
                            easing.type: Appearance.animation.elementMoveFast.type
                            easing.bezierCurve: Appearance.animation.elementMoveFast.bezierCurve
                        }
                    }
                    Behavior on height {
                        NumberAnimation {
                            alwaysRunToEnd: true
                            duration: Appearance.animation.elementMoveFast.duration
                            easing.type: Appearance.animation.elementMoveFast.type
                            easing.bezierCurve: Appearance.animation.elementMoveFast.bezierCurve
                        }
                    }
                }

                Rectangle {
                    id: swatch
                    anchors.centerIn: parent
                    width: parent.width - 8
                    height: parent.height - 8
                    radius: slot.isSelected ? Appearance.rounding.normal - 4 : width / 2
                    color: slot.modelData === "black" || slot.modelData === "transparent"
                        ? slot.modelData
                        : Appearance.colors["col" + slot.modelData.charAt(0).toUpperCase() + slot.modelData.slice(1)]
                    border.width: slot.modelData === "transparent" ? 1 : (slot.isSelected ? 0 : 1)
                    border.color: slot.modelData === "transparent"
                        ? Appearance.colors.colOutlineVariant
                        : ColorUtils.transparentize(Appearance.colors.colOutlineVariant, 0.45)

                    Behavior on radius {
                        NumberAnimation {
                            alwaysRunToEnd: true
                            duration: Appearance.animation.elementMoveFast.duration
                            easing.type: Appearance.animation.elementMoveFast.type
                            easing.bezierCurve: Appearance.animation.elementMoveFast.bezierCurve
                        }
                    }
                }

                MouseArea {
                    readonly property bool hovered: containsMouse
                    anchors.fill: parent
                    hoverEnabled: root.showTooltip
                    cursorShape: Qt.PointingHandCursor
                    onClicked: root.selected(slot.modelData)

                    StyledToolTip {
                        extraVisibleCondition: root.showTooltip
                        text: slot.modelData
                    }
                }
            }
        }
    }
}
