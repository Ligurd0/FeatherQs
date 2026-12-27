import QtQuick
import QtQuick.Layouts
import qs.modules.common
import qs.modules.common.widgets

/**
 * Material 3 FAB.
 */
RippleButton {
    id: root
    property string iconText: "add"
    property bool expanded: false
    property bool animateChanges: true
    property real baseSize: 56
    property real elementSpacing: 5
    readonly property real _iconBoxSize: 26
    readonly property real _iconMargin: (root.baseSize - _iconBoxSize) / 2

    padding: 0
    horizontalPadding: 0
    verticalPadding: 0
    leftPadding: 0
    rightPadding: 0
    topPadding: 0
    bottomPadding: 0
    topInset: 0
    bottomInset: 0
    leftInset: 0
    rightInset: 0
    implicitWidth: Math.max(root.baseSize, root._iconMargin + root._iconBoxSize + textRevealer.implicitWidth)
    implicitHeight: root.baseSize
    Layout.preferredWidth: root.implicitWidth
    Layout.preferredHeight: root.baseSize
    Layout.minimumHeight: root.baseSize
    Layout.maximumHeight: root.baseSize
    buttonRadius: baseSize / 14 * 4
    colBackground: Appearance.colors.colPrimaryContainer
    colBackgroundHover: Appearance.colors.colPrimaryContainerHover
    colRipple: Appearance.colors.colPrimaryContainerActive
    property color colOnBackground: Appearance.colors.colOnPrimaryContainer

    contentItem: Item {
        anchors.fill: parent
        implicitWidth: Math.max(root.baseSize, root._iconMargin + root._iconBoxSize + textRevealer.implicitWidth)
        implicitHeight: root.baseSize

        Row {
            anchors {
                verticalCenter: parent.verticalCenter
                left: textRevealer.visible ? parent.left : undefined
                leftMargin: textRevealer.visible ? root._iconMargin : 0
                horizontalCenter: textRevealer.visible ? undefined : parent.horizontalCenter
            }
            spacing: 0

            Item {
                width: root._iconBoxSize
                height: root._iconBoxSize
                anchors.verticalCenter: parent.verticalCenter

                MaterialSymbol {
                    id: icon
                    anchors.centerIn: parent
                    horizontalAlignment: Text.AlignHCenter
                    verticalAlignment: Text.AlignVCenter
                    iconSize: 26
                    color: root.colOnBackground
                    text: root.iconText
                }
            }

            Revealer {
                id: textRevealer
                anchors.verticalCenter: parent.verticalCenter
                visible: reveal || implicitWidth > 0
                reveal: root.expanded && (root.buttonText?.length ?? 0) > 0
                animateChanges: root.animateChanges
                implicitWidth: reveal ? (buttonText.implicitWidth + root.elementSpacing + root._iconMargin) : 0
                implicitHeight: Math.max(root._iconBoxSize, buttonText.implicitHeight)

                StyledText {
                    id: buttonText
                    anchors {
                        left: parent.left
                        leftMargin: root.elementSpacing
                        verticalCenter: parent.verticalCenter
                    }
                    text: root.buttonText
                    color: Appearance.colors.colOnPrimaryContainer
                    font.pixelSize: 14
                    font.weight: 450
                }
            }
        }
    }
}
