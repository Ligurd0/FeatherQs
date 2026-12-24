import qs.modules.common
import qs.modules.common.functions
import QtQuick
import Qt5Compat.GraphicalEffects

Rectangle {
    id: root

    property real iconSize: 32
    property color iconColor: Appearance.colors.colOnPrimaryContainer
    readonly property alias status: avatarImage.status
    readonly property bool hasNamedPicture: Config.options.profile.avatarPath !== "" && Config.options.profile.avatarPicture !== ""
    readonly property string picturePath: root.hasNamedPicture
        ? Config.options.profile.avatarPicture
        : `${FileUtils.trimFileProtocol(Directories.home)}/.face`

    implicitWidth: 48
    implicitHeight: 48
    radius: width / 2
    color: avatarImage.status !== Image.Ready ? Appearance.colors.colPrimaryContainer : Appearance.colors.colLayer1

    Image {
        id: avatarImage
        anchors.fill: parent
        anchors.margins: root.border.width
        source: `file://${root.picturePath}`
        sourceSize.width: Math.round(Math.max(root.width, root.implicitWidth) * 2)
        sourceSize.height: Math.round(Math.max(root.height, root.implicitHeight) * 2)
        fillMode: Image.PreserveAspectCrop
        asynchronous: true
        cache: root.hasNamedPicture
        visible: status === Image.Ready
        layer.enabled: status === Image.Ready
        layer.effect: OpacityMask {
            maskSource: Rectangle {
                width: avatarImage.width
                height: avatarImage.height
                radius: Math.max(0, root.radius - root.border.width)
            }
        }
    }

    MaterialSymbol {
        anchors.centerIn: parent
        text: "account_circle"
        iconSize: root.iconSize
        color: root.iconColor
        visible: avatarImage.status !== Image.Ready
    }
}
