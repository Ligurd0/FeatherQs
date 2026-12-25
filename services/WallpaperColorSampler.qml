pragma Singleton
pragma ComponentBehavior: Bound

import QtQuick
import Quickshell
import Quickshell.Io
import qs.modules.common
import qs.modules.common.functions
import qs.services

/**
 * Samples wallpaper images into low-res RGB grids (32x18) matching
 * PreserveAspectCrop so desktop widgets can query the actual local
 * backdrop color behind their card without running OpenCV per widget.
 * Persists sampled grids on disk so warm startups spawn zero Python processes.
 */
Singleton {
    id: root

    property int revision: 0

    property var _grids: ({})
    property var _order: []
    property var _queue: []
    property var _pendingByKey: ({})
    property var _inFlight: ({})
    property string _activeKey: ""
    property string _activePath: ""
    property bool _cacheReady: false

    readonly property int maxCachedGrids: 32
    readonly property bool cacheEnabled: Config.options?.background?.cacheBlurAndColors ?? true
    readonly property string cachePath: FileUtils.trimFileProtocol(`${Directories.cache}/wallpaper_cache/grids.json`)
    readonly property string legacyCachePath: FileUtils.trimFileProtocol(`${Directories.cache}/wallpaper_grids.json`)
    property bool _triedLegacy: false

    function _cleanPath(p) {
        if (!p) return "";
        return FileUtils.trimFileProtocol(String(p).trim());
    }

    function _makeKey(path, sw, sh) {
        const clean = root._cleanPath(path);
        const ratioKey = Math.round((sw / Math.max(1, sh)) * 100);
        return `${clean}|${ratioKey}`;
    }

    function _touchKey(key) {
        const idx = root._order.indexOf(key);
        if (idx >= 0) root._order.splice(idx, 1);
        root._order.push(key);
        while (root._order.length > root.maxCachedGrids) {
            const oldest = root._order.shift();
            delete root._grids[oldest];
        }
    }

    function _persistCache() {
        if (!root.cacheEnabled) return;
        const persistedOrder = [];
        const persistedGrids = {};
        for (let i = 0; i < root._order.length; i++) {
            const k = root._order[i];
            if (Object.prototype.hasOwnProperty.call(root._grids, k)) {
                persistedOrder.push(k);
                persistedGrids[k] = root._grids[k];
            }
        }
        cacheFileView.setText(JSON.stringify({
            order: persistedOrder,
            grids: persistedGrids
        }));
    }

    onCacheEnabledChanged: {
        if (root.cacheEnabled && root._order.length > 0) {
            root._persistCache();
        }
    }

    function _enqueuePending() {
        const keys = Object.keys(root._pendingByKey);
        if (keys.length === 0) return;

        // If requesting a single non-collage wallpaper, drop stale queued entries
        const isSingle = keys.length === 1;
        if (isSingle) {
            for (let i = 0; i < root._queue.length; i++) {
                delete root._inFlight[root._queue[i].key];
            }
            root._queue = [];
        }

        for (let i = 0; i < keys.length; i++) {
            const req = root._pendingByKey[keys[i]];
            delete root._pendingByKey[keys[i]];
            if (Object.prototype.hasOwnProperty.call(root._grids, req.key)) continue;
            if (root._inFlight[req.key]) continue;
            root._inFlight[req.key] = true;
            root._queue.push(req);
        }
        root._drainQueue();
    }

    function request(wallpaperPath, screenWidth, screenHeight) {
        const clean = root._cleanPath(wallpaperPath);
        if (!clean || screenWidth <= 0 || screenHeight <= 0) return;
        const key = root._makeKey(clean, screenWidth, screenHeight);
        if (Object.prototype.hasOwnProperty.call(root._grids, key)) return;
        if (root._inFlight[key]) return;

        root._pendingByKey[key] = {
            key: key,
            path: clean,
            sw: Math.round(screenWidth),
            sh: Math.round(screenHeight)
        };
        if (root._cacheReady) {
            requestDebounce.restart();
        }
    }

    function _drainQueue() {
        if (!root._cacheReady || samplerProc.running || root._queue.length === 0) return;
        if (LiveWallpaper.waitingForTransition || LiveWallpaper.dualLiveHandoffActive || Wallpapers.staticTransitionActive) return;
        const next = root._queue.shift();
        if (Object.prototype.hasOwnProperty.call(root._grids, next.key)) {
            delete root._inFlight[next.key];
            root._drainQueue();
            return;
        }
        root._activeKey = next.key;
        root._activePath = next.path;
        samplerProc.command = [
            Quickshell.shellPath("scripts/images/wallpaper-grid-venv.sh"),
            next.path,
            "--screen-width", String(next.sw),
            "--screen-height", String(next.sh)
        ];
        samplerProc.running = true;
    }

    function sampleRegion(wallpaperPath, screenWidth, screenHeight, x, y, w, h, fallbackColor) {
        void root.revision;
        const clean = root._cleanPath(wallpaperPath);
        if (!clean || screenWidth <= 0 || screenHeight <= 0) return fallbackColor;
        const key = root._makeKey(clean, screenWidth, screenHeight);
        const grid = root._grids[key];
        if (!grid) return fallbackColor;

        if (w <= 0 || h <= 0) {
            const avg = grid.avg;
            return (avg && avg.length >= 3)
                ? Qt.rgba(avg[0] / 255.0, avg[1] / 255.0, avg[2] / 255.0, 1.0)
                : fallbackColor;
        }

        const cols = grid.cols;
        const rows = grid.rows;
        const rgb = grid.rgb;
        const x0 = Math.max(0, Math.min(1, x / screenWidth));
        const x1 = Math.max(0, Math.min(1, (x + w) / screenWidth));
        const y0 = Math.max(0, Math.min(1, y / screenHeight));
        const y1 = Math.max(0, Math.min(1, (y + h) / screenHeight));

        const c0 = Math.max(0, Math.min(cols - 1, Math.floor(x0 * cols)));
        const c1 = Math.max(c0, Math.min(cols - 1, Math.floor(Math.max(x0, x1 - 0.0001) * cols)));
        const r0 = Math.max(0, Math.min(rows - 1, Math.floor(y0 * rows)));
        const r1 = Math.max(r0, Math.min(rows - 1, Math.floor(Math.max(y0, y1 - 0.0001) * rows)));

        let sr = 0;
        let sg = 0;
        let sb = 0;
        let count = 0;
        for (let r = r0; r <= r1; r++) {
            const rowOffset = r * cols;
            for (let c = c0; c <= c1; c++) {
                const idx = (rowOffset + c) * 3;
                sr += rgb[idx];
                sg += rgb[idx + 1];
                sb += rgb[idx + 2];
                count++;
            }
        }
        if (count === 0) {
            const avg = grid.avg;
            return (avg && avg.length >= 3)
                ? Qt.rgba(avg[0] / 255.0, avg[1] / 255.0, avg[2] / 255.0, 1.0)
                : fallbackColor;
        }
        return Qt.rgba(sr / (count * 255.0), sg / (count * 255.0), sb / (count * 255.0), 1.0);
    }

    Timer {
        id: requestDebounce
        interval: 180
        repeat: false
        onTriggered: root._enqueuePending()
    }

    Connections {
        target: LiveWallpaper
        function onWaitingForTransitionChanged() {
            if (!LiveWallpaper.waitingForTransition && !LiveWallpaper.dualLiveHandoffActive && root._queue.length > 0) {
                root._drainQueue();
            }
        }
        function onDualLiveHandoffActiveChanged() {
            if (!LiveWallpaper.waitingForTransition && !LiveWallpaper.dualLiveHandoffActive && root._queue.length > 0) {
                root._drainQueue();
            }
        }
    }

    Connections {
        target: Wallpapers
        function onStaticTransitionActiveChanged() {
            if (!Wallpapers.staticTransitionActive && root._queue.length > 0) {
                root._drainQueue();
            }
        }
    }

    FileView {
        id: cacheFileView
        path: Qt.resolvedUrl(root.cachePath)
        printErrors: false
        onLoaded: {
            try {
                const raw = cacheFileView.text().trim();
                if (raw.length > 0) {
                    const parsed = JSON.parse(raw);
                    if (parsed && parsed.grids && typeof parsed.grids === "object") {
                        const order = Array.isArray(parsed.order) ? parsed.order : Object.keys(parsed.grids);
                        let loadedAny = false;
                        for (let i = 0; i < order.length; i++) {
                            const k = order[i];
                            const g = parsed.grids[k];
                            if (g && g.cols > 0 && g.rows > 0 && Array.isArray(g.rgb) && g.rgb.length >= g.cols * g.rows * 3) {
                                root._grids[k] = g;
                                root._touchKey(k);
                                loadedAny = true;
                            }
                        }
                        if (loadedAny) root.revision++;
                    }
                }
            } catch (e) {
                console.warn("[WallpaperColorSampler] Cache parse error:", e);
            }
            root._cacheReady = true;
            if (Object.keys(root._pendingByKey).length > 0) {
                requestDebounce.restart();
            }
        }
        onLoadFailed: {
            if (!root._triedLegacy) {
                root._triedLegacy = true;
                legacyCacheView.reload();
                return;
            }
            root._cacheReady = true;
            if (Object.keys(root._pendingByKey).length > 0) {
                requestDebounce.restart();
            }
        }
    }

    FileView {
        id: legacyCacheView
        path: Qt.resolvedUrl(root.legacyCachePath)
        printErrors: false
        onLoaded: {
            try {
                const raw = legacyCacheView.text().trim();
                if (raw.length > 0) {
                    const parsed = JSON.parse(raw);
                    if (parsed && parsed.grids && typeof parsed.grids === "object") {
                        const order = Array.isArray(parsed.order) ? parsed.order : Object.keys(parsed.grids);
                        let loadedAny = false;
                        for (let i = 0; i < order.length; i++) {
                            const k = order[i];
                            const g = parsed.grids[k];
                            if (g && g.cols > 0 && g.rows > 0 && Array.isArray(g.rgb) && g.rgb.length >= g.cols * g.rows * 3) {
                                root._grids[k] = g;
                                root._touchKey(k);
                                loadedAny = true;
                            }
                        }
                        if (loadedAny) {
                            root.revision++;
                            root._persistCache();
                        }
                    }
                }
            } catch (e) {}
            root._cacheReady = true;
            if (Object.keys(root._pendingByKey).length > 0) {
                requestDebounce.restart();
            }
        }
        onLoadFailed: {
            root._cacheReady = true;
            if (Object.keys(root._pendingByKey).length > 0) {
                requestDebounce.restart();
            }
        }
    }

    Process {
        id: samplerProc
        stdout: StdioCollector {
            id: samplerCollector
            onStreamFinished: {
                const key = root._activeKey;
                const path = root._activePath;
                const raw = samplerCollector.text.trim();
                if (!key || raw.length === 0) return;
                try {
                    const parsed = JSON.parse(raw);
                    if (parsed && parsed.cols > 0 && parsed.rows > 0 && Array.isArray(parsed.rgb) && parsed.rgb.length >= parsed.cols * parsed.rows * 3) {
                        root._grids[key] = parsed;
                        root._touchKey(key);
                        root.revision++;
                        root._persistCache();
                    }
                } catch (e) {
                    console.warn("[WallpaperColorSampler] JSON parse error:", e);
                }
            }
        }
        onExited: {
            const key = root._activeKey;
            root._activeKey = "";
            root._activePath = "";
            if (key) delete root._inFlight[key];
            root._drainQueue();
        }
    }
}
