pragma Singleton
pragma ComponentBehavior: Bound

import QtQuick
import Quickshell
import Quickshell.Io
import qs.modules.common
import qs.modules.common.functions
import qs.services

/*
 * Event-driven unified wallpaper cache service.
 *
 * Uses zero idle timers and an in-memory LRU map for 0 ms repeat hits:
 *  - Pre-bakes lossless 1280px PNG widget blur (and caches 12-sample live avg base)
 *    via scripts/lib/wallpaper-cache.py so FastBlurred widgets share ONE smooth
 *    decoded texture with zero per-widget FastBlur/ShaderEffectSource FBO passes.
 *  - Loads persistent thumbs/frames index.json once at startup so the Live
 *    Wallpaper picker and live wallpaper switches resolve cached paths in 0 ms
 *    with zero subprocess forks.
 *  - Exposes IPC target "wallpaperCache" (status / clear / prune).
 */
Singleton {
    id: root

    readonly property string cacheScriptPath: `${FileUtils.trimFileProtocol(Directories.scriptPath)}/lib/wallpaper-cache.py`
    readonly property string indexPath: FileUtils.trimFileProtocol(`${Directories.cache}/wallpaper_cache/index.json`)
    readonly property string wallpaperPath: FileUtils.trimFileProtocol(Wallpapers.confirmedPath || Config.options?.background?.wallpaperPath || "")
    readonly property string thumbnailPath: FileUtils.trimFileProtocol(Wallpapers.confirmedThumbnailPath || Config.options?.background?.thumbnailPath || "")
    readonly property bool isLive: Images.isValidLiveByName(root.wallpaperPath)
    readonly property bool cacheEnabled: Config.options?.background?.cacheBlurAndColors ?? true
    readonly property bool staticAvgEnabled: Config.options?.background?.liveWallpaper?.staticBlur ?? false
    readonly property bool blurWidgetsEnabled: Config.options?.background?.widgets?.blurWidgets ?? false
    readonly property int blurRadius: Math.max(0, Math.round(Config.options?.background?.widgets?.blurRadius ?? 32))
    readonly property bool nativeLiveBlurCapable: WM.compositor === "hyprland"
        && (Config.options?.hyprland?.decoration?.blur?.enabled ?? true)

    property string widgetBlurPath: ""
    property string liveAvgBasePath: ""
    property bool blurComputing: false
    property string _activeBlurKey: ""
    property var _memBlur: ({})
    property var _memOrder: []
    property int _blurForkCount: 0
    readonly property int maxMemEntries: 32

    // Persistent 0 ms RAM maps loaded from index.json
    property var thumbMap: ({})
    property var frame0Map: ({})
    property bool _indexLoaded: false
    readonly property bool thumbsGenerating: thumbProc.running
    signal thumbnailReady(string filePath)

    readonly property bool widgetBlurReady: root.cacheEnabled
        && root.blurWidgetsEnabled
        && root.blurRadius > 0
        && root.widgetBlurPath !== ""

    readonly property bool liveAvgReady: root.isLive
        && root.staticAvgEnabled
        && root.liveAvgBasePath !== ""
        && root._activeBlurKey === root._desiredBlurKey()

    function thumbUrlFor(filePath) {
        const clean = FileUtils.trimFileProtocol(filePath ?? "");
        const p = clean ? root.thumbMap[clean] : "";
        return p ? `file://${p}` : "";
    }

    function frame0For(filePath) {
        const clean = FileUtils.trimFileProtocol(filePath ?? "");
        return (clean && root.frame0Map[clean]) ? root.frame0Map[clean] : "";
    }

    function registerFrame0(videoPath, thumbPath) {
        const vp = FileUtils.trimFileProtocol(videoPath ?? "");
        const tp = FileUtils.trimFileProtocol(thumbPath ?? "");
        if (!vp || !tp || !Images.isValidLiveByName(vp)) return;
        if (root.frame0Map[vp] === tp) return;
        const next = Object.assign({}, root.frame0Map);
        next[vp] = tp;
        root.frame0Map = next;
    }

    function ensureThumbsForDir(dir, knownPaths, force = false) {
        const cleanDir = FileUtils.trimFileProtocol(dir ?? "");
        if (!cleanDir) return;
        if (!force && Array.isArray(knownPaths) && knownPaths.length > 0 && root._indexLoaded) {
            let allPresent = true;
            for (let i = 0; i < knownPaths.length; i++) {
                if (!root.thumbMap[knownPaths[i]]) {
                    allPresent = false;
                    break;
                }
            }
            if (allPresent) return;
        }
        if (thumbProc.running) {
            if (!force) return;
            thumbProc.running = false;
        }
        if (force) {
            root.thumbMap = ({});
        }
        const args = ["python3", root.cacheScriptPath, "thumbs", "--dir", cleanDir, "--size", "480"];
        if (force) args.push("--force");
        thumbProc.command = args;
        thumbProc.running = true;
    }

    function _sourceForCurrent() {
        if (!root.wallpaperPath) return "";
        if (Images.isValidLiveByName(root.wallpaperPath)) {
            return root.staticAvgEnabled ? root.wallpaperPath : root.thumbnailPath;
        }
        return root.wallpaperPath;
    }

    function _useAvgForCurrent() {
        return Images.isValidLiveByName(root.wallpaperPath) && root.staticAvgEnabled;
    }

    function _desiredBlurKey() {
        if (!root.wallpaperPath) return "";
        const src = root._sourceForCurrent();
        if (!src) return "";
        const live = Images.isValidLiveByName(root.wallpaperPath);
        const useAvg = live && root.staticAvgEnabled;
        const skipLiveFrame0Blur = live && !useAvg && root.nativeLiveBlurCapable;
        const wantBlur = !skipLiveFrame0Blur && root.cacheEnabled && root.blurWidgetsEnabled && root.blurRadius > 0;
        if (!wantBlur && !useAvg) return "";
        const rad = wantBlur ? root.blurRadius : 0;
        return `${root.wallpaperPath}|r${rad}|a${useAvg ? 1 : 0}`;
    }

    function _touchMem(key, entry) {
        root._memBlur[key] = entry;
        const idx = root._memOrder.indexOf(key);
        if (idx >= 0) root._memOrder.splice(idx, 1);
        root._memOrder.push(key);
        while (root._memOrder.length > root.maxMemEntries) {
            const oldest = root._memOrder.shift();
            delete root._memBlur[oldest];
        }
    }

    function load() {
        if (Config.ready) {
            root.registerFrame0(root.wallpaperPath, root.thumbnailPath);
            root.ensureWidgetBlur(false);
        }
    }

    function ensureWidgetBlur(force = false) {
        if (!Config.ready) return;
        if (!force && !root._indexLoaded) return;
        const key = root._desiredBlurKey();
        if (!key) {
            if (blurProc.running) blurProc.running = false;
            root.blurComputing = false;
            const keepForLiveTransition = Images.isValidLiveByName(root.wallpaperPath)
                && !root._useAvgForCurrent()
                && root.nativeLiveBlurCapable
                && (LiveWallpaper.waitingForTransition || LiveWallpaper.dualLiveHandoffActive);
            if (!keepForLiveTransition) {
                root.widgetBlurPath = "";
            }
            root.liveAvgBasePath = "";
            root._activeBlurKey = "";
            return;
        }

        if (!force && Object.prototype.hasOwnProperty.call(root._memBlur, key)) {
            const hit = root._memBlur[key];
            root._touchMem(key, hit);
            if (blurProc.running && blurProc.targetKey !== key) {
                blurProc.running = false;
            }
            root.widgetBlurPath = hit.blurPath || "";
            root.liveAvgBasePath = hit.avgPath || "";
            root._activeBlurKey = key;
            root.blurComputing = false;
            return;
        }

        if (!force && root._activeBlurKey === key && (root.widgetBlurPath !== "" || root.liveAvgBasePath !== "")) {
            return;
        }
        if (!force && blurProc.running && blurProc.targetKey === key) {
            return;
        }
        if (!force && (LiveWallpaper.waitingForTransition || LiveWallpaper.dualLiveHandoffActive || Wallpapers.staticTransitionActive)) {
            return;
        }

        const src = root._sourceForCurrent();
        const live = Images.isValidLiveByName(root.wallpaperPath);
        const useAvg = live && root.staticAvgEnabled;
        const skipLiveFrame0Blur = live && !useAvg && root.nativeLiveBlurCapable;
        const rad = (!skipLiveFrame0Blur && root.cacheEnabled && root.blurWidgetsEnabled && root.blurRadius > 0) ? root.blurRadius : 0;

        const args = ["python3", root.cacheScriptPath, "blur", src, "--key-path", root.wallpaperPath, "--radius", String(rad)];
        if (useAvg) args.push("--avg");
        if (force) args.push("--force");

        root.blurComputing = true;
        blurProc.targetKey = key;
        blurProc.targetRad = rad;
        blurProc.command = args;
        blurProc.running = false;
        root._blurForkCount++;
        blurProc.running = true;
    }

    onWallpaperPathChanged: {
        radiusDebounce.stop();
        if (Config.ready) {
            root.registerFrame0(root.wallpaperPath, root.thumbnailPath);
            const key = root._desiredBlurKey();
            const isTransitionSpam = Images.isValidLiveByName(root.wallpaperPath)
                ? Wallpapers.liveTransitionActive
                : Wallpapers.staticTransitionActive;
            if (!isTransitionSpam && key && Object.prototype.hasOwnProperty.call(root._memBlur, key)) {
                blurDebounce.stop();
                root.ensureWidgetBlur(false);
            } else {
                blurDebounce.restart();
            }
        }
    }
    onThumbnailPathChanged: {
        if (Config.ready && root.isLive) {
            root.registerFrame0(root.wallpaperPath, root.thumbnailPath);
            if (!root.staticAvgEnabled) {
                const key = root._desiredBlurKey();
                if (key && Object.prototype.hasOwnProperty.call(root._memBlur, key)) {
                    blurDebounce.stop();
                    root.ensureWidgetBlur(false);
                } else {
                    blurDebounce.restart();
                }
            }
        }
    }
    onCacheEnabledChanged: {
        radiusDebounce.stop();
        blurDebounce.stop();
        if (!root.cacheEnabled) {
            root.widgetBlurPath = "";
        }
        if (Config.ready) root.ensureWidgetBlur(false);
    }
    onStaticAvgEnabledChanged: {
        radiusDebounce.stop();
        blurDebounce.stop();
        if (Config.ready) root.ensureWidgetBlur(false);
    }
    onBlurWidgetsEnabledChanged: {
        radiusDebounce.stop();
        blurDebounce.stop();
        if (!root.blurWidgetsEnabled) {
            root.widgetBlurPath = "";
        }
        if (Config.ready) root.ensureWidgetBlur(false);
    }
    onBlurRadiusChanged: {
        if (Config.ready) radiusDebounce.restart();
    }
    onNativeLiveBlurCapableChanged: {
        radiusDebounce.stop();
        blurDebounce.stop();
        if (Config.ready) root.ensureWidgetBlur(false);
    }

    Timer {
        id: blurDebounce
        interval: 220
        repeat: false
        onTriggered: root.ensureWidgetBlur(false)
    }

    Timer {
        id: radiusDebounce
        interval: 180
        repeat: false
        onTriggered: root.ensureWidgetBlur(false)
    }

    Connections {
        target: Config
        function onReadyChanged() {
            if (Config.ready) {
                root.registerFrame0(root.wallpaperPath, root.thumbnailPath);
                root.ensureWidgetBlur(false);
            }
        }
    }

    Connections {
        target: LiveWallpaper
        function onWaitingForTransitionChanged() {
            if (!LiveWallpaper.waitingForTransition && !LiveWallpaper.dualLiveHandoffActive && Config.ready) {
                root.ensureWidgetBlur(false);
            }
        }
        function onDualLiveHandoffActiveChanged() {
            if (!LiveWallpaper.waitingForTransition && !LiveWallpaper.dualLiveHandoffActive && Config.ready) {
                root.ensureWidgetBlur(false);
            }
        }
    }

    Connections {
        target: Wallpapers
        function onStaticTransitionActiveChanged() {
            if (!Wallpapers.staticTransitionActive && Config.ready) {
                root.ensureWidgetBlur(false);
            }
        }
        function onLiveTransitionActiveChanged() {
            if (!Wallpapers.liveTransitionActive && Config.ready) {
                root.ensureWidgetBlur(false);
            }
        }
    }

    FileView {
        id: indexFileView
        path: Qt.resolvedUrl(root.indexPath)
        printErrors: false
        onLoaded: {
            try {
                const raw = indexFileView.text().trim();
                if (raw.length > 0) {
                    const parsed = JSON.parse(raw);
                    if (parsed && typeof parsed === "object") {
                        if (parsed.thumbs && typeof parsed.thumbs === "object") {
                            root.thumbMap = parsed.thumbs;
                        }
                        if (parsed.frames && typeof parsed.frames === "object") {
                            const merged = Object.assign({}, parsed.frames, root.frame0Map);
                            root.frame0Map = merged;
                        }
                        if (parsed.blur && typeof parsed.blur === "object") {
                            for (const k in parsed.blur) {
                                if (!Object.prototype.hasOwnProperty.call(parsed.blur, k)) continue;
                                const entry = parsed.blur[k];
                                if (entry && typeof entry === "object") {
                                    root._touchMem(k, {
                                        blurPath: entry.blurPath || "",
                                        avgPath: entry.avgPath || ""
                                    });
                                }
                            }
                        }
                    }
                }
            } catch (e) {}
            root._indexLoaded = true;
            if (Config.ready) {
                root.ensureWidgetBlur(false);
            }
        }
        onLoadFailed: {
            root._indexLoaded = true;
            if (Config.ready) {
                root.ensureWidgetBlur(false);
            }
        }
    }

    Process {
        id: thumbProc
        stdout: SplitParser {
            onRead: line => {
                const parts = line.split("\t");
                if (parts.length >= 3 && parts[0] === "READY") {
                    const src = parts[1].trim();
                    const out = parts[2].trim();
                    if (src && out) {
                        const next = Object.assign({}, root.thumbMap);
                        next[src] = out;
                        root.thumbMap = next;
                        root.thumbnailReady(src);
                    }
                }
            }
        }
    }

    Process {
        id: blurProc
        property string targetKey: ""
        property int targetRad: 0
        stdout: StdioCollector {
            onStreamFinished: {
                const line = text.trim();
                const key = blurProc.targetKey;
                const rad = blurProc.targetRad;
                if (line.startsWith("BLUR\t")) {
                    const parts = line.split("\t");
                    const bPath = parts[1] || "";
                    const aPath = parts[2] || "";
                    const entry = {
                        blurPath: rad > 0 ? bPath : "",
                        avgPath: aPath
                    };
                    root._touchMem(key, entry);
                    if (key === root._desiredBlurKey()) {
                        root.widgetBlurPath = entry.blurPath;
                        root.liveAvgBasePath = entry.avgPath;
                        root._activeBlurKey = key;
                    }
                }
                if (key === blurProc.targetKey) {
                    root.blurComputing = false;
                }
            }
        }
        onExited: (exitCode) => {
            if (exitCode !== 0 && blurProc.targetKey === root._desiredBlurKey()) {
                root.blurComputing = false;
            }
        }
    }

    Process {
        id: statusProc
        command: ["python3", root.cacheScriptPath, "status"]
        stdout: StdioCollector {
            onStreamFinished: {
                const out = text.trim();
                if (out) root._lastStatusJson = out;
            }
        }
    }
    property string _lastStatusJson: "{}"

    Process {
        id: clearProc
        command: ["python3", root.cacheScriptPath, "clear"]
        onExited: {
            root._memBlur = ({});
            root._memOrder = [];
            root.thumbMap = ({});
            root.frame0Map = ({});
            root.widgetBlurPath = "";
            root.liveAvgBasePath = "";
            root._activeBlurKey = "";
            root._lastStatusJson = "{}";
            if (Config.ready) root.ensureWidgetBlur(true);
        }
    }

    Process {
        id: pruneProc
        command: ["python3", root.cacheScriptPath, "prune"]
    }

    IpcHandler {
        target: "wallpaperCache"

        function status(): string {
            if (!statusProc.running) statusProc.running = true;
            return JSON.stringify({
                wallpaperPath: root.wallpaperPath,
                isLive: root.isLive,
                cacheEnabled: root.cacheEnabled,
                staticAvgEnabled: root.staticAvgEnabled,
                blurWidgetsEnabled: root.blurWidgetsEnabled,
                blurRadius: root.blurRadius,
                widgetBlurReady: root.widgetBlurReady,
                widgetBlurPath: root.widgetBlurPath,
                liveAvgReady: root.liveAvgReady,
                liveAvgBasePath: root.liveAvgBasePath,
                blurComputing: root.blurComputing,
                memEntries: root._memOrder.length,
                blurForkCount: root._blurForkCount,
                thumbsIndexed: Object.keys(root.thumbMap).length,
                framesIndexed: Object.keys(root.frame0Map).length,
                disk: root._lastStatusJson
            });
        }
        function clear(): void {
            if (!clearProc.running) clearProc.running = true;
        }
        function prune(): void {
            if (!pruneProc.running) pruneProc.running = true;
        }
    }
}
