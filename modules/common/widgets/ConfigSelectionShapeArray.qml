import QtQuick
import QtQuick.Layouts
import qs.services
import qs.modules.common
import qs.modules.common.widgets
import qs.modules.common.functions

Flow {
    id: root
    Layout.fillWidth: true
    spacing: 2

    property list<string> options: []
    property var currentValue: null
    property color shapeColor: Appearance.colors.colPrimaryContainer
    property color backgroundColor: Appearance.colors.colLayer1

    signal selected(var newValue)

    function _notifySection() {
        let p = root.parent;
        while (p) {
            if (typeof p.notifySettingChanged === "function") { p.notifySettingChanged(); return; }
            p = p.parent;
        }
    }

    function _updateLineCorners() {
        const count = shapeRepeater.count;
        if (count === 0) return;
        for (let i = 0; i < count; i++) {
            const cur = shapeRepeater.itemAt(i);
            if (!cur) continue;
            cur.leftmost = (i === 0);
            cur.rightmost = (i === count - 1);
        }
        for (let i = 1; i < count; i++) {
            const prev = shapeRepeater.itemAt(i - 1);
            const cur = shapeRepeater.itemAt(i);
            if (!prev || !cur) continue;
            const newLine = Math.abs(cur.y - prev.y) > 2;
            if (newLine) {
                cur.leftmost = true;
                prev.rightmost = true;
            }
        }
    }

    property bool _alive: true
    Component.onDestruction: root._alive = false

    function _safeUpdateCorners() {
        if (root && root._alive && typeof root._updateLineCorners === "function") root._updateLineCorners();
    }

    onWidthChanged: Qt.callLater(root._safeUpdateCorners)
    Component.onCompleted: Qt.callLater(root._safeUpdateCorners)

    Repeater {
        id: shapeRepeater
        model: root.options
        delegate: GroupButton {
            id: shapeButton
            required property string modelData
            required property int index

            property bool leftmost: index === 0
            property bool rightmost: index === root.options.length - 1

            bounce: false
            toggled: root.currentValue === modelData
            leftRadius: (toggled || leftmost) ? (height / 2) : Appearance.rounding.unsharpenmore
            rightRadius: (toggled || rightmost) ? (height / 2) : Appearance.rounding.unsharpenmore
            horizontalPadding: 12
            verticalPadding: 8
            colBackground: Appearance.colors.colSecondaryContainer
            colBackgroundHover: Appearance.colors.colSecondaryContainerHover
            colBackgroundActive: Appearance.colors.colSecondaryContainerActive

            onYChanged: Qt.callLater(root._safeUpdateCorners)

            contentItem: MaterialShape {
                implicitSize: Appearance.font.pixelSize.larger
                shape: ShapeUtils.getShape(shapeButton.modelData)
                color: shapeButton.toggled
                    ? Appearance.colors.colOnPrimary
                    : root.shapeColor
                Behavior on color {
                    ColorAnimation { duration: 180 }
                }
            }

            onClicked: {
                root.selected(shapeButton.modelData);
                root._notifySection();
            }
        }
    }
}
