import qs.modules.common
import qs.modules.common.widgets
import qs.services
import qs.modules.common.functions
import Qt5Compat.GraphicalEffects
import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Widgets

ClippingRectangle {
    id: root
    property string entry
    property real maxWidth
    property real maxHeight
    property bool blur: false
    property string blurText: "Image hidden"

    property string imageDecodePath: Directories.cliphistDecode
    property string imageDecodeFileName: `${entryNumber}`
    property string imageDecodeFilePath: `${imageDecodePath}/${imageDecodeFileName}`
    property string source

    property int entryNumber: {
        if (!root.entry)
            return 0;
        const match = root.entry.match(/^(\d+)\t/);
        return match ? parseInt(match[1]) : 0;
    }
    property int imageWidth: {
        if (!root.entry)
            return 0;
        const match = root.entry.match(/(\d+)x(\d+)/);
        return match ? parseInt(match[1]) : 0;
    }
    property int imageHeight: {
        if (!root.entry)
            return 0;
        const match = root.entry.match(/(\d+)x(\d+)/);
        return match ? parseInt(match[2]) : 0;
    }
    readonly property real safeMaxWidth: root.maxWidth > 1 ? root.maxWidth : 340
    readonly property real safeMaxHeight: root.maxHeight > 1 ? root.maxHeight : 140
    property real scale: (root.imageWidth > 0 && root.imageHeight > 0)
        ? Math.min(root.safeMaxWidth / root.imageWidth, root.safeMaxHeight / root.imageHeight, 1)
        : 1
    readonly property real _decodeScale: (root.imageWidth > 0 && root.imageHeight > 0)
        ? Math.min(360 / root.imageWidth, root.safeMaxHeight / root.imageHeight, 1)
        : 1
    readonly property int decodeWidth: Math.max(1, Math.round(root.imageWidth * _decodeScale))
    readonly property int decodeHeight: Math.max(1, Math.round(root.imageHeight * _decodeScale))

    color: Appearance.colors.colLayer1
    radius: Appearance.rounding.small
    implicitHeight: imageHeight * scale
    implicitWidth: imageWidth * scale

    Component.onCompleted: {
        const cached = Cliphist.getDecodedImage(root.entryNumber);
        if (cached !== "") {
            root.source = cached;
        } else if (!Cliphist.isPredecoding(root.entryNumber)) {
            decodeImageProcess.running = true;
        }
    }

    Connections {
        target: Cliphist
        enabled: root.source === ""
        function onImageDecoded(num, path) {
            if (num === root.entryNumber) root.source = path;
        }
    }

    Process {
        id: decodeImageProcess
        command: ["bash", "-c", `[ -s '${imageDecodeFilePath}' ] || echo '${StringUtils.shellSingleQuoteEscape(root.entry)}' | ${Cliphist.cliphistBinary} decode > '${imageDecodeFilePath}'`]
        onExited: (exitCode, exitStatus) => {
            if (exitCode === 0) {
                Cliphist.markImageDecoded(root.entryNumber, imageDecodeFilePath);
                root.source = imageDecodeFilePath;
            } else {
                console.error("[CliphistImage] Failed to decode image for entry:", root.entry);
                root.source = "";
            }
        }
    }

    Image {
        id: image
        anchors.fill: parent

        source: root.source !== "" ? Qt.resolvedUrl(root.source) : ""
        fillMode: Image.PreserveAspectFit
        antialiasing: true
        asynchronous: true
        cache: true
        retainWhileLoading: true

        sourceSize.width: root.decodeWidth
        sourceSize.height: root.decodeHeight
    }

    Loader {
        id: blurLoader
        active: root.blur
        anchors.fill: image
        sourceComponent: GaussianBlur {
            source: image
            radius: 35
            samples: radius * 2 + 1

            Rectangle {
                anchors.fill: parent
                color: ColorUtils.transparentize(Appearance.colors.colLayer0, 0.5)

                Column {
                    anchors {
                        left: parent.left
                        right: parent.right
                        verticalCenter: parent.verticalCenter
                    }
                    MaterialSymbol {
                        visible: width <= image.width
                        anchors.horizontalCenter: parent.horizontalCenter
                        text: "visibility_off"
                        font.pixelSize: 28
                    }
                    StyledText {
                        visible: width <= image.width
                        anchors.horizontalCenter: parent.horizontalCenter
                        text: root.blurText
                        color: Appearance.colors.colOnSurface
                        font.pixelSize: Appearance.font.pixelSize.smallie
                    }
                }
            }
        }
    }
}
