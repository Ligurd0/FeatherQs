import qs.modules.common
import qs.modules.common.models
import qs.modules.common.functions
import qs.services
import QtQuick
import Qt.labs.folderlistmodel
import Quickshell
import Quickshell.Io
pragma Singleton
pragma ComponentBehavior: Bound

/**
 * Provides a list of wallpapers and an "apply" action that calls the existing
 * switchwall.sh script. Pretty much a limited file browsing service.
 */
Singleton {
    id: root

    property string thumbgenScriptPath: `${FileUtils.trimFileProtocol(Directories.scriptPath)}/thumbnails/thumbgen-venv.sh`
    property string generateThumbnailsMagickScriptPath: `${FileUtils.trimFileProtocol(Directories.scriptPath)}/thumbnails/generate-thumbnails-magick.sh`
    function getCleanDirPath(path) {
        if (!path) return "";
        return FileUtils.trimFileProtocol(path.toString()).replace(/\/+$/, "");
    }

    property alias directory: folderModel.folder
    readonly property string effectiveDirectory: getCleanDirPath(folderModel.folder)
    property url defaultFolder: Qt.resolvedUrl(`${Directories.pictures}/Wallpapers`)
    property alias folderModel: folderModel // Expose for direct binding when needed
    property alias wallpaperModel: wallpaperModel
    property string sortMode: Config.options.wallpaperSelector?.sortMode || "custom"
    onSortModeChanged: debounceFilterTimer.restart()
    property var orderMap: ({})
    property bool orderLoaded: false
    property string searchQuery: ""
    readonly property list<string> extensions: [ // TODO: add videos
        "jpg", "jpeg", "png", "webp", "avif", "bmp", "svg"
    ]
    property list<string> wallpapers: [] // List of absolute file paths (without file://)
    readonly property bool thumbnailGenerationRunning: thumbgenProc.running
    property real thumbnailGenerationProgress: 0
    property string previewPath: ""  // Set during arrow navigation; empty by default
    property var confirmedTarget: ({ path: "", thumb: "" })
    readonly property string confirmedPath: root.confirmedTarget.path  // Holds confirmed path until config catches up
    readonly property string confirmedThumbnailPath: root.confirmedTarget.thumb  // Holds cached frame-0 thumbnail for instant live transitions
    property bool staticTransitionActive: false
    property bool liveTransitionActive: false

    function _setConfirmed(path, thumb) {
        const p = path || "";
        const t = thumb || "";
        if (root.confirmedTarget.path === p && root.confirmedTarget.thumb === t) return;
        root.confirmedTarget = { path: p, thumb: t };
    }

    function clearConfirmed() {
        confirmedClearTimer.stop();
        root._setConfirmed("", "");
    }

    signal changed()
    signal thumbnailGenerated(directory: string)
    signal thumbnailGeneratedFile(filePath: string)

    function load () {} // For forcing initialization

    function startPreview(path) {
        if (!path || path.length === 0) return;
        root.previewPath = path;
    }

    function stopPreview() {
        root.previewPath = "";
    }

    // Single-flight switchwall.sh runner & burst debounce
    property var _queuedSwitchArgs: null

    Process {
        id: applyProc
        onExited: {
            if (root._queuedSwitchArgs !== null) {
                root._flushSwitchQueue();
            } else {
                root._maybeClearConfirmed();
            }
        }
    }

    Timer {
        id: switchCommitTimer
        interval: 250
        repeat: false
        onTriggered: root._flushSwitchQueue()
    }

    function _flushSwitchQueue() {
        if (applyProc.running || root._queuedSwitchArgs === null) return;
        const args = root._queuedSwitchArgs;
        root._queuedSwitchArgs = null;
        applyProc.command = args;
        applyProc.running = true;
    }

    Timer {
        id: confirmedClearTimer
        interval: 12000
        repeat: false
        onTriggered: {
            root._setConfirmed("", "");
        }
    }

    function _maybeClearConfirmed() {
        const cfgPath = FileUtils.trimFileProtocol(Config.options?.background?.wallpaperPath ?? "");
        const cfgThumb = FileUtils.trimFileProtocol(Config.options?.background?.thumbnailPath ?? "");
        const confPath = FileUtils.trimFileProtocol(root.confirmedPath ?? "");
        const confThumb = FileUtils.trimFileProtocol(root.confirmedThumbnailPath ?? "");
        if (confPath === "") {
            if (confThumb !== "") root._setConfirmed("", "");
            confirmedClearTimer.stop();
            return;
        }
        const confIsLive = Images.isValidLiveByName(confPath);
        if (confIsLive) {
            // Clear only once BOTH wallpaperPath and thumbnailPath caught up to avoid double transition triggers.
            if (cfgPath === confPath && (confThumb === "" || cfgThumb === confThumb)) {
                root._setConfirmed("", "");
                confirmedClearTimer.stop();
            }
        } else if (cfgPath === confPath) {
            root._setConfirmed("", "");
            confirmedClearTimer.stop();
        }
    }

    Connections {
        target: Config.options?.background ?? null
        function onWallpaperPathChanged() { root._maybeClearConfirmed(); }
        function onThumbnailPathChanged() { root._maybeClearConfirmed(); }
    }

    function openFallbackPicker(darkMode = Appearance.m3colors.darkmode, startDir = "") {
        root._setConfirmed("", "");
        confirmedClearTimer.stop();
        const args = [Directories.wallpaperSwitchScriptPath, "--mode", darkMode ? "dark" : "light"];
        if (startDir !== "") {
            args.push("--start-dir", startDir);
        }
        Quickshell.execDetached(args);
    }

    function apply(path, darkMode = Appearance.m3colors.darkmode) {
        if (!path || path.length === 0) return;
        const cleanPath = FileUtils.trimFileProtocol(path);
        LiveWallpaper.prepareAndApply(cleanPath, darkMode);
    }

    function applyPrepared(cleanPath, darkMode = Appearance.m3colors.darkmode, startPaused = false, skipMpv = false, deferMpvStart = false) {
        if (!cleanPath || cleanPath.length === 0) return;
        const args = [Directories.wallpaperSwitchScriptPath, "--mode", darkMode ? "dark" : "light", "--image", cleanPath];
        let needsImmediateFlush = false;
        if (Images.isValidLiveByName(cleanPath)) {
            const cachedFrame0 = WallpaperCache.frame0For(cleanPath);
            if (cachedFrame0 !== "") {
                // Instant 0 ms transition start in QML RAM without waiting for switchwall.sh / config.json.
                root._setConfirmed(cleanPath, cachedFrame0);
                confirmedClearTimer.restart();
                args.push("--thumb", cachedFrame0);
            } else {
                root._setConfirmed("", "");
                confirmedClearTimer.stop();
                needsImmediateFlush = true;
            }
            const mons = Quickshell.screens.map(s => s.name).filter(n => n && n.length > 0);
            if (mons.length > 0) {
                args.push("--monitors", mons.join(","));
            }
            args.push("--skip-mpv");
            LiveWallpaper.notifyApplying(cleanPath, startPaused, deferMpvStart);
        } else {
            root._setConfirmed(cleanPath, "");
            confirmedClearTimer.restart();
            if (skipMpv || (!LiveWallpaper.available && !LiveWallpaper._maybeRunning)) {
                args.push("--skip-mpv");
            }
            LiveWallpaper.notifyStaticApplying(true, skipMpv);
        }
        if (startPaused) {
            args.push("--start-paused");
        }
        root._queuedSwitchArgs = args;
        if (needsImmediateFlush) {
            switchCommitTimer.stop();
            root._flushSwitchQueue();
        } else {
            switchCommitTimer.interval = Images.isValidLiveByName(cleanPath)
                ? (root.liveTransitionActive ? 520 : 250)
                : (root.staticTransitionActive ? 420 : 220);
            switchCommitTimer.restart();
        }
        root.changed()
    }

    Process {
        id: selectProc
        property string filePath: ""
        property bool darkMode: Appearance.m3colors.darkmode
        property var onFileSelected: null
        function select(filePath, darkMode = Appearance.m3colors.darkmode, onFileSelected = null) {
            selectProc.filePath = filePath
            selectProc.darkMode = darkMode
            selectProc.onFileSelected = onFileSelected
            selectProc.exec(["test", "-d", FileUtils.trimFileProtocol(filePath)])
        }
        onExited: (exitCode, exitStatus) => {
            if (exitCode === 0) {
                setDirectory(selectProc.filePath);
                return;
            }
            if (selectProc.onFileSelected) {
                selectProc.onFileSelected(selectProc.filePath);
            } else {
                root.apply(selectProc.filePath, selectProc.darkMode);
            }
        }
    }

    function select(filePath, darkMode = Appearance.m3colors.darkmode, onFileSelected = null) {
        const clean = FileUtils.trimFileProtocol(filePath);
        if (Images.isValidImageByName(clean) || Images.isValidLiveByName(clean)) {
            if (onFileSelected) {
                onFileSelected(filePath);
            } else {
                root.apply(filePath, darkMode);
            }
            return;
        }
        selectProc.select(filePath, darkMode, onFileSelected);
    }

    function randomFromCurrentFolder(darkMode = Appearance.m3colors.darkmode) {
        const count = wallpaperModel.count > 0 ? wallpaperModel.count : folderModel.count;
        if (count === 0) return;
        const randomIndex = Math.floor(Math.random() * count);
        const item = wallpaperModel.count > 0 ? wallpaperModel.get(randomIndex) : null;
        const filePath = item ? item.filePath : folderModel.get(randomIndex, "filePath");
        print("Randomly selected wallpaper:", filePath);
        if (filePath) root.select(filePath, darkMode);
    }

    function getRandomWallpaperPath(excludePath = "") {
        const count = wallpaperModel.count > 0 ? wallpaperModel.count : folderModel.count;
        if (count === 0) return "";
        const excludeClean = FileUtils.trimFileProtocol(excludePath);
        const candidates = [];
        for (let i = 0; i < count; i++) {
            const item = wallpaperModel.count > 0 ? wallpaperModel.get(i) : null;
            const path = item ? item.filePath : (folderModel.get(i, "filePath") || FileUtils.trimFileProtocol(folderModel.get(i, "fileURL")));
            if (path && path.length && FileUtils.trimFileProtocol(path) !== excludeClean) {
                candidates.push(path);
            }
        }
        if (candidates.length === 0) return "";
        return candidates[Math.floor(Math.random() * candidates.length)];
    }

    Process {
        id: validateDirProc
        property string nicePath: ""
        function setDirectoryIfValid(path) {
            validateDirProc.nicePath = FileUtils.trimFileProtocol(path).replace(/\/+$/, "")
            if (/^\/*$/.test(validateDirProc.nicePath)) validateDirProc.nicePath = "/";
            validateDirProc.exec([
                "bash", "-c",
                `if [ -d "${validateDirProc.nicePath}" ]; then echo dir; elif [ -f "${validateDirProc.nicePath}" ]; then echo file; else echo invalid; fi`
            ])
        }
        stdout: StdioCollector {
            onStreamFinished: {
                    root.directory = Qt.resolvedUrl(validateDirProc.nicePath)
                const result = text.trim()
                if (result === "dir") {
                } else if (result === "file") {
                    root.directory = Qt.resolvedUrl(FileUtils.parentDirectory(validateDirProc.nicePath))
                } else {
                    // Ignore
                }
            }
        }
    }
    function setDirectory(path) {
        validateDirProc.setDirectoryIfValid(path)
    }
    function navigateUp() {
        folderModel.navigateUp()
    }
    function navigateBack() {
        folderModel.navigateBack()
    }
    function navigateForward() {
        folderModel.navigateForward()
    }

    // Folder model
    FolderListModelWithHistory {
        id: folderModel
        folder: Qt.resolvedUrl(root.defaultFolder)
        caseSensitive: false
        nameFilters: root.extensions.map(ext => `*.${ext}`)
        showDirs: true
        showDotAndDotDot: false
        showOnlyReadable: true
        sortField: FolderListModel.Time
        sortReversed: false
        onCountChanged: {
            if (folderModel.status === FolderListModel.Ready) debounceRebuildTimer.restart();
        }
        onStatusChanged: {
            if (status === FolderListModel.Ready) debounceRebuildTimer.restart();
        }
    }

    onEffectiveDirectoryChanged: debounceRebuildTimer.restart()
    onSearchQueryChanged: debounceFilterTimer.restart()

    ListModel {
        id: wallpaperModel
    }

    FileView {
        id: orderFileView
        path: `${Directories.shellConfig}/wallpaper_order.json`
        watchChanges: false
        onLoaded: {
            try {
                const txt = orderFileView.text();
                if (txt && txt.trim().length > 0) {
                    root.orderMap = JSON.parse(txt);
                } else {
                    root.orderMap = {};
                }
            } catch (e) {
                console.log("[Wallpapers] Error parsing wallpaper_order.json:", e);
                root.orderMap = {};
            }
            root.orderLoaded = true;
            debounceRebuildTimer.restart();
        }
        onLoadFailed: (error) => {
            root.orderMap = {};
            root.orderLoaded = true;
            debounceRebuildTimer.restart();
        }
    }

    Connections {
        target: Config.options.wallpaperSelector ?? null
        function onSortModeChanged() {
            if (Config.options.wallpaperSelector?.sortMode && root.sortMode !== Config.options.wallpaperSelector.sortMode) {
                root.sortMode = Config.options.wallpaperSelector.sortMode;
                debounceFilterTimer.restart();
            }
        }
    }

    Connections {
        target: Config
        function onReadyChanged() {
            if (Config.ready) {
                if (Config.options.wallpaperSelector?.sortMode) {
                    root.sortMode = Config.options.wallpaperSelector.sortMode;
                }
                debounceRebuildTimer.restart();
            }
        }
    }

    function saveCustomOrder() {
        const jsonStr = JSON.stringify(root.orderMap, null, 2);
        if (orderFileView) {
            try {
                orderFileView.setText(jsonStr);
            } catch (e) {
                console.log("[Wallpapers] Failed to save wallpaper_order.json:", e);
            }
        }
        const filePath = `${Directories.shellConfig}/wallpaper_order.json`;
        Quickshell.execDetached(["bash", "-c", `mkdir -p '${Directories.shellConfig}' && cat << 'EOF' > '${filePath}.tmp' && mv '${filePath}.tmp' '${filePath}'\n${jsonStr}\nEOF`]);
    }

    function moveWallpaper(fromIndex, toIndex) {
        if (root.searchQuery.trim().length > 0) return;
        if (fromIndex < 0 || toIndex < 0 || fromIndex >= wallpaperModel.count || toIndex >= wallpaperModel.count || fromIndex === toIndex)
            return;

        wallpaperModel.move(fromIndex, toIndex, 1);
        root.sortMode = "custom";
        if (Config.options.wallpaperSelector) {
            Config.options.wallpaperSelector.sortMode = "custom";
        }
        Config.setNestedValue("wallpaperSelector.sortMode", "custom");

        const list = [];
        const paths = [];
        for (let i = 0; i < wallpaperModel.count; i++) {
            const it = wallpaperModel.get(i);
            list.push(it.fileName);
            if (it.filePath) paths.push(it.filePath);
        }
        const cleanDir = getCleanDirPath(folderModel.folder);
        root.orderMap[cleanDir] = list;
        root.wallpapers = paths;
        root.saveCustomOrder();
    }

    function moveToTop(index) {
        moveWallpaper(index, 0);
    }

    function moveToBottom(index) {
        moveWallpaper(index, wallpaperModel.count - 1);
    }

    function setSortMode(mode) {
        root.sortMode = mode;
        if (Config.options.wallpaperSelector) {
            Config.options.wallpaperSelector.sortMode = mode;
        }
        Config.setNestedValue("wallpaperSelector.sortMode", mode);
        applyFilter();
    }

    Timer {
        id: debounceRebuildTimer
        interval: 20
        repeat: false
        onTriggered: root.rebuildWallpaperModel()
    }

    Timer {
        id: debounceFilterTimer
        interval: 120
        repeat: false
        onTriggered: root.applyFilter()
    }

    function sortItems(items, mode, customList) {
        if (mode === "custom") {
            if (!customList || customList.length === 0) {
                return items.slice().sort((a, b) => {
                    if (a.fileIsDir !== b.fileIsDir) return a.fileIsDir ? -1 : 1;
                    return b.fileModifiedMs - a.fileModifiedMs;
                });
            }
            const orderLookup = {};
            for (let i = 0; i < customList.length; i++) {
                orderLookup[customList[i]] = i;
            }
            const dirs = [];
            const orderedFiles = [];
            const remainingFiles = [];
            for (let i = 0; i < items.length; i++) {
                const it = items[i];
                if (it.fileIsDir) {
                    dirs.push(it);
                } else if (typeof orderLookup[it.fileName] !== "undefined") {
                    orderedFiles.push(it);
                } else {
                    remainingFiles.push(it);
                }
            }
            dirs.sort((a, b) => a.fileName.localeCompare(b.fileName, undefined, { numeric: true, sensitivity: "base" }));
            orderedFiles.sort((a, b) => orderLookup[a.fileName] - orderLookup[b.fileName]);
            remainingFiles.sort((a, b) => b.fileModifiedMs - a.fileModifiedMs);
            return dirs.concat(orderedFiles, remainingFiles);
        } else if (mode === "name") {
            return items.slice().sort((a, b) => {
                if (a.fileIsDir !== b.fileIsDir) return a.fileIsDir ? -1 : 1;
                return a.fileName.localeCompare(b.fileName, undefined, { numeric: true, sensitivity: "base" });
            });
        } else if (mode === "name_rev") {
            return items.slice().sort((a, b) => {
                if (a.fileIsDir !== b.fileIsDir) return a.fileIsDir ? -1 : 1;
                return b.fileName.localeCompare(a.fileName, undefined, { numeric: true, sensitivity: "base" });
            });
        } else if (mode === "time") {
            return items.slice().sort((a, b) => {
                if (a.fileIsDir !== b.fileIsDir) return a.fileIsDir ? -1 : 1;
                return b.fileModifiedMs - a.fileModifiedMs;
            });
        } else if (mode === "time_rev") {
            return items.slice().sort((a, b) => {
                if (a.fileIsDir !== b.fileIsDir) return a.fileIsDir ? -1 : 1;
                return a.fileModifiedMs - b.fileModifiedMs;
            });
        } else if (mode === "size") {
            return items.slice().sort((a, b) => {
                if (a.fileIsDir !== b.fileIsDir) return a.fileIsDir ? -1 : 1;
                return (b.fileSize || 0) - (a.fileSize || 0);
            });
        } else if (mode === "size_rev") {
            return items.slice().sort((a, b) => {
                if (a.fileIsDir !== b.fileIsDir) return a.fileIsDir ? -1 : 1;
                return (a.fileSize || 0) - (b.fileSize || 0);
            });
        }
        return items;
    }

    property var allItems: []
    signal resultsUpdated()

    function normalizeText(text) {
        return String(text ?? "").toLowerCase().normalize("NFD").replace(/[\u0300-\u036f]/g, "");
    }

    function searchKeyFor(name) {
        return root.normalizeText(name.replace(/\.[^.]+$/, "")).replace(/[_\-.]+/g, " ");
    }

    function scoreToken(key, token) {
        const index = key.indexOf(token);
        if (index >= 0) {
            const wordStart = index === 0 || key.charAt(index - 1) === " ";
            return 200 + (wordStart ? 60 : 0) - Math.min(index, 40) + Math.min(token.length, 12);
        }
        if (token.length < 3) return -1;
        let position = 0;
        let gaps = 0;
        let last = -1;
        for (let i = 0; i < token.length; i++) {
            const found = key.indexOf(token.charAt(i), position);
            if (found < 0) return -1;
            if (last >= 0) gaps += found - last - 1;
            last = found;
            position = found + 1;
        }
        return Math.max(1, 100 - gaps * 3 - token.length);
    }

    function scoreItem(key, tokens) {
        let total = 0;
        for (const token of tokens) {
            const score = root.scoreToken(key, token);
            if (score < 0) return -1;
            total += score;
        }
        return total;
    }

    function itemKey(item) {
        return item.filePath || item.fileName;
    }

    function syncModel(list) {
        if (wallpaperModel.count === 0) {
            for (let i = 0; i < list.length; i++) {
                wallpaperModel.append(list[i]);
            }
            return;
        }
        const wanted = new Set();
        for (let i = 0; i < list.length; i++) wanted.add(root.itemKey(list[i]));
        for (let i = wallpaperModel.count - 1; i >= 0; i--) {
            if (!wanted.has(root.itemKey(wallpaperModel.get(i)))) wallpaperModel.remove(i);
        }
        const posByKey = new Map();
        for (let i = 0; i < wallpaperModel.count; i++) {
            posByKey.set(root.itemKey(wallpaperModel.get(i)), i);
        }
        for (let target = 0; target < list.length; target++) {
            const item = list[target];
            const key = root.itemKey(item);
            if (target < wallpaperModel.count && root.itemKey(wallpaperModel.get(target)) === key) {
                const current = wallpaperModel.get(target);
                if (current.fileModifiedMs !== item.fileModifiedMs || current.fileSize !== item.fileSize) wallpaperModel.set(target, item);
                continue;
            }
            const found = posByKey.has(key) ? posByKey.get(key) : -1;
            if (found > target) {
                wallpaperModel.move(found, target, 1);
                for (let k = target; k <= found; k++) {
                    posByKey.set(root.itemKey(wallpaperModel.get(k)), k);
                }
            } else if (found < 0) {
                wallpaperModel.insert(target, item);
                for (let k = target; k < wallpaperModel.count; k++) {
                    posByKey.set(root.itemKey(wallpaperModel.get(k)), k);
                }
            }
        }
    }

    function applyFilter() {
        const tokens = root.normalizeText(root.searchQuery).split(/\s+/).filter(token => token.length > 0);
        let sorted;
        if (tokens.length > 0) {
            const scored = [];
            for (const item of root.allItems) {
                const score = root.scoreItem(item.searchKey, tokens);
                if (score >= 0) scored.push({ item: item, score: score });
            }
            scored.sort((a, b) => b.score - a.score || a.item.fileName.localeCompare(b.item.fileName, undefined, { numeric: true, sensitivity: "base" }));
            sorted = scored.map(entry => entry.item);
        } else {
            const cleanDir = getCleanDirPath(folderModel.folder);
            const savedOrder = root.orderMap[cleanDir] || root.orderMap[cleanDir + "/"] || [];
            const effectiveMode = (root.sortMode === "custom" || (!root.sortMode && savedOrder.length > 0)) ? "custom" : root.sortMode;
            sorted = sortItems(root.allItems, effectiveMode, savedOrder);
        }

        root.syncModel(sorted);
        root.wallpapers = sorted.filter(item => item.filePath && item.filePath.length).map(item => item.filePath);
        root.resultsUpdated();
    }

    function rebuildWallpaperModel() {
        const count = folderModel.count;
        const items = [];
        for (let i = 0; i < count; i++) {
            const fn = folderModel.get(i, "fileName") || "";
            const fp = folderModel.get(i, "filePath") || "";
            const fu = (fp && fp.length) ? ("file://" + fp) : (folderModel.get(i, "fileUrl") || "");
            const modified = folderModel.get(i, "fileModified");
            items.push({
                fileName: fn,
                filePath: fp,
                fileUrl: fu,
                fileURL: fu,
                fileIsDir: Boolean(folderModel.get(i, "fileIsDir")),
                fileSize: folderModel.get(i, "fileSize") || 0,
                fileModified: modified ? modified.toString() : "",
                fileModifiedMs: modified ? new Date(modified).getTime() : 0,
                searchKey: root.searchKeyFor(fn)
            });
        }
        root.allItems = items;
        root.applyFilter();
    }

    // Thumbnail generation
    function generateThumbnail(size: string) {
        if (!["normal", "large", "x-large", "xx-large"].includes(size)) throw new Error("Invalid thumbnail size");
        thumbgenProc.directory = root.directory
        thumbgenProc.running = false
        thumbgenProc.command = [
            "bash", "-c",
            `${thumbgenScriptPath} --size ${size} --machine_progress -d ${FileUtils.trimFileProtocol(root.directory)} || ${generateThumbnailsMagickScriptPath} --size ${size} -d ${FileUtils.trimFileProtocol(root.directory)}`,
        ]
        // console.log("[Wallpapers] Updating thumbnails with command ", thumbgenProc.command.join(" "))
        root.thumbnailGenerationProgress = 0
        thumbgenProc.running = true
    }
    Process {
        id: thumbgenProc
        property string directory
        stdout: SplitParser {
            onRead: data => {
                // print("thumb gen proc:", data)
                let match = data.match(/PROGRESS (\d+)\/(\d+)/)
                if (match) {
                    const completed = parseInt(match[1])
                    const total = parseInt(match[2])
                    root.thumbnailGenerationProgress = completed / total
                }
                match = data.match(/FILE (.+)/)
                if (match) {
                    const filePath = match[1]
                    root.thumbnailGeneratedFile(filePath)
                }
            }
        }
        onExited: (exitCode, exitStatus) => {
            // print("[Wallpapers] Thumbnail generation completed with exit code", exitCode)
            root.thumbnailGenerated(thumbgenProc.directory)
        }
    }

    IpcHandler {
        target: "wallpapers"

        function apply(path: string): void {
            root.apply(path);
        }

        function setSortMode(mode: string): void {
            root.setSortMode(mode);
        }

        function moveWallpaper(fromIndex: int, toIndex: int): void {
            root.moveWallpaper(fromIndex, toIndex);
        }
    }
}