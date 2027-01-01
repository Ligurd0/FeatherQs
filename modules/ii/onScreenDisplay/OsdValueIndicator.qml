import qs.modules.common
import qs.modules.common.widgets
import QtQuick
import QtQuick.Layouts
import Quickshell.Widgets

Item {
    id: root
    required property real value
    required property string icon
    required property string name
    property bool rotateIcon: false
    property bool scaleIcon: false
    property bool iconClickable: false
    property alias from: valueProgressBar.from
    property alias to: valueProgressBar.to
    readonly property bool pressed: valueProgressBar.pressed
    readonly property bool hovered: valueProgressBar.hovered || iconMouseArea.containsMouse

    signal moved(real newValue)
    signal iconClicked()
    signal scrolled(int steps)

    implicitWidth: Appearance.sizes.osdWidth + 4 * Appearance.sizes.elevationMargin + 80
    implicitHeight: valueIndicator.implicitHeight + 2 * Appearance.sizes.elevationMargin

    Rectangle {
        id: valueIndicator
        WindowGlass {
            anchors.fill: parent
            glassEnabled: (parent?.color.a ?? 0) > 0
            cardRadius: parent?.radius ?? 0
            tint: parent?.color ?? 'transparent'
        }
        anchors {
            fill: parent
            margins: Appearance.sizes.elevationMargin
        }
        radius: Appearance.rounding.full
        color: Appearance.colors.colUiBackground
        implicitWidth: valueRow.implicitWidth
        implicitHeight: valueRow.implicitHeight

        WheelHandler {
            id: wheelHandler
            target: valueIndicator
            acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad
            property real accum: 0
            onWheel: event => {
                const delta = event.angleDelta.y;
                if (delta === 0) return;
                if ((accum > 0 && delta < 0) || (accum < 0 && delta > 0))
                    accum = 0;
                accum += delta;
                const steps = Math.trunc(accum / 120);
                if (steps !== 0) {
                    accum -= steps * 120;
                    root.scrolled(steps);
                }
                event.accepted = true;
            }
        }

        RowLayout {
            id: valueRow
            anchors.fill: parent
            anchors.margins: 6
            spacing: 8

            Rectangle {
                id: iconBg
                Layout.fillHeight: true
                Layout.alignment: Qt.AlignVCenter
                width: 40
                radius: height / 2
                color: Appearance.colors.colSecondaryContainer

                MaterialSymbol {
                    id: iconSymbol
                    anchors.centerIn: parent
                    color: Appearance.colors.colOnSecondaryContainer
                    renderType: Text.QtRendering
                    text: root.icon
                    iconSize: 25
                    rotation: 180 * (root.rotateIcon ? (valueProgressBar.pressed ? valueProgressBar.value : root.value) : 0)

                    Behavior on iconSize {
                        animation: Appearance.animation.elementMoveEnter.numberAnimation.createObject(this)
                    }
                    Behavior on rotation {
                        animation: Appearance.animation.elementMoveEnter.numberAnimation.createObject(this)
                    }
                }

                MouseArea {
                    id: iconMouseArea
                    anchors.fill: parent
                    enabled: root.iconClickable
                    hoverEnabled: true
                    cursorShape: root.iconClickable ? Qt.PointingHandCursor : Qt.ArrowCursor
                    onClicked: root.iconClicked()
                }
            }

            StyledSlider {
                id: valueProgressBar
                Layout.fillWidth: true
                Layout.fillHeight: true
                Layout.alignment: Qt.AlignVCenter
                configuration: StyledSlider.Configuration.M
                stopIndicatorValues: []
                value: root.value
                onMoved: root.moved(value)
            }

            Binding {
                target: valueProgressBar
                property: "value"
                value: root.value
                when: !valueProgressBar.pressed
                restoreMode: Binding.RestoreNone
            }

            Rectangle {
                id: valueTextBg
                Layout.fillHeight: true
                Layout.alignment: Qt.AlignVCenter
                width: 46
                radius: height / 2
                color: Appearance.colors.colTertiaryContainer

                StyledText {
                    id: valueText
                    anchors.centerIn: parent
                    color: Appearance.colors.colOnTertiaryContainer
                    font.pixelSize: Appearance.font.pixelSize.normal
                    font.features: { "tnum": 1 }
                    font.letterSpacing: 0.2
                    text: Math.round((valueProgressBar.pressed ? valueProgressBar.value : root.value) * 100)
                }
            }
        }
    }
}
