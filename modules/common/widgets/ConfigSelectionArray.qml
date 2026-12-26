import QtQuick
import QtQuick.Layouts
import qs.services
import qs.modules.common
import qs.modules.common.widgets
import qs.modules.common.functions

// Plain Item root (no GridLayout / ColumnLayout) to avoid recursive rearrange and polish loops.
Item {
    id: root
    property string text: ""
    property string icon: ""
    property list<var> options: [
        {
            "displayName": "Option 1",
            "icon": "check",
            "value": 1
        },
        {
            "displayName": "Option 2",
            "icon": "close",
            "value": 2
        },
    ]
    property var currentValue: null
    property bool textOnlyWhenActive: false
    property bool alignButtonsRight: false
    property bool shouldStack: false
    property real naturalButtonsWidth: 0
    property bool _alive: true

    signal selected(var newValue)

    function _notifySection() {
        let p = root.parent;
        while (p) {
            if (typeof p.notifySettingChanged === "function") { p.notifySettingChanged(); return; }
            p = p.parent;
        }
    }

    opacity: root.enabled ? 1 : 0.4
    Layout.fillWidth: true

    implicitWidth: root.text === ""
        ? (root.naturalButtonsWidth > 0 ? Math.ceil(root.naturalButtonsWidth) + 2 : 0)
        : 0

    readonly property real naturalLabelWidth: root.text !== ""
        ? ((iconSymbol.visible ? iconSymbol.implicitWidth + 10 : 0) + labelMetrics.advanceWidth)
        : 0

    implicitHeight: root.text === ""
        ? buttonsFlow.implicitHeight
        : (root.shouldStack
            ? (labelRow.implicitHeight + 8 + buttonsFlow.implicitHeight)
            : Math.max(labelRow.implicitHeight, buttonsFlow.implicitHeight))

    function _measureNaturalButtonsWidth() {
        let total = 0;
        let count = 0;
        for (let i = 0; i < optionsRepeater.count; i++) {
            const c = optionsRepeater.itemAt(i);
            if (!c) continue;
            total += (c.baseWidth ?? c.implicitWidth ?? 0);
            count++;
        }
        return total + Math.max(0, count - 1) * buttonsFlow.spacing;
    }

    function _updateStackMode() {
        if (!root._alive) return;
        const natButtons = root._measureNaturalButtonsWidth();
        root.naturalButtonsWidth = natButtons;
        if (root.text === "" || root.width <= 0) {
            root.shouldStack = false;
            return;
        }
        root.shouldStack = (root.naturalLabelWidth + 16 + natButtons) > root.width;
    }

    function _updateLineCorners() {
        if (!root._alive) return;
        const count = optionsRepeater.count;
        if (count === 0) return;
        for (let i = 0; i < count; i++) {
            const cur = optionsRepeater.itemAt(i);
            if (!cur) continue;
            cur.leftmost = (i === 0);
            cur.rightmost = (i === count - 1);
        }
        for (let i = 1; i < count; i++) {
            const prev = optionsRepeater.itemAt(i - 1);
            const cur = optionsRepeater.itemAt(i);
            if (!prev || !cur) continue;
            if (Math.abs(cur.y - prev.y) > 2) {
                cur.leftmost = true;
                prev.rightmost = true;
            }
        }
    }

    function _safeUpdateStack() {
        if (root && root._alive && typeof root._updateStackMode === "function") root._updateStackMode();
    }

    function _safeUpdateCorners() {
        if (root && root._alive && typeof root._updateLineCorners === "function") root._updateLineCorners();
    }

    Component.onDestruction: root._alive = false
    onWidthChanged: {
        _updateStackMode();
        Qt.callLater(root._safeUpdateCorners);
    }
    onTextChanged: _updateStackMode()
    onOptionsChanged: {
        Qt.callLater(root._safeUpdateStack);
        Qt.callLater(root._safeUpdateCorners);
    }
    Component.onCompleted: {
        _updateStackMode();
        Qt.callLater(root._safeUpdateStack);
        Qt.callLater(root._safeUpdateCorners);
    }

    TextMetrics {
        id: labelMetrics
        font: labelWidget.font
        text: root.text
        onAdvanceWidthChanged: root._safeUpdateStack()
    }

    Row {
        id: labelRow
        visible: root.text !== ""
        x: 0
        y: root.shouldStack ? 0 : Math.max(0, (root.height - height) / 2)
        width: root.shouldStack ? root.width : Math.max(0, root.width - buttonsFlow.width - 12)
        spacing: 10

        OptionalMaterialSymbol {
            id: iconSymbol
            icon: root.icon
            anchors.verticalCenter: parent.verticalCenter
        }
        StyledText {
            id: labelWidget
            width: Math.max(0, labelRow.width - (iconSymbol.visible ? iconSymbol.implicitWidth + labelRow.spacing : 0))
            wrapMode: Text.Wrap
            text: root.text
            color: Appearance.colors.colOnSecondaryContainer
            anchors.verticalCenter: parent.verticalCenter
        }
    }

    Flow {
        id: buttonsFlow
        x: root.text === ""
            ? (root.alignButtonsRight ? Math.max(0, root.width - width) : 0)
            : (root.shouldStack ? 0 : Math.max(0, root.width - width))
        y: (root.shouldStack && root.text !== "") ? (labelRow.implicitHeight + 8) : Math.max(0, (root.height - height) / 2)
        width: root.text === ""
            ? (root.width > 0
                ? Math.min(root.width, root.naturalButtonsWidth > 0 ? Math.ceil(root.naturalButtonsWidth) + 2 : root.width)
                : Math.ceil(root.naturalButtonsWidth) + 2)
            : (root.shouldStack
                ? root.width
                : Math.min(root.width, Math.ceil(root.naturalButtonsWidth) + 2))
        spacing: 2
        clip: root.textOnlyWhenActive

        onWidthChanged: Qt.callLater(root._safeUpdateCorners)
        onChildrenChanged: {
            Qt.callLater(root._safeUpdateStack);
            Qt.callLater(root._safeUpdateCorners);
        }

        Repeater {
            id: optionsRepeater
            model: root.options
            delegate: SelectionGroupButton {
                id: paletteButton
                required property var modelData
                required property int index

                onYChanged: Qt.callLater(root._safeUpdateCorners)
                onBaseWidthChanged: Qt.callLater(root._safeUpdateStack)

                enableImplicitWidthAnimation: !root.textOnlyWhenActive
                Behavior on implicitWidth {
                    enabled: root.textOnlyWhenActive
                    NumberAnimation {
                        duration: Appearance.animation.elementMoveFast.duration
                        easing.type: Appearance.animation.elementMoveFast.type
                        easing.bezierCurve: Appearance.animation.elementMoveFast.bezierCurve
                    }
                }
                baseWidth: root.textOnlyWhenActive
                    ? (contentItem.children[0]?.implicitWidth ?? 0) + (buttonText.length > 0 ? contentItem.spacing + (contentItem.children[1]?.implicitWidth ?? 0) : 0) + horizontalPadding * 2
                    : contentItem.implicitWidth + horizontalPadding * 2
                leftmost: index === 0
                rightmost: index === root.options.length - 1
                buttonIcon: modelData.icon || ""
                buttonText: (!root.textOnlyWhenActive || toggled || hovered) ? modelData.displayName : ""
                toggled: root.currentValue == modelData.value
                onClicked: {
                    root.selected(modelData.value);
                    root._notifySection();
                }
            }
        }
    }
}
