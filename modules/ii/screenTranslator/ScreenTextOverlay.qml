pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Effects
import Qt5Compat.GraphicalEffects
import Quickshell
import Quickshell.Io

import qs
import qs.modules.common
import qs.modules.common.functions
import qs.modules.common.models.gCloud
import qs.modules.common.utils
import qs.modules.common.widgets
import qs.services

Item {
    id: root

    property double scaleFactor: 1
    property color overlayColor: "#BB000000"
    property color textColor: "white"
    required property string screenshotPath
    property string ocrCachePath: ""
    property string targetLanguage: "ru"
    property real screenWidth: 0
    property real screenHeight: 0

    readonly property bool withoutApi: Config.options?.regionSelector?.screenTranslator?.withoutApi ?? true
    readonly property string wikiLink: "https://ii.clsty.link/en/ii-qs/02usage/#setting-it-up" // TODO: write a page for this
    readonly property string textColorDetectionScriptPath: Quickshell.shellPath("scripts/images/text-color-venv.sh")
    readonly property string screenTranslateScriptPath: FileUtils.trimFileProtocol(Quickshell.shellPath("scripts/images/screen-translate-venv.sh"))

    property bool ocrLoading: true
    property bool translating: false
    property int translatedCount: 0
    property int pendingTotal: 0
    readonly property bool loading: root.ocrLoading || root.translating
    property string freeStage: "ocr"
    property bool hasOcrCache: false
    property bool initialized: false
    property var visionParagraphs: []
    property list<string> translationKeys: []
    property var translation: ({})

    function translate(s: string): string {
        return translation[s] ?? s;
    }

    property bool error: false
    property string errorMessage: ""
    function showError() {
        error = true;
        ocrLoading = false;
        translating = false;
    }

    function startFreeTranslation(useCache = false) {
        const canUseCache = Boolean(useCache && root.hasOcrCache && root.ocrCachePath.length > 0);
        if (freeTranslateProc.running) {
            freeTranslateProc.pendingRestart = true;
            freeTranslateProc.pendingUseCache = canUseCache;
            freeTranslateProc.running = false;
            return;
        }
        root.error = false;
        root.errorMessage = "";
        root.translatedCount = 0;
        root.pendingTotal = 0;
        if (canUseCache) {
            // Keep screen visible while streaming new target-language translations
            root.ocrLoading = false;
            root.translating = true;
            root.freeStage = "translate";
            root.translation = ({});
        } else {
            root.ocrLoading = true;
            root.translating = false;
            root.freeStage = "ocr";
        }
        freeTranslateProc.pendingRestart = false;
        freeTranslateProc.gotResult = false;
        freeTranslateProc.usedCache = canUseCache;
        freeTranslateProc.lastStderr = "";
        if (canUseCache) {
            freeTranslateProc.command = [
                root.screenTranslateScriptPath,
                "--from-ocr-cache", root.ocrCachePath,
                "--target", root.targetLanguage,
                "--stream-stages"
            ];
        } else {
            const cmd = [
                root.screenTranslateScriptPath,
                "--image", FileUtils.trimFileProtocol(root.screenshotPath),
                "--lang", `auto_screen,${ScreenshotAction.ocrLanguage}`,
                "--target", root.targetLanguage,
                "--screen-width", `${Math.round(root.windowWidth)}`,
                "--screen-height", `${Math.round(root.windowHeight)}`,
                "--stream-stages"
            ];
            if (root.ocrCachePath.length > 0) {
                cmd.push("--cache-ocr", root.ocrCachePath);
            }
            freeTranslateProc.command = cmd;
        }
        freeTranslateProc.running = true;
    }

    Component.onCompleted: {
        root.initialized = true;
        if (root.withoutApi) {
            root.startFreeTranslation(false);
        }
    }

    onTargetLanguageChanged: {
        if (!root.initialized) return;
        if (root.withoutApi) {
            root.startFreeTranslation(root.hasOcrCache);
        } else if (gCloudLoader.item) {
            gCloudLoader.item.retranslate(root.targetLanguage);
        }
    }

    Rectangle {
        id: loadingOverlay
        anchors.fill: parent
        opacity: (root.ocrLoading || root.error) ? 1 : 0
        visible: opacity > 0
        Behavior on opacity {
            NumberAnimation {
                duration: (root.ocrLoading || root.error)
                    ? Appearance.animation.overlayFadeEnter.duration
                    : Appearance.animation.overlayFadeExit.duration
                easing.type: Easing.BezierSpline
                easing.bezierCurve: (root.ocrLoading || root.error)
                    ? Appearance.animationCurves.standardDecel
                    : Appearance.animationCurves.expressiveSmoothExit
            }
        }
        color: root.overlayColor

        Column {
            visible: !root.error
            anchors.centerIn: parent
            spacing: 10 * root.scaleFactor
            MaterialLoadingIndicator {
                anchors.horizontalCenter: parent.horizontalCenter
                implicitSize: 100 * root.scaleFactor
                loading: loadingOverlay.visible && root.ocrLoading && !root.error
                scale: 1 + ((1 - loadingOverlay.opacity) * 0.5) * root.scaleFactor
            }
            AnimatedStyledText {
                anchors.horizontalCenter: parent.horizontalCenter
                text: root.withoutApi
                    ? (root.freeStage === "translate" ? Translation.tr("Translating") : Translation.tr("Reading image"))
                    : (gCloudLoader.item?.statusText ?? " ")
                font.pixelSize: Appearance.font.pixelSize.small * root.scaleFactor
                animateChange: true
                color: root.textColor
            }
        }

        Column {
            visible: root.error
            anchors.centerIn: parent
            spacing: 10 * root.scaleFactor

            MaterialShapeWrappedMaterialSymbol {
                anchors.horizontalCenter: parent.horizontalCenter
                text: "exclamation"
                iconSize: 80 * root.scaleFactor
                padding: 6 * root.scaleFactor
                color: Appearance.colors.colError
                colSymbol: Appearance.colors.colOnError
                shape: MaterialShape.Shape.Sunny
            }
            StyledText {
                anchors.horizontalCenter: parent.horizontalCenter
                width: Math.min(root.windowWidth / 2, 800) * root.scaleFactor
                horizontalAlignment: Text.AlignHCenter
                textFormat: Text.MarkdownText
                wrapMode: Text.Wrap
                text: root.withoutApi
                    ? `**${Translation.tr("Screen Translator")}**\n\n${root.errorMessage}`
                    : `**${Translation.tr("Screen Translator")}**\n\n${root.errorMessage}\n\n__[${Translation.tr("See setup instructions on the wiki")}](${root.wikiLink})__`
                font.pixelSize: Appearance.font.pixelSize.small * root.scaleFactor
                color: root.textColor
                onLinkActivated: (link) => {
                    Qt.openUrlExternally(link)
                    GlobalStates.screenTranslatorOpen = false
                }

                PointingHandLinkHover {}
            }
        }
    }

    function handleError(msg) {
        if (msg?.length > 0) root.errorMessage = msg;
        else root.errorMessage = root.withoutApi
            ? Translation.tr("Translation failed. Check your internet connection.")
            : Translation.tr("Set your Google Cloud service account key");
        root.showError();
    }

    Process {
        id: freeTranslateProc
        property bool gotResult: false
        property bool usedCache: false
        property bool pendingRestart: false
        property bool pendingUseCache: false
        property string lastStderr: ""
        stdout: SplitParser {
            onRead: line => {
                if (freeTranslateProc.pendingRestart) return;
                if (line.startsWith("STAGE:")) {
                    const st = line.slice(6).trim();
                    root.freeStage = st;
                    if (st === "ocr") root.ocrLoading = true;
                    else if (st === "translate") root.translating = true;
                } else if (line.startsWith("OCR_DONE:")) {
                    try {
                        const data = JSON.parse(line.slice(9));
                        const paras = Array.isArray(data?.paragraphs) ? data.paragraphs : [];
                        const pending = Number(data?.pending ?? 0);
                        const map = {};
                        for (let i = 0; i < paras.length; i++) {
                            const p = paras[i];
                            map[p.text] = p.translatedText ?? p.text;
                        }
                        if (!freeTranslateProc.usedCache && root.ocrCachePath.length > 0) {
                            root.hasOcrCache = true;
                        }
                        freeTranslateProc.gotResult = true;
                        root.translation = map;
                        if (!freeTranslateProc.usedCache || root.visionParagraphs.length === 0) {
                            root.visionParagraphs = paras;
                        }
                        root.pendingTotal = pending;
                        root.translatedCount = 0;
                        root.ocrLoading = false;
                        root.translating = pending > 0;
                    } catch (e) {
                        freeTranslateProc.gotResult = false;
                        root.handleError(Translation.tr("Translation failed. Check your internet connection."));
                    }
                } else if (line.startsWith("PATCH:")) {
                    try {
                        const data = JSON.parse(line.slice(6));
                        const delta = data?.translations;
                        if (delta && typeof delta === "object") {
                            root.translation = Object.assign({}, root.translation, delta);
                        }
                        if (data?.total !== undefined) root.pendingTotal = Number(data.total);
                        if (data?.done !== undefined) root.translatedCount = Number(data.done);
                    } catch (e) {
                        // Ignore malformed partial chunk
                    }
                } else if (line.startsWith("DONE:")) {
                    freeTranslateProc.gotResult = true;
                    root.ocrLoading = false;
                    root.translating = false;
                } else if (line.startsWith("RESULT:")) {
                    try {
                        const data = JSON.parse(line.slice(7));
                        const paras = Array.isArray(data?.paragraphs) ? data.paragraphs : [];
                        const map = {};
                        for (let i = 0; i < paras.length; i++) {
                            const p = paras[i];
                            map[p.text] = p.translatedText ?? p.text;
                        }
                        freeTranslateProc.gotResult = true;
                        if (!freeTranslateProc.usedCache && root.ocrCachePath.length > 0) {
                            root.hasOcrCache = true;
                        }
                        root.translation = map;
                        root.visionParagraphs = paras;
                        root.ocrLoading = false;
                        root.translating = false;
                    } catch (e) {
                        freeTranslateProc.gotResult = false;
                        root.handleError(Translation.tr("Translation failed. Check your internet connection."));
                    }
                }
            }
        }
        stderr: StdioCollector {
            onStreamFinished: {
                freeTranslateProc.lastStderr = text.trim();
            }
        }
        onExited: (exitCode, exitStatus) => {
            if (freeTranslateProc.pendingRestart) {
                const useCache = freeTranslateProc.pendingUseCache;
                freeTranslateProc.pendingRestart = false;
                root.startFreeTranslation(useCache);
                return;
            }
            if (!freeTranslateProc.gotResult && !root.error) {
                const msg = exitCode === 3
                    ? Translation.tr("Translation service limit reached. Try again later.")
                    : exitCode === 2
                        ? Translation.tr("Translation failed. Check your internet connection.")
                        : (freeTranslateProc.lastStderr || Translation.tr("Translation failed. Check your internet connection."));
                root.handleError(msg);
            }
        }
    }

    Loader {
        id: gCloudLoader
        active: !root.withoutApi
        sourceComponent: Item {
            id: gCloudItem
            readonly property string statusText: {
                if (cloudVision.state == GCloudApi.State.Preparing)
                    return Translation.tr("Uploading image");
                else if (cloudVision.state == GCloudApi.State.Processing)
                    return Translation.tr("Reading image");
                else if (cloudVision.state == GCloudApi.State.Error)
                    return Translation.tr("Error");
                else if (cloudTrans.state == GCloudApi.State.Preparing)
                    return Translation.tr("Getting ready to translate");
                else if (cloudTrans.state == GCloudApi.State.Processing)
                    return Translation.tr("Translating");
                else
                    return " ";
            }

            function start() {
                if (GoogleCloud.tokenReady && GoogleCloud.tokenError) {
                    root.showError();
                }
                cloudVision.annotateImage(root.screenshotPath);
            }

            function reattemptAsNeeded() {
                if (root.visionParagraphs.length === 0 && GoogleCloud.tokenReady && !GoogleCloud.tokenError) {
                    root.error = false;
                    cloudVision.annotateImage(root.screenshotPath);
                }
            }

            function retranslate(targetLang: string) {
                if (root.translationKeys.length === 0) return;
                root.error = false;
                root.translating = true;
                cloudTrans.targetLanguage = targetLang;
                cloudTrans.translateStrings(root.translationKeys);
            }

            Component.onCompleted: gCloudItem.start()

            Connections {
                target: GoogleCloud
                function onTokenReadyChanged() {
                    gCloudItem.reattemptAsNeeded();
                }
            }

            GCloudVisionResult {
                id: gcr
            }

            GCloudVision {
                id: cloudVision
                onError: (msg) => {
                    root.handleError(msg);
                }
                onFinished: {
                    gcr.initializeWithData(outputData);
                    root.visionParagraphs = gcr.coherentParagraphs;
                    root.translationKeys = gcr.coherentParagraphs.map(p => p.text);
                    cloudTrans.targetLanguage = root.targetLanguage;
                    cloudTrans.translateStrings(root.translationKeys);
                }
            }

            GCloudTranslate {
                id: cloudTrans
                onError: (msg) => {
                    root.handleError(msg);
                }
                onFinished: {
                    var values = outputData.translations.map(translation => translation.translatedText);
                    const keys = root.translationKeys;
                    const map = {};
                    for (var i = 0; i < keys.length; i++) {
                        map[keys[i]] = values[i];
                    }
                    root.translation = map;
                    root.ocrLoading = false;
                    root.translating = false;
                }
            }
        }
    }

    property real windowWidth: root.screenWidth > 0 ? root.screenWidth : QsWindow.window.screen.width
    property real windowHeight: root.screenHeight > 0 ? root.screenHeight : QsWindow.window.screen.height

    StyledImage {
        id: screenshotImage
        z: 1
        asynchronous: false
        width: root.windowWidth
        height: root.windowHeight
        sourceSize: Qt.size(root.windowWidth, root.windowHeight)
        source: Qt.resolvedUrl(root.screenshotPath)
        visible: false
    }

    Item {
        id: blurMaskItem
        z: 2
        width: root.windowWidth
        height: root.windowHeight
        layer.enabled: true
        visible: false
        Repeater {
            model: root.ocrLoading ? [] : root.visionParagraphs
            delegate: VisionBoundingBoxRect {
                readonly property string text: modelData.text
                readonly property string translatedText: root.translate(text)
                visible: translatedText.length > 0 && translatedText != text
                scaleFactor: 1
            }
        }
    }

    // I no longer need these but they were a fucking pain in the ass to figure out so they're staying
    // GaussianBlur {
    //     id: blurredImage
    //     z: 3
    //     width: root.windowWidth
    //     height: root.windowHeight
    //     transformOrigin: Item.TopLeft
    //     scale: root.scaleFactor
    //     source: screenshotImage
    //     radius: 10
    //     samples: radius * 2 + 1
    //     visible: false
    // }
    // MultiEffect {
    //     id: blurredImage
    //     z: 3
    //     source: screenshotImage
    //     width: root.windowWidth
    //     height: root.windowHeight
    //     transformOrigin: Item.TopLeft
    //     scale: root.scaleFactor

    //     blurEnabled: true
    //     blur: 1
    //     blurMax: 64
    //     visible: false
    // }

    MaskMultiEffect {
        z: 4
        implicitWidth: parent.width
        implicitHeight: parent.height
        width: parent.width
        height: parent.height

        // Mask
        source: screenshotImage
        maskSource: blurMaskItem

        // Blur
        blurEnabled: true
        blur: 1
        blurMax: 50
        blurMultiplier: root.scaleFactor
        autoPaddingEnabled: false
    }

    Item {
        id: textItems
        z: 999
        Repeater {
            model: root.ocrLoading ? [] : root.visionParagraphs
            // An entry looks like this:
            delegate: TextItem {}
        }
    }

    component VisionBoundingBoxRect: Rectangle {
        required property var modelData
        property real scaleFactor: root.scaleFactor
        property list<var> boundingVertices: modelData.boundingBox.vertices
        property real unscaledX: boundingVertices[0].x
        property real unscaledY: boundingVertices[0].y
        property real unscaledWidth: boundingVertices[1].x - boundingVertices[0].x
        property real unscaledHeight: boundingVertices[3].y - boundingVertices[0].y
        x: unscaledX * scaleFactor
        y: unscaledY * scaleFactor
        width: unscaledWidth * scaleFactor
        height: unscaledHeight * scaleFactor
        radius: 4
    }

    component TextItem: VisionBoundingBoxRect {
        id: ti
        // {"boundingPoly": {"vertices": [{"x": 536,"y": 236},{"x": 583,"y": 236},{"x": 583,"y": 262},{"x": 536,"y": 262}]},"description": "宮坂"}
        readonly property string text: modelData.text
        readonly property string translatedText: root.translate(text)
        readonly property bool hasTranslation: translatedText.length > 0 && translatedText !== text
        readonly property bool hasPrecomputedColors: Boolean(modelData.backgroundColor && modelData.textColor)
        opacity: ti.hasTranslation ? 1 : 0
        scale: ti.hasTranslation ? 1.0 : 0.93
        visible: opacity > 0
        clip: true
        transformOrigin: Item.Center

        Behavior on opacity {
            NumberAnimation {
                duration: Appearance.animation.overlayFadeEnter.duration
                easing.type: Easing.OutCubic
            }
        }
        Behavior on scale {
            NumberAnimation {
                duration: Appearance.animation.elementMoveSmall.duration
                easing.type: Easing.BezierSpline
                easing.bezierCurve: Appearance.animationCurves.expressiveFastSpatial
            }
        }

        color: ti.hasPrecomputedColors
            ? ColorUtils.transparentize(ti.modelData.backgroundColor, 0.12)
            : ColorUtils.transparentize(Appearance.colors.colSecondaryContainer, 0.4)
        Behavior on color {
            animation: Appearance.animation.elementMoveFast.colorAnimation.createObject(this)
        }

        Loader {
            active: ti.hasTranslation && !ti.hasPrecomputedColors
            sourceComponent: MultiTurnProcess {
                Component.onCompleted: {
                    runSequence([ //
                        [ //
                            "bash", "-c", //
                            `magick ${StringUtils.shellSingleQuoteEscape(root.screenshotPath)} +repage -crop ${StringUtils.shellSingleQuoteEscape(ti.unscaledWidth)}x${StringUtils.shellSingleQuoteEscape(ti.unscaledHeight)}+${StringUtils.shellSingleQuoteEscape(ti.unscaledX)}+${StringUtils.shellSingleQuoteEscape(ti.unscaledY)} png:- | ${root.textColorDetectionScriptPath}`
                        ],
                        (out => {
                            var colorData = JSON.parse(out);
                            ti.color = ColorUtils.transparentize(colorData.background, 0.4);
                            tiText.color = colorData.text;
                        })
                    ]);
                }
            }
        }

        SqueezedAnnotationStyledText {
            id: tiText
            width: parent.width
            height: parent.height
            boxWidth: ti.unscaledWidth
            boxHeight: ti.unscaledHeight
            text: ti.hasTranslation ? ti.translatedText : ""
            scaleFactor: root.scaleFactor
            allowRotation: !(ti.modelData.horizontal ?? false)
            color: ti.hasPrecomputedColors ? ti.modelData.textColor : "white"

            Behavior on color {
                animation: Appearance.animation.elementMoveFast.colorAnimation.createObject(this)
            }
        }
    }
}
