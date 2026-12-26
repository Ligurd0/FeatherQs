import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import Quickshell
import Quickshell.Io
import qs.services
import qs.modules.common
import qs.modules.common.widgets

GroupButton {
    id: root
    bounce: false
    property string buttonIcon
    property bool leftmost: false
    property bool rightmost: false

    property bool isDragging: false
    readonly property bool showToggled: root.toggled && root.enabled
    property color colText: root.showToggled ? Appearance.colors.colOnPrimary : Appearance.colors.colOnSecondaryContainer

    leftRadius: (showToggled || leftmost) ? (height / 2) : Appearance.rounding.unsharpenmore
    rightRadius: (showToggled || rightmost) ? (height / 2) : Appearance.rounding.unsharpenmore

    horizontalPadding: 12
    verticalPadding: 8 

    scale: root.down ? 0.95 : 1.0
    Behavior on scale {
        enabled: root.visible
        NumberAnimation {
            duration: Appearance.animation.clickBounce.duration
            easing.type: Appearance.animation.clickBounce.type
            easing.bezierCurve: Appearance.animation.clickBounce.bezierCurve
        }
    }

    colBackground: Appearance.colors.colSecondaryContainer
    colBackgroundHover: Appearance.colors.colSecondaryContainerHover
    colBackgroundActive: Appearance.colors.colSecondaryContainerActive

    contentItem: RowLayout {
        spacing: (root.buttonIcon?.length > 0 && root.buttonText?.length > 0) ? 4 : 0

        MaterialSymbol {
            Layout.alignment: Qt.AlignVCenter
            visible: !!root.buttonIcon && root.buttonIcon.length > 0
            text: root.buttonIcon
            iconSize: Appearance.font.pixelSize.larger
            color: root.colText

            Behavior on color { ColorAnimation { duration: 180 } }
        }

        StyledText {
            id: textItem
            Layout.alignment: Qt.AlignVCenter
            visible: !!root.buttonText && root.buttonText.length > 0
            color: root.colText
            text: root.buttonText

            Behavior on color { ColorAnimation { duration: 180 } }
        }
    }
}
