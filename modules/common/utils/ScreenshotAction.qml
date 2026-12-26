pragma ComponentBehavior: Bound
pragma Singleton
import qs.modules.common
import qs.modules.common.utils
import qs.modules.common.functions
import qs.modules.common.widgets
import qs.services
import QtQuick
import QtQuick.Controls
import Qt.labs.synchronizer
import Quickshell
import Quickshell.Io

Singleton {
    id: root

    enum Action {
        Copy,
        Edit,
        Search,
        CharRecognition,
        QrCode,
        Record,
        RecordWithSound
    }

    property string imageSearchEngineBaseUrl: Config.options.search.imageSearch.imageSearchEngineBaseUrl
    property string fileUploadApiEndpoint: "https://uguu.se/upload"
    readonly property string lensSearchScriptPath: FileUtils.trimFileProtocol(`${Directories.scriptPath}/images/lens-search.sh`)
    readonly property string ocrScriptPath: FileUtils.trimFileProtocol(`${Directories.scriptPath}/images/ocr-venv.sh`)
    readonly property var ocrFamilyModelFiles: ({
        "en":       "en_PP-OCRv5_rec_mobile.onnx",
        "eslav":    "eslav_PP-OCRv5_rec_mobile.onnx",
        "cyrillic": "cyrillic_PP-OCRv5_rec_mobile.onnx",
        "v6":       "PP-OCRv6_rec_small.onnx",
        "ko":       "korean_PP-OCRv5_rec_mobile.onnx",
        "el":       "el_PP-OCRv5_rec_mobile.onnx",
        "ar":       "arabic_PP-OCRv5_rec_mobile.onnx",
        "hi":       "devanagari_PP-OCRv5_rec_mobile.onnx",
        "th":       "th_PP-OCRv5_rec_mobile.onnx"
    })
    property var installedOcrModels: ({})
    property bool ocrModelsChecked: false
    property int ocrModelsRevision: 0

    Process {
        id: scanOcrModelsProcess
        command: [
            "bash", "-c",
            "venv=\"${ILLOGICAL_IMPULSE_VIRTUAL_ENV/#\\~/$HOME}\"; [ -d \"$venv\" ] || venv=\"$HOME/.local/state/quickshell/.venv\"; for f in \"$venv\"/lib/python*/site-packages/rapidocr/models/*.onnx; do [ -s \"$f\" ] && basename \"$f\"; done"
        ]
        running: false

        stdout: StdioCollector {
            onStreamFinished: {
                const map = {};
                const lines = text.split("\n");
                for (let i = 0; i < lines.length; i++) {
                    const name = lines[i].trim();
                    if (name.length > 0) map[name] = true;
                }
                root.installedOcrModels = map;
                root.ocrModelsChecked = true;
                root.ocrModelsRevision++;
            }
        }
    }

    function refreshInstalledOcrModels() {
        if (!scanOcrModelsProcess.running) {
            scanOcrModelsProcess.running = true;
        }
    }

    function isOcrLanguageDownloaded(langOrId) {
        const entry = typeof langOrId === "string" ? root.ocrLanguageById(langOrId) : langOrId;
        if (!entry) return true;
        if (!root.ocrModelsChecked) return !entry.onDemand;
        const modelFile = root.ocrFamilyModelFiles[entry.family];
        if (!modelFile) return !entry.onDemand;
        return Boolean(root.installedOcrModels[modelFile]);
    }

    Component.onCompleted: root.refreshInstalledOcrModels()
    readonly property var ocrLanguageCatalog: [
        // Cyrillic
        { id: "ru",       name: Translation.tr("Russian"),        glyph: "Я",  code: "RU",  category: "cyrillic", popular: true,  shape: MaterialShape.Shape.Cookie4Sided, family: "eslav",    onDemand: false },
        { id: "uk",       name: Translation.tr("Ukrainian"),      glyph: "Ї",  code: "UK",  category: "cyrillic", popular: true,  shape: MaterialShape.Shape.Cookie4Sided, family: "eslav",    onDemand: false },
        { id: "be",       name: Translation.tr("Belarusian"),     glyph: "Ў",  code: "BE",  category: "cyrillic", popular: false, shape: MaterialShape.Shape.Cookie4Sided, family: "eslav",    onDemand: false },
        { id: "cyrillic", name: Translation.tr("Other Cyrillic"), glyph: "Б+", code: "CYR", category: "cyrillic", popular: false, shape: MaterialShape.Shape.Cookie6Sided, family: "cyrillic", onDemand: true  },
        // European (Latin)
        { id: "en",       name: Translation.tr("English"),        glyph: "A",  code: "EN",  category: "european", popular: true,  shape: MaterialShape.Shape.Clover4Leaf,  family: "en",       onDemand: false },
        { id: "de",       name: Translation.tr("German"),         glyph: "Ä",  code: "DE",  category: "european", popular: true,  shape: MaterialShape.Shape.PuffyDiamond, family: "v6",       onDemand: false },
        { id: "fr",       name: Translation.tr("French"),         glyph: "É",  code: "FR",  category: "european", popular: true,  shape: MaterialShape.Shape.PuffyDiamond, family: "v6",       onDemand: false },
        { id: "es",       name: Translation.tr("Spanish"),        glyph: "Ñ",  code: "ES",  category: "european", popular: true,  shape: MaterialShape.Shape.PuffyDiamond, family: "v6",       onDemand: false },
        { id: "it",       name: Translation.tr("Italian"),        glyph: "Ò",  code: "IT",  category: "european", popular: false, shape: MaterialShape.Shape.PuffyDiamond, family: "v6",       onDemand: false },
        { id: "pt",       name: Translation.tr("Portuguese"),     glyph: "Ã",  code: "PT",  category: "european", popular: false, shape: MaterialShape.Shape.PuffyDiamond, family: "v6",       onDemand: false },
        { id: "pl",       name: Translation.tr("Polish"),         glyph: "Ł",  code: "PL",  category: "european", popular: true,  shape: MaterialShape.Shape.PuffyDiamond, family: "v6",       onDemand: false },
        { id: "tr",       name: Translation.tr("Turkish"),        glyph: "Ğ",  code: "TR",  category: "european", popular: false, shape: MaterialShape.Shape.PuffyDiamond, family: "v6",       onDemand: false },
        { id: "cs",       name: Translation.tr("Czech & Slovak"), glyph: "Č",  code: "CS",  category: "european", popular: false, shape: MaterialShape.Shape.PuffyDiamond, family: "v6",       onDemand: false },
        { id: "latin",    name: Translation.tr("Other European"), glyph: "Æ+", code: "EU",  category: "european", popular: false, shape: MaterialShape.Shape.SoftBurst,    family: "v6",       onDemand: false },
        // Asia & World
        { id: "zh",       name: Translation.tr("Chinese"),        glyph: "中", code: "ZH",  category: "asian",    popular: true,  shape: MaterialShape.Shape.Flower,       family: "v6",       onDemand: false },
        { id: "ja",       name: Translation.tr("Japanese"),       glyph: "あ", code: "JA",  category: "asian",    popular: true,  shape: MaterialShape.Shape.Flower,       family: "v6",       onDemand: false },
        { id: "ko",       name: Translation.tr("Korean"),         glyph: "한", code: "KO",  category: "asian",    popular: true,  shape: MaterialShape.Shape.Gem,          family: "ko",       onDemand: true  },
        { id: "el",       name: Translation.tr("Greek"),          glyph: "Ω",  code: "EL",  category: "asian",    popular: false, shape: MaterialShape.Shape.Sunny,        family: "el",       onDemand: true  },
        { id: "ar",       name: Translation.tr("Arabic"),         glyph: "ع",  code: "AR",  category: "asian",    popular: false, shape: MaterialShape.Shape.Arch,         family: "ar",       onDemand: true  },
        { id: "hi",       name: Translation.tr("Hindi"),          glyph: "अ",  code: "HI",  category: "asian",    popular: false, shape: MaterialShape.Shape.SoftBurst,    family: "hi",       onDemand: true  },
        { id: "th",       name: Translation.tr("Thai"),           glyph: "ก",  code: "TH",  category: "asian",    popular: false, shape: MaterialShape.Shape.ClamShell,    family: "th",       onDemand: true  }
    ]
    readonly property bool ocrAutoDetect: Config.options?.regionSelector?.ocr?.autoDetect ?? false
    readonly property bool ocrUseInterfaceLanguage: (Config.options?.regionSelector?.ocr?.useInterfaceLanguage ?? true) && !root.ocrAutoDetect
    readonly property var ocrSelectedLanguages: root.ocrUseInterfaceLanguage
        ? root.ocrLanguagesForUiLanguage(Translation.languageCode)
        : root.sanitizeOcrLanguages(Config.options?.regionSelector?.ocr?.languages)
    readonly property string ocrLanguage: root.serializeOcrSpec(root.ocrAutoDetect, root.ocrSelectedLanguages)

    function ocrLanguagesForUiLanguage(localeCode) {
        const code = String(localeCode ?? Translation.languageCode ?? "en_US").trim();
        const prefix = code.split(/[_.@-]/)[0].toLowerCase();
        if (!prefix || prefix === "en" || prefix === "c" || prefix === "posix") {
            return ["en"];
        }
        if (root.ocrLanguageById(prefix) !== null) {
            return [prefix];
        }
        if (prefix === "sk") return ["cs"];
        const cyrillicFallbacks = ["bg", "sr", "mk", "kk", "ky", "mn", "tg", "uz"];
        if (cyrillicFallbacks.includes(prefix)) return ["cyrillic"];
        const latinFallbacks = ["vi", "id", "nl", "sv", "no", "nb", "nn", "da", "fi", "ro", "hu", "hr", "sl", "lt", "lv", "et", "ca", "gl", "eu"];
        if (latinFallbacks.includes(prefix)) return ["latin"];
        return ["en"];
    }

    function ocrLanguageById(id) {
        for (let i = 0; i < root.ocrLanguageCatalog.length; i++) {
            if (root.ocrLanguageCatalog[i].id === id) return root.ocrLanguageCatalog[i];
        }
        return null;
    }

    function sanitizeOcrLanguages(list) {
        const raw = Array.from(list ?? []);
        const seen = {};
        const out = [];
        for (let i = 0; i < raw.length; i++) {
            const id = String(raw[i] ?? "").trim().toLowerCase();
            if (!id || seen[id]) continue;
            if (root.ocrLanguageById(id) !== null) {
                seen[id] = true;
                out.push(id);
            }
        }
        return out.length > 0 ? out : ["ru", "en"];
    }

    function serializeOcrSpec(autoDetect, languages) {
        if (autoDetect) return "auto";
        return root.sanitizeOcrLanguages(languages).join(",");
    }

    function analyzeOcrSelection(autoDetect, languages) {
        void root.ocrModelsRevision;
        if (autoDetect) {
            return { spec: "auto", modelCount: 2, needsDownload: false };
        }
        const langs = root.sanitizeOcrLanguages(languages);
        const v6Ids = ["de", "fr", "es", "it", "pt", "pl", "tr", "cs", "latin", "zh", "ja"];
        const dedicatedIds = ["ko", "el", "ar", "hi", "th"];
        const hasCyrillic = langs.some(id => id === "ru" || id === "uk" || id === "be" || id === "cyrillic");
        const hasV6 = langs.some(id => v6Ids.includes(id));
        let modelCount = (hasCyrillic ? 1 : 0) + (hasV6 ? 1 : 0);
        for (let i = 0; i < dedicatedIds.length; i++) {
            if (langs.includes(dedicatedIds[i])) modelCount++;
        }
        if (modelCount === 0) modelCount = 1; // pure English (en_PP-OCRv5_rec_mobile)
        const needsDownload = langs.some(id => !root.isOcrLanguageDownloaded(id));
        return {
            spec: langs.join(","),
            modelCount: modelCount,
            needsDownload: needsDownload
        };
    }

    function prewarmOcr(langOverride = "") {
        const lang = langOverride !== "" ? langOverride : root.ocrLanguage;
        Quickshell.execDetached([root.ocrScriptPath, "--prewarm", "--lang", lang]);
    }

    function syncOcrIfRunning(langOverride = "") {
        const lang = langOverride !== "" ? langOverride : root.ocrLanguage;
        Quickshell.execDetached([root.ocrScriptPath, "--sync", "--lang", lang]);
    }

    function getCommand(x, y, width, height, screenshotPath, action, saveDir = "", systemAudio = false, microphone = false) {
        // Set command for action
        const rx = Math.round(x);
        const ry = Math.round(y);
        const rw = Math.round(width);
        const rh = Math.round(height);
        const escapedScreenshotPath = StringUtils.shellSingleQuoteEscape(screenshotPath);
        const cropBase = `magick '${escapedScreenshotPath}' `
            + `-crop ${rw}x${rh}+${rx}+${ry} +repage`
        const cropToStdout = `${cropBase} PNG:-`
        const cropInPlace = `${cropBase} '${escapedScreenshotPath}'`
        const cleanup = `rm -f '${escapedScreenshotPath}'`
        const slurpRegion = `${rx},${ry} ${rw}x${rh}`
        const uploadAndGetUrl = (filePath) => {
            return `curl -sS -m 15 -F files[]=@'${StringUtils.shellSingleQuoteEscape(filePath)}' '${StringUtils.shellSingleQuoteEscape(root.fileUploadApiEndpoint)}' | jq -r '.files[0].url // empty'`
        }
        const audioFlags = (systemAudio ? " --sound" : "") + (microphone ? " --mic" : "")
        const annotationCommand = `${Config.options.regionSelector.annotation.useSatty ? "satty" : "swappy"} -f -`;
        switch (action) {
            case ScreenshotAction.Action.Copy:
                if (saveDir === "") {
                    // not saving the screenshot, just copy to clipboard
                    return ["bash", "-c", `${cropToStdout} | wl-copy --type image/png && ${cleanup}`]
                    break;
                }
                return [
                    "bash", "-c",
                    `mkdir -p '${StringUtils.shellSingleQuoteEscape(saveDir)}' && \
                    saveFileName="screenshot-$(date '+%Y-%m-%d_%H.%M.%S').png" && \
                    savePath="${saveDir}/$saveFileName" && \
                    ${cropToStdout} | tee >(wl-copy --type image/png) > "$savePath" && \
                    ${cleanup}`
                ]

                break;
            case ScreenshotAction.Action.Edit:
                return ["bash", "-c", `${cropToStdout} | ${annotationCommand} && ${cleanup}`]
                break;
            case ScreenshotAction.Action.Search:
                if (root.imageSearchEngineBaseUrl === "" || root.imageSearchEngineBaseUrl.includes("lens.google.")) {
                    const lensScript = StringUtils.shellSingleQuoteEscape(root.lensSearchScriptPath);
                    return [
                        "bash", "-c",
                        `'${lensScript}' '${escapedScreenshotPath}' '${rw}x${rh}+${rx}+${ry}' || notify-send -a "Google Lens" "Image search failed" "Could not prepare screenshot for Google Lens"; ${cleanup}`
                    ];
                }
                {
                    const baseUrl = StringUtils.shellSingleQuoteEscape(root.imageSearchEngineBaseUrl);
                    return [
                        "bash", "-c",
                        `${cropInPlace} && uploadedUrl=$(${uploadAndGetUrl(screenshotPath)}) && case "$uploadedUrl" in http://*|https://*) xdg-open '${baseUrl}'"$uploadedUrl" ;; *) notify-send -a "Screen Snip" "Image search failed" "Upload endpoint did not return a valid URL" ;; esac; ${cleanup}`
                    ];
                }
                break;
            case ScreenshotAction.Action.CharRecognition:
                {
                    const ocrScript = StringUtils.shellSingleQuoteEscape(root.ocrScriptPath);
                    const escapedLang = StringUtils.shellSingleQuoteEscape(root.ocrLanguage);
                    return [
                        "bash", "-c",
                        `{ if ocrText=$('${ocrScript}' --image '${escapedScreenshotPath}' --crop '${rx},${ry},${rw},${rh}' --lang '${escapedLang}'); then `
                        + `if [ -n "$ocrText" ]; then printf '%s' "$ocrText" | wl-copy && preview=$(printf '%s' "$ocrText" | tr '\\n' ' ' | cut -c1-120) && notify-send -a "Screen Snip" "Text copied" "$preview"; `
                        + `else notify-send -a "Screen Snip" "No text found" "Try selecting a clearer text area"; fi; `
                        + `else notify-send -a "Screen Snip" "OCR failed" "Could not recognize text in selection"; fi; }; ${cleanup}`
                    ];
                }
                break;
            case ScreenshotAction.Action.QrCode:
                // NOTE: zxing-cpp handles 1px/module and inverted codes that zbar misses
                return ["bash", "-c", `${cropInPlace} && { if ! command -v ZXingReader >/dev/null; then notify-send -a "Screen Snip" "QR scan unavailable" "Install the zxing-cpp package"; else qrText=$(ZXingReader -single -bytes '${StringUtils.shellSingleQuoteEscape(screenshotPath)}' 2>/dev/null); if [ -n "$qrText" ]; then printf '%s' "$qrText" | wl-copy && notify-send -a "Screen Snip" "QR code copied" "$qrText"; else notify-send -a "Screen Snip" "No QR code found" "Try a larger or sharper selection"; fi; fi; }; ${cleanup}`]
                break;
            case ScreenshotAction.Action.Record:
                return ["bash", "-c", `${Directories.recordScriptPath} --region '${slurpRegion}'${audioFlags}`]
                break;
            case ScreenshotAction.Action.RecordWithSound:
                return ["bash", "-c", `${Directories.recordScriptPath} --region '${slurpRegion}' --sound${microphone ? " --mic" : ""}`]
                break;
            default:
                console.warn("[Region Selector] Unknown snip action, skipping snip.");
                return;
        }
    }
}
