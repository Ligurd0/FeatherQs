pragma ComponentBehavior: Bound
import QtQuick
import qs.modules.common

// Annotation similar to how Google Lens does it.
Item {
    id: root

    property real scaleFactor: 1.0
    property alias font: textWidget.font
    property alias color: textWidget.color
    property string text: ""

    property bool allowRotation: true
    property bool rotate90: false
    property real boxWidth: 0
    property real boxHeight: 0
    property real minFontPixelSize: 5
    property real maxFontPixelSize: 72
    property bool useWordWrap: true
    property int renderPixelSize: 12
    property int _retryCount: 0
    visible: false

    Component.onCompleted: updateText()
    onTextChanged: {
        root._retryCount = 0;
        root.updateText();
    }
    onBoxWidthChanged: {
        root._retryCount = 0;
        root.updateText();
    }
    onBoxHeightChanged: {
        root._retryCount = 0;
        root.updateText();
    }
    onWidthChanged: if (root.boxWidth <= 0) root.updateText()
    onHeightChanged: if (root.boxHeight <= 0) root.updateText()

    function updateText() {
        if (!root.text || root.text.length === 0) {
            root.visible = false;
            return;
        }
        const safeScale = Math.max(0.01, root.scaleFactor);
        const rawW = root.boxWidth > 0 ? root.boxWidth : (root.width / safeScale);
        const rawH = root.boxHeight > 0 ? root.boxHeight : (root.height / safeScale);
        if (rawW <= 1 || rawH <= 1) {
            return;
        }

        // Do we rotate?
        root.rotate90 = false;
        if (root.allowRotation) {
            measureText.wrapMode = Text.NoWrap;
            measureText.width = 0;
            measureText.font.pixelSize = 16;
            measureText.text = root.text;
            const textAspectRatio = measureText.contentHeight > 0 ? (measureText.contentWidth / measureText.contentHeight) : 1;
            const areaAspectRatio = rawH > 0 ? (rawW / rawH) : 1;
            if ((textAspectRatio > 1 && areaAspectRatio < 1) || (textAspectRatio < 1 && areaAspectRatio > 1)) {
                root.rotate90 = true;
            }
        }

        const orientedW = root.rotate90 ? rawH : rawW;
        const orientedH = root.rotate90 ? rawW : rawH;
        const padX = Math.min(4, orientedW * 0.05);
        const padY = Math.min(2, orientedH * 0.06);
        const targetWidth = Math.max(4, orientedW - padX * 2);
        const targetHeight = Math.max(4, orientedH - padY * 2);

        measureText.text = root.text;
        measureText.width = targetWidth;

        const maxPx = Math.max(4, Math.floor(Math.min(root.maxFontPixelSize, targetHeight * 0.92)));
        measureText.wrapMode = Text.WordWrap;
        measureText.font.pixelSize = maxPx;
        if (measureText.contentHeight <= 0) {
            root.renderPixelSize = Math.max(4, Math.min(14, maxPx));
            root.useWordWrap = true;
            root.visible = true;
            if (root._retryCount < 3) {
                root._retryCount += 1;
                Qt.callLater(root.updateText);
            }
            return;
        }

        function fits(px, wrapMode) {
            measureText.wrapMode = wrapMode;
            measureText.font.pixelSize = px;
            return measureText.contentHeight > 0
                && measureText.contentHeight <= targetHeight + 0.5
                && measureText.contentWidth <= targetWidth + 0.5;
        }

        const minWordPx = Math.max(4, Math.min(Math.round(root.minFontPixelSize), maxPx));
        if (fits(minWordPx, Text.WordWrap)) {
            let lo = minWordPx;
            let hi = maxPx;
            while (lo < hi) {
                const mid = Math.ceil((lo + hi) / 2);
                if (fits(mid, Text.WordWrap)) {
                    lo = mid;
                } else {
                    hi = mid - 1;
                }
            }
            root.useWordWrap = true;
            root.renderPixelSize = lo;
        } else {
            let lo = 4;
            let hi = maxPx;
            while (lo < hi) {
                const mid = Math.ceil((lo + hi) / 2);
                if (fits(mid, Text.Wrap)) {
                    lo = mid;
                } else {
                    hi = mid - 1;
                }
            }
            root.useWordWrap = false;
            root.renderPixelSize = lo;
        }
        root.visible = true;
    }

    StyledText {
        id: measureText
        visible: false
        renderType: Text.QtRendering
    }

    StyledText {
        id: textWidget

        anchors.centerIn: parent
        width: {
            const orientedParentW = root.rotate90 ? parent.height : parent.width;
            return Math.max(1, orientedParentW - Math.min(8 * root.scaleFactor, orientedParentW * 0.1));
        }
        font.pixelSize: Math.max(4, Math.round(root.renderPixelSize * root.scaleFactor))
        text: root.text
        rotation: root.rotate90 ? 90 : 0

        renderType: Text.QtRendering
        wrapMode: root.useWordWrap ? Text.WordWrap : Text.Wrap
    }
}
