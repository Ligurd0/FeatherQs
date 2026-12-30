pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import QtQuick.Shapes
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import Quickshell.Widgets

import qs
import qs.modules.common
import qs.modules.common.functions
import qs.modules.common.utils
import qs.modules.common.widgets
import qs.modules.ii.regionSelector
import qs.modules.ii.screenTranslator
import qs.services

PanelWindow {
    id: root

    enum SelectionMode { RectCorners, Circle }

    signal dismiss()
    signal exitFinished()
    signal runTrackedTask(int snipAction, var command, var targetScreen)

    visible: true
    color: "transparent"
    WlrLayershell.namespace: "quickshell:regionSelector"
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.keyboardFocus: (root.visible && !root.closing) ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None
    exclusionMode: ExclusionMode.Ignore
    anchors {
        left: true
        right: true
        top: true
        bottom: true
    }

    // Reusable geometrically-centered circular icon button (overrides Qt Basic Button default paddings/insets)
    component CircleIconButton: RippleButton {
        id: cib
        property string iconName: ""
        property real iconSize: 18
        property color colIcon: Appearance.colors.colOnSurfaceVariant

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

        scale: cib.pressed ? 0.92 : 1.0
        Behavior on scale {
            NumberAnimation {
                duration: 160
                easing.type: Easing.BezierSpline
                easing.bezierCurve: Appearance.animationCurves.expressiveSmoothSpatial
            }
        }

        contentItem: Item {
            anchors.fill: parent
            MaterialSymbol {
                id: cibIcon
                anchors.centerIn: parent
                horizontalAlignment: Text.AlignHCenter
                verticalAlignment: Text.AlignVCenter
                iconSize: cib.iconSize
                text: cib.iconName
                color: cib.colIcon
                animateChange: true
            }
        }
    }

    // Config & paths
    readonly property string screenshotDir: Directories.screenshotTemp
    readonly property bool withoutApi: Config.options?.regionSelector?.screenTranslator?.withoutApi ?? true
    readonly property string sessionTag: `${Date.now()}-${Math.floor(Math.random() * 100000)}`
    readonly property string screenshotPath: `${root.screenshotDir}/cts-image-${screen?.name ?? "default"}-${root.sessionTag}.${root.withoutApi ? "ppm" : "png"}`
    readonly property string ocrCachePath: `${root.screenshotDir}/cts-ocr-cache-${screen?.name ?? "default"}-${root.sessionTag}.json`
    readonly property string ctsOcrLang: `auto_screen,${ScreenshotAction.ocrLanguage}`
    readonly property bool enableWindowRegions: Config.options.regionSelector.targetRegions.windows
    readonly property bool enableLayerRegions: Config.options.regionSelector.targetRegions.layers
    readonly property bool enableContentRegions: Config.options.regionSelector.targetRegions.content
    readonly property real targetRegionOpacity: Config.options.regionSelector.targetRegions.opacity
    readonly property real contentRegionOpacity: Config.options.regionSelector.targetRegions.contentRegionOpacity

    // Styles (aligned with RegionSelection.qml)
    property color overlayColor: ColorUtils.transparentize("#000000", 0.36)
    property color brightText: Appearance.m3colors.darkmode ? Appearance.colors.colOnLayer0 : Appearance.colors.colLayer0
    property color brightSecondary: Appearance.m3colors.darkmode ? Appearance.colors.colSecondary : Appearance.colors.colOnSecondary
    property color brightTertiary: Appearance.m3colors.darkmode ? Appearance.colors.colTertiary : Qt.lighter(Appearance.colors.colPrimary)
    property color selectionBorderColor: ColorUtils.mix(brightText, brightSecondary, 0.5)
    property color windowBorderColor: brightSecondary
    property color windowFillColor: ColorUtils.transparentize(windowBorderColor, 0.85)
    property color imageBorderColor: brightTertiary
    property color imageFillColor: ColorUtils.transparentize(imageBorderColor, 0.85)

    // Mode & lifecycle state
    property int selectionMode: (Config.options?.search?.imageSearch?.useCircleSelection ?? false)
        ? CircleToSearchPanel.SelectionMode.Circle
        : CircleToSearchPanel.SelectionMode.RectCorners
    property bool translateActive: false
    property bool translateMounted: false
    property bool screenshotReady: false
    property bool _screenshotDirReady: false
    property bool _frameGrabRequested: false
    property var _pendingGrabResult: null
    property var _pendingScreenSearch: null
    readonly property bool frameCaptured: screencopy.hasContent || root.screenshotReady
    property bool handoffScreenshotToTask: false
    property string _handedOffTempPath: ""
    property bool contentRegionsFetched: false
    property bool contentRegionsRequestedInOcr: false
    property bool spacePanHeld: false
    property bool attachScreenshotToQuery: true
    property var customImageAttachment: null // null or { path, name, isTemp }
    property int _clipSeq: 0
    property var _tempClipFiles: []
    property bool rejectErrorActive: false
    readonly property bool screenShotIncluded: root.screenshotReady && root.attachScreenshotToQuery && root.customImageAttachment === null
    readonly property var activeImageAttachment: {
        if (root.customImageAttachment !== null) {
            return {
                path: root.customImageAttachment.path,
                name: root.customImageAttachment.name,
                isScreen: false,
                isTemp: Boolean(root.customImageAttachment.isTemp)
            };
        }
        if (root.screenShotIncluded) {
            return {
                path: FileUtils.trimFileProtocol(root.screenshotPath),
                name: Translation.tr("Screenshot"),
                isScreen: true,
                isTemp: true
            };
        }
        return null;
    }
    property bool panelPresented: false
    property bool closing: false
    property bool dockedAtTop: false
    property real dockDragOffsetY: 0
    property real dockTopFactor: root.dockedAtTop ? 1.0 : 0.0

    readonly property real animSpeed: Appearance.animation.speedScale
    readonly property int durEnterSpatial: Math.round(360 / animSpeed)
    readonly property int durExitSpatial: Math.round(150 / animSpeed)
    readonly property int durMorphSpatial: Math.round(280 / animSpeed)
    readonly property int durFadeIn: Math.round(140 / animSpeed)
    readonly property int durFadeOut: Math.round(110 / animSpeed)

    Behavior on dockTopFactor {
        enabled: root.panelPresented && !dockGrabberArea.dragging
        NumberAnimation {
            duration: root.durEnterSpatial
            easing.type: Easing.BezierSpline
            easing.bezierCurve: Appearance.animationCurves.expressiveDefaultSpatial
        }
    }

    // Screen geometry
    readonly property var monitor: WM.monitorFor(screen)
    readonly property var monitorGeometry: WM.monitorGeometry(screen)
    readonly property real monitorScale: monitorGeometry.scale || 1
    readonly property real monitorOffsetX: monitorGeometry.x || 0
    readonly property real monitorOffsetY: monitorGeometry.y || 0
    readonly property real screenWidth: screen?.width ?? root.width
    readonly property real screenHeight: screen?.height ?? root.height
    readonly property int activeWorkspaceId: WM.activeWorkspaceForMonitor(root.monitor?.name)?.id ?? 0
    readonly property bool monitorFullscreen: WM.fullscreenOnMonitor(root.monitor?.name ?? "")
    readonly property bool screenHasRoundedCorners: (Config.options?.bar?.cornerStyle ?? 0) !== 5
        && ((Config.options?.appearance?.fakeScreenRounding ?? 0) === 1
            || ((Config.options?.appearance?.fakeScreenRounding ?? 0) === 2 && !root.monitorFullscreen))
    readonly property real screenFrameInset: ((Config.options?.bar?.showFrame ?? false) && !root.monitorFullscreen)
        ? (Config.options?.bar?.frameThickness ?? 0)
        : 0
    readonly property real screenCornerRadius: root.screenHasRoundedCorners
        ? Math.max(0, Appearance.rounding.screenRounding - root.screenFrameInset)
        : 0

    // Language state (mirrors ScreenTranslatorPanel.qml)
    function normalizeTargetLanguage(rawCode: string): string {
        const cleaned = String(rawCode ?? "ru").trim().replace(/-/g, "_");
        const low = cleaned.toLowerCase();
        if (low === "zh" || low === "zh_cn" || low === "zh_hans" || low === "zh_sg") return "zh-CN";
        if (low === "zh_tw" || low === "zh_hant" || low === "zh_hk") return "zh-TW";
        if (low === "he" || low === "he_he" || low === "he_il") return "he";
        const prefix = low.split(/[_.@-]/)[0];
        return prefix.length > 0 ? prefix : "ru";
    }

    property string targetLanguage: root.normalizeTargetLanguage(Translation.languageCode)
    readonly property var baseTargetLanguages: [
        { code: "ru", name: "Русский" },
        { code: "en", name: "English" },
        { code: "uk", name: "Українська" },
        { code: "be", name: "Беларуская" },
        { code: "de", name: "Deutsch" },
        { code: "fr", name: "Français" },
        { code: "es", name: "Español" },
        { code: "it", name: "Italiano" },
        { code: "pt", name: "Português" },
        { code: "pl", name: "Polski" },
        { code: "tr", name: "Türkçe" },
        { code: "cs", name: "Čeština" },
        { code: "ja", name: "日本語" },
        { code: "zh-CN", name: "简体中文" },
        { code: "zh-TW", name: "繁體中文" },
        { code: "ko", name: "한국어" },
        { code: "ar", name: "العربية" },
        { code: "he", name: "עברית" },
        { code: "hi", name: "हिन्दी" },
        { code: "th", name: "ไทย" },
        { code: "vi", name: "Tiếng Việt" },
        { code: "id", name: "Bahasa Indonesia" }
    ]
    readonly property var targetLanguages: {
        if (root.baseTargetLanguages.some(entry => entry.code === root.targetLanguage))
            return root.baseTargetLanguages;
        return [{ code: root.targetLanguage, name: root.targetLanguage.toUpperCase() }].concat(root.baseTargetLanguages);
    }
    readonly property string targetLanguageName: {
        const found = root.targetLanguages.find(entry => entry.code === root.targetLanguage);
        return found ? found.name : root.targetLanguage.toUpperCase();
    }

    readonly property bool streamingActive: {
        const item = translateOverlayLoader.item;
        return Boolean(root.translateActive && item && item.translating && !item.ocrLoading && !item.error);
    }
    readonly property int streamingDone: translateOverlayLoader.item?.translatedCount ?? 0
    readonly property int streamingTotal: translateOverlayLoader.item?.pendingTotal ?? 0

    // Viewport transform (identical physics to ScreenTranslatorPanel.qml)
    property real scale: 1.0
    property real contentX: 0
    property real contentY: 0
    readonly property real minScale: 0.1
    readonly property real maxScale: 6.0
    readonly property real doubleTapZoomScale: 2.2
    readonly property real zoomSensitivity: Math.max(0.2, Math.min(4.0, Config.options?.regionSelector?.screenTranslator?.zoomSensitivity ?? 1.0))
    readonly property real panSensitivity: Math.max(0.2, Math.min(4.0, Config.options?.regionSelector?.screenTranslator?.panSensitivity ?? 1.0))

    function vpToCanvasX(vx) {
        return (vx - root.contentX) / root.scale;
    }
    function vpToCanvasY(vy) {
        return (vy - root.contentY) / root.scale;
    }
    function canvasToVpX(cx) {
        return cx * root.scale + root.contentX;
    }
    function canvasToVpY(cy) {
        return cy * root.scale + root.contentY;
    }

    // Unified OCR state (plain JS arrays -> zero scene-graph bloat)
    property bool ocrLoading: true
    property bool ocrDone: false
    property bool ocrFailed: false
    property int ocrImageWidth: 0
    property int ocrImageHeight: 0
    property var ocrLines: []
    property var ocrTokens: []
    property var ocrParagraphs: []
    property var imageRegions: []
    property bool _activatedOverlayForCurrentOcr: false
    property int _ocrRunToken: 0
    property var pendingHighlightStroke: []

    // Text selection state
    property int hoveredTokenIndex: -1
    property int activeSelectionBlock: -1
    property var selectionAnchor: null // { tokenIdx, charIdx }
    property var selectionFocus: null  // { tokenIdx, charIdx }
    property string selectedText: ""
    property var selectedRects: []     // [{ x, y, width, height, row, block }]
    property var selectionBounds: null // { minX, minY, maxX, maxY }
    readonly property bool hasTextSelection: root.selectedText.length > 0 && root.selectedRects.length > 0
    property bool isSelectingText: false
    property int lastTextClickToken: -1
    property real lastTextClickMs: 0
    property real lastTextClickX: 0
    property real lastTextClickY: 0

    // Region / freeform selection state
    property bool isSelectingRegion: false
    property real dragStartX: 0
    property real dragStartY: 0
    property real draggingX: 0
    property real draggingY: 0
    readonly property real regionX: Math.min(root.dragStartX, root.draggingX)
    readonly property real regionY: Math.min(root.dragStartY, root.draggingY)
    readonly property real regionWidth: Math.abs(root.draggingX - root.dragStartX)
    readonly property real regionHeight: Math.abs(root.draggingY - root.dragStartY)
    property list<point> points: []
    property list<point> smoothPoints: []
    property real strokeOpacity: 0.0

    function updateSmoothStrokePoints(pts) {
        const n = pts ? pts.length : 0;
        if (n < 3) {
            const copy = [];
            for (let i = 0; i < n; i++) copy.push(pts[i]);
            root.smoothPoints = copy;
            return;
        }
        let cur = new Array(n);
        for (let i = 0; i < n; i++) cur[i] = pts[i];
        // 2 passes of Chaikin corner-cutting -> C1-smooth curve in <0.15ms
        for (let pass = 0; pass < 2; pass++) {
            const len = cur.length;
            const next = new Array(len * 2);
            let k = 0;
            next[k++] = cur[0];
            for (let i = 0; i < len - 1; i++) {
                const p0 = cur[i];
                const p1 = cur[i + 1];
                next[k++] = Qt.point(0.75 * p0.x + 0.25 * p1.x, 0.75 * p0.y + 0.25 * p1.y);
                next[k++] = Qt.point(0.25 * p0.x + 0.75 * p1.x, 0.25 * p0.y + 0.75 * p1.y);
            }
            next[k++] = cur[len - 1];
            cur = next;
        }
        root.smoothPoints = cur;
    }

    // Target regions (windows / layers / in-memory content regions)
    readonly property var windows: [...HyprlandData.windowList].sort((a, b) => {
        if (a.floating === b.floating) return 0;
        return a.floating ? -1 : 1;
    })
    readonly property var layers: HyprlandData.layers
    readonly property list<var> layerRegions: {
        const layersOfThisMonitor = root.layers[root.monitor?.name];
        const topLayers = layersOfThisMonitor?.levels?.["2"];
        if (!topLayers) return [];
        return topLayers
            .filter(layer => !(layer.namespace.includes(":bar") || layer.namespace.includes(":verticalBar") || layer.namespace.includes(":dock")))
            .map(layer => ({
                at: [layer.x - root.monitorOffsetX, layer.y - root.monitorOffsetY],
                size: [layer.w, layer.h],
                namespace: layer.namespace
            }));
    }
    readonly property list<var> windowRegions: RegionFunctions.filterWindowRegionsByLayers(
        root.windows.filter(w => w.workspace.id === root.activeWorkspaceId),
        root.layerRegions
    ).map(window => ({
        at: [window.at[0] - root.monitorOffsetX, window.at[1] - root.monitorOffsetY],
        size: [window.size[0], window.size[1]],
        class: window.class,
        title: window.title
    }))
    property real targetedRegionX: -1
    property real targetedRegionY: -1
    property real targetedRegionWidth: 0
    property real targetedRegionHeight: 0
    readonly property bool showTargetRegions: !root.closing
        && !root.translateActive
        && root.selectionMode === CircleToSearchPanel.SelectionMode.RectCorners
        && !root.isSelectingRegion
        && !root.isSelectingText
        && !root.hasTextSelection
        && root.hoveredTokenIndex < 0
        && !root.spacePanHeld
        && !mouseDragHandler.active

    function targetedRegionValid() {
        return root.targetedRegionX >= 0 && root.targetedRegionY >= 0 && root.targetedRegionWidth > 0 && root.targetedRegionHeight > 0;
    }

    function updateTargetedRegion(cx, cy) {
        if (!root.showTargetRegions) {
            root.targetedRegionX = -1;
            root.targetedRegionY = -1;
            root.targetedRegionWidth = 0;
            root.targetedRegionHeight = 0;
            return;
        }
        const hitTest = list => list.find(r => r.at[0] <= cx && cx <= r.at[0] + r.size[0] && r.at[1] <= cy && cy <= r.at[1] + r.size[1]);
        const found = (root.enableContentRegions ? hitTest(root.imageRegions) : null)
            ?? (root.enableLayerRegions ? hitTest(root.layerRegions) : null)
            ?? (root.enableWindowRegions ? hitTest(root.windowRegions) : null);
        if (found) {
            root.targetedRegionX = found.at[0];
            root.targetedRegionY = found.at[1];
            root.targetedRegionWidth = found.size[0];
            root.targetedRegionHeight = found.size[1];
        } else {
            root.targetedRegionX = -1;
            root.targetedRegionY = -1;
            root.targetedRegionWidth = 0;
            root.targetedRegionHeight = 0;
        }
    }

    // Text geometry helpers
    function isCjkChar(ch) {
        const c = ch.charCodeAt(0);
        return (c >= 0x3040 && c <= 0x30FF)
            || (c >= 0x31F0 && c <= 0x31FF)
            || (c >= 0x3400 && c <= 0x4DBF)
            || (c >= 0x4E00 && c <= 0x9FFF)
            || (c >= 0xF900 && c <= 0xFAFF)
            || (c >= 0xFF65 && c <= 0xFF9F);
    }

    function charWidthWeight(ch) {
        if (root.isCjkChar(ch)) return 1.6;
        if ("MWmwЖШЩЮФжшщюф@%#".indexOf(ch) !== -1) return 1.3;
        if ("ilItjf1!.,;:'\"|()[]{}".indexOf(ch) !== -1) return 0.55;
        return 1.0;
    }

    function buildOcrIndex(rawLines) {
        const lines = [];
        const tokens = [];
        if (!Array.isArray(rawLines)) {
            root.ocrLines = lines;
            root.ocrTokens = tokens;
            return;
        }
        for (let li = 0; li < rawLines.length; li++) {
            const rl = rawLines[li];
            const ws = Array.isArray(rl?.words) ? rl.words : [];
            if (ws.length === 0) continue;
            const y0 = Number(rl.y0) || 0;
            const y1 = Number(rl.y1) || 0;
            const x0 = Number(rl.x0) || 0;
            const x1 = Number(rl.x1) || 0;
            if (x1 <= x0 || y1 <= y0) continue;
            const row = Number(rl.row ?? li);
            const block = Number(rl.block ?? 0);
            const lineIdx = lines.length;
            const tokenIndices = [];
            for (let wi = 0; wi < ws.length; wi++) {
                const rw = ws[wi];
                const txt = String(rw?.t ?? "");
                if (!txt) continue;
                const wx0 = Number(rw.x0) || x0;
                const wx1 = Math.max(wx0 + 1, Number(rw.x1) || x1);
                const wLen = txt.length;
                const charXs = new Array(wLen + 1);
                let totalW = 0;
                for (let ci = 0; ci < wLen; ci++) totalW += root.charWidthWeight(txt[ci]);
                if (totalW <= 0) totalW = 1;
                let acc = 0;
                charXs[0] = wx0;
                for (let ci = 0; ci < wLen; ci++) {
                    acc += root.charWidthWeight(txt[ci]);
                    charXs[ci + 1] = wx0 + (acc / totalW) * (wx1 - wx0);
                }
                const tidx = tokens.length;
                tokens.push({
                    index: tidx,
                    lineIdx: lineIdx,
                    row: row,
                    block: block,
                    text: txt,
                    sep: String(rw.sep ?? ""),
                    x0: wx0,
                    x1: wx1,
                    y0: y0,
                    y1: y1,
                    charXs: charXs
                });
                tokenIndices.push(tidx);
            }
            if (tokenIndices.length > 0) {
                lines.push({
                    lineIdx: lineIdx,
                    x0: x0,
                    y0: y0,
                    x1: x1,
                    y1: y1,
                    yc: 0.5 * (y0 + y1),
                    h: Math.max(1, y1 - y0),
                    row: row,
                    block: block,
                    tokenIndices: tokenIndices
                });
            }
        }
        root.ocrLines = lines;
        root.ocrTokens = tokens;
    }

    function hitTestToken(cx, cy, padX, padY) {
        const px = (padX === undefined) ? 10 : padX;
        const py = (padY === undefined) ? 5 : padY;
        const lines = root.ocrLines;
        const tokens = root.ocrTokens;
        let bestIdx = -1;
        let bestDist = Infinity;
        for (let li = 0; li < lines.length; li++) {
            const ln = lines[li];
            if (cy < ln.y0 - py || cy > ln.y1 + py) continue;
            if (cx < ln.x0 - px || cx > ln.x1 + px) continue;
            const idxs = ln.tokenIndices;
            for (let j = 0; j < idxs.length; j++) {
                const tok = tokens[idxs[j]];
                if (cx < tok.x0 - px || cx > tok.x1 + px) continue;
                const dx = cx < tok.x0 ? (tok.x0 - cx) : (cx > tok.x1 ? (cx - tok.x1) : 0);
                const dy = cy < tok.y0 ? (tok.y0 - cy) : (cy > tok.y1 ? (cy - tok.y1) : 0);
                const d = dx + dy * 1.5;
                if (d < bestDist) {
                    bestDist = d;
                    bestIdx = tok.index;
                    if (d === 0) return bestIdx;
                }
            }
        }
        return bestIdx;
    }

    // 2D column/block-aware nearest character position (no early dy===0 break across columns)
    function nearestTextPos(cx, cy, preferBlock) {
        const pref = (preferBlock === undefined) ? -1 : preferBlock;
        const lines = root.ocrLines;
        const tokens = root.ocrTokens;
        if (lines.length === 0 || tokens.length === 0) return null;

        let bestLine = null;
        let bestLineScore = Infinity;
        for (let li = 0; li < lines.length; li++) {
            const ln = lines[li];
            const dy = cy < ln.y0 ? (ln.y0 - cy) : (cy > ln.y1 ? (cy - ln.y1) : 0);
            const dx = cx < ln.x0 ? (ln.x0 - cx) : (cx > ln.x1 ? (cx - ln.x1) : 0);
            const blockPenalty = (pref >= 0 && ln.block !== pref) ? 45 : 0;
            const score = dy * 3.5 + dx * 0.35 + blockPenalty;
            if (score < bestLineScore) {
                bestLineScore = score;
                bestLine = ln;
            }
        }
        if (!bestLine) return null;

        let bestTok = null;
        let bestDistX = Infinity;
        const idxs = bestLine.tokenIndices;
        for (let j = 0; j < idxs.length; j++) {
            const tok = tokens[idxs[j]];
            const dx = cx < tok.x0 ? (tok.x0 - cx) : (cx > tok.x1 ? (cx - tok.x1) : 0);
            if (dx < bestDistX) {
                bestDistX = dx;
                bestTok = tok;
                if (dx === 0) break;
            }
        }
        if (!bestTok) return null;

        const cxs = bestTok.charXs;
        let bestChar = 0;
        let bestCharDist = Infinity;
        for (let ci = 0; ci < cxs.length; ci++) {
            const d = Math.abs(cx - cxs[ci]);
            if (d < bestCharDist) {
                bestCharDist = d;
                bestChar = ci;
            }
        }
        return { tokenIdx: bestTok.index, charIdx: bestChar };
    }

    function _finalizeSelection(textOut, rawRects) {
        const trimmed = textOut.trim();
        if (!trimmed || rawRects.length === 0) {
            root.selectedText = "";
            root.selectedRects = [];
            root.selectionBounds = null;
            return;
        }
        const merged = [];
        for (let i = 0; i < rawRects.length; i++) {
            const r = rawRects[i];
            const prev = merged.length > 0 ? merged[merged.length - 1] : null;
            const rowH = Math.max(prev ? (prev.y1 - prev.y0) : 0, r.y1 - r.y0);
            if (prev && prev.lineIdx === r.lineIdx && (r.x0 - prev.x1) <= Math.max(22, rowH * 1.6)) {
                prev.x1 = Math.max(prev.x1, r.x1);
                prev.y0 = Math.min(prev.y0, r.y0);
                prev.y1 = Math.max(prev.y1, r.y1);
            } else {
                merged.push({ x0: r.x0, x1: r.x1, y0: r.y0, y1: r.y1, lineIdx: r.lineIdx, row: r.row, block: r.block });
            }
        }
        let minX = Infinity, minY = Infinity, maxX = -Infinity, maxY = -Infinity;
        const outRects = new Array(merged.length);
        for (let i = 0; i < merged.length; i++) {
            const m = merged[i];
            if (m.x0 < minX) minX = m.x0;
            if (m.y0 < minY) minY = m.y0;
            if (m.x1 > maxX) maxX = m.x1;
            if (m.y1 > maxY) maxY = m.y1;
            outRects[i] = {
                x: m.x0 - 2,
                y: m.y0 - 1,
                width: Math.max(4, (m.x1 - m.x0) + 4),
                height: Math.max(6, (m.y1 - m.y0) + 2),
                row: m.row,
                block: m.block
            };
        }
        root.selectedText = trimmed;
        root.selectedRects = outRects;
        root.selectionBounds = { minX: minX, minY: minY, maxX: maxX, maxY: maxY };
    }

    // 2D Geometric column-aware selection (never splits one line across blocks or zig-zags across columns)
    function applyGeometricTextSelection(anchorPos, focusPos) {
        const lines = root.ocrLines;
        const tokens = root.ocrTokens;
        if (!anchorPos || !focusPos || tokens.length === 0 || lines.length === 0) {
            root.clearTextSelection();
            return;
        }
        const aTok = tokens[anchorPos.tokenIdx];
        const fTok = tokens[focusPos.tokenIdx];
        if (!aTok || !fTok) {
            root.clearTextSelection();
            return;
        }
        root.selectionAnchor = anchorPos;
        root.selectionFocus = focusPos;

        const aLine = lines[aTok.lineIdx];
        const fLine = lines[fTok.lineIdx];
        if (!aLine || !fLine) {
            root.clearTextSelection();
            return;
        }

        // Case 1: Single-line drag (always left-to-right across the entire line)
        if (aLine.lineIdx === fLine.lineIdx) {
            const cmp = (anchorPos.tokenIdx !== focusPos.tokenIdx)
                ? (anchorPos.tokenIdx - focusPos.tokenIdx)
                : (anchorPos.charIdx - focusPos.charIdx);
            const start = cmp <= 0 ? anchorPos : focusPos;
            const end = cmp <= 0 ? focusPos : anchorPos;
            const idxs = aLine.tokenIndices;
            let textOut = "";
            const rawRects = [];
            for (let j = 0; j < idxs.length; j++) {
                const tok = tokens[idxs[j]];
                if (tok.index < start.tokenIdx || tok.index > end.tokenIdx) continue;
                const c0 = (tok.index === start.tokenIdx) ? Math.max(0, Math.min(tok.text.length, start.charIdx)) : 0;
                const c1 = (tok.index === end.tokenIdx) ? Math.max(0, Math.min(tok.text.length, end.charIdx)) : tok.text.length;
                if (c1 > c0) {
                    if (textOut.length > 0) textOut += (tokens[tok.index - 1]?.sep || " ");
                    textOut += tok.text.slice(c0, c1);
                    rawRects.push({
                        x0: tok.charXs[c0],
                        x1: tok.charXs[c1],
                        y0: tok.y0,
                        y1: tok.y1,
                        lineIdx: aLine.lineIdx,
                        row: tok.row,
                        block: tok.block
                    });
                }
            }
            root._finalizeSelection(textOut, rawRects);
            return;
        }

        // Case 2: Multi-line geometric column band selection
        const aTop = (aLine.yc < fLine.yc) || (aLine.yc === fLine.yc && aLine.x0 <= fLine.x0);
        const topPos = aTop ? anchorPos : focusPos;
        const botPos = aTop ? focusPos : anchorPos;
        const topLine = aTop ? aLine : fLine;
        const botLine = aTop ? fLine : aLine;

        const hOverlap = Math.min(topLine.x1, botLine.x1) - Math.max(topLine.x0, botLine.x0);
        const sameColumnBand = hOverlap > -40;
        const bandX0 = Math.min(topLine.x0, botLine.x0) - 28;
        const bandX1 = Math.max(topLine.x1, botLine.x1) + 28;
        const yMin = topLine.yc - topLine.h * 0.35;
        const yMax = botLine.yc + botLine.h * 0.35;

        const selectedLines = [];
        for (let li = 0; li < lines.length; li++) {
            const ln = lines[li];
            if (ln.lineIdx === topLine.lineIdx || ln.lineIdx === botLine.lineIdx) {
                selectedLines.push(ln);
                continue;
            }
            if (ln.yc < yMin || ln.yc > yMax) continue;
            if (sameColumnBand && (ln.x1 < bandX0 || ln.x0 > bandX1)) continue;
            selectedLines.push(ln);
        }
        selectedLines.sort((p, q) => (Math.abs(p.yc - q.yc) > Math.min(p.h, q.h) * 0.45) ? (p.yc - q.yc) : (p.x0 - q.x0));

        let textOut = "";
        const rawRects = [];
        for (let s = 0; s < selectedLines.length; s++) {
            const ln = selectedLines[s];
            const idxs = ln.tokenIndices;
            const isTop = (ln.lineIdx === topLine.lineIdx);
            const isBot = (ln.lineIdx === botLine.lineIdx);
            let lineText = "";
            let prevTok = null;
            for (let j = 0; j < idxs.length; j++) {
                const tok = tokens[idxs[j]];
                if (isTop && tok.index < topPos.tokenIdx) continue;
                if (isBot && tok.index > botPos.tokenIdx) continue;
                const c0 = (isTop && tok.index === topPos.tokenIdx) ? Math.max(0, Math.min(tok.text.length, topPos.charIdx)) : 0;
                const c1 = (isBot && tok.index === botPos.tokenIdx) ? Math.max(0, Math.min(tok.text.length, botPos.charIdx)) : tok.text.length;
                if (c1 <= c0) continue;
                if (lineText.length > 0) lineText += (prevTok && prevTok.sep.indexOf("\n") === -1 ? (prevTok.sep || " ") : " ");
                lineText += tok.text.slice(c0, c1);
                prevTok = tok;
                rawRects.push({
                    x0: tok.charXs[c0],
                    x1: tok.charXs[c1],
                    y0: tok.y0,
                    y1: tok.y1,
                    lineIdx: ln.lineIdx,
                    row: tok.row,
                    block: tok.block
                });
            }
            if (lineText.length > 0) {
                if (textOut.length > 0) textOut += "\n";
                textOut += lineText;
            }
        }
        root._finalizeSelection(textOut, rawRects);
    }

    function applyTextSelection(anchorPos, focusPos) {
        root.applyGeometricTextSelection(anchorPos, focusPos);
    }

    function selectWord(tokenIdx) {
        const tok = root.ocrTokens[tokenIdx];
        if (!tok) return;
        root.applyGeometricTextSelection(
            { tokenIdx: tok.index, charIdx: 0 },
            { tokenIdx: tok.index, charIdx: tok.text.length }
        );
    }

    function selectRowForToken(tokenIdx) {
        const tok = root.ocrTokens[tokenIdx];
        if (!tok) return;
        const ln = root.ocrLines[tok.lineIdx];
        if (!ln || ln.tokenIndices.length === 0) return;
        const firstIdx = ln.tokenIndices[0];
        const lastIdx = ln.tokenIndices[ln.tokenIndices.length - 1];
        root.applyGeometricTextSelection(
            { tokenIdx: firstIdx, charIdx: 0 },
            { tokenIdx: lastIdx, charIdx: root.ocrTokens[lastIdx].text.length }
        );
    }

    function selectAllText() {
        const lines = root.ocrLines;
        const tokens = root.ocrTokens;
        if (lines.length === 0 || tokens.length === 0) return;
        const sortedLines = lines.slice().sort((p, q) => (Math.abs(p.yc - q.yc) > Math.min(p.h, q.h) * 0.45) ? (p.yc - q.yc) : (p.x0 - q.x0));
        let textOut = "";
        const rawRects = [];
        for (let s = 0; s < sortedLines.length; s++) {
            const ln = sortedLines[s];
            const idxs = ln.tokenIndices;
            let lineText = "";
            for (let j = 0; j < idxs.length; j++) {
                const tok = tokens[idxs[j]];
                if (lineText.length > 0) lineText += " ";
                lineText += tok.text;
                rawRects.push({ x0: tok.x0, x1: tok.x1, y0: tok.y0, y1: tok.y1, lineIdx: ln.lineIdx, row: tok.row, block: tok.block });
            }
            if (lineText.length > 0) {
                if (textOut.length > 0) textOut += "\n";
                textOut += lineText;
            }
        }
        root._finalizeSelection(textOut, rawRects);
    }

    function clearTextSelection() {
        root.selectionAnchor = null;
        root.selectionFocus = null;
        root.selectedText = "";
        root.selectedRects = [];
        root.selectionBounds = null;
        root.activeSelectionBlock = -1;
    }

    // Lightweight O(K) freeform gesture classifier (authentic Circle to Search behavior)
    function classifyFreeformGesture(pts) {
        const n = pts ? pts.length : 0;
        if (n < 2) return "none";

        let minX = Infinity, maxX = -Infinity, minY = Infinity, maxY = -Infinity;
        let arcLen = 0;
        const sub = [{ x: pts[0].x, y: pts[0].y }];
        let prevX = pts[0].x, prevY = pts[0].y;
        for (let i = 0; i < n; i++) {
            const px = pts[i].x, py = pts[i].y;
            if (px < minX) minX = px;
            if (px > maxX) maxX = px;
            if (py < minY) minY = py;
            if (py > maxY) maxY = py;
            if (i > 0) {
                arcLen += Math.hypot(px - prevX, py - prevY);
                prevX = px;
                prevY = py;
                const lastSub = sub[sub.length - 1];
                if (Math.hypot(px - lastSub.x, py - lastSub.y) >= 8 || i === n - 1) {
                    sub.push({ x: px, y: py });
                }
            }
        }

        const w = maxX - minX;
        const h = maxY - minY;
        const diag = Math.hypot(w, h);
        const first = pts[0];
        const last = pts[n - 1];
        const chordDx = last.x - first.x;
        const chordDy = last.y - first.y;
        const chordD = Math.hypot(chordDx, chordDy);

        let maxPerp = 0;
        for (let i = 1; i < n - 1; i++) {
            let perp = 0;
            if (chordD >= 1) {
                perp = Math.abs(chordDy * (pts[i].x - first.x) - chordDx * (pts[i].y - first.y)) / chordD;
            } else {
                perp = Math.hypot(pts[i].x - first.x, pts[i].y - first.y);
            }
            if (perp > maxPerp) maxPerp = perp;
        }

        const isLine = arcLen >= 12 && (
            (maxPerp <= Math.max(18, 0.22 * chordD) && arcLen <= 1.38 * Math.max(chordD, 1))
            || (Math.min(w, h) < 26 && arcLen <= 1.55 * Math.max(chordD, 1))
        );
        if (isLine) return "line";

        let totalSignedTurn = 0;
        let polyArea2 = 0;
        const m = sub.length;
        for (let i = 0; i < m; i++) {
            const p0 = sub[i];
            const p1 = sub[(i + 1) % m];
            polyArea2 += p0.x * p1.y - p1.x * p0.y;
            if (i >= 1 && i < m - 1) {
                const vx1 = sub[i].x - sub[i - 1].x;
                const vy1 = sub[i].y - sub[i - 1].y;
                const vx2 = sub[i + 1].x - sub[i].x;
                const vy2 = sub[i + 1].y - sub[i].y;
                const cross = vx1 * vy2 - vy1 * vx2;
                const dot = vx1 * vx2 + vy1 * vy2;
                if (dot !== 0 || cross !== 0) {
                    totalSignedTurn += Math.atan2(cross, dot);
                }
            }
        }
        const totalTurn = Math.abs(totalSignedTurn);
        const areaRatio = (Math.abs(polyArea2) * 0.5) / Math.max(1, w * h);
        const minSide = Math.min(w, h);
        const maxSide = Math.max(w, h);

        const isCircle = w >= 28 && h >= 28
            && maxSide > 0
            && (minSide / maxSide) >= 0.24
            && maxPerp > 0.20 * diag
            && totalTurn >= 3.3
            && areaRatio >= 0.24
            && (chordD <= 0.72 * diag || arcLen >= 1.80 * diag);

        return isCircle ? "circle" : "none";
    }

    function _segIntersectsRect(ax, ay, bx, by, x0, y0, x1, y1, tol) {
        const rx0 = x0 - tol, ry0 = y0 - tol, rx1 = x1 + tol, ry1 = y1 + tol;
        if (Math.max(ax, bx) < rx0 || Math.min(ax, bx) > rx1 || Math.max(ay, by) < ry0 || Math.min(ay, by) > ry1) {
            return false;
        }
        if ((ax >= rx0 && ax <= rx1 && ay >= ry0 && ay <= ry1) || (bx >= rx0 && bx <= rx1 && by >= ry0 && by <= ry1)) {
            return true;
        }
        const dx = bx - ax;
        const dy = by - ay;
        let t0 = 0.0, t1 = 1.0;
        const p = [-dx, dx, -dy, dy];
        const q = [ax - rx0, rx1 - ax, ay - ry0, ry1 - ay];
        for (let i = 0; i < 4; i++) {
            if (Math.abs(p[i]) < 1e-8) {
                if (q[i] < 0) return false;
            } else {
                const r = q[i] / p[i];
                if (p[i] < 0) {
                    if (r > t1) return false;
                    if (r > t0) t0 = r;
                } else {
                    if (r < t0) return false;
                    if (r < t1) t1 = r;
                }
            }
        }
        return t0 <= t1;
    }

    // Spans continuously from leftmost to rightmost hit token on each intersected line (never drops part of a line)
    function selectTextUnderStroke(canvasPts) {
        const lines = root.ocrLines;
        const tokens = root.ocrTokens;
        if (!canvasPts || canvasPts.length < 2 || tokens.length === 0 || lines.length === 0) return false;

        const lineHitRange = {}; // lineIdx -> { minPos, maxPos }
        const n = canvasPts.length;
        for (let i = 0; i < n - 1; i++) {
            const ax = canvasPts[i].x, ay = canvasPts[i].y;
            const bx = canvasPts[i + 1].x, by = canvasPts[i + 1].y;
            for (let li = 0; li < lines.length; li++) {
                const ln = lines[li];
                if (!root._segIntersectsRect(ax, ay, bx, by, ln.x0, ln.y0, ln.x1, ln.y1, 5)) continue;
                const idxs = ln.tokenIndices;
                for (let j = 0; j < idxs.length; j++) {
                    const tok = tokens[idxs[j]];
                    if (!root._segIntersectsRect(ax, ay, bx, by, tok.x0, tok.y0, tok.x1, tok.y1, 5)) continue;
                    const entry = lineHitRange[li];
                    if (!entry) {
                        lineHitRange[li] = { minPos: j, maxPos: j };
                    } else {
                        if (j < entry.minPos) entry.minPos = j;
                        if (j > entry.maxPos) entry.maxPos = j;
                    }
                }
            }
        }

        const hitLines = Object.keys(lineHitRange).map(k => lines[Number(k)]).filter(Boolean);
        if (hitLines.length === 0) return false;
        hitLines.sort((p, q) => (Math.abs(p.yc - q.yc) > Math.min(p.h, q.h) * 0.45) ? (p.yc - q.yc) : (p.x0 - q.x0));

        let textOut = "";
        const rawRects = [];
        for (let s = 0; s < hitLines.length; s++) {
            const ln = hitLines[s];
            const range = lineHitRange[ln.lineIdx];
            const idxs = ln.tokenIndices;
            let lineText = "";
            for (let j = range.minPos; j <= range.maxPos; j++) {
                const tok = tokens[idxs[j]];
                if (lineText.length > 0) lineText += " ";
                lineText += tok.text;
                rawRects.push({ x0: tok.x0, x1: tok.x1, y0: tok.y0, y1: tok.y1, lineIdx: ln.lineIdx, row: tok.row, block: tok.block });
            }
            if (lineText.length > 0) {
                if (textOut.length > 0) textOut += "\n";
                textOut += lineText;
            }
        }
        root._finalizeSelection(textOut, rawRects);
        return root.hasTextSelection;
    }

    function dissolveFreeformStroke() {
        strokeDissolveAnim.restart();
    }

    SequentialAnimation {
        id: strokeDissolveAnim
        NumberAnimation {
            target: root
            property: "strokeOpacity"
            to: 0
            duration: 220
            easing.type: Easing.BezierSpline
            easing.bezierCurve: Appearance.animationCurves.expressiveSmoothExit
        }
        ScriptAction {
            script: {
                if (!root.isSelectingRegion) {
                    root.points = [];
                    root.smoothPoints = [];
                }
            }
        }
    }

    // Actions
    function copySelectedTextAndDismiss() {
        const txt = root.selectedText.trim();
        if (!txt) return;
        Quickshell.clipboardText = txt;
        Quickshell.execDetached([
            "bash", "-c",
            `printf '%s' '${StringUtils.shellSingleQuoteEscape(txt)}' | wl-copy`
        ]);
        root.requestDismiss();
    }

    function searchSelectedTextInGoogle() {
        const txt = root.selectedText.trim();
        if (!txt) return;
        const base = Config.options?.search?.engineBaseUrl || "https://www.google.com/search?q=";
        Qt.openUrlExternally(`${base}${encodeURIComponent(txt)}`);
        root.requestDismiss();
    }

    function physScaleX() {
        return (root.ocrImageWidth > 0 && root.screenWidth > 0)
            ? (root.ocrImageWidth / root.screenWidth)
            : root.monitorScale;
    }

    function physScaleY() {
        return (root.ocrImageHeight > 0 && root.screenHeight > 0)
            ? (root.ocrImageHeight / root.screenHeight)
            : root.monitorScale;
    }

    function cropGeomFromCanvasRect(cx, cy, cw, ch) {
        const sx0 = Math.max(0, Math.min(root.screenWidth, cx));
        const sy0 = Math.max(0, Math.min(root.screenHeight, cy));
        const sx1 = Math.max(sx0, Math.min(root.screenWidth, cx + cw));
        const sy1 = Math.max(sy0, Math.min(root.screenHeight, cy + ch));
        const lw = sx1 - sx0;
        const lh = sy1 - sy0;
        if (lw < 2 || lh < 2) return "";
        const psx = root.physScaleX();
        const psy = root.physScaleY();
        const rx = Math.round(sx0 * psx);
        const ry = Math.round(sy0 * psy);
        const rw = Math.max(2, Math.round(lw * psx));
        const rh = Math.max(2, Math.round(lh * psy));
        return `${rw}x${rh}+${rx}+${ry}`;
    }

    // Attachment helpers (single image max; M3 Expressive rejection feedback)
    function isImageFilePath(path) {
        return /\.(png|jpe?g|webp|gif|bmp|tiff?|avif|heic|heif|ppm|svg)$/i.test(String(path ?? ""));
    }

    function triggerAttachmentReject() {
        if (root.closing) return;
        root.rejectErrorActive = true;
        rejectErrorTimer.restart();
        rejectShakeAnim.restart();
        if (searchIsland.showAttachmentTray) {
            previewRejectNudgeAnim.restart();
        }
    }

    function setCustomImageAttachment(rawPath, displayName, isTemp) {
        const cleanPath = FileUtils.trimFileProtocol(String(rawPath ?? "").trim());
        if (!cleanPath) return false;
        if (root.customImageAttachment !== null || (!isTemp && !root.isImageFilePath(cleanPath))) {
            root.triggerAttachmentReject();
            return false;
        }
        const parts = cleanPath.split("/");
        const baseName = parts[parts.length - 1] || cleanPath;
        if (isTemp) {
            root._tempClipFiles = root._tempClipFiles.concat([cleanPath]);
        }
        root.attachScreenshotToQuery = false;
        root.customImageAttachment = {
            path: cleanPath,
            name: (displayName && displayName.length > 0) ? displayName : baseName,
            isTemp: Boolean(isTemp)
        };
        return true;
    }

    function removeActiveAttachment() {
        if (root.customImageAttachment !== null) {
            root.customImageAttachment = null;
            root.attachScreenshotToQuery = (searchInput.text.length === 0);
        } else {
            root.attachScreenshotToQuery = false;
        }
    }

    function handleSmartClipboardPaste() {
        if (root.closing || clipInspectProc.running) return;
        const seq = String(++root._clipSeq);
        const hasCustomAtt = root.customImageAttachment !== null ? "1" : "0";
        const py = "import json, os, subprocess, sys, urllib.parse\n"
            + "d, tag, seq, has_att = sys.argv[1], sys.argv[2], sys.argv[3], sys.argv[4]\n"
            + "try:\n"
            + "    types = set(subprocess.check_output(['wl-paste', '--list-types'], stderr=subprocess.DEVNULL, timeout=2).decode('utf-8', 'ignore').splitlines())\n"
            + "except Exception:\n"
            + "    print(json.dumps({'kind': 'text'})); sys.exit(0)\n"
            + "if 'text/uri-list' in types or 'x-special/gnome-copied-files' in types:\n"
            + "    mime = 'text/uri-list' if 'text/uri-list' in types else 'x-special/gnome-copied-files'\n"
            + "    try:\n"
            + "        raw = subprocess.check_output(['wl-paste', '--no-newline', '--type', mime], stderr=subprocess.DEVNULL, timeout=2).decode('utf-8', 'ignore')\n"
            + "        paths = []\n"
            + "        for line in raw.splitlines():\n"
            + "            s = line.strip()\n"
            + "            if not s or s.startswith('#') or s in ('copy', 'cut'): continue\n"
            + "            if s.startswith('file://'):\n"
            + "                p = urllib.parse.unquote(urllib.parse.urlparse(s).path)\n"
            + "                if os.path.isfile(p): paths.append(p)\n"
            + "        if paths:\n"
            + "            print(json.dumps({'kind': 'files', 'paths': paths})); sys.exit(0)\n"
            + "    except Exception:\n"
            + "        pass\n"
            + "for mime, ext in (('image/png','png'),('image/jpeg','jpg'),('image/webp','webp'),('image/gif','gif'),('image/bmp','bmp'),('image/tiff','tiff')):\n"
            + "    if mime in types:\n"
            + "        if has_att == '1':\n"
            + "            print(json.dumps({'kind': 'image_rejected'})); sys.exit(0)\n"
            + "        os.makedirs(d, mode=0o700, exist_ok=True)\n"
            + "        out = os.path.join(d, f'cts-clip-{tag}-{seq}.{ext}')\n"
            + "        try:\n"
            + "            data = subprocess.check_output(['wl-paste', '--no-newline', '--type', mime], stderr=subprocess.DEVNULL, timeout=4)\n"
            + "            if data:\n"
            + "                with open(out, 'wb') as f: f.write(data)\n"
            + "                print(json.dumps({'kind': 'image', 'path': out})); sys.exit(0)\n"
            + "        except Exception:\n"
            + "            try: os.unlink(out)\n"
            + "            except OSError: pass\n"
            + "print(json.dumps({'kind': 'text'}))\n";
        clipInspectProc.command = ["python3", "-c", py, root.screenshotDir, root.sessionTag, seq, hasCustomAtt];
        clipInspectProc.running = true;
    }

    function dispatchLensSearch(imagePath, cropGeom, queryText, deleteAfter) {
        if (root.closing || !imagePath) return;
        const cleanImg = FileUtils.trimFileProtocol(imagePath);
        const lensScript = StringUtils.shellSingleQuoteEscape(ScreenshotAction.lensSearchScriptPath);
        const escapedImg = StringUtils.shellSingleQuoteEscape(cleanImg);
        const escapedGeom = StringUtils.shellSingleQuoteEscape(cropGeom ?? "");
        const escapedQuery = StringUtils.shellSingleQuoteEscape(queryText ?? "");
        const rmTail = deleteAfter ? `; rm -f '${escapedImg}'` : "";
        const cmd = [
            "bash", "-c",
            `'${lensScript}' '${escapedImg}' '${escapedGeom}' '${escapedQuery}' || notify-send -a "Google Lens" "Image search failed" "Could not prepare screenshot for Google Lens"${rmTail}`
        ];
        if (cleanImg === FileUtils.trimFileProtocol(root.screenshotPath)) {
            root.handoffScreenshotToTask = true;
        } else if (deleteAfter) {
            root._handedOffTempPath = cleanImg;
        }
        root.runTrackedTask(RegionSelection.SnipAction.Search, cmd, root.screen);
        root.requestDismiss();
    }

    function submitScreenQuery(rawQuery) {
        if (root.closing) return;
        const query = String(rawQuery ?? "").trim();
        const att = root.activeImageAttachment;
        // Case 0: pure text search (or screen capture still finalizing)
        if (att === null) {
            if (root.attachScreenshotToQuery && root.customImageAttachment === null && !root.screenshotReady) {
                let cropGeom = "";
                if (root.scale > 1.05) {
                    const cx0 = root.vpToCanvasX(0);
                    const cy0 = root.vpToCanvasY(0);
                    const cx1 = root.vpToCanvasX(viewport.width);
                    const cy1 = root.vpToCanvasY(viewport.height);
                    cropGeom = root.cropGeomFromCanvasRect(cx0, cy0, cx1 - cx0, cy1 - cy0);
                }
                root._pendingScreenSearch = { cropGeom: cropGeom, query: query };
                root.trySaveCapturedFrame();
                root.startFrameGrabIfNeeded();
                return;
            }
            if (!query) {
                searchInput.forceActiveFocus();
                return;
            }
            const base = Config.options?.search?.engineBaseUrl || "https://www.google.com/search?q=";
            Qt.openUrlExternally(`${base}${encodeURIComponent(query)}`);
            root.requestDismiss();
            return;
        }
        // Case 1: single image (screen screenshot or custom pasted image) -> Google Lens
        let cropGeom = "";
        if (att.isScreen && root.scale > 1.05) {
            const cx0 = root.vpToCanvasX(0);
            const cy0 = root.vpToCanvasY(0);
            const cx1 = root.vpToCanvasX(viewport.width);
            const cy1 = root.vpToCanvasY(viewport.height);
            cropGeom = root.cropGeomFromCanvasRect(cx0, cy0, cx1 - cx0, cy1 - cy0);
        }
        root.dispatchLensSearch(att.path, cropGeom, query, Boolean(att.isScreen || att.isTemp));
    }

    function finishRegionSnip(vx, vy, vw, vh) {
        if (root.closing) return;
        const cx0 = root.vpToCanvasX(vx);
        const cy0 = root.vpToCanvasY(vy);
        const cx1 = root.vpToCanvasX(vx + vw);
        const cy1 = root.vpToCanvasY(vy + vh);
        const cropGeom = root.cropGeomFromCanvasRect(cx0, cy0, cx1 - cx0, cy1 - cy0);
        if (!cropGeom) return;
        if (!root.screenshotReady) {
            root._pendingScreenSearch = { cropGeom: cropGeom, query: "" };
            root.trySaveCapturedFrame();
            root.startFrameGrabIfNeeded();
            return;
        }
        root.dispatchLensSearch(root.screenshotPath, cropGeom, "", true);
    }

    function activateTranslateOverlayIfReady() {
        if (!root.translateMounted) return;
        const item = translateOverlayLoader.item;
        if (!item) return;
        if (root.withoutApi && root.ocrDone && !root._activatedOverlayForCurrentOcr) {
            root._activatedOverlayForCurrentOcr = true;
            item.activateWithPreloadedOcr(root.ocrParagraphs, !root.ocrFailed);
        }
    }

    function toggleTranslator() {
        const next = !root.translateActive;
        root.translateActive = next;
        if (next) {
            root.clearTextSelection();
            root.hoveredTokenIndex = -1;
            root.isSelectingRegion = false;
            root.points = [];
            root.smoothPoints = [];
            root.strokeOpacity = 0;
            root.translateMounted = true;
            if (ocrStartDebounceTimer.running) {
                ocrStartDebounceTimer.stop();
                root.startOcrCtsIfNeeded();
            }
            Qt.callLater(root.activateTranslateOverlayIfReady);
        } else if (langPopup.isOpen) {
            langPopup.close();
        }
    }

    function startOcrCtsIfNeeded() {
        if (root.closing || !root.screenshotReady || root.ocrDone || ocrCtsProc.running) return;
        const cmd = [
            ScreenshotAction.ocrScriptPath,
            "--image", FileUtils.trimFileProtocol(root.screenshotPath),
            "--lang", root.ctsOcrLang,
            "--cts-json",
            "--screen-width", `${Math.round(root.screenWidth)}`,
            "--screen-height", `${Math.round(root.screenHeight)}`,
            "--cache-ocr", root.ocrCachePath
        ];
        if (root.enableContentRegions && root.selectionMode === CircleToSearchPanel.SelectionMode.RectCorners && !root.contentRegionsFetched && !lazyRegionsProc.running) {
            cmd.push("--detect-regions");
            root.contentRegionsRequestedInOcr = true;
        }
        ocrCtsProc.runToken = ++root._ocrRunToken;
        ocrCtsProc.command = cmd;
        ocrCtsProc.running = true;
    }

    function ensureContentRegionsIfNeeded() {
        if (root.closing || !root.screenshotReady || !root.enableContentRegions) return;
        if (root.selectionMode !== CircleToSearchPanel.SelectionMode.RectCorners) return;
        if (root.contentRegionsFetched || root.contentRegionsRequestedInOcr || lazyRegionsProc.running) return;
        lazyRegionsProc.command = [
            FileUtils.trimFileProtocol(`${Directories.scriptPath}/images/find-regions-venv.sh`),
            "--hyprctl",
            "--image", FileUtils.trimFileProtocol(root.screenshotPath),
            "--screen-width", `${Math.round(root.screenWidth)}`,
            "--screen-height", `${Math.round(root.screenHeight)}`,
            "--max-width", `${Math.round(root.screenWidth * 0.85)}`,
            "--max-height", `${Math.round(root.screenHeight * 0.85)}`
        ];
        lazyRegionsProc.running = true;
    }

    onSelectionModeChanged: root.ensureContentRegionsIfNeeded()

    Timer {
        id: ocrStartDebounceTimer
        interval: 30
        repeat: false
        onTriggered: root.startOcrCtsIfNeeded()
    }

    // Lifecycle & cleanup
    function handleEscape() {
        if (root.closing) return;
        if (langPopup.isOpen) {
            langPopup.close();
            rootFocusScope.forceActiveFocus();
        } else if (root.hasTextSelection) {
            root.clearTextSelection();
        } else {
            root.requestDismiss();
        }
    }

    Timer {
        id: enterAnimTimer
        interval: 1
        repeat: false
        onTriggered: {
            if (root.visible && !root.closing) {
                root.panelPresented = true;
                glowIntroAnim.restart();
            }
        }
    }

    Timer {
        id: closeFinishTimer
        interval: Math.round(160 / root.animSpeed)
        repeat: false
        onTriggered: {
            if (root.closing) {
                root.exitFinished();
            }
        }
    }

    function startFrameGrabIfNeeded() {
        if (root.closing || root.screenshotReady || root._frameGrabRequested || !screencopy.hasContent) return;
        root._frameGrabRequested = true;
        const ok = screencopy.grabToImage(result => {
            if (root.closing) {
                root._frameGrabRequested = false;
                return;
            }
            if (!result) {
                root._frameGrabRequested = false;
                root.startFallbackGrimCapture();
                return;
            }
            root._pendingGrabResult = result;
            root.trySaveCapturedFrame();
        });
        if (!ok) {
            root._frameGrabRequested = false;
            root.startFallbackGrimCapture();
        }
    }

    function trySaveCapturedFrame() {
        if (root.closing || root.screenshotReady || !root._screenshotDirReady || !root._pendingGrabResult) return;
        const res = root._pendingGrabResult;
        root._pendingGrabResult = null;
        if (res.saveToFile(root.screenshotPath)) {
            root.onScreenshotFileReady();
        } else {
            root.startFallbackGrimCapture();
        }
    }

    function onScreenshotFileReady() {
        if (root.closing || root.screenshotReady) return;
        root.screenshotReady = true;
        if (root._pendingScreenSearch !== null) {
            const req = root._pendingScreenSearch;
            root._pendingScreenSearch = null;
            root.dispatchLensSearch(root.screenshotPath, req.cropGeom, req.query, true);
            return;
        }
        if (root.translateActive) {
            root.startOcrCtsIfNeeded();
        } else {
            ocrStartDebounceTimer.restart();
        }
    }

    function startFallbackGrimCapture() {
        if (!root.closing && !root.screenshotReady && !fallbackScreenshotProc.running) {
            fallbackScreenshotProc.running = true;
        }
    }

    Timer {
        id: captureFallbackTimer
        interval: 450
        repeat: false
        onTriggered: {
            if (root.closing) return;
            if (!root.panelPresented) {
                root.panelPresented = true;
                glowIntroAnim.restart();
            }
            if (!root.screenshotReady && !screencopy.hasContent) {
                root.startFallbackGrimCapture();
            }
        }
    }

    Timer {
        id: rejectErrorTimer
        interval: Math.round(520 / root.animSpeed)
        repeat: false
        onTriggered: root.rejectErrorActive = false
    }

    SequentialAnimation {
        id: rejectShakeAnim
        NumberAnimation { target: rejectShakeTransform; property: "x"; to: -11; duration: Math.round(46 / root.animSpeed); easing.type: Easing.OutCubic }
        NumberAnimation { target: rejectShakeTransform; property: "x"; to: 10; duration: Math.round(52 / root.animSpeed); easing.type: Easing.InOutSine }
        NumberAnimation { target: rejectShakeTransform; property: "x"; to: -7; duration: Math.round(48 / root.animSpeed); easing.type: Easing.InOutSine }
        NumberAnimation { target: rejectShakeTransform; property: "x"; to: 4; duration: Math.round(44 / root.animSpeed); easing.type: Easing.InOutSine }
        NumberAnimation { target: rejectShakeTransform; property: "x"; to: -2; duration: Math.round(38 / root.animSpeed); easing.type: Easing.InOutSine }
        NumberAnimation { target: rejectShakeTransform; property: "x"; to: 0; duration: Math.round(34 / root.animSpeed); easing.type: Easing.OutCubic }
    }

    SequentialAnimation {
        id: previewRejectNudgeAnim
        NumberAnimation {
            target: previewCardWrap
            property: "rejectNudgeScale"
            to: 1.06
            duration: Math.round(120 / root.animSpeed)
            easing.type: Easing.BezierSpline
            easing.bezierCurve: Appearance.animationCurves.expressiveFastSpatial
        }
        NumberAnimation {
            target: previewCardWrap
            property: "rejectNudgeScale"
            to: 1.0
            duration: Math.round(200 / root.animSpeed)
            easing.type: Easing.BezierSpline
            easing.bezierCurve: Appearance.animationCurves.expressiveSmoothSpatial
        }
    }

    function requestDismiss() {
        if (root.closing) return;
        const wasPresented = root.panelPresented;
        root.closing = true;
        root.panelPresented = false;
        root.dockDragOffsetY = 0;
        dockGrabberArea.dragging = false;
        enterAnimTimer.stop();
        captureFallbackTimer.stop();
        ocrStartDebounceTimer.stop();
        singleClickRegionTimer.stop();
        rejectShakeAnim.stop();
        rejectErrorTimer.stop();
        previewRejectNudgeAnim.stop();
        root.rejectErrorActive = false;
        rejectShakeTransform.x = 0;
        root._pendingGrabResult = null;
        root._pendingScreenSearch = null;
        if (Math.abs(root.scale - 1.0) > 0.002 || Math.abs(root.contentX) > 0.5 || Math.abs(root.contentY) > 0.5) {
            zoomAnim.toScale = 1.0;
            zoomAnim.toX = 0;
            zoomAnim.toY = 0;
            zoomAnim.restart();
        } else {
            zoomAnim.stop();
        }
        glowIntroAnim.stop();
        if (perimeterIntroGlow.opacity > 0.005) {
            glowExitAnim.restart();
        }
        if (langPopup.isOpen) {
            langPopup.close();
        }
        rootFocusScope.forceActiveFocus();
        root._ocrRunToken++;
        if (ocrCtsProc.running) {
            ocrCtsProc.running = false;
        }
        if (lazyRegionsProc.running) {
            lazyRegionsProc.running = false;
        }
        if (clipInspectProc.running) {
            clipInspectProc.running = false;
        }
        if (fallbackScreenshotProc.running) {
            fallbackScreenshotProc.running = false;
        }
        interactionArea.resetGesture();
        root.hoveredTokenIndex = -1;
        if (root.strokeOpacity > 0) {
            root.dissolveFreeformStroke();
        }
        root.dismiss();
        if (!root.visible || !wasPresented) {
            Qt.callLater(root.exitFinished);
        } else {
            closeFinishTimer.restart();
        }
    }

    function cancelDismiss() {
        if (!root.closing || root.handoffScreenshotToTask) return;
        closeFinishTimer.stop();
        glowExitAnim.stop();
        zoomAnim.stop();
        root._pendingScreenSearch = null;
        root.closing = false;
        root.panelPresented = true;
        rootFocusScope.forceActiveFocus();
        if (!root.screenshotReady) {
            if (root._pendingGrabResult) {
                root.trySaveCapturedFrame();
            } else if (screencopy.hasContent) {
                root.startFrameGrabIfNeeded();
            } else {
                captureFallbackTimer.restart();
            }
        } else if (!root.ocrDone && !ocrCtsProc.running) {
            if (root.translateActive) {
                root.ocrLoading = true;
                root.ocrFailed = false;
                root.startOcrCtsIfNeeded();
            } else {
                ocrStartDebounceTimer.restart();
            }
        }
        if (root.ocrDone) {
            root.ensureContentRegionsIfNeeded();
        }
    }

    Component.onCompleted: {
        rootFocusScope.forceActiveFocus();
        if (screencopy.hasContent) {
            enterAnimTimer.restart();
            root.startFrameGrabIfNeeded();
        } else {
            captureFallbackTimer.restart();
        }
    }

    onVisibleChanged: {
        if (root.visible && !root.closing) {
            rootFocusScope.forceActiveFocus();
        }
    }

    Component.onDestruction: {
        captureFallbackTimer.stop();
        ocrStartDebounceTimer.stop();
        rejectErrorTimer.stop();
        if (fallbackScreenshotProc.running) {
            fallbackScreenshotProc.running = false;
        }
        root._ocrRunToken++;
        if (ocrCtsProc.running) {
            ocrCtsProc.running = false;
        }
        if (lazyRegionsProc.running) {
            lazyRegionsProc.running = false;
        }
        if (clipInspectProc.running) {
            clipInspectProc.running = false;
        }
        const toDelete = [root.ocrCachePath];
        if (!root.handoffScreenshotToTask) {
            toDelete.push(root.screenshotPath);
        }
        for (let i = 0; i < root._tempClipFiles.length; i++) {
            const tp = root._tempClipFiles[i];
            if (tp && tp !== root._handedOffTempPath) {
                toDelete.push(tp);
            }
        }
        if (toDelete.length > 0) {
            Quickshell.execDetached(["rm", "-f"].concat(toDelete));
        }
    }

    Process {
        id: ensureDirProc
        running: true
        command: ["mkdir", "-p", root.screenshotDir]
        onExited: {
            root._screenshotDirReady = true;
            root.trySaveCapturedFrame();
        }
    }

    TempScreenshotProcess {
        id: fallbackScreenshotProc
        running: false
        screen: root.screen
        format: root.withoutApi ? "ppm" : "png"
        screenshotDir: root.screenshotDir
        screenshotPath: root.screenshotPath
        onExited: (exitCode, exitStatus) => {
            if (root.closing) return;
            if (exitCode === 0) {
                root.onScreenshotFileReady();
            } else {
                root.ocrLoading = false;
                root.ocrFailed = true;
            }
        }
    }

    Process {
        id: lazyRegionsProc
        stdout: StdioCollector {
            onStreamFinished: {
                if (root.closing) return;
                const raw = text.trim();
                if (!raw) return;
                try {
                    root.imageRegions = RegionFunctions.filterImageRegions(
                        JSON.parse(raw),
                        root.enableWindowRegions ? root.windowRegions : []
                    );
                    root.contentRegionsFetched = true;
                    if (!root.isSelectingRegion && !root.isSelectingText && interactionArea.containsMouse) {
                        const cx = root.vpToCanvasX(interactionArea.mouseX);
                        const cy = root.vpToCanvasY(interactionArea.mouseY);
                        root.updateTargetedRegion(cx, cy);
                    }
                } catch (e) {
                    console.warn("[CircleToSearch] Failed to parse lazy regions JSON:", e);
                }
            }
        }
    }

    Process {
        id: clipInspectProc
        stdout: StdioCollector {
            onStreamFinished: {
                if (root.closing) return;
                const raw = text.trim();
                if (!raw) {
                    searchInput.paste();
                    return;
                }
                try {
                    const obj = JSON.parse(raw);
                    if (obj.kind === "files" && Array.isArray(obj.paths)) {
                        if (obj.paths.length === 1 && root.isImageFilePath(obj.paths[0]) && root.customImageAttachment === null) {
                            root.setCustomImageAttachment(obj.paths[0], "", false);
                        } else {
                            root.triggerAttachmentReject();
                        }
                    } else if (obj.kind === "image_rejected") {
                        root.triggerAttachmentReject();
                    } else if (obj.kind === "image" && obj.path) {
                        if (root.customImageAttachment !== null) {
                            Quickshell.execDetached(["rm", "-f", obj.path]);
                            root.triggerAttachmentReject();
                        } else {
                            root.setCustomImageAttachment(obj.path, Translation.tr("Clipboard image"), true);
                        }
                    } else {
                        searchInput.paste();
                    }
                } catch (e) {
                    searchInput.paste();
                }
            }
        }
    }

    Process {
        id: ocrCtsProc
        property int runToken: 0
        stdout: StdioCollector {
            onStreamFinished: {
                if (root.closing || ocrCtsProc.runToken !== root._ocrRunToken) return;
                const raw = text.trim();
                root.ocrLoading = false;
                if (!raw) {
                    root.ocrFailed = true;
                    root.ocrDone = true;
                    root.pendingHighlightStroke = [];
                    root.activateTranslateOverlayIfReady();
                    return;
                }
                try {
                    const data = JSON.parse(raw);
                    root.ocrImageWidth = Number(data?.width) || 0;
                    root.ocrImageHeight = Number(data?.height) || 0;
                    root.buildOcrIndex(data?.lines ?? []);
                    root.ocrParagraphs = Array.isArray(data?.paragraphs) ? data.paragraphs : [];
                    if (root.contentRegionsRequestedInOcr) {
                        const rawRegions = Array.isArray(data?.regions) ? data.regions : [];
                        root.imageRegions = RegionFunctions.filterImageRegions(
                            rawRegions,
                            root.enableWindowRegions ? root.windowRegions : []
                        );
                        root.contentRegionsFetched = true;
                    }
                    root.ocrDone = true;
                    root.ocrFailed = false;
                    root.activateTranslateOverlayIfReady();
                    if (root.pendingHighlightStroke.length >= 2 && !root.translateActive) {
                        root.selectTextUnderStroke(root.pendingHighlightStroke);
                        root.pendingHighlightStroke = [];
                    }
                    if (!root.isSelectingRegion && !root.isSelectingText && interactionArea.containsMouse) {
                        const cx = root.vpToCanvasX(interactionArea.mouseX);
                        const cy = root.vpToCanvasY(interactionArea.mouseY);
                        root.hoveredTokenIndex = (!root.translateActive && !root.spacePanHeld)
                            ? root.hitTestToken(cx, cy)
                            : -1;
                        root.updateTargetedRegion(cx, cy);
                    }
                } catch (e) {
                    console.warn("[CircleToSearch] Failed to parse ocr_cts JSON:", e);
                    root.ocrFailed = true;
                    root.ocrDone = true;
                    root.pendingHighlightStroke = [];
                    root.activateTranslateOverlayIfReady();
                }
            }
        }
        onExited: exitCode => {
            if (root.closing || ocrCtsProc.runToken !== root._ocrRunToken) return;
            if (exitCode !== 0 && !root.ocrDone) {
                root.ocrLoading = false;
                root.ocrFailed = true;
                root.ocrDone = true;
                root.pendingHighlightStroke = [];
                root.activateTranslateOverlayIfReady();
            }
        }
    }

    // Main keyboard scope
    FocusScope {
        id: rootFocusScope
        anchors.fill: parent
        focus: true

        Shortcut {
            sequence: "Escape"
            enabled: root.visible && !root.closing
            context: Qt.WindowShortcut
            onActivated: root.handleEscape()
        }

        Keys.onPressed: event => {
            if (root.closing) {
                event.accepted = true;
                return;
            }
            if (event.key === Qt.Key_Space && !searchInput.activeFocus && !event.isAutoRepeat) {
                root.spacePanHeld = true;
                event.accepted = true;
                return;
            }
            if (event.key === Qt.Key_Escape) {
                root.handleEscape();
                event.accepted = true;
                return;
            }
            if ((event.modifiers & Qt.ControlModifier) && event.key === Qt.Key_C && !searchInput.activeFocus && root.hasTextSelection) {
                root.copySelectedTextAndDismiss();
                event.accepted = true;
                return;
            }
            if ((event.modifiers & Qt.ControlModifier) && event.key === Qt.Key_A && !searchInput.activeFocus && !root.translateActive && root.ocrTokens.length > 0) {
                root.selectAllText();
                event.accepted = true;
                return;
            }
        }
        Keys.onReleased: event => {
            if (event.key === Qt.Key_Space && !event.isAutoRepeat) {
                root.spacePanHeld = false;
            }
        }

        // Viewport (zoom, pan, text selection, region/freeform selection)
        Item {
            id: viewport
            anchors.fill: parent
            clip: true

            property string zoomCursorDirection: ""
            property real zoomBadgeX: 0
            property real zoomBadgeY: 0
            readonly property bool isZoomingCursor: zoomCursorDirection.length > 0 || pinchHandler.active || zoomAnim.running
            readonly property int activeCursorShape: {
                if (mouseDragHandler.active) return Qt.ClosedHandCursor;
                if (isZoomingCursor) return Qt.SizeFDiagCursor;
                if (wheelArea.touchpadGestureActive) return Qt.SizeAllCursor;
                if (root.spacePanHeld || root.translateActive) return Qt.OpenHandCursor;
                if (root.isSelectingRegion) return Qt.CrossCursor;
                if (root.isSelectingText || root.hoveredTokenIndex >= 0) return Qt.IBeamCursor;
                return Qt.CrossCursor;
            }

            Timer {
                id: zoomCursorResetTimer
                interval: 420
                repeat: false
                onTriggered: {
                    if (!pinchHandler.active && !zoomAnim.running) {
                        viewport.zoomCursorDirection = "";
                    }
                }
            }

            function notifyZoomFeedback(deltaScale, focalX, focalY) {
                if (deltaScale > 1e-6) zoomCursorDirection = "in";
                else if (deltaScale < -1e-6) zoomCursorDirection = "out";
                else if (zoomCursorDirection.length === 0) zoomCursorDirection = "in";
                zoomBadgeX = focalX;
                zoomBadgeY = focalY;
                zoomCursorResetTimer.restart();
            }

            function clearZoomFeedback() {
                zoomCursorResetTimer.stop();
                zoomCursorDirection = "";
            }

            ParallelAnimation {
                id: zoomAnim
                property real toScale: 1.0
                property real toX: 0
                property real toY: 0
                onStopped: {
                    if (!pinchHandler.active) {
                        zoomCursorResetTimer.restart();
                    }
                }
                NumberAnimation {
                    target: root; property: "scale"; to: zoomAnim.toScale
                    duration: root.closing ? root.durExitSpatial : Math.round(240 / root.animSpeed)
                    easing.type: Easing.BezierSpline
                    easing.bezierCurve: root.closing
                        ? Appearance.animationCurves.expressiveSmoothExit
                        : Appearance.animationCurves.expressiveDropExpand
                }
                NumberAnimation {
                    target: root; property: "contentX"; to: zoomAnim.toX
                    duration: root.closing ? root.durExitSpatial : Math.round(240 / root.animSpeed)
                    easing.type: Easing.BezierSpline
                    easing.bezierCurve: root.closing
                        ? Appearance.animationCurves.expressiveSmoothExit
                        : Appearance.animationCurves.expressiveDropExpand
                }
                NumberAnimation {
                    target: root; property: "contentY"; to: zoomAnim.toY
                    duration: root.closing ? root.durExitSpatial : Math.round(240 / root.animSpeed)
                    easing.type: Easing.BezierSpline
                    easing.bezierCurve: root.closing
                        ? Appearance.animationCurves.expressiveSmoothExit
                        : Appearance.animationCurves.expressiveDropExpand
                }
            }

            function clampOffsetX(x, s) {
                const vw = viewport.width;
                if (vw <= 0) return x;
                const imgW = vw * s;
                const keepVisible = Math.min(120, imgW * 0.5, vw * 0.5);
                return Math.max(-(imgW - keepVisible), Math.min(vw - keepVisible, x));
            }

            function clampOffsetY(y, s) {
                const vh = viewport.height;
                if (vh <= 0) return y;
                const imgH = vh * s;
                const keepVisible = Math.min(120, imgH * 0.5, vh * 0.5);
                return Math.max(-(imgH - keepVisible), Math.min(vh - keepVisible, y));
            }

            function panBy(dx, dy) {
                zoomAnim.stop();
                clearZoomFeedback();
                root.contentX = clampOffsetX(root.contentX + dx, root.scale);
                root.contentY = clampOffsetY(root.contentY + dy, root.scale);
            }

            function zoomAt(targetScale, focalX, focalY) {
                zoomAnim.stop();
                const oldScale = root.scale;
                const newScale = Math.min(root.maxScale, Math.max(root.minScale, targetScale));
                notifyZoomFeedback(targetScale - oldScale, focalX, focalY);
                if (Math.abs(newScale - oldScale) < 1e-6) return false;
                const localX = (focalX - root.contentX) / oldScale;
                const localY = (focalY - root.contentY) / oldScale;
                root.scale = newScale;
                root.contentX = clampOffsetX(focalX - localX * newScale, newScale);
                root.contentY = clampOffsetY(focalY - localY * newScale, newScale);
                return true;
            }

            function toggleDoubleTapZoom(focalX, focalY) {
                zoomAnim.stop();
                if (Math.abs(root.scale - 1.0) < 0.08) {
                    const targetScale = root.doubleTapZoomScale;
                    const localX = (focalX - root.contentX) / root.scale;
                    const localY = (focalY - root.contentY) / root.scale;
                    zoomAnim.toScale = targetScale;
                    zoomAnim.toX = clampOffsetX(focalX - localX * targetScale, targetScale);
                    zoomAnim.toY = clampOffsetY(focalY - localY * targetScale, targetScale);
                } else {
                    zoomAnim.toScale = 1.0;
                    zoomAnim.toX = 0;
                    zoomAnim.toY = 0;
                }
                notifyZoomFeedback(zoomAnim.toScale - root.scale, focalX, focalY);
                zoomAnim.restart();
            }

            Timer {
                id: singleClickRegionTimer
                interval: 185
                repeat: false
                property real pendingX: 0
                property real pendingY: 0
                property real pendingW: 0
                property real pendingH: 0
                onTriggered: {
                    if (root.closing) return;
                    if (pendingW > 1 && pendingH > 1) {
                        const padding = Config.options.regionSelector.targetRegions.selectionPadding;
                        const vx = root.canvasToVpX(pendingX - padding);
                        const vy = root.canvasToVpY(pendingY - padding);
                        const vw = (pendingW + padding * 2) * root.scale;
                        const vh = (pendingH + padding * 2) * root.scale;
                        root.finishRegionSnip(vx, vy, vw, vh);
                    }
                }
            }

            HoverHandler {
                id: hoverHandler
                acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad | PointerDevice.Stylus
                cursorShape: viewport.activeCursorShape
            }

            TapHandler {
                id: doubleTapHandler
                target: null
                enabled: !root.closing && !dockGrabberArea.dragging && !dockGrabberArea.pressed
                acceptedButtons: Qt.LeftButton
                acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchScreen | PointerDevice.TouchPad | PointerDevice.Stylus
                gesturePolicy: TapHandler.DragThreshold
                onDoubleTapped: (eventPoint, button) => {
                    singleClickRegionTimer.stop();
                    const pt = eventPoint.position;
                    if (!root.translateActive && !root.spacePanHeld) {
                        const hit = root.hitTestToken(root.vpToCanvasX(pt.x), root.vpToCanvasY(pt.y));
                        if (hit >= 0) {
                            root.selectRowForToken(hit);
                            return;
                        }
                    }
                    viewport.toggleDoubleTapZoom(pt.x, pt.y);
                }
            }

            Timer {
                id: pinchEndCooldownTimer
                interval: 90
                repeat: false
            }

            Timer {
                id: nativePinchIdleTimer
                interval: 200
                repeat: false
                onTriggered: {
                    if (!pinchHandler.active) {
                        pinchHandler.gestureInitialized = false;
                        pinchHandler.gestureIsTouchScreen = false;
                    }
                }
            }

            PinchHandler {
                id: pinchHandler
                target: null
                enabled: !root.closing
                minimumPointCount: 2
                maximumPointCount: 2
                acceptedDevices: PointerDevice.TouchScreen | PointerDevice.TouchPad | PointerDevice.Mouse
                rotationAxis.enabled: false
                grabPermissions: PointerHandler.CanTakeOverFromHandlersOfDifferentType
                    | PointerHandler.CanTakeOverFromItems
                cursorShape: Qt.SizeFDiagCursor

                property real startScale: 1.0
                property real touchpadWlScale: 1.0
                property real anchorViewportX: 0
                property real anchorViewportY: 0
                property real anchorLocalX: 0
                property real anchorLocalY: 0
                property bool gestureInitialized: false
                property bool gestureIsTouchScreen: false

                function isTouchScreenDevice() {
                    return Boolean(pinchHandler.centroid.device
                        && pinchHandler.centroid.device.type === PointerDevice.TouchScreen);
                }

                function beginGesture() {
                    zoomAnim.stop();
                    singleClickRegionTimer.stop();
                    wheelArea.touchpadGestureActive = false;
                    wheelArea.sawPixelDelta = false;
                    touchpadGestureResetTimer.stop();
                    pinchEndCooldownTimer.stop();
                    nativePinchIdleTimer.stop();

                    gestureIsTouchScreen = isTouchScreenDevice();
                    const c = pinchHandler.centroid.position;
                    let pt;
                    if (gestureIsTouchScreen) {
                        pt = c;
                    } else if (hoverHandler.hovered) {
                        pt = hoverHandler.point.position;
                    } else if (c && (Math.abs(c.x) > 0.5 || Math.abs(c.y) > 0.5)) {
                        pt = c;
                    } else {
                        pt = Qt.point(viewport.width / 2, viewport.height / 2);
                    }

                    anchorViewportX = pt.x;
                    anchorViewportY = pt.y;
                    anchorLocalX = (pt.x - root.contentX) / root.scale;
                    anchorLocalY = (pt.y - root.contentY) / root.scale;

                    if (gestureIsTouchScreen) {
                        const initS = pinchHandler.activeScale > 0 ? pinchHandler.activeScale : 1.0;
                        const effInit = Math.abs(root.zoomSensitivity - 1.0) < 1e-4 ? initS : Math.pow(initS, root.zoomSensitivity);
                        startScale = root.scale / effInit;
                    } else {
                        startScale = root.scale;
                        touchpadWlScale = 1.0;
                    }
                    gestureInitialized = true;
                }

                function applyTouchScreenGesture() {
                    if (!pinchHandler.active) return;
                    if (!gestureInitialized || !gestureIsTouchScreen) beginGesture();

                    const pt = pinchHandler.centroid.position;
                    const activeS = pinchHandler.activeScale > 0 ? pinchHandler.activeScale : 1.0;
                    const effS = Math.abs(root.zoomSensitivity - 1.0) < 1e-4 ? activeS : Math.pow(activeS, root.zoomSensitivity);
                    const unclamped = startScale * effS;
                    const newScale = Math.min(root.maxScale, Math.max(root.minScale, unclamped));
                    if (newScale !== unclamped) {
                        startScale = newScale / effS;
                    }

                    const prevScale = root.scale;
                    const nextX = viewport.clampOffsetX(pt.x - anchorLocalX * newScale, newScale);
                    const nextY = viewport.clampOffsetY(pt.y - anchorLocalY * newScale, newScale);
                    if (Math.abs(newScale - root.scale) > 1e-6) root.scale = newScale;
                    if (Math.abs(nextX - root.contentX) > 1e-4) root.contentX = nextX;
                    if (Math.abs(nextY - root.contentY) > 1e-4) root.contentY = nextY;
                    if (Math.abs(newScale - prevScale) > 1e-6) {
                        viewport.notifyZoomFeedback(newScale - prevScale, pt.x, pt.y);
                    }
                }

                function applyTouchPadScaleDelta(delta) {
                    if (!Number.isFinite(delta)) return;
                    const step = delta - 1.0;
                    if (Math.abs(step) < 1e-6 || Math.abs(step) > 2.5) return;

                    if (!gestureInitialized || gestureIsTouchScreen) {
                        beginGesture();
                        gestureIsTouchScreen = false;
                    }
                    if (!pinchHandler.active) {
                        nativePinchIdleTimer.restart();
                    }

                    touchpadWlScale = Math.max(0.05, Math.min(20.0, touchpadWlScale + step));
                    const effectiveScale = Math.pow(touchpadWlScale, 1.15 * root.zoomSensitivity);
                    const unclamped = startScale * effectiveScale;
                    const newScale = Math.min(root.maxScale, Math.max(root.minScale, unclamped));
                    if (newScale !== unclamped) {
                        startScale = newScale / effectiveScale;
                    }

                    const prevScale = root.scale;
                    const nextX = viewport.clampOffsetX(anchorViewportX - anchorLocalX * newScale, newScale);
                    const nextY = viewport.clampOffsetY(anchorViewportY - anchorLocalY * newScale, newScale);
                    if (Math.abs(newScale - root.scale) > 1e-6) root.scale = newScale;
                    if (Math.abs(nextX - root.contentX) > 1e-4) root.contentX = nextX;
                    if (Math.abs(nextY - root.contentY) > 1e-4) root.contentY = nextY;
                    viewport.notifyZoomFeedback(
                        Math.abs(newScale - prevScale) > 1e-6 ? (newScale - prevScale) : step,
                        anchorViewportX,
                        anchorViewportY
                    );
                }

                onActiveChanged: {
                    if (active) {
                        beginGesture();
                    } else {
                        const wasTouchPad = gestureInitialized && !gestureIsTouchScreen;
                        gestureInitialized = false;
                        gestureIsTouchScreen = false;
                        nativePinchIdleTimer.stop();
                        zoomCursorResetTimer.restart();
                        if (wasTouchPad) {
                            pinchEndCooldownTimer.restart();
                        }
                    }
                }
                onScaleChanged: delta => {
                    if (isTouchScreenDevice() || gestureIsTouchScreen) {
                        applyTouchScreenGesture();
                    } else {
                        applyTouchPadScaleDelta(delta);
                    }
                }
                onTranslationChanged: {
                    if (active && (gestureIsTouchScreen || isTouchScreenDevice())) {
                        applyTouchScreenGesture();
                    }
                }
                onCentroidChanged: {
                    if (active && (gestureIsTouchScreen || isTouchScreenDevice())) {
                        applyTouchScreenGesture();
                    }
                }
            }

            DragHandler {
                id: mouseDragHandler
                target: null
                enabled: !root.closing && !dockGrabberArea.dragging && !dockGrabberArea.pressed
                minimumPointCount: 1
                maximumPointCount: 1
                dragThreshold: 2
                acceptedButtons: (root.translateActive || root.spacePanHeld)
                    ? (Qt.LeftButton | Qt.MiddleButton | Qt.RightButton)
                    : (Qt.MiddleButton | Qt.RightButton)
                acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad
                grabPermissions: PointerHandler.CanTakeOverFromHandlersOfDifferentType
                    | PointerHandler.CanTakeOverFromItems
                    | PointerHandler.ApprovesTakeOverByHandlersOfDifferentType
                    | PointerHandler.ApprovesCancellation
                cursorShape: Qt.ClosedHandCursor

                onActiveChanged: {
                    if (active) {
                        zoomAnim.stop();
                        singleClickRegionTimer.stop();
                        viewport.clearZoomFeedback();
                    }
                }
                onTranslationChanged: delta => {
                    if (!active || pinchHandler.active) return;
                    if (delta.x !== 0 || delta.y !== 0) {
                        viewport.panBy(delta.x, delta.y);
                    }
                }
            }

            DragHandler {
                id: touchDragHandler
                target: null
                enabled: !root.closing && !dockGrabberArea.dragging && !dockGrabberArea.pressed && (root.translateActive || root.spacePanHeld)
                minimumPointCount: 1
                maximumPointCount: 1
                dragThreshold: 4
                acceptedButtons: Qt.LeftButton
                acceptedDevices: PointerDevice.TouchScreen | PointerDevice.Stylus
                grabPermissions: PointerHandler.CanTakeOverFromHandlersOfDifferentType
                    | PointerHandler.CanTakeOverFromItems
                    | PointerHandler.ApprovesTakeOverByHandlersOfDifferentType
                    | PointerHandler.ApprovesCancellation

                onActiveChanged: {
                    if (active) {
                        zoomAnim.stop();
                        singleClickRegionTimer.stop();
                    }
                }
                onTranslationChanged: delta => {
                    if (!active || pinchHandler.active) return;
                    if (delta.x !== 0 || delta.y !== 0) {
                        viewport.panBy(delta.x, delta.y);
                    }
                }
            }

            MouseArea {
                id: wheelArea
                anchors.fill: parent
                enabled: !root.closing
                acceptedButtons: Qt.NoButton
                hoverEnabled: true
                cursorShape: viewport.activeCursorShape

                property bool touchpadGestureActive: false
                property bool sawPixelDelta: false
                readonly property real panMultiplier: {
                    const sens = Config.options?.interactions?.scrolling?.touchpadSensitivity ?? 1.0;
                    const rawFactor = Config.options?.interactions?.scrolling?.touchpadScrollFactor ?? 1.0;
                    const factor = rawFactor > 10 ? rawFactor / 450 : Math.max(0, rawFactor);
                    const base = Math.max(1.3, Math.min(3.2, sens * factor * 0.72));
                    return base * root.panSensitivity;
                }

                Timer {
                    id: touchpadGestureResetTimer
                    interval: 150
                    repeat: false
                    onTriggered: {
                        wheelArea.touchpadGestureActive = false;
                        wheelArea.sawPixelDelta = false;
                    }
                }

                onWheel: event => {
                    if (pinchHandler.active) {
                        event.accepted = true;
                        return;
                    }

                    const phase = event.phase;
                    const px = event.pixelDelta.x;
                    const py = event.pixelDelta.y;
                    const ax = event.angleDelta.x;
                    const ay = event.angleDelta.y;

                    if (phase === Qt.ScrollEnd) {
                        touchpadGestureActive = false;
                        sawPixelDelta = false;
                        touchpadGestureResetTimer.stop();
                        event.accepted = true;
                        return;
                    }

                    if (event.modifiers & Qt.ControlModifier) {
                        const rawDelta = ay !== 0 ? (ay / 120) : (py / 60);
                        if (rawDelta !== 0) {
                            viewport.zoomAt(root.scale * Math.pow(1.15, rawDelta * root.zoomSensitivity), event.x, event.y);
                        }
                        event.accepted = true;
                        return;
                    }

                    const hasScrollPhase = phase === Qt.ScrollBegin
                        || phase === Qt.ScrollUpdate
                        || phase === Qt.ScrollMomentum;
                    const isWheelValue120Notch = ax === 0 && px === 0 && ay !== 0
                        && (Math.abs(ay) % 120 === 0)
                        && (py === 0 || Math.abs(Math.abs(ay) - Math.abs(py) * 12) >= 20);
                    const isTouchpadPan = hasScrollPhase && !isWheelValue120Notch;

                    if (isTouchpadPan) {
                        if (pinchEndCooldownTimer.running) {
                            event.accepted = true;
                            return;
                        }
                        if (phase === Qt.ScrollBegin) {
                            touchpadGestureActive = true;
                            sawPixelDelta = (px !== 0 || py !== 0);
                            touchpadGestureResetTimer.restart();
                            if (px === 0 && py === 0 && ax === 0 && ay === 0) {
                                event.accepted = true;
                                return;
                            }
                        } else {
                            touchpadGestureActive = true;
                            if (px !== 0 || py !== 0) sawPixelDelta = true;
                            touchpadGestureResetTimer.restart();
                        }
                        if (px === 0 && py === 0 && sawPixelDelta) {
                            event.accepted = true;
                            return;
                        }
                        const dx = (sawPixelDelta ? px : (ax / 8)) * panMultiplier;
                        const dy = (sawPixelDelta ? py : (ay / 8)) * panMultiplier;
                        if (dx !== 0 || dy !== 0) {
                            viewport.panBy(dx, dy);
                        }
                        event.accepted = true;
                        return;
                    }

                    const wheelSteps = ay !== 0 ? (ay / 120) : (py !== 0 ? (py / 15) : 0);
                    if (wheelSteps !== 0) {
                        viewport.zoomAt(root.scale * Math.pow(1.15, wheelSteps * root.zoomSensitivity), event.x, event.y);
                    }
                    event.accepted = true;
                }
            }

            // Solid black backdrop only while zoomed/panned (stays opaque during close to prevent xray/blur flicker)
            Rectangle {
                id: zoomBackdrop
                anchors.fill: parent
                color: "black"
                readonly property bool needed: root.scale < 0.999 || Math.abs(root.contentX) > 0.5 || Math.abs(root.contentY) > 0.5
                opacity: needed ? 1 : 0
                visible: needed
            }

            // Frozen screen (stays 100% opaque until unmap so Hyprland quickshell:.* xray/blur never flashes desktop!)
            Item {
                id: canvas
                width: viewport.width
                height: viewport.height
                x: root.contentX
                y: root.contentY
                scale: root.scale
                transformOrigin: Item.TopLeft

                ScreencopyView {
                    id: screencopy
                    anchors.fill: parent
                    live: false
                    captureSource: root.screen
                    onHasContentChanged: {
                        if (!hasContent || root.closing) return;
                        captureFallbackTimer.stop();
                        if (!root.panelPresented) {
                            enterAnimTimer.restart();
                        }
                        root.startFrameGrabIfNeeded();
                    }
                }

                // Target regions (toggle visibility only on hover instead of destroying/recreating delegates)
                Item {
                    id: targetRegionsLayer
                    z: 2
                    anchors.fill: parent
                    visible: root.showTargetRegions

                    Repeater {
                        model: ScriptModel {
                            values: (!root.translateActive && root.selectionMode === CircleToSearchPanel.SelectionMode.RectCorners && root.enableWindowRegions) ? root.windowRegions : []
                        }
                        delegate: TargetRegion {
                            z: 2
                            required property var modelData
                            clientDimensions: modelData
                            showIcon: true
                            targeted: root.targetedRegionX === modelData.at[0]
                                && root.targetedRegionY === modelData.at[1]
                                && root.targetedRegionWidth === modelData.size[0]
                                && root.targetedRegionHeight === modelData.size[1]
                            opacity: root.targetRegionOpacity
                            borderColor: root.windowBorderColor
                            fillColor: targeted ? root.windowFillColor : "transparent"
                            text: `${modelData.class}`
                            radius: Appearance.rounding.windowRounding
                        }
                    }

                    Repeater {
                        model: ScriptModel {
                            values: (!root.translateActive && root.selectionMode === CircleToSearchPanel.SelectionMode.RectCorners && root.enableLayerRegions) ? root.layerRegions : []
                        }
                        delegate: TargetRegion {
                            z: 3
                            required property var modelData
                            clientDimensions: modelData
                            targeted: root.targetedRegionX === modelData.at[0]
                                && root.targetedRegionY === modelData.at[1]
                                && root.targetedRegionWidth === modelData.size[0]
                                && root.targetedRegionHeight === modelData.size[1]
                            opacity: root.targetRegionOpacity
                            borderColor: root.windowBorderColor
                            fillColor: targeted ? root.windowFillColor : "transparent"
                            text: `${modelData.namespace}`
                            radius: Appearance.rounding.windowRounding
                        }
                    }

                    Repeater {
                        model: ScriptModel {
                            values: (!root.translateActive && root.selectionMode === CircleToSearchPanel.SelectionMode.RectCorners && root.enableContentRegions) ? root.imageRegions : []
                        }
                        delegate: TargetRegion {
                            z: 4
                            required property var modelData
                            clientDimensions: modelData
                            targeted: root.targetedRegionX === modelData.at[0]
                                && root.targetedRegionY === modelData.at[1]
                                && root.targetedRegionWidth === modelData.size[0]
                                && root.targetedRegionHeight === modelData.size[1]
                            opacity: root.contentRegionOpacity
                            borderColor: root.imageBorderColor
                            fillColor: targeted ? root.imageFillColor : "transparent"
                            text: Translation.tr("Content region")
                        }
                    }
                }

                // Single hover word highlight (zero per-word QML Items)
                Rectangle {
                    id: hoverWordRect
                    z: 6
                    readonly property var tok: (!root.translateActive && !root.isSelectingRegion && root.hoveredTokenIndex >= 0)
                        ? (root.ocrTokens[root.hoveredTokenIndex] ?? null)
                        : null
                    visible: tok !== null && !root.isSelectingText
                    x: tok ? (tok.x0 - 2) : 0
                    y: tok ? (tok.y0 - 1) : 0
                    width: tok ? Math.max(4, tok.x1 - tok.x0 + 4) : 0
                    height: tok ? Math.max(6, tok.y1 - tok.y0 + 2) : 0
                    radius: 5
                    color: ColorUtils.transparentize(Appearance.colors.colPrimary, 0.78)
                    border.width: 1
                    border.color: ColorUtils.transparentize(Appearance.colors.colPrimary, 0.45)
                }

                // Selected text highlights & teardrop handles (fade smoothly over opaque screenshot on close)
                Item {
                    id: selectionHighlightsLayer
                    z: 7
                    anchors.fill: parent
                    opacity: root.closing ? 0 : 1
                    visible: opacity > 0.005
                    Behavior on opacity {
                        NumberAnimation { duration: root.durFadeOut; easing.type: Easing.OutCubic }
                    }

                    // Merged selected text highlights (1 Rectangle per selected column-line)
                    Repeater {
                        model: root.translateActive ? [] : root.selectedRects
                        delegate: Rectangle {
                            z: 7
                            required property var modelData
                            x: modelData.x
                            y: modelData.y
                            width: modelData.width
                            height: modelData.height
                            radius: 5
                            color: ColorUtils.transparentize(Appearance.colors.colPrimary, 0.58)
                        }
                    }

                    // CTS-style teardrop selection handles (start top-left, end bottom-right)
                    Item {
                        z: 8
                        readonly property var firstRect: (!root.translateActive && root.selectedRects.length > 0) ? root.selectedRects[0] : null
                        visible: firstRect !== null
                        x: firstRect ? (firstRect.x - 1) : 0
                        y: firstRect ? firstRect.y : 0
                        Rectangle {
                            width: 2
                            height: parent.firstRect ? parent.firstRect.height : 0
                            radius: 1
                            color: Appearance.colors.colPrimary
                        }
                        Rectangle {
                            width: 10
                            height: 10
                            x: -8
                            y: -8
                            topLeftRadius: 5
                            topRightRadius: 5
                            bottomLeftRadius: 5
                            bottomRightRadius: 1
                            color: Appearance.colors.colPrimary
                        }
                    }
                    Item {
                        z: 8
                        readonly property var lastRect: (!root.translateActive && root.selectedRects.length > 0) ? root.selectedRects[root.selectedRects.length - 1] : null
                        visible: lastRect !== null
                        x: lastRect ? (lastRect.x + lastRect.width - 1) : 0
                        y: lastRect ? lastRect.y : 0
                        Rectangle {
                            width: 2
                            height: parent.lastRect ? parent.lastRect.height : 0
                            radius: 1
                            color: Appearance.colors.colPrimary
                        }
                        Rectangle {
                            width: 10
                            height: 10
                            x: 0
                            y: (parent.lastRect ? parent.lastRect.height : 0) - 2
                            topLeftRadius: 1
                            topRightRadius: 5
                            bottomLeftRadius: 5
                            bottomRightRadius: 5
                            color: Appearance.colors.colPrimary
                        }
                    }
                }

                // Cached Screen Translator overlay (instant zero-OCR toggle ON/OFF)
                Loader {
                    id: translateOverlayLoader
                    z: 10
                    anchors.fill: parent
                    active: root.translateMounted && root.screenshotReady
                    opacity: (root.translateActive && !root.closing) ? 1 : 0
                    visible: opacity > 0
                    Behavior on opacity {
                        NumberAnimation {
                            duration: root.translateActive
                                ? Appearance.animation.overlayFadeEnter.duration
                                : Appearance.animation.overlayFadeExit.duration
                            easing.type: Easing.BezierSpline
                            easing.bezierCurve: root.translateActive
                                ? Appearance.animationCurves.standardDecel
                                : Appearance.animationCurves.expressiveSmoothExit
                        }
                    }
                    onLoaded: root.activateTranslateOverlayIfReady()

                    sourceComponent: ScreenTextOverlay {
                        screenshotPath: root.screenshotPath
                        ocrCachePath: root.ocrCachePath
                        targetLanguage: root.targetLanguage
                        scaleFactor: 1
                        screenWidth: root.screenWidth
                        screenHeight: root.screenHeight
                        autoStart: !root.withoutApi
                    }
                }
            }

            // Primary interaction surface for text selection and region/freeform CTS gestures
            MouseArea {
                id: interactionArea
                anchors.fill: parent
                z: 12
                enabled: !root.closing && !root.translateActive && !root.spacePanHeld
                hoverEnabled: true
                acceptedButtons: Qt.LeftButton
                cursorShape: viewport.activeCursorShape

                property string pressKind: "" // "", "text", "region"
                property real pressX: 0
                property real pressY: 0
                property int pressTokenIdx: -1
                property bool dragExceeded: false

                function resetGesture() {
                    pressKind = "";
                    pressTokenIdx = -1;
                    dragExceeded = false;
                    root.isSelectingText = false;
                    root.isSelectingRegion = false;
                }

                onPressed: mouse => {
                    zoomAnim.stop();
                    singleClickRegionTimer.stop();
                    strokeDissolveAnim.stop();
                    if (langPopup.isOpen) langPopup.close();

                    pressX = mouse.x;
                    pressY = mouse.y;
                    dragExceeded = false;
                    const cx = root.vpToCanvasX(mouse.x);
                    const cy = root.vpToCanvasY(mouse.y);
                    const tokIdx = root.hitTestToken(cx, cy);

                    if (tokIdx >= 0) {
                        pressKind = "text";
                        pressTokenIdx = tokIdx;
                        root.activeSelectionBlock = root.ocrTokens[tokIdx].block;
                        root.selectionAnchor = root.nearestTextPos(cx, cy, root.activeSelectionBlock);
                        root.isSelectingText = false;
                        root.points = [];
                        root.smoothPoints = [];
                        root.strokeOpacity = 0;
                    } else {
                        pressKind = "region";
                        pressTokenIdx = -1;
                        root.dragStartX = mouse.x;
                        root.dragStartY = mouse.y;
                        root.draggingX = mouse.x;
                        root.draggingY = mouse.y;
                        if (root.selectionMode === CircleToSearchPanel.SelectionMode.Circle) {
                            const startPt = [Qt.point(mouse.x, mouse.y)];
                            root.points = startPt;
                            root.smoothPoints = startPt;
                            root.strokeOpacity = 1.0;
                        } else {
                            root.points = [];
                            root.smoothPoints = [];
                            root.strokeOpacity = 0;
                        }
                    }
                }

                onPositionChanged: mouse => {
                    if (root.closing) {
                        resetGesture();
                        return;
                    }
                    const cx = root.vpToCanvasX(mouse.x);
                    const cy = root.vpToCanvasY(mouse.y);
                    if (pressKind === "") {
                        root.hoveredTokenIndex = root.hitTestToken(cx, cy);
                        root.updateTargetedRegion(cx, cy);
                        return;
                    }

                    const dx = mouse.x - pressX;
                    const dy = mouse.y - pressY;
                    if (!dragExceeded && (dx * dx + dy * dy) >= 25) {
                        dragExceeded = true;
                        rootFocusScope.forceActiveFocus();
                        if (pressKind === "text") {
                            root.isSelectingText = true;
                            root.isSelectingRegion = false;
                        } else if (pressKind === "region") {
                            root.clearTextSelection();
                            root.isSelectingRegion = true;
                        }
                    }

                    if (pressKind === "text" && dragExceeded) {
                        const pos = root.nearestTextPos(cx, cy, root.activeSelectionBlock);
                        if (root.selectionAnchor && pos) {
                            root.applyGeometricTextSelection(root.selectionAnchor, pos);
                        }
                    } else if (pressKind === "region" && dragExceeded) {
                        root.draggingX = mouse.x;
                        root.draggingY = mouse.y;
                        if (root.selectionMode === CircleToSearchPanel.SelectionMode.Circle) {
                            const n = root.points.length;
                            const last = n > 0 ? root.points[n - 1] : null;
                            const pdx = last ? (mouse.x - last.x) : 999;
                            const pdy = last ? (mouse.y - last.y) : 999;
                            if (pdx * pdx + pdy * pdy >= 25) {
                                root.points.push(Qt.point(mouse.x, mouse.y));
                                root.updateSmoothStrokePoints(root.points);
                            }
                        }
                    }
                }

                onReleased: mouse => {
                    if (root.closing) {
                        resetGesture();
                        return;
                    }
                    const kind = pressKind;
                    const wasDrag = dragExceeded;
                    const clickedTok = pressTokenIdx;
                    const startX = pressX;
                    const startY = pressY;

                    if (kind === "text") {
                        root.isSelectingText = false;
                        if (!wasDrag) {
                            const now = Date.now();
                            const dist2 = (mouse.x - root.lastTextClickX) * (mouse.x - root.lastTextClickX)
                                + (mouse.y - root.lastTextClickY) * (mouse.y - root.lastTextClickY);
                            if (clickedTok === root.lastTextClickToken && (now - root.lastTextClickMs) < 320 && dist2 < 324) {
                                root.selectRowForToken(clickedTok);
                                root.lastTextClickMs = 0;
                            } else {
                                root.selectWord(clickedTok);
                                root.lastTextClickToken = clickedTok;
                                root.lastTextClickMs = now;
                                root.lastTextClickX = mouse.x;
                                root.lastTextClickY = mouse.y;
                            }
                            rootFocusScope.forceActiveFocus();
                        }
                        resetGesture();
                        return;
                    }

                    if (kind === "region") {
                        if (wasDrag) {
                            if (root.selectionMode === CircleToSearchPanel.SelectionMode.Circle) {
                                root.points.push(Qt.point(mouse.x, mouse.y));
                                root.updateSmoothStrokePoints(root.points);
                                const gesture = root.classifyFreeformGesture(root.points);
                                if (gesture === "circle") {
                                    let minX = startX, maxX = startX, minY = startY, maxY = startY;
                                    for (let i = 0; i < root.points.length; i++) {
                                        const pt = root.points[i];
                                        if (pt.x < minX) minX = pt.x;
                                        if (pt.x > maxX) maxX = pt.x;
                                        if (pt.y < minY) minY = pt.y;
                                        if (pt.y > maxY) maxY = pt.y;
                                    }
                                    const pad = Config.options.regionSelector.circle.padding + Config.options.regionSelector.circle.strokeWidth / 2;
                                    root.finishRegionSnip(minX - pad, minY - pad, (maxX - minX) + pad * 2, (maxY - minY) + pad * 2);
                                } else {
                                    const canvasPts = [];
                                    for (let i = 0; i < root.points.length; i++) {
                                        canvasPts.push({
                                            x: root.vpToCanvasX(root.points[i].x),
                                            y: root.vpToCanvasY(root.points[i].y)
                                        });
                                    }
                                    if (gesture === "line" && root.ocrLoading) {
                                        root.pendingHighlightStroke = canvasPts;
                                    } else {
                                        root.selectTextUnderStroke(canvasPts);
                                    }
                                    root.isSelectingRegion = false;
                                    root.dissolveFreeformStroke();
                                }
                            } else {
                                if (root.regionWidth >= 18 && root.regionHeight >= 18) {
                                    root.finishRegionSnip(root.regionX, root.regionY, root.regionWidth, root.regionHeight);
                                } else if (root.regionWidth >= 18) {
                                    const linePts = [
                                        { x: root.vpToCanvasX(startX), y: root.vpToCanvasY(startY) },
                                        { x: root.vpToCanvasX(mouse.x), y: root.vpToCanvasY(mouse.y) }
                                    ];
                                    if (root.ocrLoading) root.pendingHighlightStroke = linePts;
                                    else root.selectTextUnderStroke(linePts);
                                }
                            }
                        } else {
                            if (root.selectionMode === CircleToSearchPanel.SelectionMode.Circle) {
                                root.points = [];
                                root.smoothPoints = [];
                                root.strokeOpacity = 0;
                            }
                            if (root.hasTextSelection) {
                                root.clearTextSelection();
                            } else if (searchInput.activeFocus) {
                                rootFocusScope.forceActiveFocus();
                            } else if (root.selectionMode === CircleToSearchPanel.SelectionMode.RectCorners && root.targetedRegionValid()) {
                                singleClickRegionTimer.pendingX = root.targetedRegionX;
                                singleClickRegionTimer.pendingY = root.targetedRegionY;
                                singleClickRegionTimer.pendingW = root.targetedRegionWidth;
                                singleClickRegionTimer.pendingH = root.targetedRegionHeight;
                                singleClickRegionTimer.restart();
                            }
                        }
                        resetGesture();
                        return;
                    }

                    resetGesture();
                }

                onCanceled: {
                    singleClickRegionTimer.stop();
                    pressKind = "";
                    pressTokenIdx = -1;
                    dragExceeded = false;
                    root.isSelectingText = false;
                    root.isSelectingRegion = false;
                    root.points = [];
                    root.smoothPoints = [];
                    root.strokeOpacity = 0;
                }

                onExited: {
                    if (pressKind === "") {
                        root.hoveredTokenIndex = -1;
                    }
                }
            }

            // Rect selection overlay (fades in only during active drag)
            Loader {
                z: 14
                anchors.fill: parent
                active: root.selectionMode === CircleToSearchPanel.SelectionMode.RectCorners
                opacity: root.isSelectingRegion ? 1 : 0
                visible: opacity > 0
                Behavior on opacity {
                    NumberAnimation { duration: 110; easing.type: Easing.OutCubic }
                }
                sourceComponent: RectCornersSelectionDetails {
                    regionX: root.regionX
                    regionY: root.regionY
                    regionWidth: root.regionWidth
                    regionHeight: root.regionHeight
                    mouseX: interactionArea.mouseX
                    mouseY: interactionArea.mouseY
                    color: root.selectionBorderColor
                    overlayColor: root.overlayColor
                    showAimLines: false
                    breathingBorderOnly: false
                }
            }

            // Gentle scrim + smooth dual-layer glowing freeform CTS stroke (zero overlap whitening)
            Item {
                id: strokeOverlay
                z: 14
                anchors.fill: parent
                visible: root.selectionMode === CircleToSearchPanel.SelectionMode.Circle && root.strokeOpacity > 0.005 && root.smoothPoints.length > 1
                opacity: root.strokeOpacity

                Rectangle {
                    anchors.fill: parent
                    color: ColorUtils.transparentize("#000000", 0.84)
                    opacity: root.isSelectingRegion ? 1 : 0
                    Behavior on opacity {
                        NumberAnimation { duration: 130; easing.type: Easing.OutCubic }
                    }
                }

                // Outer halo: opaque stroke inside a lazy 1x-logical layer -> uniform alpha=0.28 with zero whitening on sharp turns
                Shape {
                    id: haloStrokeShape
                    anchors.fill: parent
                    preferredRendererType: Shape.CurveRenderer
                    antialiasing: true
                    opacity: 0.28
                    layer.enabled: strokeOverlay.visible
                    layer.smooth: true
                    layer.textureSize: Qt.size(Math.max(1, Math.round(width)), Math.max(1, Math.round(height)))

                    ShapePath {
                        strokeWidth: Config.options.regionSelector.circle.strokeWidth + 10
                        fillColor: "transparent"
                        strokeColor: Appearance.m3colors.m3primary
                        capStyle: ShapePath.RoundCap
                        joinStyle: ShapePath.RoundJoin
                        PathPolyline { path: root.smoothPoints }
                    }
                }

                // Inner crisp core: opaque native HiDPI CurveRenderer (zero offscreen layer cost)
                Shape {
                    id: coreStrokeShape
                    anchors.fill: parent
                    preferredRendererType: Shape.CurveRenderer
                    antialiasing: true

                    ShapePath {
                        strokeWidth: Math.max(3, Math.min(6, Config.options.regionSelector.circle.strokeWidth))
                        fillColor: "transparent"
                        strokeColor: Qt.lighter(Appearance.m3colors.m3primary, 1.35)
                        capStyle: ShapePath.RoundCap
                        joinStyle: ShapePath.RoundJoin
                        PathPolyline { path: root.smoothPoints }
                    }
                }
            }

            // Subtle aim lines when hovering empty space in Rect mode
            Rectangle {
                z: 13
                visible: root.showTargetRegions && Config.options.regionSelector.rect.showAimLines && interactionArea.containsMouse
                opacity: 0.16
                x: interactionArea.mouseX
                anchors { top: parent.top; bottom: parent.bottom }
                width: 1
                color: root.selectionBorderColor
            }
            Rectangle {
                z: 13
                visible: root.showTargetRegions && Config.options.regionSelector.rect.showAimLines && interactionArea.containsMouse
                opacity: 0.16
                y: interactionArea.mouseY
                anchors { left: parent.left; right: parent.right }
                height: 1
                color: root.selectionBorderColor
            }

            // Floating action pill above selected text (Copy + Search in Google)
            Item {
                id: textActionPillWrap
                z: 22
                readonly property bool shown: !root.closing && root.hasTextSelection && !root.isSelectingText && !root.translateActive && !root.isSelectingRegion
                readonly property real selLeftVp: root.selectionBounds ? root.canvasToVpX(root.selectionBounds.minX) : 0
                readonly property real selRightVp: root.selectionBounds ? root.canvasToVpX(root.selectionBounds.maxX) : 0
                readonly property real selTopVp: root.selectionBounds ? root.canvasToVpY(root.selectionBounds.minY) : 0
                readonly property real selBottomVp: root.selectionBounds ? root.canvasToVpY(root.selectionBounds.maxY) : 0
                readonly property real aboveY: selTopVp - height - 14
                implicitWidth: textActionPill.implicitWidth
                implicitHeight: textActionPill.implicitHeight
                x: Math.max(12, Math.min(viewport.width - width - 12, (selLeftVp + selRightVp) / 2 - width / 2))
                y: aboveY >= 12
                    ? aboveY
                    : Math.max(12, Math.min(viewport.height - height - (islandsCluster.bottomEdgeMargin + 80), selBottomVp + 14))
                opacity: shown ? 1 : 0
                scale: shown ? 1.0 : 0.90
                visible: opacity > 0
                transformOrigin: aboveY >= 12 ? Item.Bottom : Item.Top

                Behavior on opacity {
                    NumberAnimation {
                        duration: textActionPillWrap.shown ? 150 : 110
                        easing.type: Easing.OutCubic
                    }
                }
                Behavior on scale {
                    NumberAnimation {
                        duration: textActionPillWrap.shown ? 240 : 130
                        easing.type: Easing.BezierSpline
                        easing.bezierCurve: textActionPillWrap.shown
                            ? Appearance.animationCurves.expressiveSmoothSpatial
                            : Appearance.animationCurves.expressiveSmoothExit
                    }
                }

                StyledRectangularShadow {
                    target: textActionPill
                    radius: textActionPill.radius
                }

                Rectangle {
                    id: textActionPill
                    implicitWidth: textActionRow.implicitWidth + 12
                    implicitHeight: 40
                    radius: height / 2
                    color: Appearance.m3colors.m3surfaceContainerHigh
                    border.width: 1
                    border.color: ColorUtils.transparentize(Appearance.colors.colOutlineVariant, 0.45)

                    RowLayout {
                        id: textActionRow
                        anchors.centerIn: parent
                        spacing: 2

                        RippleButton {
                            implicitHeight: 32
                            horizontalPadding: 12
                            buttonRadius: height / 2
                            colBackground: "transparent"
                            colBackgroundHover: Appearance.colors.colLayer3Hover
                            colRipple: Appearance.colors.colLayer3Active
                            onClicked: root.copySelectedTextAndDismiss()
                            contentItem: RowLayout {
                                anchors.centerIn: parent
                                spacing: 6
                                MaterialSymbol {
                                    Layout.alignment: Qt.AlignVCenter
                                    iconSize: 18
                                    text: "content_copy"
                                    color: Appearance.colors.colOnSurface
                                }
                                StyledText {
                                    Layout.alignment: Qt.AlignVCenter
                                    text: Translation.tr("Copy text")
                                    font.pixelSize: Appearance.font.pixelSize.smaller
                                    font.weight: Font.Medium
                                    color: Appearance.colors.colOnSurface
                                }
                            }
                        }

                        Rectangle {
                            Layout.alignment: Qt.AlignVCenter
                            implicitWidth: 1
                            implicitHeight: 18
                            color: Appearance.colors.colOutlineVariant
                        }

                        RippleButton {
                            implicitHeight: 32
                            horizontalPadding: 12
                            buttonRadius: height / 2
                            colBackground: "transparent"
                            colBackgroundHover: Appearance.colors.colSecondaryContainerHover
                            colRipple: Appearance.colors.colSecondaryContainerActive
                            onClicked: root.searchSelectedTextInGoogle()
                            contentItem: RowLayout {
                                anchors.centerIn: parent
                                spacing: 6
                                MaterialSymbol {
                                    Layout.alignment: Qt.AlignVCenter
                                    iconSize: 18
                                    text: "search"
                                    color: Appearance.colors.colPrimary
                                }
                                StyledText {
                                    Layout.alignment: Qt.AlignVCenter
                                    text: Translation.tr("Search in Google")
                                    font.pixelSize: Appearance.font.pixelSize.smaller
                                    font.weight: Font.Medium
                                    color: Appearance.colors.colOnSurface
                                }
                            }
                        }
                    }
                }
            }

            // Zoom percentage badge (matches ScreenTranslatorPanel.qml)
            Rectangle {
                id: zoomBadge
                z: 20
                readonly property bool shown: !root.closing && viewport.isZoomingCursor
                x: Math.max(12, Math.min(viewport.width - width - 12, viewport.zoomBadgeX + 20))
                y: Math.max(12, Math.min(viewport.height - height - (islandsCluster.bottomEdgeMargin + 64), viewport.zoomBadgeY + 20))
                implicitWidth: zoomBadgeRow.implicitWidth + 16
                implicitHeight: 28
                radius: height / 2
                color: Appearance.m3colors.m3surfaceContainerHigh
                border.width: 1
                border.color: Appearance.colors.colOutlineVariant
                opacity: shown ? 0.95 : 0
                scale: shown ? 1.0 : 0.90
                visible: opacity > 0
                enabled: false
                transformOrigin: Item.TopLeft

                Behavior on opacity {
                    NumberAnimation {
                        duration: zoomBadge.shown ? 110 : 180
                        easing.type: Easing.OutCubic
                    }
                }
                Behavior on scale {
                    NumberAnimation {
                        duration: zoomBadge.shown ? 220 : 140
                        easing.type: Easing.BezierSpline
                        easing.bezierCurve: zoomBadge.shown
                            ? Appearance.animationCurves.expressiveSmoothSpatial
                            : Appearance.animationCurves.expressiveSmoothExit
                    }
                }

                RowLayout {
                    id: zoomBadgeRow
                    anchors.centerIn: parent
                    spacing: 4

                    MaterialSymbol {
                        Layout.alignment: Qt.AlignVCenter
                        iconSize: 16
                        text: viewport.zoomCursorDirection === "out" ? "zoom_out" : "zoom_in"
                        color: Appearance.colors.colOnSurface
                    }
                    StyledText {
                        Layout.alignment: Qt.AlignVCenter
                        text: `${Math.round(root.scale * 100)}%`
                        font.pixelSize: Appearance.font.pixelSize.smaller
                        font.weight: Font.Medium
                        color: Appearance.colors.colOnSurface
                    }
                }
            }
        }

        // Compact one-shot full-perimeter edge glow on open (bright accent + screen corner rounding)
        Item {
            id: perimeterIntroGlow
            z: 21
            anchors {
                fill: parent
                margins: root.screenFrameInset
            }
            opacity: 0
            visible: opacity > 0.005
            enabled: false

            readonly property real cornerRadius: root.screenCornerRadius
            readonly property color _baseAccent: {
                const custom = String(Config.options?.appearance?.palette?.accentColor ?? "").trim();
                return custom.length > 0 ? Qt.color(custom) : Qt.color(Appearance.m3colors.m3primary);
            }
            readonly property color brightAccentGlow: {
                const c = _baseAccent;
                if (c.hslHue < 0 || c.hslSaturation < 0.04) {
                    return Qt.hsla(0, 0, Appearance.m3colors.darkmode ? 0.92 : 0.25, 1.0);
                }
                const s = Math.min(1.0, Math.max(0.78, c.hslSaturation * 1.6));
                const l = Appearance.m3colors.darkmode
                    ? Math.max(0.60, Math.min(0.74, c.hslLightness))
                    : Math.max(0.42, Math.min(0.56, c.hslLightness));
                return Qt.hsla(c.hslHue, s, l, 1.0);
            }
            readonly property color brightAccentRim: {
                const c = brightAccentGlow;
                if (c.hslHue < 0 || c.hslSaturation < 0.04) {
                    return Qt.hsla(0, 0, Appearance.m3colors.darkmode ? 0.98 : 0.15, 1.0);
                }
                return Qt.hsla(c.hslHue, Math.min(1.0, c.hslSaturation), Appearance.m3colors.darkmode ? 0.82 : 0.45, 1.0);
            }

            // 8 concentric GPU-accelerated rounded rings following exact screen corner rounding (zero FBO VRAM)
            Rectangle { anchors.fill: parent; radius: perimeterIntroGlow.cornerRadius; color: "transparent"; border.width: 22;  border.color: ColorUtils.applyAlpha(perimeterIntroGlow.brightAccentGlow, 0.06) }
            Rectangle { anchors.fill: parent; radius: perimeterIntroGlow.cornerRadius; color: "transparent"; border.width: 18;  border.color: ColorUtils.applyAlpha(perimeterIntroGlow.brightAccentGlow, 0.08) }
            Rectangle { anchors.fill: parent; radius: perimeterIntroGlow.cornerRadius; color: "transparent"; border.width: 14;  border.color: ColorUtils.applyAlpha(perimeterIntroGlow.brightAccentGlow, 0.12) }
            Rectangle { anchors.fill: parent; radius: perimeterIntroGlow.cornerRadius; color: "transparent"; border.width: 10;  border.color: ColorUtils.applyAlpha(perimeterIntroGlow.brightAccentGlow, 0.17) }
            Rectangle { anchors.fill: parent; radius: perimeterIntroGlow.cornerRadius; color: "transparent"; border.width: 6.5; border.color: ColorUtils.applyAlpha(perimeterIntroGlow.brightAccentGlow, 0.25) }
            Rectangle { anchors.fill: parent; radius: perimeterIntroGlow.cornerRadius; color: "transparent"; border.width: 4;   border.color: ColorUtils.applyAlpha(perimeterIntroGlow.brightAccentGlow, 0.38) }
            Rectangle { anchors.fill: parent; radius: perimeterIntroGlow.cornerRadius; color: "transparent"; border.width: 2.2; border.color: ColorUtils.applyAlpha(perimeterIntroGlow.brightAccentRim, 0.65) }
            Rectangle { anchors.fill: parent; radius: perimeterIntroGlow.cornerRadius; color: "transparent"; border.width: 1.2; border.color: ColorUtils.applyAlpha(perimeterIntroGlow.brightAccentRim, 0.95) }

            SequentialAnimation {
                id: glowIntroAnim
                NumberAnimation {
                    target: perimeterIntroGlow; property: "opacity"
                    from: 0; to: 0.95; duration: Math.round(160 / root.animSpeed)
                    easing.type: Easing.OutCubic
                }
                NumberAnimation {
                    target: perimeterIntroGlow; property: "opacity"
                    from: 0.95; to: 0; duration: Math.round(360 / root.animSpeed)
                    easing.type: Easing.BezierSpline
                    easing.bezierCurve: Appearance.animationCurves.expressiveSmoothExit
                }
            }

            NumberAnimation {
                id: glowExitAnim
                target: perimeterIntroGlow
                property: "opacity"
                to: 0
                duration: Math.round(100 / root.animSpeed)
                easing.type: Easing.OutCubic
            }
        }

        // Streaming translation progress pill anchored over searchIsland (flips below when docked at top)
        Item {
            id: streamingPillWrap
            z: 24
            readonly property bool shown: root.streamingActive && !root.closing
            readonly property real searchCenterX: islandsCluster.x + searchIsland.x + searchIsland.width / 2
            readonly property real searchTopVp: islandsCluster.y + searchIsland.hitPad + islandsSlideTransform.y
            readonly property real searchBottomVp: searchTopVp + searchIslandBg.height
            x: Math.max(12, Math.min(viewport.width - width - 12, Math.round(searchCenterX - width / 2)))
            y: Math.round((searchTopVp - height - 10) * (1 - root.dockTopFactor) + (searchBottomVp + 10) * root.dockTopFactor)
            implicitWidth: streamingPill.implicitWidth
            implicitHeight: streamingPill.implicitHeight
            opacity: shown ? 1 : 0
            scale: shown ? 1.0 : 0.90
            visible: opacity > 0
            transformOrigin: root.dockedAtTop ? Item.Top : Item.Bottom

            Behavior on opacity {
                NumberAnimation {
                    duration: streamingPillWrap.shown
                        ? Appearance.animation.overlayFadeEnter.duration
                        : Appearance.animation.overlayFadeExit.duration
                    easing.type: Easing.BezierSpline
                    easing.bezierCurve: streamingPillWrap.shown
                        ? Appearance.animationCurves.standardDecel
                        : Appearance.animationCurves.expressiveSmoothExit
                }
            }
            Behavior on scale {
                NumberAnimation {
                    duration: streamingPillWrap.shown ? 240 : 140
                    easing.type: Easing.BezierSpline
                    easing.bezierCurve: streamingPillWrap.shown
                        ? Appearance.animationCurves.expressiveSmoothSpatial
                        : Appearance.animationCurves.expressiveSmoothExit
                }
            }

            StyledRectangularShadow {
                target: streamingPill
                radius: streamingPill.radius
            }

            Rectangle {
                id: streamingPill
                implicitWidth: streamingPillRow.implicitWidth + 24
                implicitHeight: 36
                radius: height / 2
                color: Appearance.m3colors.m3surfaceContainerHigh

                RowLayout {
                    id: streamingPillRow
                    anchors.centerIn: parent
                    spacing: 8

                    MaterialLoadingIndicator {
                        Layout.alignment: Qt.AlignVCenter
                        implicitSize: 22
                        loading: root.streamingActive
                        colBg: Appearance.colors.colPrimaryContainer
                        colShape: Appearance.colors.colOnPrimaryContainer
                    }
                    StyledText {
                        Layout.alignment: Qt.AlignVCenter
                        text: root.streamingTotal > 0
                            ? `${Translation.tr("Translating")} · ${root.streamingDone}/${root.streamingTotal}`
                            : Translation.tr("Translating")
                        font.pixelSize: Appearance.font.pixelSize.smaller
                        font.weight: Font.Medium
                        color: Appearance.colors.colOnSurface
                    }
                }
            }
        }

        // ============================================================
        // 5 STRICTLY CENTERED SEPARATE FLOATING ISLANDS
        // (can be thrown between bottom & top via white grabber bar)
        // ============================================================
        Row {
            id: islandsCluster
            z: 25
            enabled: !root.closing
            spacing: 10
            anchors.horizontalCenter: parent.horizontalCenter
            readonly property real dockEdgeMargin: 22
            readonly property bool horizontalBarVisible: GlobalStates.barOpen
                && !(Config.options?.bar?.vertical ?? false)
                && !(Config.options?.bar?.autoHide?.enable ?? false)
            readonly property real horizontalBarClearance: Appearance.sizes.barHeight
                + ((Config.options?.bar?.cornerStyle ?? 0) === 3 ? 5 : 0)
                + 14
            readonly property real bottomEdgeMargin: (horizontalBarVisible && (Config.options?.bar?.bottom ?? false))
                ? Math.max(dockEdgeMargin, horizontalBarClearance)
                : dockEdgeMargin
            readonly property real topEdgeMargin: (horizontalBarVisible && !(Config.options?.bar?.bottom ?? false))
                ? Math.max(dockEdgeMargin, horizontalBarClearance)
                : dockEdgeMargin
            readonly property real siblingIslandY: Math.round(
                (searchIsland.hitPad + searchIslandBg.height - 56) * (1 - root.dockTopFactor)
                + searchIsland.hitPad * root.dockTopFactor
            )
            y: Math.round(
                (viewport.height - searchIsland.height - (bottomEdgeMargin - searchIsland.hitPad)) * (1 - root.dockTopFactor)
                + (topEdgeMargin - searchIsland.hitPad) * root.dockTopFactor
            )
            transformOrigin: root.dockedAtTop ? Item.Top : Item.Bottom
            scale: (root.panelPresented || root.closing) ? 1.0 : 0.80
            opacity: root.panelPresented ? 1 : 0

            Behavior on scale {
                NumberAnimation {
                    duration: root.durEnterSpatial
                    easing.type: Easing.BezierSpline
                    easing.bezierCurve: Appearance.animationCurves.expressiveDefaultSpatial
                }
            }
            Behavior on opacity {
                NumberAnimation {
                    duration: root.closing ? Math.round(130 / root.animSpeed) : root.durFadeIn
                    easing.type: Easing.OutCubic
                }
            }

            transform: Translate {
                id: islandsSlideTransform
                readonly property real exitSlideDistance: Math.max(
                    112,
                    Math.round((root.dockedAtTop ? islandsCluster.topEdgeMargin : islandsCluster.bottomEdgeMargin) + 68)
                )
                y: root.dockDragOffsetY + (root.panelPresented
                    ? 0
                    : (root.closing
                        ? (root.dockedAtTop ? -exitSlideDistance : exitSlideDistance)
                        : (root.dockedAtTop ? -58 : 58)))
                Behavior on y {
                    enabled: !dockGrabberArea.dragging
                    NumberAnimation {
                        duration: root.closing ? root.durExitSpatial : root.durEnterSpatial
                        easing.type: Easing.BezierSpline
                        easing.bezierCurve: root.closing
                            ? Appearance.animationCurves.expressiveSmoothExit
                            : Appearance.animationCurves.expressiveDefaultSpatial
                    }
                }
            }

            // ISLAND 1: Selection mode switcher (connected SelectionGroupButton matching Popular | All)
            Toolbar {
                id: selectionIsland
                y: islandsCluster.siblingIslandY
                spacing: 0

                Row {
                    id: modeButtonsRow
                    Layout.alignment: Qt.AlignVCenter
                    spacing: 2

                    readonly property var modes: [
                        { icon: "activity_zone", name: Translation.tr("Region"), mode: CircleToSearchPanel.SelectionMode.RectCorners },
                        { icon: "gesture", name: Translation.tr("Free"), mode: CircleToSearchPanel.SelectionMode.Circle }
                    ]

                    Repeater {
                        id: modeButtonsRepeater
                        model: modeButtonsRow.modes
                        delegate: SelectionGroupButton {
                            id: modeBtn
                            required property int index
                            required property var modelData

                            baseHeight: 40
                            verticalPadding: 0
                            horizontalPadding: 14
                            leftmost: index === 0
                            rightmost: index === modeButtonsRow.modes.length - 1
                            buttonIcon: modelData.icon
                            buttonText: modelData.name
                            toggled: !root.translateActive && root.selectionMode === modelData.mode
                            opacity: root.translateActive ? (modeBtn.hovered ? 0.78 : 0.46) : 1.0
                            Behavior on opacity {
                                NumberAnimation { duration: 180; easing.type: Easing.OutCubic }
                            }
                            colBackground: root.translateActive
                                ? Appearance.m3colors.m3surfaceContainerHigh
                                : Appearance.colors.colSecondaryContainer
                            colBackgroundHover: root.translateActive
                                ? Appearance.m3colors.m3surfaceContainerHighest
                                : Appearance.colors.colSecondaryContainerHover
                            colBackgroundActive: root.translateActive
                                ? Appearance.m3colors.m3surfaceContainerHighest
                                : Appearance.colors.colSecondaryContainerActive
                            colText: root.translateActive
                                ? Appearance.colors.colSubtext
                                : (modeBtn.showToggled ? Appearance.colors.colOnPrimary : Appearance.colors.colOnSecondaryContainer)
                            onClicked: {
                                root.translateActive = false;
                                root.selectionMode = modelData.mode;
                            }
                        }
                    }
                }
            }

            // ISLAND 2: Search drawer with thin white grabber nested inside input & single-image preview tray
            Item {
                id: searchIsland
                y: 0
                readonly property real hitPad: 8
                readonly property bool showAttachmentTray: root.customImageAttachment !== null || (root.screenShotIncluded && searchInput.text.length > 0)
                readonly property real barWidth: Math.min(275, Math.max(205, Math.round(root.screenWidth * 0.172)))
                implicitWidth: barWidth
                width: barWidth
                implicitHeight: searchIslandBg.height + hitPad * 2
                height: searchIslandBg.height + hitPad * 2

                transform: Translate {
                    id: rejectShakeTransform
                    x: 0
                }

                StyledRectangularShadow {
                    target: searchIslandBg
                    radius: 26
                }

                Rectangle {
                    id: searchIslandBg
                    readonly property real pillHeight: 56
                    readonly property real topGrabClearance: 16
                    readonly property real attachmentHeight: 86
                    readonly property real collapsedHeight: pillHeight
                    readonly property real expandedHeight: topGrabClearance + attachmentHeight + pillHeight
                    readonly property color trayColor: Appearance.m3colors.darkmode
                        ? ColorUtils.mix(Appearance.m3colors.m3surfaceContainerLowest, Appearance.m3colors.m3surfaceContainerLow, 0.55)
                        : ColorUtils.mix(Appearance.m3colors.m3surfaceContainerHigh, Appearance.m3colors.m3surfaceContainerHighest, 0.5)

                    x: 0
                    y: searchIsland.hitPad
                    width: parent.width
                    height: searchIsland.showAttachmentTray ? expandedHeight : collapsedHeight
                    radius: searchIsland.showAttachmentTray ? 24 : 28
                    topLeftRadius: (!root.dockedAtTop && searchIsland.showAttachmentTray) ? 24 : 28
                    topRightRadius: (!root.dockedAtTop && searchIsland.showAttachmentTray) ? 24 : 28
                    bottomLeftRadius: (root.dockedAtTop && searchIsland.showAttachmentTray) ? 24 : 28
                    bottomRightRadius: (root.dockedAtTop && searchIsland.showAttachmentTray) ? 24 : 28
                    color: trayColor
                    border.width: 0

                    Behavior on height {
                        NumberAnimation {
                            duration: searchIsland.showAttachmentTray
                                ? root.durMorphSpatial
                                : Math.round(200 / root.animSpeed)
                            easing.type: Easing.BezierSpline
                            easing.bezierCurve: searchIsland.showAttachmentTray
                                ? Appearance.animationCurves.expressiveDefaultSpatial
                                : Appearance.animationCurves.expressiveSmoothExit
                        }
                    }
                    Behavior on topLeftRadius {
                        NumberAnimation {
                            duration: 220
                            easing.type: Easing.BezierSpline
                            easing.bezierCurve: searchIsland.showAttachmentTray
                                ? Appearance.animationCurves.expressiveSmoothSpatial
                                : Appearance.animationCurves.expressiveSmoothExit
                        }
                    }
                    Behavior on topRightRadius {
                        NumberAnimation {
                            duration: 220
                            easing.type: Easing.BezierSpline
                            easing.bezierCurve: searchIsland.showAttachmentTray
                                ? Appearance.animationCurves.expressiveSmoothSpatial
                                : Appearance.animationCurves.expressiveSmoothExit
                        }
                    }
                    Behavior on bottomLeftRadius {
                        NumberAnimation {
                            duration: 220
                            easing.type: Easing.BezierSpline
                            easing.bezierCurve: searchIsland.showAttachmentTray
                                ? Appearance.animationCurves.expressiveSmoothSpatial
                                : Appearance.animationCurves.expressiveSmoothExit
                        }
                    }
                    Behavior on bottomRightRadius {
                        NumberAnimation {
                            duration: 220
                            easing.type: Easing.BezierSpline
                            easing.bezierCurve: searchIsland.showAttachmentTray
                                ? Appearance.animationCurves.expressiveSmoothSpatial
                                : Appearance.animationCurves.expressiveSmoothExit
                        }
                    }

                    MouseArea {
                        z: 1
                        anchors.fill: parent
                        acceptedButtons: Qt.AllButtons
                        hoverEnabled: true
                        onClicked: mouse => mouse.accepted = true
                        onWheel: wheel => wheel.accepted = true
                    }

                    // Single-image preview tray inside the darker cap (flips below pill when docked at top)
                    Item {
                        id: attachmentSlot
                        z: 2
                        anchors {
                            left: parent.left
                            right: parent.right
                        }
                        y: Math.round(searchIslandBg.topGrabClearance * (1 - root.dockTopFactor) + searchIslandBg.pillHeight * root.dockTopFactor)
                        height: Math.max(0, searchIslandBg.height - searchIslandBg.pillHeight - searchIslandBg.topGrabClearance)
                        clip: true
                        opacity: searchIsland.showAttachmentTray ? 1 : 0
                        visible: height > 1 || opacity > 0.01

                        readonly property string _currentAttachmentPath: root.activeImageAttachment ? root.activeImageAttachment.path : ""
                        property string _displayedPreviewPath: ""
                        on_CurrentAttachmentPathChanged: {
                            if (_currentAttachmentPath.length > 0) {
                                _displayedPreviewPath = _currentAttachmentPath;
                            }
                        }
                        onVisibleChanged: {
                            if (!visible && _currentAttachmentPath.length === 0) {
                                _displayedPreviewPath = "";
                            }
                        }

                        Behavior on opacity {
                            NumberAnimation {
                                duration: searchIsland.showAttachmentTray ? 180 : 120
                                easing.type: Easing.OutCubic
                            }
                        }

                        Item {
                            id: previewCardWrap
                            anchors {
                                left: parent.left
                                leftMargin: 10
                            }
                            y: root.dockedAtTop ? 5 : Math.max(0, attachmentSlot.height - height - 5)
                            width: 116
                            height: 76
                            transformOrigin: root.dockedAtTop ? Item.Top : Item.Bottom
                            scale: searchIsland.showAttachmentTray ? 1.0 : 0.86
                            property real rejectNudgeScale: 1.0

                            Behavior on scale {
                                NumberAnimation {
                                    duration: searchIsland.showAttachmentTray
                                        ? root.durMorphSpatial
                                        : Math.round(180 / root.animSpeed)
                                    easing.type: Easing.BezierSpline
                                    easing.bezierCurve: searchIsland.showAttachmentTray
                                        ? Appearance.animationCurves.expressiveDefaultSpatial
                                        : Appearance.animationCurves.expressiveSmoothExit
                                }
                            }

                            transform: [
                                Translate {
                                    y: searchIsland.showAttachmentTray ? 0 : (root.dockedAtTop ? -8 : 8)
                                    Behavior on y {
                                        NumberAnimation {
                                            duration: searchIsland.showAttachmentTray
                                                ? root.durMorphSpatial
                                                : Math.round(180 / root.animSpeed)
                                            easing.type: Easing.BezierSpline
                                            easing.bezierCurve: searchIsland.showAttachmentTray
                                                ? Appearance.animationCurves.expressiveDefaultSpatial
                                                : Appearance.animationCurves.expressiveSmoothExit
                                        }
                                    }
                                },
                                Scale {
                                    origin.x: previewCardWrap.width / 2
                                    origin.y: previewCardWrap.height / 2
                                    xScale: previewCardWrap.rejectNudgeScale
                                    yScale: previewCardWrap.rejectNudgeScale
                                }
                            ]

                            ClippingRectangle {
                                anchors.fill: parent
                                radius: 14
                                color: Appearance.m3colors.m3surfaceContainerHighest

                                Image {
                                    anchors.fill: parent
                                    source: (attachmentSlot._displayedPreviewPath.length > 0 && attachmentSlot.visible)
                                        ? Qt.resolvedUrl("file://" + attachmentSlot._displayedPreviewPath)
                                        : ""
                                    sourceSize: Qt.size(280, 180)
                                    fillMode: Image.PreserveAspectCrop
                                    asynchronous: true
                                    cache: false
                                }
                            }

                            Rectangle {
                                anchors.fill: parent
                                radius: 14
                                color: "transparent"
                                border.width: root.rejectErrorActive ? 2 : 1
                                border.color: root.rejectErrorActive
                                    ? Appearance.colors.colError
                                    : ColorUtils.transparentize("#ffffff", 0.78)
                                Behavior on border.color {
                                    animation: Appearance.animation.elementMoveFast.colorAnimation.createObject(this)
                                }
                            }

                            // Geometrically centered X remove button (top-right of preview card)
                            CircleIconButton {
                                anchors {
                                    top: parent.top
                                    right: parent.right
                                    topMargin: 5
                                    rightMargin: 5
                                }
                                width: 22
                                height: 22
                                implicitWidth: 22
                                implicitHeight: 22
                                buttonRadius: 11
                                iconName: "close"
                                iconSize: 13
                                colIcon: "#ffffff"
                                colBackground: ColorUtils.transparentize("#000000", 0.38)
                                colBackgroundHover: ColorUtils.transparentize("#000000", 0.18)
                                colRipple: ColorUtils.transparentize("#ffffff", 0.75)
                                onClicked: {
                                    root.removeActiveAttachment();
                                    searchInput.forceActiveFocus();
                                }
                                StyledToolTip {
                                    z: 9999
                                    text: root.customImageAttachment !== null
                                        ? Translation.tr("Remove attachment")
                                        : Translation.tr("Remove screenshot")
                                }
                            }
                        }
                    }

                    // Lighter 56px inner search pill (bottom of tray when docked bottom, top when docked top)
                    Rectangle {
                        id: searchPillInner
                        z: 3
                        anchors {
                            left: parent.left
                            right: parent.right
                        }
                        y: Math.round((searchIslandBg.height - searchIslandBg.pillHeight) * (1 - root.dockTopFactor))
                        height: searchIslandBg.pillHeight
                        radius: height / 2
                        color: Appearance.m3colors.m3surfaceContainer
                        border.width: root.rejectErrorActive ? 2.0 : 1.5
                        border.color: root.rejectErrorActive
                            ? Appearance.colors.colError
                            : (searchInput.activeFocus ? Appearance.colors.colPrimary : "transparent")

                        Behavior on border.color {
                            animation: Appearance.animation.elementMoveFast.colorAnimation.createObject(this)
                        }

                        RowLayout {
                            id: searchInputRow
                            anchors {
                                fill: parent
                                leftMargin: 23
                                rightMargin: 8
                            }
                            spacing: 6

                            TextField {
                                id: searchInput
                                Layout.fillWidth: true
                                Layout.fillHeight: true
                                verticalAlignment: TextInput.AlignVCenter
                                padding: 0
                                leftPadding: 0
                                rightPadding: 0
                                topPadding: 0
                                bottomPadding: 0
                                background: null
                                placeholderText: Translation.tr("Search in Google")
                                placeholderTextColor: Appearance.colors.colSubtext
                                color: Appearance.colors.colOnLayer1
                                font {
                                    family: Appearance.font.family.main
                                    pixelSize: Appearance.font.pixelSize.small
                                    hintingPreference: Font.PreferFullHinting
                                    variableAxes: Appearance.font.variableAxes.main
                                }
                                renderType: Text.NativeRendering
                                selectedTextColor: Appearance.colors.colOnSecondaryContainer
                                selectionColor: Appearance.colors.colSecondaryContainer
                                ContextMenu.menu: StyledTextEditMenu { editor: searchInput }
                                Keys.onPressed: event => {
                                    if ((event.modifiers & Qt.ControlModifier) && event.key === Qt.Key_V) {
                                        event.accepted = true;
                                        root.handleSmartClipboardPaste();
                                        return;
                                    }
                                }
                                onTextChanged: {
                                    if (text.length === 0 && root.customImageAttachment === null) {
                                        root.attachScreenshotToQuery = true;
                                    }
                                }
                                onAccepted: root.submitScreenQuery(searchInput.text)

                                MouseArea {
                                    anchors.fill: parent
                                    z: 10
                                    acceptedButtons: Qt.LeftButton
                                    onPressed: mouse => {
                                        mouse.accepted = false;
                                        if (TouchOsk.wasRecentTouch(700)) {
                                            TouchOsk.requestFromTouch();
                                        }
                                    }
                                }
                            }

                            Item {
                                id: reattachBtnWrap
                                Layout.alignment: Qt.AlignVCenter
                                readonly property bool shown: root.screenshotReady && root.customImageAttachment === null && !root.attachScreenshotToQuery && searchInput.text.length > 0
                                clip: true
                                implicitWidth: shown ? 30 : 0
                                implicitHeight: 30
                                opacity: shown ? 1 : 0
                                visible: implicitWidth > 0.5

                                Behavior on implicitWidth {
                                    NumberAnimation {
                                        duration: 200
                                        easing.type: Easing.BezierSpline
                                        easing.bezierCurve: reattachBtnWrap.shown
                                            ? Appearance.animationCurves.expressiveSmoothSpatial
                                            : Appearance.animationCurves.expressiveSmoothExit
                                    }
                                }
                                Behavior on opacity {
                                    NumberAnimation { duration: 140; easing.type: Easing.OutCubic }
                                }

                                CircleIconButton {
                                    id: reattachShotBtn
                                    anchors.right: parent.right
                                    anchors.verticalCenter: parent.verticalCenter
                                    width: 30
                                    height: 30
                                    implicitWidth: 30
                                    implicitHeight: 30
                                    buttonRadius: 15
                                    iconName: "add_photo_alternate"
                                    iconSize: 18
                                    colBackground: "transparent"
                                    colBackgroundHover: Appearance.colors.colLayer2Hover
                                    colRipple: Appearance.colors.colLayer2Active
                                    onClicked: {
                                        root.attachScreenshotToQuery = true;
                                        searchInput.forceActiveFocus();
                                    }
                                    StyledToolTip {
                                        z: 9999
                                        text: Translation.tr("Attach screenshot")
                                    }
                                }
                            }

                            Item {
                                id: clearBtnWrap
                                Layout.alignment: Qt.AlignVCenter
                                readonly property bool shown: searchInput.text.length > 0
                                clip: true
                                implicitWidth: shown ? 30 : 0
                                implicitHeight: 30
                                opacity: shown ? 1 : 0
                                visible: implicitWidth > 0.5

                                Behavior on implicitWidth {
                                    NumberAnimation {
                                        duration: 200
                                        easing.type: Easing.BezierSpline
                                        easing.bezierCurve: clearBtnWrap.shown
                                            ? Appearance.animationCurves.expressiveSmoothSpatial
                                            : Appearance.animationCurves.expressiveSmoothExit
                                    }
                                }
                                Behavior on opacity {
                                    NumberAnimation { duration: 140; easing.type: Easing.OutCubic }
                                }

                                CircleIconButton {
                                    id: clearQueryBtn
                                    anchors.right: parent.right
                                    anchors.verticalCenter: parent.verticalCenter
                                    width: 30
                                    height: 30
                                    implicitWidth: 30
                                    implicitHeight: 30
                                    buttonRadius: 15
                                    iconName: "close"
                                    iconSize: 16
                                    colBackground: "transparent"
                                    colBackgroundHover: Appearance.colors.colLayer2Hover
                                    colRipple: Appearance.colors.colLayer2Active
                                    onClicked: {
                                        searchInput.text = "";
                                        searchInput.forceActiveFocus();
                                    }
                                }
                            }

                            CircleIconButton {
                                id: submitQueryBtn
                                Layout.alignment: Qt.AlignVCenter
                                implicitWidth: 38
                                implicitHeight: 38
                                buttonRadius: 19
                                iconName: "search"
                                iconSize: 20
                                readonly property bool hasAction: searchInput.text.trim().length > 0 || root.activeImageAttachment !== null
                                colIcon: hasAction ? Appearance.colors.colOnPrimaryContainer : Appearance.colors.colOnSurfaceVariant
                                colBackground: hasAction ? Appearance.colors.colPrimaryContainer : "transparent"
                                colBackgroundHover: hasAction ? Appearance.colors.colPrimaryContainerHover : Appearance.colors.colLayer2Hover
                                colRipple: hasAction ? Appearance.colors.colPrimaryContainerActive : Appearance.colors.colLayer2Active
                                onClicked: root.submitScreenQuery(searchInput.text)
                                StyledToolTip {
                                    z: 9999
                                    text: root.activeImageAttachment !== null
                                        ? Translation.tr("Search with Google Lens")
                                        : Translation.tr("Search in Google")
                                }
                            }
                        }
                    }
                }

                // Wide enlarged hitbox strictly inside searchIsland (mirrors top <-> bottom symmetrically)
                MouseArea {
                    id: dockGrabberArea
                    z: 10
                    anchors.horizontalCenter: parent.horizontalCenter
                    y: Math.round(root.dockTopFactor * (searchIsland.height - height))
                    width: Math.max(120, parent.width - 96)
                    height: 22
                    hoverEnabled: true
                    preventStealing: true
                    cursorShape: dragging ? Qt.ClosedHandCursor : Qt.OpenHandCursor

                    property bool dragging: false
                    property real startScreenY: 0
                    property real lastOffset: 0

                    onPressed: mouse => {
                        dragging = true;
                        startScreenY = mapToItem(viewport, mouse.x, mouse.y).y;
                        lastOffset = 0;
                        root.dockDragOffsetY = 0;
                    }
                    onPositionChanged: mouse => {
                        if (!dragging) return;
                        const curY = mapToItem(viewport, mouse.x, mouse.y).y;
                        const dy = curY - startScreenY;
                        lastOffset = dy;
                        if (!root.dockedAtTop) {
                            root.dockDragOffsetY = dy < 0
                                ? Math.max(-160, dy * 0.62)
                                : Math.min(10, dy * 0.2);
                        } else {
                            root.dockDragOffsetY = dy > 0
                                ? Math.min(160, dy * 0.62)
                                : Math.max(-10, dy * 0.2);
                        }
                    }
                    onReleased: mouse => {
                        const dy = lastOffset;
                        dragging = false;
                        root.dockDragOffsetY = 0;
                        if (Math.abs(dy) < 6) {
                            root.dockedAtTop = !root.dockedAtTop;
                        } else if (!root.dockedAtTop && dy < -36) {
                            root.dockedAtTop = true;
                        } else if (root.dockedAtTop && dy > 36) {
                            root.dockedAtTop = false;
                        }
                    }
                    onCanceled: {
                        dragging = false;
                        root.dockDragOffsetY = 0;
                    }

                    Rectangle {
                        id: dockGrabberPill
                        anchors.horizontalCenter: parent.horizontalCenter
                        y: Math.round(
                            (searchIsland.hitPad + 5) * (1 - root.dockTopFactor)
                            + (dockGrabberArea.height - searchIsland.hitPad - 5 - height) * root.dockTopFactor
                        )
                        width: (dockGrabberArea.containsMouse || dockGrabberArea.dragging) ? 44 : 34
                        height: 3
                        radius: 1.5
                        color: Appearance.m3colors.darkmode
                            ? ((dockGrabberArea.containsMouse || dockGrabberArea.dragging) ? "#FFFFFFFF" : "#D0FFFFFF")
                            : ((dockGrabberArea.containsMouse || dockGrabberArea.dragging)
                                ? Appearance.colors.colOnSurface
                                : ColorUtils.transparentize(Appearance.colors.colOnSurface, 0.35))

                        Behavior on width {
                            NumberAnimation {
                                duration: 200
                                easing.type: Easing.BezierSpline
                                easing.bezierCurve: Appearance.animationCurves.expressiveSmoothSpatial
                            }
                        }
                        Behavior on color {
                            animation: Appearance.animation.elementMoveFast.colorAnimation.createObject(this)
                        }
                    }
                }
            }

            // ISLANDS 3 & 4: Separate Music & Translate islands grouped slightly closer together
            Row {
                id: utilityPair
                y: islandsCluster.siblingIslandY
                spacing: 5

                // ISLAND 3: Separate Music Recognition island
                Toolbar {
                    id: musicIsland
                    y: 0
                    spacing: 0

                    // Music recognition button (reusing SongRec & MaterialShape pattern from SearchBar.qml)
                    IconToolbarButton {
                        id: songRecButton
                        Layout.alignment: Qt.AlignVCenter
                        implicitWidth: 40
                        implicitHeight: 40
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
                        toggled: SongRec.running
                        onClicked: SongRec.toggleRunning()
                        altAction: () => SongRec.toggleMonitorSource()
                        text: SongRec.running
                            ? "music_cast"
                            : (SongRec.monitorSource === SongRec.MonitorSource.Monitor ? "music_note" : "mic")
                        colText: toggled ? Appearance.colors.colOnPrimary : Appearance.colors.colOnSurfaceVariant

                        StyledToolTip {
                            z: 9999
                            text: Translation.tr("Recognize music | Right-click to toggle source")
                        }

                        background: MaterialShape {
                            RotationAnimation on rotation {
                                running: songRecButton.toggled
                                duration: 12000
                                easing.type: Easing.Linear
                                loops: Animation.Infinite
                                from: 0
                                to: 360
                            }
                            shape: {
                                if (songRecButton.down) {
                                    return songRecButton.toggled ? MaterialShape.Shape.Circle : MaterialShape.Shape.Square;
                                } else {
                                    return songRecButton.toggled ? MaterialShape.Shape.SoftBurst : MaterialShape.Shape.Circle;
                                }
                            }
                            color: {
                                if (songRecButton.toggled) {
                                    return songRecButton.hovered ? Appearance.colors.colPrimaryHover : Appearance.colors.colPrimary;
                                } else {
                                    return songRecButton.hovered ? Appearance.colors.colLayer1Hover : "transparent";
                                }
                            }
                            Behavior on color {
                                animation: Appearance.animation.elementMoveFast.colorAnimation.createObject(this)
                            }
                        }
                    }
                }

                // ISLAND 4: Separate Translate toggle island (fixed width, zero shift)
                Toolbar {
                    id: translateIsland
                    y: 0
                    spacing: 0

                    CircleIconButton {
                        id: translateToggleBtn
                        Layout.alignment: Qt.AlignVCenter
                        implicitWidth: 40
                        implicitHeight: 40
                        buttonRadius: 20
                        iconName: "translate"
                        iconSize: 21
                        toggled: root.translateActive
                        colIcon: toggled ? Appearance.colors.colOnSecondaryContainer : Appearance.colors.colOnSurfaceVariant
                        colBackgroundToggled: Appearance.colors.colSecondaryContainer
                        colBackgroundToggledHover: Appearance.colors.colSecondaryContainerHover
                        colRippleToggled: Appearance.colors.colSecondaryContainerActive
                        onClicked: root.toggleTranslator()
                        StyledToolTip {
                            z: 9999
                            text: Translation.tr("Translate screen")
                        }
                    }
                }
            }

            // ISLAND 5: Square paired Close FAB matching Screenshot / Screen Translator
            ToolbarPairedFab {
                id: closeIsland
                y: islandsCluster.siblingIslandY + Math.round((56 - height) / 2)
                iconText: "close"
                onClicked: root.requestDismiss()
                StyledToolTip {
                    z: 9999
                    text: Translation.tr("Close")
                }
            }
        }

        // Floating language selector pill anchored to translateIsland (never shifts islandsCluster)
        Item {
            id: langBarWrap
            z: 26
            readonly property bool shown: root.translateActive && !root.closing
            readonly property real translateCenterX: islandsCluster.x + utilityPair.x + translateIsland.x + translateIsland.width / 2
            readonly property real translateTopVp: islandsCluster.y + utilityPair.y + translateIsland.y + islandsSlideTransform.y
            readonly property real translateBottomVp: translateTopVp + translateIsland.height
            implicitWidth: langBarBg.implicitWidth
            implicitHeight: langBarBg.implicitHeight
            x: Math.max(12, Math.min(viewport.width - width - 12, Math.round(translateCenterX - width / 2)))
            y: Math.round((translateTopVp - height - 8) * (1 - root.dockTopFactor) + (translateBottomVp + 8) * root.dockTopFactor)
            opacity: shown ? 1 : 0
            scale: shown ? 1.0 : 0.88
            visible: opacity > 0.005
            enabled: shown
            transformOrigin: root.dockedAtTop ? Item.Top : Item.Bottom

            Behavior on opacity {
                NumberAnimation {
                    duration: langBarWrap.shown ? 160 : 120
                    easing.type: Easing.OutCubic
                }
            }
            Behavior on scale {
                NumberAnimation {
                    duration: langBarWrap.shown ? 240 : 140
                    easing.type: Easing.BezierSpline
                    easing.bezierCurve: langBarWrap.shown
                        ? Appearance.animationCurves.expressiveDropExpand
                        : Appearance.animationCurves.expressiveSmoothExit
                }
            }

            transform: Translate {
                y: langBarWrap.shown ? 0 : (root.dockedAtTop ? -8 : 8)
                Behavior on y {
                    NumberAnimation {
                        duration: langBarWrap.shown ? 240 : 140
                        easing.type: Easing.BezierSpline
                        easing.bezierCurve: langBarWrap.shown
                            ? Appearance.animationCurves.expressiveDropExpand
                            : Appearance.animationCurves.expressiveSmoothExit
                    }
                }
            }

            StyledRectangularShadow {
                target: langBarBg
                radius: langBarBg.radius
            }

            Rectangle {
                id: langBarBg
                implicitWidth: langBarRow.implicitWidth + 12
                implicitHeight: 40
                radius: height / 2
                color: Appearance.m3colors.m3surfaceContainerHigh
                border.width: 1
                border.color: ColorUtils.transparentize(Appearance.colors.colOutlineVariant, 0.45)

                MouseArea {
                    anchors.fill: parent
                    acceptedButtons: Qt.AllButtons
                    hoverEnabled: true
                    onClicked: mouse => mouse.accepted = true
                    onWheel: wheel => wheel.accepted = true
                }

                RowLayout {
                    id: langBarRow
                    anchors.centerIn: parent
                    spacing: 4

                    ToolbarButton {
                        id: langButton
                        Layout.alignment: Qt.AlignVCenter
                        horizontalPadding: 10
                        implicitWidth: langBtnRow.implicitWidth + 20
                        implicitHeight: 34
                        colBackground: langPopup.isOpen ? Appearance.colors.colSecondaryContainer : "transparent"
                        colBackgroundHover: Appearance.colors.colLayer1Hover
                        onClicked: {
                            if (langPopup.isOpen) langPopup.close();
                            else langPopup.open();
                        }

                        contentItem: RowLayout {
                            id: langBtnRow
                            anchors.centerIn: parent
                            spacing: 4

                            StyledText {
                                Layout.alignment: Qt.AlignVCenter
                                text: root.targetLanguageName
                                font.pixelSize: Appearance.font.pixelSize.small
                                font.weight: Font.Medium
                                color: langPopup.isOpen ? Appearance.colors.colOnSecondaryContainer : Appearance.colors.colOnSurfaceVariant
                            }
                            MaterialSymbol {
                                Layout.alignment: Qt.AlignVCenter
                                iconSize: 18
                                text: langPopup.isOpen
                                    ? (root.dockedAtTop ? "keyboard_arrow_up" : "keyboard_arrow_down")
                                    : (root.dockedAtTop ? "keyboard_arrow_down" : "keyboard_arrow_up")
                                color: langPopup.isOpen ? Appearance.colors.colOnSecondaryContainer : Appearance.colors.colOnSurfaceVariant
                            }
                        }

                        StyledToolTip {
                            z: 9999
                            text: Translation.tr("Target language")
                        }
                    }

                    Loader {
                        active: !root.withoutApi
                        visible: active
                        Layout.alignment: Qt.AlignVCenter
                        Layout.preferredHeight: 34
                        sourceComponent: RowLayout {
                            spacing: 4

                            CircleIconButton {
                                id: keyToggleBtn
                                Layout.alignment: Qt.AlignVCenter
                                implicitWidth: 34
                                implicitHeight: 34
                                buttonRadius: 17
                                iconName: "key"
                                iconSize: 18
                                colIcon: toggled ? Appearance.colors.colOnSecondaryContainer : Appearance.colors.colOnSurfaceVariant
                                colBackgroundToggled: Appearance.colors.colSecondaryContainer
                                colBackgroundToggledHover: Appearance.colors.colSecondaryContainerHover
                                colRippleToggled: Appearance.colors.colSecondaryContainerActive
                                onClicked: {
                                    toggled = !toggled;
                                    if (toggled) keyInput.forceActiveFocus();
                                }
                                StyledToolTip {
                                    z: 9999
                                    text: Translation.tr("Key input")
                                }
                            }

                            Item {
                                Layout.alignment: Qt.AlignVCenter
                                clip: true
                                readonly property real maxKeyW: Math.max(120, Math.min(220, root.screenWidth - searchIsland.width - selectionIsland.width - 330))
                                implicitWidth: keyToggleBtn.toggled ? keyRow.implicitWidth : 0
                                implicitHeight: 34
                                visible: implicitWidth > 0.5
                                Behavior on implicitWidth {
                                    NumberAnimation {
                                        duration: 320
                                        easing.type: Easing.BezierSpline
                                        easing.bezierCurve: Appearance.animationCurves.expressiveDefaultSpatial
                                    }
                                }

                                RowLayout {
                                    id: keyRow
                                    anchors.left: parent.left
                                    anchors.verticalCenter: parent.verticalCenter
                                    spacing: 4
                                    ToolbarTextField {
                                        id: keyInput
                                        implicitWidth: parent.parent.maxKeyW
                                        placeholderText: Translation.tr("Paste service account key JSON here")
                                        inputMethodHints: Qt.ImhSensitiveData
                                        onAccepted: submit()

                                        function submit() {
                                            const success = GoogleCloud.setKeyJson(text);
                                            if (!success) {
                                                invalidJsonAnimation.restart();
                                            } else {
                                                text = "";
                                                keyToggleBtn.toggled = false;
                                            }
                                        }

                                        ErrorShakeAnimation {
                                            id: invalidJsonAnimation
                                            target: keyInput
                                        }
                                    }
                                    CircleIconButton {
                                        implicitWidth: 32
                                        implicitHeight: 32
                                        buttonRadius: 16
                                        iconName: "check"
                                        iconSize: 16
                                        toggled: keyInput.text.length > 0
                                        colIcon: toggled ? Appearance.colors.colOnSecondaryContainer : Appearance.colors.colOnSurfaceVariant
                                        colBackgroundToggled: Appearance.colors.colSecondaryContainer
                                        colBackgroundToggledHover: Appearance.colors.colSecondaryContainerHover
                                        colRippleToggled: Appearance.colors.colSecondaryContainerActive
                                        onClicked: keyInput.submit()
                                        StyledToolTip {
                                            z: 9999
                                            text: Translation.tr("Confirm")
                                        }
                                    }
                                }
                            }
                        }
                    }
                }

                // Target language popup (parented to langBarBg, flips down when docked at top)
                Popup {
                    id: langPopup
                    property bool isOpen: false
                    parent: langBarBg
                    x: Math.round(Math.max(12 - langBarWrap.x, Math.min(viewport.width - 12 - width - langBarWrap.x, (langBarBg.width - width) / 2)))
                    y: root.dockedAtTop ? (langBarBg.height + 8) : (-height - 8)
                    width: 220
                    height: Math.min(langListView.contentHeight + topPadding + bottomPadding, 320)
                    padding: 8
                    closePolicy: Popup.CloseOnEscape | Popup.CloseOnPressOutsideParent
                    transformOrigin: root.dockedAtTop ? Item.Top : Item.Bottom
                    onAboutToShow: isOpen = true
                    onAboutToHide: isOpen = false
                    onClosed: {
                        isOpen = false;
                        if (!root.closing) {
                            rootFocusScope.forceActiveFocus();
                        }
                    }

                    enter: Transition {
                        ParallelAnimation {
                            NumberAnimation {
                                property: "opacity"
                                from: 0
                                to: 1
                                duration: 160
                                easing.type: Easing.OutCubic
                            }
                            NumberAnimation {
                                property: "scale"
                                from: 0.92
                                to: 1.0
                                duration: 220
                                easing.type: Easing.BezierSpline
                                easing.bezierCurve: Appearance.animationCurves.expressiveDropExpand
                            }
                        }
                    }

                    exit: Transition {
                        ParallelAnimation {
                            NumberAnimation {
                                property: "opacity"
                                to: 0
                                duration: 140
                                easing.type: Easing.BezierSpline
                                easing.bezierCurve: Appearance.animationCurves.expressiveSmoothExit
                            }
                            NumberAnimation {
                                property: "scale"
                                to: 0.94
                                duration: 140
                                easing.type: Easing.BezierSpline
                                easing.bezierCurve: Appearance.animationCurves.expressiveSmoothExit
                            }
                        }
                    }

                    background: Item {
                        StyledRectangularShadow {
                            target: langPopupBg
                        }
                        Rectangle {
                            id: langPopupBg
                            anchors.fill: parent
                            radius: Appearance.rounding.normal
                            color: Appearance.m3colors.m3surfaceContainerHigh
                        }
                    }

                    contentItem: StyledListView {
                        id: langListView
                        clip: true
                        implicitHeight: contentHeight
                        spacing: 2
                        model: langPopup.visible ? root.targetLanguages : null
                        delegate: RippleButton {
                            id: langDelegate
                            required property var modelData
                            readonly property bool selected: modelData.code === root.targetLanguage
                            width: ListView.view ? ListView.view.width : 204
                            implicitHeight: 38
                            buttonRadius: selected ? (height / 2) : Appearance.rounding.small
                            colBackground: selected ? Appearance.colors.colSecondaryContainer : "transparent"
                            colBackgroundHover: selected ? Appearance.colors.colSecondaryContainerHover : Appearance.colors.colLayer3Hover
                            colRipple: selected ? Appearance.colors.colSecondaryContainerActive : Appearance.colors.colLayer3Active
                            onClicked: {
                                root.targetLanguage = modelData.code;
                                langPopup.close();
                            }
                            contentItem: RowLayout {
                                anchors.fill: parent
                                anchors.leftMargin: 12
                                anchors.rightMargin: 12
                                spacing: 8

                                StyledText {
                                    Layout.fillWidth: true
                                    Layout.alignment: Qt.AlignVCenter
                                    text: langDelegate.modelData.name
                                    elide: Text.ElideRight
                                    font.pixelSize: Appearance.font.pixelSize.small
                                    font.weight: langDelegate.selected ? Font.Medium : Font.Normal
                                    color: langDelegate.selected ? Appearance.colors.colOnSecondaryContainer : Appearance.colors.colOnLayer3
                                }
                                MaterialSymbol {
                                    Layout.alignment: Qt.AlignVCenter
                                    visible: langDelegate.selected
                                    text: "check"
                                    iconSize: 18
                                    color: Appearance.colors.colOnSecondaryContainer
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}
