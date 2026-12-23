import QtQuick
import QtQuick.Layouts
import qs.modules.common
import qs.modules.common.widgets

MaterialSymbol {
    id: root
    required property string icon
    property bool toggled: false

    iconSize: Appearance.font.pixelSize.larger
    text: root.icon
    color: root.toggled ? Appearance.colors.colOnPrimary : Appearance.colors.colOnSecondaryContainer
    visible: root.icon && root.icon.length > 0
    Layout.alignment: Qt.AlignVCenter
}
