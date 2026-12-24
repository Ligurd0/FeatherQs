import qs.services
import qs.modules.common.widgets
import qs.modules.common
import qs.modules.common.functions as CF
import QtQuick
import QtQuick.Layouts
import QtQuick.Controls

RowLayout {
    id: root

    property string text: ""
    property string description: ""
    property string buttonIcon: ""
    property string placeholderText: ""
    property alias value: textArea.text
    property alias textArea: textArea
    property bool filled: true
    property bool showBorder: !filled
    property bool rounded: false
    property bool multiline: false
    property bool autoOsk: true
    property real fieldWidth: 220
    property real fieldHeight: 40
    property color colBackground: filled ? Appearance.colors.colLayer2 : "transparent"
    property color colBackgroundFocused: filled ? Appearance.colors.colLayer2 : "transparent"
    property color colBorder: Appearance.colors.colOutlineVariant
    property color colBorderFocused: Appearance.colors.colPrimary
    property color colOnBackground: Appearance.colors.colOnLayer1
    property color colLabel: Appearance.colors.colOnSecondaryContainer
    property real cornerRadius: rounded ? Appearance.rounding.large : Appearance.rounding.small

    property bool confirmButtonVisible: false
    property string confirmButtonIcon: "check"
    property color colConfirmBackground: Appearance.colors.colPrimaryContainer
    property color colConfirmBackgroundHover: Appearance.colors.colPrimaryContainerHover
    property color colConfirmBackgroundActive: Appearance.colors.colPrimaryContainerActive
    property color colOnConfirmBackground: Appearance.colors.colOnPrimaryContainer
    signal confirmClicked()

    spacing: 10
    Layout.leftMargin: 8
    Layout.rightMargin: 8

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
            color: root.colLabel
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

    Rectangle {
        id: fieldBg
        Layout.fillWidth: false
        Layout.preferredWidth: root.fieldWidth
        Layout.preferredHeight: root.fieldHeight
        Layout.alignment: Qt.AlignVCenter
        radius: root.cornerRadius
        clip: true
        color: textArea.activeFocus ? root.colBackgroundFocused : root.colBackground
        border.width: textArea.activeFocus ? 2 : (root.filled || root.showBorder || hoverHandler.hovered ? 1 : 0)
        border.color: textArea.activeFocus
            ? root.colBorderFocused
            : (hoverHandler.hovered ? Appearance.colors.colOutline : CF.ColorUtils.transparentize(root.colBorder, 0.55))

        Behavior on color {
            ColorAnimation { duration: Appearance.animation.elementMoveFast.duration }
        }
        Behavior on border.color {
            ColorAnimation { duration: Appearance.animation.elementMoveFast.duration }
        }
        Behavior on border.width {
            NumberAnimation { duration: Appearance.animation.elementMoveFast.duration }
        }

        HoverHandler {
            id: hoverHandler
        }

        TextArea {
            id: textArea
            ContextMenu.menu: StyledTextEditMenu { editor: textArea }
            MouseArea {
                anchors.fill: parent
                z: 10
                acceptedButtons: Qt.LeftButton
                onPressed: mouse => {
                    mouse.accepted = false;
                    if (root.autoOsk && TouchOsk.wasRecentTouch(700)) {
                        TouchOsk.requestFromTouch();
                    }
                }
            }
            anchors.fill: parent
            anchors.leftMargin: 12
            anchors.rightMargin: 12
            enabled: root.enabled
            wrapMode: root.multiline ? TextEdit.Wrap : TextEdit.NoWrap
            verticalAlignment: root.multiline ? TextEdit.AlignTop : TextEdit.AlignVCenter
            leftPadding: 0
            rightPadding: 0
            topPadding: root.multiline ? 10 : 0
            bottomPadding: root.multiline ? 10 : 0
            selectByMouse: true
            placeholderTextColor: Appearance.colors.colSubtext
            color: root.colOnBackground
            selectedTextColor: Appearance.colors.colOnSecondaryContainer
            selectionColor: Appearance.colors.colSecondaryContainer
            renderType: Text.NativeRendering
            background: null
            padding: 0
            font {
                family: Appearance.font.family.main
                pixelSize: Appearance.font.pixelSize.small
                hintingPreference: Font.PreferFullHinting
                variableAxes: Appearance.font.variableAxes.main
            }

            Keys.onReturnPressed: function(event) {
                if (root.multiline && !(event.modifiers & Qt.ControlModifier)) {
                    event.accepted = false
                    return
                }
                event.accepted = true
                root.confirmClicked()
            }
            Keys.onEnterPressed: function(event) {
                if (root.multiline && !(event.modifiers & Qt.ControlModifier)) {
                    event.accepted = false
                    return
                }
                event.accepted = true
                root.confirmClicked()
            }
        }

        StyledText {
            anchors.fill: textArea
            visible: textArea.text.length === 0 && !textArea.preeditText && root.placeholderText.length > 0
            text: root.placeholderText
            font: textArea.font
            color: Appearance.colors.colSubtext
            opacity: root.enabled ? 1 : 0.4
            topPadding: textArea.topPadding
            bottomPadding: textArea.bottomPadding
            verticalAlignment: root.multiline ? Text.AlignTop : Text.AlignVCenter
            wrapMode: root.multiline ? Text.WordWrap : Text.NoWrap
            elide: root.multiline ? Text.ElideNone : Text.ElideRight
        }
    }

    Rectangle {
        id: confirmBtn
        visible: root.confirmButtonVisible
        Layout.preferredWidth: 40
        Layout.preferredHeight: 40
        Layout.alignment: Qt.AlignVCenter
        radius: Appearance.rounding.small
        color: confirmMouseArea.pressed
            ? root.colConfirmBackgroundActive
            : (confirmMouseArea.containsMouse ? root.colConfirmBackgroundHover : root.colConfirmBackground)

        Behavior on color {
            ColorAnimation { duration: Appearance.animation.elementMoveFast.duration }
        }

        MaterialSymbol {
            anchors.centerIn: parent
            text: root.confirmButtonIcon
            iconSize: Appearance.font.pixelSize.large
            color: root.colOnConfirmBackground
        }

        MouseArea {
            id: confirmMouseArea
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: root.confirmClicked()
        }
    }
}