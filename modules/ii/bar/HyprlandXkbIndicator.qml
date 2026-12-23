import QtQuick
import QtQuick.Layouts
import qs
import qs.services
import qs.modules.common
import qs.modules.common.models
import qs.modules.common.widgets
import Quickshell.Io
import Quickshell.Wayland
import Quickshell.Hyprland

Loader {
    id: root
    property color contentColor: Appearance.colors.colOnLayer0
    property bool contentColorOverridden: false
    property bool vertical: false
    property bool compact: false
    property bool interactive: true
    property color color: Appearance.colors.colOnSurfaceVariant

    readonly property string layoutCode: (WM.compositor === "niri" ? NiriXkb.currentLayoutCode : HyprlandXkb.currentLayoutCode) || ""
    readonly property string displayCode: layoutCode.toUpperCase()
    readonly property color effectiveColor: root.contentColorOverridden ? root.contentColor : (root.interactive ? root.contentColor : root.color)

    sourceComponent: root.interactive ? interactiveComp : staticComp

    Component {
        id: interactiveComp
        RippleButton {
            id: btn
            implicitWidth: root.vertical
                ? Math.max(28, Appearance.sizes.verticalBarWidth - 8)
                : Math.max(root.compact ? 30 : 34, btnRow.implicitWidth + (root.compact ? 10 : 14))
            implicitHeight: root.vertical
                ? Math.max(28, btnRow.implicitHeight + 8)
                : Math.max(28, Appearance.sizes.barHeight - 8)

            buttonRadius: Appearance.rounding.full
            colBackground: "transparent"
            colBackgroundHover: Appearance.colors.colLayer1Hover
            colRipple: Appearance.colors.colLayer1Active

            onClicked: {
                if (WM.compositor === "niri") NiriXkb.switchNextLayout();
                else HyprlandXkb.switchNextLayout();
            }

            contentItem: RowLayout {
                id: btnRow
                anchors.centerIn: parent
                spacing: 4

                AnimatedStyledText {
                    id: layoutCodeText
                    horizontalAlignment: Text.AlignHCenter
                    verticalAlignment: Text.AlignVCenter
                    text: root.displayCode
                    font.pixelSize: Appearance.font.pixelSize.small
                    font.weight: Font.Medium
                    color: root.effectiveColor
                    animateChange: true
                }
            }
        }
    }

    Component {
        id: staticComp
        Item {
            implicitWidth: root.vertical ? null : staticRow.implicitWidth + 8
            implicitHeight: root.vertical ? staticRow.implicitHeight + 6 : null

            RowLayout {
                id: staticRow
                anchors.centerIn: parent
                spacing: 5

                AnimatedStyledText {
                    horizontalAlignment: Text.AlignHCenter
                    text: root.displayCode
                    font.pixelSize: Appearance.font.pixelSize.small
                    color: root.effectiveColor
                    animateChange: true
                }
            }
        }
    }
}
