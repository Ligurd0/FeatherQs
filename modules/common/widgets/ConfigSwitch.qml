import qs.modules.common.widgets
import qs.modules.common
import QtQuick
import QtQuick.Layouts
import QtQuick.Controls

RippleButton {
    id: root
    property string buttonIcon
    property string description: ""
    property alias iconSize: iconWidget.iconSize
    colBackgroundHover: "transparent"
    horizontalPadding: 0

    Layout.fillWidth: true
    implicitHeight: contentItem.implicitHeight + 8 
    font.pixelSize: Appearance.font.pixelSize.small
    
    function _notifySection() {
        let p = root.parent;
        while (p) {
            if (typeof p.notifySettingChanged === "function") { p.notifySettingChanged(); return; }
            p = p.parent;
        }
    }

    onClicked: {
        checked = !checked;
        root._notifySection();
    }

    contentItem: RowLayout {
        spacing: 10
        OptionalMaterialSymbol {
            id: iconWidget
            icon: root.buttonIcon
            opacity: root.enabled ? 1 : 0.4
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
                font: root.font
                color: Appearance.colors.colOnSecondaryContainer
                opacity: root.enabled ? 1 : 0.4
            }
            StyledText {
                Layout.fillWidth: true
                visible: root.description.length > 0
                text: root.description
                font.pixelSize: Appearance.font.pixelSize.smaller
                color: Appearance.colors.colSubtext
                wrapMode: Text.Wrap
                opacity: root.enabled ? 1 : 0.4
            }
        }
        StyledSwitch {
            id: switchWidget
            down: root.down
            Layout.fillWidth: false
            checked: root.checked
            onClicked: root.clicked()
        }
    }
}

