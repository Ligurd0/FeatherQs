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
    property real preferredFontSize: 0
    property real maxBoxWidth: 0
    property int horizontalAlignment: Text.AlignLeft
    property bool boldText: false
    property int lineCountHint: 1
    property real effectiveWidth: boxWidth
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
    onPreferredFontSizeChanged: {
        root._retryCount = 0;
        root.updateText();
    }
    onMaxBoxWidthChanged: {
        root._retryCount = 0;
        root.updateText();
    }
    onBoldTextChanged: {
        root._retryCount = 0;
        root.updateText();
    }
    onHorizontalAlignmentChanged: {
        root._retryCount = 0;
        root.updateText();
    }
    onLineCountHintChanged: {
        root._retryCount = 0;
        root.updateText();
    }
    onWidthChanged: if (root.boxWidth <= 0) root.updateText()
    onHeightChanged: if (root.boxHeight <= 0) root.updateText()

    function updateText() {
        if (!root.text || root.text.length === 0) {
            root.effectiveWidth = root.boxWidth;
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
        const padX = Math.min(3, orientedW * 0.04);
        const padY = Math.min(1.5, orientedH * 0.05);
        const targetWidth = Math.max(4, orientedW - padX * 2);
        const targetHeight = Math.max(4, orientedH - padY * 2);

        const capPx = root.preferredFontSize > 0
            ? Math.max(5, Math.min(root.maxFontPixelSize, Math.round(root.preferredFontSize),
                (!root.rotate90 && root.lineCountHint <= 1) ? Math.max(5, Math.floor(targetHeight * 0.96)) : root.maxFontPixelSize))
            : Math.max(5, Math.floor(Math.min(root.maxFontPixelSize, targetHeight * 0.85)));

        const minWordPx = Math.max(4, Math.min(Math.round(root.minFontPixelSize), capPx));
        measureText.text = root.text;

        function fitsAt(wLimit, px, wrapMode) {
            measureText.width = wrapMode === Text.NoWrap ? 0 : wLimit;
            measureText.wrapMode = wrapMode;
            measureText.font.pixelSize = px;
            return measureText.contentHeight > 0
                && measureText.contentHeight <= targetHeight + 1.0
                && measureText.contentWidth <= wLimit + 0.5;
        }

        // Probe layout readiness
        measureText.wrapMode = Text.NoWrap;
        measureText.width = 0;
        measureText.font.pixelSize = capPx;
        if (measureText.contentHeight <= 0) {
            root.effectiveWidth = rawW;
            root.renderPixelSize = Math.max(4, Math.min(14, capPx));
            root.useWordWrap = true;
            root.visible = true;
            if (root._retryCount < 3) {
                root._retryCount += 1;
                Qt.callLater(root.updateText);
            }
            return;
        }

        // Single-line smart expansion into verified free background space
        if (!root.rotate90 && root.lineCountHint <= 1 && root.maxBoxWidth > rawW + 2) {
            const natW = measureText.contentWidth;
            const maxTargetW = Math.max(targetWidth, root.maxBoxWidth - padX * 2);
            if (natW <= targetWidth + 0.5 && measureText.contentHeight <= targetHeight + 1.0) {
                root.effectiveWidth = rawW;
                root.renderPixelSize = capPx;
                root.useWordWrap = false;
                root.visible = true;
                return;
            }
            if (natW <= maxTargetW + 0.5 && measureText.contentHeight <= targetHeight + 1.0) {
                root.effectiveWidth = Math.ceil(Math.min(root.maxBoxWidth, natW + padX * 2 + 2));
                root.renderPixelSize = capPx;
                root.useWordWrap = false;
                root.visible = true;
                return;
            }
            // Expanded width still slightly too narrow: try slight single-line shrink before wrapping
            root.effectiveWidth = root.maxBoxWidth;
            const minShrinkPx = Math.max(minWordPx, Math.floor(capPx * 0.72));
            let loS = minShrinkPx;
            let hiS = capPx;
            if (fitsAt(maxTargetW, minShrinkPx, Text.NoWrap)) {
                while (loS < hiS) {
                    const mid = Math.ceil((loS + hiS) / 2);
                    if (fitsAt(maxTargetW, mid, Text.NoWrap)) loS = mid;
                    else hiS = mid - 1;
                }
                root.renderPixelSize = loS;
                root.useWordWrap = false;
                root.visible = true;
                return;
            }
            // Fallback to WordWrap (then Wrap) inside maxBoxWidth
            if (fitsAt(maxTargetW, minWordPx, Text.WordWrap)) {
                let lo = minWordPx;
                let hi = capPx;
                while (lo < hi) {
                    const mid = Math.ceil((lo + hi) / 2);
                    if (fitsAt(maxTargetW, mid, Text.WordWrap)) lo = mid;
                    else hi = mid - 1;
                }
                root.useWordWrap = true;
                root.renderPixelSize = lo;
            } else {
                let lo = 4;
                let hi = capPx;
                while (lo < hi) {
                    const mid = Math.ceil((lo + hi) / 2);
                    if (fitsAt(maxTargetW, mid, Text.Wrap)) lo = mid;
                    else hi = mid - 1;
                }
                root.useWordWrap = false;
                root.renderPixelSize = lo;
            }
            root.visible = true;
            return;
        }

        // Standard / multi-line fit (strictly capped at capPx so text never blows up larger than original)
        root.effectiveWidth = rawW;
        if (fitsAt(targetWidth, minWordPx, Text.WordWrap)) {
            let lo = minWordPx;
            let hi = capPx;
            while (lo < hi) {
                const mid = Math.ceil((lo + hi) / 2);
                if (fitsAt(targetWidth, mid, Text.WordWrap)) lo = mid;
                else hi = mid - 1;
            }
            root.useWordWrap = true;
            root.renderPixelSize = lo;
        } else {
            let lo = 4;
            let hi = capPx;
            while (lo < hi) {
                const mid = Math.ceil((lo + hi) / 2);
                if (fitsAt(targetWidth, mid, Text.Wrap)) lo = mid;
                else hi = mid - 1;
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
        font.weight: root.boldText ? Font.DemiBold : Font.Normal
        font.variableAxes: root.boldText ? ({ "wght": 620, "wdth": 100 }) : ({ "wght": 430, "wdth": 100 })
    }

    StyledText {
        id: textWidget
        readonly property real padXScaled: Math.min(3 * root.scaleFactor, (root.rotate90 ? parent.height : parent.width) * 0.04)

        anchors.verticalCenter: parent.verticalCenter
        anchors.horizontalCenter: (root.rotate90 || root.horizontalAlignment === Text.AlignHCenter) ? parent.horizontalCenter : undefined
        anchors.left: (!root.rotate90 && root.horizontalAlignment !== Text.AlignHCenter) ? parent.left : undefined
        anchors.leftMargin: (!root.rotate90 && root.horizontalAlignment !== Text.AlignHCenter) ? padXScaled : 0
        width: {
            const orientedParentW = root.rotate90 ? parent.height : parent.width;
            return Math.max(1, orientedParentW - padXScaled * 2);
        }
        horizontalAlignment: root.horizontalAlignment
        font.pixelSize: Math.max(4, Math.round(root.renderPixelSize * root.scaleFactor))
        font.weight: root.boldText ? Font.DemiBold : Font.Normal
        font.variableAxes: root.boldText ? ({ "wght": 620, "wdth": 100 }) : ({ "wght": 430, "wdth": 100 })
        text: root.text
        rotation: root.rotate90 ? 90 : 0

        renderType: Text.QtRendering
        wrapMode: root.useWordWrap ? Text.WordWrap : Text.Wrap
    }
}
