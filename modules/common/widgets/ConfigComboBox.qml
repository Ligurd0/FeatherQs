import qs.modules.common.widgets
import qs.modules.common
import QtQuick
import QtQuick.Layouts
import QtQuick.Controls

RowLayout {
    id: root

    property string text: ""
    property string description: ""
    property string buttonIcon: ""
    property var model: []
    property string textRole: "displayName"
    property var currentValue: undefined

    property real fieldWidth: 220
    property bool fixedWidth: true
    property bool searchable: false

    readonly property real _effectiveFieldWidth: root.fixedWidth ? Math.max(root.fieldWidth, 120) : Math.max(root.fieldWidth, 180)
    readonly property alias comboBox: comboLoader.item

    signal selected(var newValue)

    function _notifySection() {
        let p = root.parent;
        while (p) {
            if (typeof p.notifySettingChanged === "function") { p.notifySettingChanged(); return; }
            p = p.parent;
        }
    }

    spacing: 10

    OptionalMaterialSymbol {
        icon: root.buttonIcon
        iconSize: Appearance.font.pixelSize.larger
        opacity: root.enabled ? 1 : 0.4
    }

    ColumnLayout {
        Layout.fillWidth: true
        Layout.minimumWidth: 0
        spacing: 0
        StyledText {
            Layout.fillWidth: true
            wrapMode: Text.Wrap
            text: root.text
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

    Loader {
        id: comboLoader
        opacity: root.enabled ? 1 : 0.4
        Layout.fillWidth: !root.fixedWidth
        Layout.preferredWidth: root._effectiveFieldWidth
        Layout.minimumWidth: Math.min(root._effectiveFieldWidth, 160)
        Layout.alignment: Qt.AlignVCenter
        sourceComponent: root.searchable ? searchableComboComponent : standardComboComponent
    }

    Component {
        id: standardComboComponent
        StyledComboBox {
            enabled: root.enabled
            textRole: root.textRole
            model: root.model

            currentIndex: {
                const list = root.model ?? [];
                const index = list.findIndex(item => item.value === root.currentValue);
                return index !== -1 ? index : 0;
            }

            onActivated: index => {
                root.selected(model[index].value);
                root._notifySection();
            }
        }
    }

    Component {
        id: searchableComboComponent
        StyledComboBoxSearch {
            enabled: root.enabled
            textRole: root.textRole
            model: root.model

            currentIndex: {
                const list = root.model ?? [];
                const index = list.findIndex(item => item.value === root.currentValue);
                return index !== -1 ? index : 0;
            }

            onActivated: index => {
                root.selected(model[index].value);
                root._notifySection();
            }
        }
    }
}
