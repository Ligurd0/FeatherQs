pragma ComponentBehavior: Bound
import qs
import qs.services
import qs.modules.common
import qs.modules.common.widgets
import qs.modules.common.functions
import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Io
import Quickshell.Services.Mpris
import Quickshell.Wayland
import Quickshell.Hyprland

Scope {
    id: root
    property bool visible: false
    property string trackQuality: ""
    property bool qualityLoading: false
    property var _qualityCache: ({})
    property var _qualityCacheOrder: []
    property string _pendingQualityKey: ""
    readonly property MprisPlayer activePlayer: MprisController.activePlayer
    readonly property var realPlayers: MprisController.players
    readonly property var computedMeaningfulPlayers: {
        const deduped = filterDuplicatePlayers(realPlayers)
        const preferred = Config.options.bar.media.preferredPlayer.trim().toLowerCase()
        if (preferred.length === 0 || deduped.length <= 1) return deduped
        return deduped.slice().sort((a, b) => {
            const aPref = (a.identity ?? "").toLowerCase().includes(preferred) || (a.desktopEntry ?? "").toLowerCase().includes(preferred)
            const bPref = (b.identity ?? "").toLowerCase().includes(preferred) || (b.desktopEntry ?? "").toLowerCase().includes(preferred)
            if (aPref !== bPref) return aPref ? -1 : 1
            return 0
        })
    }
    property var meaningfulPlayers: []
    function syncMeaningfulPlayers() {
        const next = root.computedMeaningfulPlayers ?? []
        const cur = root.meaningfulPlayers ?? []
        if (cur.length === next.length) {
            let same = true
            for (let i = 0; i < cur.length; ++i) {
                if (cur[i] !== next[i]) {
                    same = false
                    break
                }
            }
            if (same) return
        }
        root.meaningfulPlayers = next.slice()
    }
    onComputedMeaningfulPlayersChanged: root.syncMeaningfulPlayers()
    Component.onCompleted: root.syncMeaningfulPlayers()
    readonly property MprisPlayer displayedPlayer: {
        const list = root.meaningfulPlayers
        if (list.length === 0) return null
        if (root.activePlayer && list.indexOf(root.activePlayer) !== -1) return root.activePlayer
        return list[0]
    }

    function selectPlayer(targetPlayer) {
        if (!targetPlayer) return
        if (targetPlayer === MprisController.preferredPlayer) {
            MprisController.manualPlayer = null
        } else {
            MprisController.manualPlayer = targetPlayer
        }
    }

    function cyclePlayer(step) {
        const list = root.meaningfulPlayers
        if (!list || list.length < 2) return
        const current = root.displayedPlayer ?? MprisController.activePlayer
        const idx = list.indexOf(current)
        const base = idx >= 0 ? idx : 0
        const nextIdx = (base + step + list.length) % list.length
        root.selectPlayer(list[nextIdx])
    }
    property real popupRounding: Math.max(18, Appearance.rounding.screenRounding - Appearance.sizes.hyprlandGapsOut + 5)

    readonly property string playerSizePreset: {
        const s = String(Config.options.bar.media.playerSize ?? "medium")
        return (s === "small" || s === "large") ? s : "medium"
    }
    readonly property string mediaPosition: {
        if (Config.options.bar.layouts.leftLayout.includes("media")) return "left"
        if (Config.options.bar.layouts.middleLayout.includes("media")) return "center"
        if (Config.options.bar.layouts.rightLayout.includes("media")) return "right"
        return "center"
    }

    readonly property bool barVertical: Config.options.bar.vertical
    readonly property string barEdge: {
        if (!barVertical) return Config.options.bar.bottom ? "bottom" : "top"
        return Config.options.bar.bottom ? "right" : "left"
    }
    readonly property real barThickness: barVertical ? Appearance.sizes.verticalBarWidth : Appearance.sizes.barHeight

    function filterDuplicatePlayers(players) {
        let filtered = [];
        let used = new Set();

        for (let i = 0; i < players.length; ++i) {
            if (used.has(i))
                continue;
            let p1 = players[i];
            let group = [i];

            for (let j = i + 1; j < players.length; ++j) {
                if (used.has(j))
                    continue;
                let p2 = players[j];
                const sameTitle = Boolean(p1.trackTitle && p2.trackTitle && (p1.trackTitle.includes(p2.trackTitle) || p2.trackTitle.includes(p1.trackTitle)));
                const samePosLen = (p1.length > 5 && p2.length > 5 && Math.abs(p1.position - p2.position) <= 2 && Math.abs(p1.length - p2.length) <= 2);
                if (sameTitle || samePosLen) {
                    group.push(j);
                }
            }

            let chosenIdx = group.find(idx => players[idx] === root.activePlayer);
            if (chosenIdx === undefined)
                chosenIdx = group.find(idx => players[idx].trackArtUrl && players[idx].trackArtUrl.length > 0);
            if (chosenIdx === undefined)
                chosenIdx = group[0];

            filtered.push(players[chosenIdx]);
            group.forEach(idx => used.add(idx));
        }
        return filtered;
    }

    function isMornyePlayer(p) {
        if (!p) return false
        const id = String(p.identity ?? "").toLowerCase()
        const entry = String(p.desktopEntry ?? "").toLowerCase()
        return id.includes("mornye") || entry.includes("mornye")
    }

    function isLocalFileUrl(url) {
        const u = String(url ?? "").trim()
        return u.startsWith("file://") || u.startsWith("/")
    }

    function qualityKeyFor(p) {
        if (!p) return ""
        const title = String(p.trackTitle ?? "")
        const artist = String(p.trackArtist ?? "")
        const album = String(p.trackAlbum ?? "")
        const url = String(p.metadata?.["xesam:url"] ?? "")
        const isMornye = root.isMornyePlayer(p) ? "1" : "0"
        return `${artist}|${title}|${album}|${url}|${isMornye}`
    }

    function _cacheTrackQuality(key, value) {
        if (!key) return
        const cache = root._qualityCache
        if (!Object.prototype.hasOwnProperty.call(cache, key)) {
            root._qualityCacheOrder.push(key)
            if (root._qualityCacheOrder.length > 64) {
                const oldest = root._qualityCacheOrder.shift()
                delete cache[oldest]
            }
        }
        cache[key] = value
    }

    function _spawnTrackQualityProc() {
        const p = root.displayedPlayer
        if (!GlobalStates.mediaControlsOpen || !p) {
            qualityProc.running = false
            root.qualityLoading = false
            return
        }
        const key = root.qualityKeyFor(p)
        if (Object.prototype.hasOwnProperty.call(root._qualityCache, key)) {
            qualityProc.running = false
            root._pendingQualityKey = key
            root.trackQuality = root._qualityCache[key]
            root.qualityLoading = false
            return
        }
        const title = String(p.trackTitle ?? "")
        const artist = String(p.trackArtist ?? "")
        const album = String(p.trackAlbum ?? "")
        const url = String(p.metadata?.["xesam:url"] ?? "")
        const isMornye = root.isMornyePlayer(p)
        const hasLocalUrl = root.isLocalFileUrl(url)
        if ((!isMornye && !hasLocalUrl) || (!title && !artist && !url)) {
            qualityProc.running = false
            root._cacheTrackQuality(key, "")
            root._pendingQualityKey = key
            root.trackQuality = ""
            root.qualityLoading = false
            return
        }
        root._pendingQualityKey = key
        root.trackQuality = ""
        root.qualityLoading = true
        qualityProc.running = false
        qualityProc._capturedKey = key
        const cmd = [
            "python3",
            `${Directories.scriptPath}/lyrics/track_quality.py`,
            title, artist, album, url
        ]
        if (!isMornye) cmd.push("--no-mornye")
        qualityProc.command = cmd
        qualityProc.running = true
    }

    function refreshTrackQuality() {
        qualityFallbackTimer.stop()
        if (!GlobalStates.mediaControlsOpen) {
            qualityProc.running = false
            return
        }
        const p = root.displayedPlayer
        if (!p) {
            qualityProc.running = false
            root._pendingQualityKey = ""
            root.trackQuality = ""
            root.qualityLoading = false
            return
        }
        const key = root.qualityKeyFor(p)
        if (Object.prototype.hasOwnProperty.call(root._qualityCache, key)) {
            qualityProc.running = false
            root._pendingQualityKey = key
            root.trackQuality = root._qualityCache[key]
            root.qualityLoading = false
            return
        }
        const title = String(p.trackTitle ?? "")
        const artist = String(p.trackArtist ?? "")
        const url = String(p.metadata?.["xesam:url"] ?? "")
        const isMornye = root.isMornyePlayer(p)
        const hasLocalUrl = root.isLocalFileUrl(url)
        if ((!isMornye && !hasLocalUrl) || (!title && !artist && !url)) {
            qualityProc.running = false
            root._cacheTrackQuality(key, "")
            root._pendingQualityKey = key
            root.trackQuality = ""
            root.qualityLoading = false
            return
        }
        if (p === LyricsService.activePlayer && title.length > 0 && artist.length > 0) {
            if (LyricsService.currentTrackQualityKey === LyricsService.currentTrackKey()) {
                qualityProc.running = false
                const q = LyricsService.currentTrackQuality
                root._cacheTrackQuality(key, q)
                root._pendingQualityKey = key
                root.trackQuality = q
                root.qualityLoading = false
                return
            }
            qualityProc.running = false
            root._pendingQualityKey = key
            root.trackQuality = ""
            root.qualityLoading = true
            qualityFallbackTimer.restart()
            return
        }
        root._spawnTrackQualityProc()
    }

    Timer {
        id: qualityFallbackTimer
        interval: 450
        repeat: false
        onTriggered: root._spawnTrackQualityProc()
    }

    Connections {
        target: LyricsService
        function onTrackQualityResolved(lyricsKey, quality) {
            if (!GlobalStates.mediaControlsOpen) return
            const p = root.displayedPlayer
            if (!p || p !== LyricsService.activePlayer) return
            if (lyricsKey !== LyricsService.currentTrackKey()) return
            qualityFallbackTimer.stop()
            qualityProc.running = false
            const qKey = root.qualityKeyFor(p)
            root._cacheTrackQuality(qKey, quality)
            root._pendingQualityKey = qKey
            root.trackQuality = quality
            root.qualityLoading = false
        }
    }

    Timer {
        id: qualityDebounce
        interval: 35
        onTriggered: root.refreshTrackQuality()
    }

    onDisplayedPlayerChanged: {
        if (GlobalStates.mediaControlsOpen) {
            qualityDebounce.restart()
        }
    }

    Connections {
        target: root.displayedPlayer
        function onTrackTitleChanged() {
            if (GlobalStates.mediaControlsOpen)
                qualityDebounce.restart()
        }
        function onTrackArtistChanged() {
            if (GlobalStates.mediaControlsOpen)
                qualityDebounce.restart()
        }
        function onTrackAlbumChanged() {
            if (GlobalStates.mediaControlsOpen)
                qualityDebounce.restart()
        }
    }

    Process {
        id: qualityProc
        property string _capturedKey: ""
        running: false
        stdout: SplitParser {
            onRead: data => {
                const trimmed = data.trim()
                if (!trimmed) return
                if (qualityProc._capturedKey !== root._pendingQualityKey) return
                try {
                    const payload = JSON.parse(trimmed)
                    const q = String(payload.quality ?? "")
                    root._cacheTrackQuality(qualityProc._capturedKey, q)
                    root.trackQuality = q
                    root.qualityLoading = false
                } catch (e) {
                    root.qualityLoading = false
                }
            }
        }
        onExited: {
            if (qualityProc._capturedKey === root._pendingQualityKey && root.qualityLoading) {
                root.qualityLoading = false
            }
        }
    }

    Connections {
        target: GlobalStates
        function onMediaControlsOpenChanged() {
            if (GlobalStates.mediaControlsOpen) {
                qualityDebounce.stop()
                root.refreshTrackQuality()
            } else {
                qualityDebounce.stop()
                qualityFallbackTimer.stop()
                qualityProc.running = false
            }
        }
    }

    // Battery optimization: GlobalStates.mediaControlsOpen removed from cavaProc.running
    // so opening the Mornye media popup never spawns cava FFT audio capture.
    Process {
        id: cavaProc
        running: ((GlobalStates.sidebarRightOpen && (Config.options.sidebar.mediaPlayer ?? false)) ||
            GlobalStates.equalizerOpen ||
            Config.options.bar.layouts.leftLayout.includes("visualizer") ||
            Config.options.bar.layouts.middleLayout.includes("visualizer") ||
            (Config.options.bar.layouts.middleLayout.includes("dynamicIsland") &&
                (Config.options.bar.dynamicIsland.visualizerStyle === "wave" ||
                (Config.options.bar.dynamicIsland.visualizerStyle === "dots" && !Config.options.bar.dynamicIsland.showMediaControls))) ||
            Config.options.bar.layouts.rightLayout.includes("visualizer") ||
            Config.options.background.widgets.visualizer.enable)
            && !GlobalStates.screenLocked
            && !(SleepTransition.isDimmed ?? false)
            && (MprisController.activePlayer?.isPlaying ?? false)
        onRunningChanged: {
            if (!cavaProc.running) {
                GlobalStates.visualizerPoints = [];
            }
        }
        command: ["cava", "-p", `${FileUtils.trimFileProtocol(Directories.scriptPath)}/cava/raw_output_config.txt`]
        stdout: SplitParser {
            onRead: data => {
                const raw = data.split(";");
                const points = [];
                for (let i = 0; i < raw.length; i++) {
                    const v = parseFloat(raw[i]);
                    if (!isNaN(v)) points.push(v);
                }
                GlobalStates.visualizerPoints = points;
            }
        }
    }

    PanelWindow {
        id: dismissBackdropWindow
        visible: true
        exclusionMode: ExclusionMode.Ignore
        exclusiveZone: 0
        color: "transparent"
        WlrLayershell.namespace: "quickshell:mediaControls"
        WlrLayershell.layer: WlrLayer.Top
        WlrLayershell.keyboardFocus: WlrKeyboardFocus.None

        anchors {
            top: true
            bottom: true
            left: true
            right: true
        }

        readonly property bool dismissActive: GlobalStates.mediaControlsOpen && !GlobalStates.screenLocked && !Config.options.bar.media.alwaysVisible

        mask: Region {
            item: dismissBackdropWindow.dismissActive ? dismissBackdrop : null
            Region {
                intersection: Intersection.Subtract
                x: panelWindow.cardX
                y: panelWindow.cardY
                width: panelWindow.cardW
                height: panelWindow.cardH
            }
        }

        MouseArea {
            id: dismissBackdrop
            anchors.fill: parent
            acceptedButtons: Qt.AllButtons
            enabled: dismissBackdropWindow.dismissActive
            onPressed: GlobalStates.mediaControlsOpen = false
        }
    }

    PanelWindow {
            id: panelWindow
            property bool isShown: false
            property bool contentLoaded: GlobalStates.mediaControlsOpen
            property real contentReveal: 0.0
            visible: true

            Timer {
                id: layerReadyTimer
                interval: 35
                repeat: false
                running: true
                onTriggered: GlobalStates.mediaControlsLayerReady = true
            }

            Timer {
                id: contentWarmTimer
                interval: 250
                repeat: false
                running: !panelWindow.contentLoaded
                onTriggered: panelWindow.contentLoaded = true
            }

            exclusionMode: ExclusionMode.Ignore
            exclusiveZone: 0

            readonly property real cardMargin: 0
            readonly property real inset: Math.max(6, Config.options.hyprland.general.gapsOut)
            readonly property var reserved: {
                const monitor = HyprlandData.monitors.find(m => m.name === panelWindow.screen.name)
                const base = monitor?.reserved ? [monitor.reserved[0], monitor.reserved[1], monitor.reserved[2], monitor.reserved[3]] : [0, 0, 0, 0]
                const framePx = Config.options.bar.showFrame ? Config.options.bar.frameThickness : 0
                const floatMargin = Config.options.bar.cornerStyle === 3 ? 5 : 0
                const extraGap = Config.options.bar.cornerStyle === 1 ? Appearance.sizes.hyprlandGapsOut : 0
                const barExtent = root.barThickness + floatMargin + framePx + extraGap
                if (root.barEdge === "left") base[0] = barExtent
                else if (root.barEdge === "top") base[1] = barExtent
                else if (root.barEdge === "right") base[2] = barExtent
                else base[3] = barExtent
                return base
            }
            readonly property real cardWidth: Math.min(root.playerSizePreset === "small" ? 660 : (root.playerSizePreset === "large" ? 980 : 800), panelWindow.screen.width - 24)
            readonly property real cardHeight: Math.min(root.playerSizePreset === "small" ? 400 : (root.playerSizePreset === "large" ? 588 : 480), panelWindow.screen.height - root.barThickness - 32)
            readonly property bool hasPlayer: root.displayedPlayer !== null
            readonly property real cardW: panelWindow.hasPlayer ? panelWindow.cardWidth : placeholderBackground.implicitWidth
            readonly property real cardH: panelWindow.hasPlayer ? panelWindow.cardHeight : placeholderBackground.implicitHeight
            readonly property real minCardX: reserved[0] + inset
            readonly property real maxCardX: Math.max(minCardX, panelWindow.screen.width - reserved[2] - inset - cardW)
            readonly property real minCardY: reserved[1] + inset
            readonly property real maxCardY: Math.max(minCardY, panelWindow.screen.height - reserved[3] - inset - cardH)
            readonly property real cardX: {
                let x = (minCardX + maxCardX) / 2
                if (root.barEdge === "left") x = minCardX
                else if (root.barEdge === "right") x = maxCardX
                else if (root.mediaPosition === "left") x = minCardX
                else if (root.mediaPosition === "right") x = maxCardX
                return Math.max(0, x)
            }
            readonly property real cardY: {
                let y = (minCardY + maxCardY) / 2
                if (root.barEdge === "top") y = minCardY
                else if (root.barEdge === "bottom") y = maxCardY
                else if (root.mediaPosition === "left") y = minCardY
                else if (root.mediaPosition === "right") y = maxCardY
                return Math.max(0, y)
            }
            property real closedSlideX: root.barEdge === "left" ? -36 : (root.barEdge === "right" ? 36 : 0)
            property real closedSlideY: root.barEdge === "top" ? -36 : (root.barEdge === "bottom" ? 36 : 0)
            property real closedScaleX: root.barVertical ? 0.14 : 0.28
            property real closedScaleY: root.barVertical ? 0.28 : 0.10

            readonly property list<real> m3ContainerSpring: [0.26, 1.32, 0.20, 1.00, 1, 1]
            readonly property list<real> m3ContainerExit: [0.38, 0.00, 0.20, 1.00, 1, 1]
            readonly property real closedRadius: 220
            property real animRadius: closedRadius
            readonly property list<real> m3RadiusEnter: [0.22, 1.00, 0.20, 1.00, 1, 1]
            readonly property list<real> m3RadiusExit: [0.22, 0.00, 0.15, 1.00, 1, 1]

            function updateAnchorGeometry() {
                const W = popupContent.width
                const H = popupContent.height
                if (W <= 0 || H <= 0) return

                const cardLeft = panelWindow.cardX
                const cardTop = panelWindow.cardY
                const cardRight = cardLeft + W
                const cardBottom = cardTop + H
                const cardCX = cardLeft + W / 2
                const cardCY = cardTop + H / 2

                let targetW = root.barVertical ? Math.min(40, W * 0.2) : Math.min(220, W * 0.32)
                let targetH = root.barVertical ? Math.min(180, H * 0.32) : Math.min(32, H * 0.08)
                let sx = Math.max(0.14, Math.min(0.55, targetW / W))
                let sy = Math.max(0.065, Math.min(0.40, targetH / H))
                const fallbackGap = Math.max(36, (root.barEdge === "left" ? reserved[0] : (root.barEdge === "top" ? reserved[1] : (root.barEdge === "right" ? reserved[2] : reserved[3]))) + inset) - 6
                let dx = root.barEdge === "left" ? -fallbackGap : (root.barEdge === "right" ? fallbackGap : 0)
                let dy = root.barEdge === "top" ? -fallbackGap : (root.barEdge === "bottom" ? fallbackGap : 0)

                const widget = GlobalStates.mediaWidgetAnchors?.[panelWindow.screen?.name] ?? null
                const barWin = widget ? (widget.QsWindow?.window ?? null) : null
                if (widget && widget.visible && widget.width > 0 && widget.height > 0 && barWin && barWin.width > 0 && barWin.height > 0) {
                    const pt = widget.mapToItem(null, 0, 0)
                    const screenW = panelWindow.screen?.width ?? 0
                    const screenH = panelWindow.screen?.height ?? 0
                    const framePx = Config.options.bar.showFrame ? Config.options.bar.frameThickness : 0
                    const floatMargin = Config.options.bar.cornerStyle === 3 ? 5 : 0

                    let barScreenX = 0
                    let barScreenY = 0
                    if (!root.barVertical) {
                        barScreenX = Math.max(0, (screenW - barWin.width) / 2)
                        barScreenY = (root.barEdge === "bottom")
                            ? (screenH - barWin.height - framePx - floatMargin)
                            : (framePx + floatMargin)
                    } else {
                        barScreenY = Math.max(0, (screenH - barWin.height) / 2)
                        barScreenX = (root.barEdge === "right")
                            ? (screenW - barWin.width - framePx - floatMargin)
                            : (framePx + floatMargin)
                    }

                    const wLeft = barScreenX + pt.x
                    const wTop = barScreenY + pt.y
                    const wW = Math.max(32, widget.width)
                    const wH = Math.max(24, root.barVertical ? widget.height : Math.min(widget.height, 32))
                    const wCX = wLeft + widget.width / 2
                    const wCY = wTop + widget.height / 2
                    const wBottom = wCY + wH / 2
                    const wTopEdge = wCY - wH / 2
                    const wRightEdge = wCX + wW / 2
                    const wLeftEdge = wCX - wW / 2

                    sx = Math.max(0.14, Math.min(0.55, wW / W))
                    sy = Math.max(0.065, Math.min(0.40, wH / H))

                    if (!root.barVertical) {
                        dx = wCX - cardCX
                        dy = (root.barEdge === "bottom") ? (wBottom - cardBottom) : (wTopEdge - cardTop)
                    } else {
                        dx = (root.barEdge === "right") ? (wRightEdge - cardRight) : (wLeftEdge - cardLeft)
                        dy = wCY - cardCY
                    }
                }

                panelWindow.closedScaleX = sx
                panelWindow.closedScaleY = sy
                panelWindow.closedSlideX = dx
                panelWindow.closedSlideY = dy
            }

            color: "transparent"
            WlrLayershell.namespace: "quickshell:mediaControls"
            WlrLayershell.layer: WlrLayer.Top
            WlrLayershell.keyboardFocus: (GlobalStates.mediaControlsOpen && !GlobalStates.screenLocked)
                ? (Config.options.bar.media.alwaysVisible ? WlrKeyboardFocus.OnDemand : WlrKeyboardFocus.Exclusive)
                : WlrKeyboardFocus.None

            readonly property real padLeft: root.barEdge === "left" ? Math.ceil(reserved[0] + inset) : 32
            readonly property real padRight: root.barEdge === "right" ? Math.ceil(reserved[2] + inset) : 32
            readonly property real padTop: root.barEdge === "top" ? Math.ceil(reserved[1] + inset) : 32
            readonly property real padBottom: root.barEdge === "bottom" ? Math.ceil(reserved[3] + inset) : 32
            readonly property real winLeft: Math.max(0, Math.round(panelWindow.cardX - panelWindow.padLeft))
            readonly property real winTop: Math.max(0, Math.round(panelWindow.cardY - panelWindow.padTop))

            anchors {
                top: true
                left: true
            }
            margins {
                left: panelWindow.winLeft
                top: panelWindow.winTop
            }
            implicitWidth: Math.max(1, Math.min(panelWindow.screen.width - panelWindow.winLeft, Math.ceil(panelWindow.cardW + (panelWindow.cardX - panelWindow.winLeft) + panelWindow.padRight)))
            implicitHeight: Math.max(1, Math.min(panelWindow.screen.height - panelWindow.winTop, Math.ceil(panelWindow.cardH + (panelWindow.cardY - panelWindow.winTop) + panelWindow.padBottom)))

            mask: Region {
                item: (GlobalStates.mediaControlsOpen && !GlobalStates.screenLocked) ? popupInputArea : null
            }

            function snapHideForLock() {
                if (!panelWindow.isShown && !openAnim.running && !closeAnim.running && !GlobalStates.mediaControlsOpen) return
                openAnim.stop()
                closeAnim.stop()
                panelWindow.isShown = false
                popupContent.opacity = 0
                cardScale.xScale = panelWindow.closedScaleX
                cardScale.yScale = panelWindow.closedScaleY
                cardSlide.x = panelWindow.closedSlideX
                cardSlide.y = panelWindow.closedSlideY
                panelWindow.animRadius = panelWindow.closedRadius
                panelWindow.contentReveal = 0.0
            }

            function playOpen() {
                if (GlobalStates.screenLocked) return
                if (!Config.options.bar.media.alwaysVisible && GlobalFocusGrab.dismissable.length > 0)
                    GlobalFocusGrab.dismiss()
                if (!panelWindow.contentLoaded)
                    panelWindow.contentLoaded = true
                const wasHidden = !panelWindow.isShown || popupContent.opacity <= 0.005
                panelWindow.updateAnchorGeometry()
                closeAnim.stop()
                panelWindow.isShown = true
                if (wasHidden) {
                    popupContent.opacity = 0.01
                    cardScale.xScale = panelWindow.closedScaleX
                    cardScale.yScale = panelWindow.closedScaleY
                    cardSlide.x = panelWindow.closedSlideX
                    cardSlide.y = panelWindow.closedSlideY
                    panelWindow.animRadius = panelWindow.closedRadius
                    panelWindow.contentReveal = 0.0
                }
                openAnim.restart()
                popupContent.forceActiveFocus()
                Qt.callLater(() => {
                    if (GlobalStates.mediaControlsOpen) {
                        popupContent.forceActiveFocus()
                    }
                })
            }

            function playClose() {
                if (GlobalStates.screenLocked) {
                    panelWindow.snapHideForLock()
                    return
                }
                panelWindow.updateAnchorGeometry()
                openAnim.stop()
                if (panelWindow.isShown) {
                    closeAnim.restart()
                }
            }

            Timer {
                id: monitorRefreshTimer
                interval: 900
                repeat: false
                running: true
                onTriggered: HyprlandData.updateMonitors()
            }

            Component.onCompleted: {
                if (GlobalStates.mediaControlsOpen) {
                    Qt.callLater(() => {
                        if (GlobalStates.mediaControlsOpen)
                            panelWindow.playOpen()
                    })
                }
            }
            Connections {
                target: root
                function onPlayerSizePresetChanged() {
                    if (!openAnim.running && !closeAnim.running)
                        Qt.callLater(panelWindow.updateAnchorGeometry)
                }
            }
            Connections {
                target: GlobalStates
                function onMediaControlsOpenChanged() {
                    if (GlobalStates.mediaControlsOpen) panelWindow.playOpen()
                    else panelWindow.playClose()
                }
                function onScreenLockedChanged() {
                    if (GlobalStates.screenLocked) {
                        panelWindow.snapHideForLock()
                        if (GlobalStates.mediaControlsOpen) {
                            GlobalStates.mediaControlsOpen = false
                        }
                    }
                }
                function onOverviewOpenChanged() {
                    if (GlobalStates.overviewOpen && GlobalStates.mediaControlsOpen) GlobalStates.mediaControlsOpen = false
                }
                function onSidebarLeftOpenChanged() {
                    if (GlobalStates.sidebarLeftOpen && GlobalStates.mediaControlsOpen) GlobalStates.mediaControlsOpen = false
                }
                function onSidebarRightOpenChanged() {
                    if (GlobalStates.sidebarRightOpen && GlobalStates.mediaControlsOpen) GlobalStates.mediaControlsOpen = false
                }
                function onSessionOpenChanged() {
                    if (GlobalStates.sessionOpen && GlobalStates.mediaControlsOpen) GlobalStates.mediaControlsOpen = false
                }
            }

            ParallelAnimation {
                id: openAnim
                // Seamless M3 Expressive container-transform glide out of the bar media pill
                NumberAnimation {
                    target: cardSlide
                    property: "x"
                    to: 0
                    duration: Math.round(368 / Appearance.animation.speedScale)
                    easing.type: Easing.BezierSpline
                    easing.bezierCurve: panelWindow.m3ContainerSpring
                }
                NumberAnimation {
                    target: cardSlide
                    property: "y"
                    to: 0
                    duration: Math.round(368 / Appearance.animation.speedScale)
                    easing.type: Easing.BezierSpline
                    easing.bezierCurve: panelWindow.m3ContainerSpring
                }
                // Primary unfolding axis (perpendicular to bar edge) — +3.4% spring bloom
                NumberAnimation {
                    target: cardScale
                    property: root.barVertical ? "xScale" : "yScale"
                    to: 1.0
                    duration: Math.round(376 / Appearance.animation.speedScale)
                    easing.type: Easing.BezierSpline
                    easing.bezierCurve: panelWindow.m3ContainerSpring
                }
                // Secondary axis (parallel to bar edge) — calmer M3 Expressive spatial settle
                NumberAnimation {
                    target: cardScale
                    property: root.barVertical ? "yScale" : "xScale"
                    to: 1.0
                    duration: Math.round(392 / Appearance.animation.speedScale)
                    easing.type: Easing.BezierSpline
                    easing.bezierCurve: Appearance.animationCurves.expressiveDefaultSpatial
                }
                NumberAnimation {
                    target: panelWindow
                    property: "animRadius"
                    to: root.popupRounding
                    duration: Math.round(352 / Appearance.animation.speedScale)
                    easing.type: Easing.BezierSpline
                    easing.bezierCurve: panelWindow.m3RadiusEnter
                }
                // Effects token (zero overshoot) for seamless pill-to-card materialization
                NumberAnimation {
                    target: popupContent
                    property: "opacity"
                    to: 1.0
                    duration: Math.round(72 / Appearance.animation.speedScale)
                    easing.type: Easing.BezierSpline
                    easing.bezierCurve: Appearance.animationCurves.expressiveEffects
                }
                // Staggered inner content depth settle after the pill opens up
                SequentialAnimation {
                    PauseAnimation {
                        duration: Math.round(52 / Appearance.animation.speedScale)
                    }
                    NumberAnimation {
                        target: panelWindow
                        property: "contentReveal"
                        to: 1.0
                        duration: Math.round(320 / Appearance.animation.speedScale)
                        easing.type: Easing.BezierSpline
                        easing.bezierCurve: Appearance.animationCurves.expressiveDefaultSpatial
                    }
                }
            }

            ParallelAnimation {
                id: closeAnim
                onFinished: {
                    if (!GlobalStates.mediaControlsOpen) {
                        panelWindow.isShown = false
                        popupContent.opacity = 0
                    }
                }
                // Smooth M3 Expressive collapse back into the exact bar media pill
                NumberAnimation {
                    target: cardSlide
                    property: "x"
                    to: panelWindow.closedSlideX
                    duration: Math.round(200 / Appearance.animation.speedScale)
                    easing.type: Easing.BezierSpline
                    easing.bezierCurve: panelWindow.m3ContainerExit
                }
                NumberAnimation {
                    target: cardSlide
                    property: "y"
                    to: panelWindow.closedSlideY
                    duration: Math.round(200 / Appearance.animation.speedScale)
                    easing.type: Easing.BezierSpline
                    easing.bezierCurve: panelWindow.m3ContainerExit
                }
                NumberAnimation {
                    target: cardScale
                    property: "xScale"
                    to: panelWindow.closedScaleX
                    duration: Math.round(200 / Appearance.animation.speedScale)
                    easing.type: Easing.BezierSpline
                    easing.bezierCurve: panelWindow.m3ContainerExit
                }
                NumberAnimation {
                    target: cardScale
                    property: "yScale"
                    to: panelWindow.closedScaleY
                    duration: Math.round(200 / Appearance.animation.speedScale)
                    easing.type: Easing.BezierSpline
                    easing.bezierCurve: panelWindow.m3ContainerExit
                }
                NumberAnimation {
                    target: panelWindow
                    property: "animRadius"
                    to: panelWindow.closedRadius
                    duration: Math.round(192 / Appearance.animation.speedScale)
                    easing.type: Easing.BezierSpline
                    easing.bezierCurve: panelWindow.m3RadiusExit
                }
                NumberAnimation {
                    target: panelWindow
                    property: "contentReveal"
                    to: 0.0
                    duration: Math.round(80 / Appearance.animation.speedScale)
                    easing.type: Easing.InCubic
                }
                SequentialAnimation {
                    PauseAnimation {
                        duration: Math.round(116 / Appearance.animation.speedScale)
                    }
                    NumberAnimation {
                        target: popupContent
                        property: "opacity"
                        to: 0.0
                        duration: Math.round(84 / Appearance.animation.speedScale)
                        easing.type: Easing.InCubic
                    }
                }
            }

            // Untransformed input region matching the settled card bounds.
            // Quickshell Region tracks x/y/width/height, not Scale/Translate transforms.
            Item {
                id: popupInputArea
                x: panelWindow.cardX - panelWindow.winLeft
                y: panelWindow.cardY - panelWindow.winTop
                width: popupContent.width
                height: popupContent.height
            }

            // Unified animated popup container with M3 Expressive spring + overshoot headroom
            Item {
                id: popupContent
                z: 1
                x: panelWindow.cardX - panelWindow.winLeft
                y: panelWindow.cardY - panelWindow.winTop
                width: panelWindow.cardW
                height: panelWindow.cardH
                visible: panelWindow.isShown || openAnim.running || closeAnim.running
                opacity: 0
                focus: GlobalStates.mediaControlsOpen

                MouseArea {
                    anchors.fill: parent
                    z: -1
                    acceptedButtons: Qt.AllButtons
                }

                Keys.onPressed: event => {
                    if (!GlobalStates.mediaControlsOpen) return
                    if (event.key === Qt.Key_Escape) {
                        GlobalStates.mediaControlsOpen = false
                        event.accepted = true
                        return
                    }
                    const ctrl = (event.modifiers & Qt.ControlModifier) !== 0
                    if (!ctrl && event.key === Qt.Key_Up) {
                        if (Audio.sink?.audio?.muted) Audio.sink.audio.muted = false
                        Audio.incrementVolume()
                        event.accepted = true
                        return
                    }
                    if (!ctrl && event.key === Qt.Key_Down) {
                        Audio.decrementVolume()
                        event.accepted = true
                        return
                    }
                    if (!panelWindow.hasPlayer) return
                    if (event.key === Qt.Key_Space) {
                        if (!event.isAutoRepeat) mornyeCardLoader.item?.triggerPlayPause()
                        event.accepted = true
                    } else if (ctrl && (
                        event.key === Qt.Key_Left
                        || event.key === Qt.Key_Less
                        || event.key === Qt.Key_Comma
                        || event.key === 0x0411
                        || event.key === 0x0431
                    )) {
                        if (!event.isAutoRepeat) mornyeCardLoader.item?.triggerPrevious()
                        event.accepted = true
                    } else if (ctrl && (
                        event.key === Qt.Key_Right
                        || event.key === Qt.Key_Greater
                        || event.key === Qt.Key_Period
                        || event.key === 0x042e
                        || event.key === 0x044e
                    )) {
                        if (!event.isAutoRepeat) mornyeCardLoader.item?.triggerNext()
                        event.accepted = true
                    } else if (!ctrl && event.key === Qt.Key_Left) {
                        mornyeCardLoader.item?.triggerSeekBy(-5, event.isAutoRepeat)
                        event.accepted = true
                    } else if (!ctrl && event.key === Qt.Key_Right) {
                        mornyeCardLoader.item?.triggerSeekBy(5, event.isAutoRepeat)
                        event.accepted = true
                    } else if (!ctrl && !(event.modifiers & Qt.AltModifier) && event.key === Qt.Key_Tab) {
                        if (!event.isAutoRepeat) {
                            const shift = (event.modifiers & Qt.ShiftModifier) !== 0
                            root.cyclePlayer(shift ? -1 : 1)
                        }
                        event.accepted = true
                    } else if (!ctrl && !(event.modifiers & Qt.AltModifier) && event.key === Qt.Key_Backtab) {
                        if (!event.isAutoRepeat) root.cyclePlayer(-1)
                        event.accepted = true
                    }
                }

                transform: [
                    Scale {
                        id: cardScale
                        origin.x: root.barEdge === "left" ? 0 : (root.barEdge === "right" ? popupContent.width : popupContent.width / 2)
                        origin.y: root.barEdge === "top" ? 0 : (root.barEdge === "bottom" ? popupContent.height : popupContent.height / 2)
                        xScale: panelWindow.closedScaleX
                        yScale: panelWindow.closedScaleY
                    },
                    Translate {
                        id: cardSlide
                        x: panelWindow.closedSlideX
                        y: panelWindow.closedSlideY
                    }
                ]

                // Active player: Mornye 1:1 card sliding smoothly from the bar edge
                Loader {
                    id: mornyeCardLoader
                    anchors.fill: parent
                    active: panelWindow.contentLoaded && panelWindow.hasPlayer
                    visible: panelWindow.hasPlayer
                    sourceComponent: MornyePlayerCard {
                        anchors.fill: parent
                        popupOpen: GlobalStates.mediaControlsOpen
                        animatingPopup: openAnim.running || closeAnim.running
                        sizePreset: root.playerSizePreset
                        barEdge: root.barEdge
                        contentReveal: panelWindow.contentReveal
                        player: root.displayedPlayer ?? MprisController.activePlayer
                        players: root.meaningfulPlayers
                        trackQuality: root.trackQuality
                        qualityLoading: root.qualityLoading
                        radius: Math.min(panelWindow.animRadius, Math.min(width, height) / 2)
                        onSelectPlayer: targetPlayer => root.selectPlayer(targetPlayer)
                    }
                }

                // No active player placeholder
                Rectangle {
                    id: placeholderBackground
                    visible: !panelWindow.hasPlayer
                    anchors.fill: parent
                    color: Appearance.colors.colLayer0
                    radius: Math.min(panelWindow.animRadius, Math.min(width, height) / 2)
                    border.width: 1
                    border.color: Appearance.colors.colLayer0Border
                    property real padding: 20
                    implicitWidth: placeholderLayout.implicitWidth + padding * 2
                    implicitHeight: placeholderLayout.implicitHeight + padding * 2

                    ColumnLayout {
                        id: placeholderLayout
                        anchors.centerIn: parent

                        StyledText {
                            text: Translation.tr("No active player")
                            font.pixelSize: Appearance.font.pixelSize.large
                        }
                        StyledText {
                            color: Appearance.colors.colSubtext
                            text: Translation.tr("Make sure your player has MPRIS support\nor try turning off duplicate player filtering")
                            font.pixelSize: Appearance.font.pixelSize.small
                        }
                    }
                }
            }
    }

    IpcHandler {
        target: "mediaControls"

        function toggle(): void {
            GlobalStates.mediaControlsOpen = !GlobalStates.mediaControlsOpen;
            if (GlobalStates.mediaControlsOpen)
                Notifications.timeoutAll();
        }

        function close(): void {
            GlobalStates.mediaControlsOpen = false;
        }

        function open(): void {
            GlobalStates.mediaControlsOpen = true;
            Notifications.timeoutAll();
        }
    }

    CompositorGlobalShortcut {
        name: "mediaControlsToggle"
        description: "Toggles media controls on press"

        onPressed: {
            GlobalStates.mediaControlsOpen = !GlobalStates.mediaControlsOpen;
        }
    }
    CompositorGlobalShortcut {
        name: "mediaControlsOpen"
        description: "Opens media controls on press"

        onPressed: {
            GlobalStates.mediaControlsOpen = true;
        }
    }
    CompositorGlobalShortcut {
        name: "mediaControlsClose"
        description: "Closes media controls on press"

        onPressed: {
            GlobalStates.mediaControlsOpen = false;
        }
    }

    Timer {
        id: mediaHoldTimer
        interval: 250
        repeat: false
        property bool triggered: false
        onTriggered: {
            triggered = true;
            Hyprland.dispatch('hl.dsp.exec_cmd("mornye")');
        }
    }

    CompositorGlobalShortcut {
        name: "mediaControlsTapHold"
        description: "Toggles media controls on short tap, launches mornye on hold"

        onPressed: {
            mediaHoldTimer.triggered = false;
            mediaHoldTimer.restart();
        }

        onReleased: {
            mediaHoldTimer.stop();
            if (!mediaHoldTimer.triggered) {
                GlobalStates.mediaControlsOpen = !GlobalStates.mediaControlsOpen;
                if (GlobalStates.mediaControlsOpen)
                    Notifications.timeoutAll();
            }
            mediaHoldTimer.triggered = false;
        }
    }
}
