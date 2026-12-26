import qs.modules.common.widgets
import qs.modules.common
import QtQuick
import QtQuick.Layouts

RowLayout {
    id: root
    property string text: ""
    property string icon
    property alias value: spinBoxWidget.value
    property alias stepSize: spinBoxWidget.stepSize
    property alias from: spinBoxWidget.from
    property alias to: spinBoxWidget.to
    signal valueModified()

    function _notifySection() {
        let p = root.parent;
        while (p) {
            if (typeof p.notifySettingChanged === "function") { p.notifySettingChanged(); return; }
            p = p.parent;
        }
    }
    spacing: 10

    RowLayout {
        Layout.fillWidth: true
        Layout.minimumWidth: 0
        spacing: 10
        OptionalMaterialSymbol {
            icon: root.icon
            opacity: root.enabled ? 1 : 0.4
        }
        StyledText {
            id: labelWidget
            Layout.fillWidth: true
            wrapMode: Text.Wrap
            text: root.text
            color: Appearance.colors.colOnSecondaryContainer
            opacity: root.enabled ? 1 : 0.4
        }
    }

    StyledSpinBox {
        id: spinBoxWidget
        Layout.fillWidth: false
        value: root.value
        onValueModified: {
            root.valueModified();
            root._notifySection();
        }
    }
}
