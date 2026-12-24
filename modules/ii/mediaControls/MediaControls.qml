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
    property bool popupMounted: GlobalStates.mediaControlsOpen
    property string trackQuality: ""
    property bool qualityLoading: false
    property var _qualityCache: ({})
    property var _qualityCacheOrder: []
    property string _pendingQualityKey: ""
    readonly property MprisPlayer activePlayer: MprisController.activePlayer
    readonly property var realPlayers: MprisController.players
    readonly property var meaningfulPlayers: {
        const preferred = Config.options.bar.media.preferredPlayer.trim().toLowerCase()
        if (preferred.length === 0) return filterDuplicatePlayers(realPlayers)
        const filtered = realPlayers.filter(p =>
            (p.identity ?? "").toLowerCase().includes(preferred) ||
            (p.desktopEntry ?? "").toLowerCase().includes(preferred)
        )
        if (filtered.length === 0) return filterDuplicatePlayers(realPlayers)
        return filterDuplicatePlayers(filtered)
    }
    readonly property MprisPlayer displayedPlayer: {
        const list = root.meaningfulPlayers
        if (list.length === 0) return null
        if (root.activePlayer && list.indexOf(root.activePlayer) !== -1) return root.activePlayer
        return list[0]
    }
    property real popupRounding: Math.max(18, Appearance.rounding.screenRounding - Appearance.sizes.hyprlandGapsOut + 5)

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
                let p2 = players[j];
                if (p1.trackTitle && p2.trackTitle && (p1.trackTitle.includes(p2.trackTitle) || p2.trackTitle.includes(p1.trackTitle)) || (Math.abs(p1.position - p2.position) <= 2 && Math.abs(p1.length - p2.length) <= 2)) {
                    group.push(j);
                }
            }

            let chosenIdx = group.find(idx => players[idx].trackArtUrl && players[idx].trackArtUrl.length > 0);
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

    function refreshTrackQuality() {
        if (!GlobalStates.mediaControlsOpen && !root.popupMounted) {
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

    Timer {
        id: qualityDebounce
        interval: 35
        onTriggered: root.refreshTrackQuality()
    }

    onDisplayedPlayerChanged: {
        if (GlobalStates.mediaControlsOpen || root.popupMounted) {
            qualityDebounce.restart()
        }
    }

    Connections {
        target: root.displayedPlayer
        function onTrackTitleChanged() {
            if (GlobalStates.mediaControlsOpen || root.popupMounted)
                qualityDebounce.restart()
        }
        function onTrackArtistChanged() {
            if (GlobalStates.mediaControlsOpen || root.popupMounted)
                qualityDebounce.restart()
        }
        function onTrackAlbumChanged() {
            if (GlobalStates.mediaControlsOpen || root.popupMounted)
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
                if (!root.popupMounted) {
                    root.popupMounted = true
                } else if (mediaControlsLoader.item) {
                    mediaControlsLoader.item.playOpen()
                }
            } else {
                qualityDebounce.stop()
                qualityProc.running = false
                if (mediaControlsLoader.item) {
                    mediaControlsLoader.item.playClose()
                } else {
                    root.popupMounted = false
                }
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

    Loader {
        id: mediaControlsLoader
        active: root.popupMounted

        sourceComponent: PanelWindow {
            id: panelWindow
            visible: true

            exclusionMode: ExclusionMode.Ignore
            exclusiveZone: 0

            readonly property real cardMargin: 0
            readonly property real slideRoom: 44
            readonly property real overshootRoom: 16
            readonly property real padLeft: root.barEdge === "left" ? slideRoom : overshootRoom
            readonly property real padRight: root.barEdge === "right" ? slideRoom : overshootRoom
            readonly property real padTop: root.barEdge === "top" ? slideRoom : overshootRoom
            readonly property real padBottom: root.barEdge === "bottom" ? slideRoom : overshootRoom
            readonly property real closedSlideX: root.barEdge === "left" ? -slideRoom : (root.barEdge === "right" ? slideRoom : 0)
            readonly property real closedSlideY: root.barEdge === "top" ? -slideRoom : (root.barEdge === "bottom" ? slideRoom : 0)
            readonly property real closedScaleX: root.barVertical ? 0.66 : 0.74
            readonly property real closedScaleY: root.barVertical ? 0.74 : 0.66
            readonly property real closedRadius: root.popupRounding + 18
            property real animRadius: closedRadius
            readonly property real cardWidth: Math.min(800, panelWindow.screen.width - 24)
            readonly property real cardHeight: Math.min(480, panelWindow.screen.height - root.barThickness - 32)
            readonly property bool hasPlayer: root.displayedPlayer !== null

            implicitWidth: (hasPlayer ? cardWidth : placeholderBackground.implicitWidth) + padLeft + padRight
            implicitHeight: (hasPlayer ? cardHeight : placeholderBackground.implicitHeight) + padTop + padBottom
            color: "transparent"
            WlrLayershell.namespace: "quickshell:mediaControls"
            WlrLayershell.keyboardFocus: GlobalStates.mediaControlsOpen ? WlrKeyboardFocus.OnDemand : WlrKeyboardFocus.None

            anchors {
                top: true
                left: true
            }

            readonly property real inset: Math.max(8, Config.options.hyprland.general.gapsOut)
            readonly property var reserved: {
                const monitor = HyprlandData.monitors.find(m => m.name === panelWindow.screen.name)
                const base = monitor?.reserved ? [monitor.reserved[0], monitor.reserved[1], monitor.reserved[2], monitor.reserved[3]] : [0, 0, 0, 0]
                // Account for floating/bottom bar height + Hyprland gaps even when frame reserve is thin
                const barExtent = root.barThickness + (Config.options.bar.cornerStyle === 3 ? 28 : 6)
                if (root.barEdge === "left") base[0] = Math.max(base[0], barExtent)
                else if (root.barEdge === "top") base[1] = Math.max(base[1], barExtent)
                else if (root.barEdge === "right") base[2] = Math.max(base[2], barExtent)
                else base[3] = Math.max(base[3], barExtent)
                return base
            }
            readonly property real minX: reserved[0] + inset - panelWindow.padLeft
            readonly property real maxX: panelWindow.screen.width - reserved[2] - inset - panelWindow.implicitWidth + panelWindow.padRight
            readonly property real minY: reserved[1] + inset - panelWindow.padTop
            readonly property real maxY: panelWindow.screen.height - reserved[3] - inset - panelWindow.implicitHeight + panelWindow.padBottom

            margins {
                top: {
                    let y = (panelWindow.minY + panelWindow.maxY) / 2
                    if (root.barEdge === "top") y = panelWindow.minY
                    else if (root.barEdge === "bottom") y = panelWindow.maxY
                    else if (root.mediaPosition === "left") y = panelWindow.minY
                    else if (root.mediaPosition === "right") y = panelWindow.maxY
                    return Math.max(0, y)
                }
                left: {
                    let x = (panelWindow.minX + panelWindow.maxX) / 2
                    if (root.barEdge === "left") x = panelWindow.minX
                    else if (root.barEdge === "right") x = panelWindow.maxX
                    else if (root.mediaPosition === "left") x = panelWindow.minX
                    else if (root.mediaPosition === "right") x = panelWindow.maxX
                    return Math.max(0, x)
                }
            }

            mask: Region {
                item: GlobalStates.mediaControlsOpen ? popupInputArea : null
            }

            function playOpen() {
                closeAnim.stop()
                if (!Config.options.bar.media.alwaysVisible)
                    GlobalFocusGrab.addDismissable(panelWindow)
                openAnim.restart()
                popupContent.forceActiveFocus()
            }

            function playClose() {
                openAnim.stop()
                if (!Config.options.bar.media.alwaysVisible)
                    GlobalFocusGrab.removeDismissable(panelWindow)
                closeAnim.restart()
            }

            Component.onCompleted: {
                HyprlandData.updateMonitors()
                playOpen()
            }
            Component.onDestruction: {
                if (!Config.options.bar.media.alwaysVisible)
                    GlobalFocusGrab.removeDismissable(panelWindow);
            }
            Connections {
                target: GlobalFocusGrab
                function onDismissed() {
                    if (!Config.options.bar.media.alwaysVisible)
                        GlobalStates.mediaControlsOpen = false;
                }
            }

            ParallelAnimation {
                id: openAnim
                NumberAnimation {
                    target: cardSlide
                    property: root.barVertical ? "x" : "y"
                    to: 0
                    duration: 420
                    easing.type: Easing.BezierSpline
                    easing.bezierCurve: Appearance.animationCurves.expressiveDefaultSpatial
                }
                NumberAnimation {
                    target: cardScale
                    property: "xScale"
                    to: 1.0
                    duration: 420
                    easing.type: Easing.BezierSpline
                    easing.bezierCurve: Appearance.animationCurves.expressiveDefaultSpatial
                }
                NumberAnimation {
                    target: cardScale
                    property: "yScale"
                    to: 1.0
                    duration: 440
                    easing.type: Easing.BezierSpline
                    easing.bezierCurve: Appearance.animationCurves.expressiveDefaultSpatial
                }
                NumberAnimation {
                    target: panelWindow
                    property: "animRadius"
                    to: root.popupRounding
                    duration: 420
                    easing.type: Easing.BezierSpline
                    easing.bezierCurve: Appearance.animationCurves.expressiveDefaultSpatial
                }
                NumberAnimation {
                    target: popupContent
                    property: "opacity"
                    to: 1.0
                    duration: 180
                    easing.type: Easing.BezierSpline
                    easing.bezierCurve: Appearance.animationCurves.expressiveEffects
                }
                SequentialAnimation {
                    PauseAnimation {
                        duration: 45
                    }
                    NumberAnimation {
                        target: mornyeCard
                        property: "contentReveal"
                        to: 1.0
                        duration: 340
                        easing.type: Easing.BezierSpline
                        easing.bezierCurve: Appearance.animationCurves.expressiveDefaultSpatial
                    }
                }
            }

            ParallelAnimation {
                id: closeAnim
                onFinished: {
                    if (!GlobalStates.mediaControlsOpen) {
                        root.popupMounted = false
                    }
                }
                NumberAnimation {
                    target: cardSlide
                    property: root.barVertical ? "x" : "y"
                    to: root.barVertical ? panelWindow.closedSlideX : panelWindow.closedSlideY
                    duration: 250
                    easing.type: Easing.BezierSpline
                    easing.bezierCurve: Appearance.animationCurves.emphasizedAccel
                }
                NumberAnimation {
                    target: cardScale
                    property: "xScale"
                    to: panelWindow.closedScaleX
                    duration: 250
                    easing.type: Easing.BezierSpline
                    easing.bezierCurve: Appearance.animationCurves.emphasizedAccel
                }
                NumberAnimation {
                    target: cardScale
                    property: "yScale"
                    to: panelWindow.closedScaleY
                    duration: 250
                    easing.type: Easing.BezierSpline
                    easing.bezierCurve: Appearance.animationCurves.emphasizedAccel
                }
                NumberAnimation {
                    target: panelWindow
                    property: "animRadius"
                    to: panelWindow.closedRadius
                    duration: 250
                    easing.type: Easing.BezierSpline
                    easing.bezierCurve: Appearance.animationCurves.emphasizedAccel
                }
                NumberAnimation {
                    target: mornyeCard
                    property: "contentReveal"
                    to: 0.0
                    duration: 180
                    easing.type: Easing.InCubic
                }
                SequentialAnimation {
                    PauseAnimation {
                        duration: 55
                    }
                    NumberAnimation {
                        target: popupContent
                        property: "opacity"
                        to: 0.0
                        duration: 175
                        easing.type: Easing.InCubic
                    }
                }
            }

            // Untransformed input region matching the settled card bounds.
            // Quickshell Region tracks x/y/width/height, not Scale/Translate transforms.
            Item {
                id: popupInputArea
                x: panelWindow.padLeft
                y: panelWindow.padTop
                width: popupContent.width
                height: popupContent.height
            }

            // Unified animated popup container with M3 Expressive spring + overshoot headroom
            Item {
                id: popupContent
                x: panelWindow.padLeft
                y: panelWindow.padTop
                width: panelWindow.hasPlayer ? panelWindow.cardWidth : placeholderBackground.implicitWidth
                height: panelWindow.hasPlayer ? panelWindow.cardHeight : placeholderBackground.implicitHeight
                opacity: 0
                focus: GlobalStates.mediaControlsOpen

                Keys.onPressed: event => {
                    if (!GlobalStates.mediaControlsOpen) return
                    if (event.key === Qt.Key_Escape) {
                        GlobalStates.mediaControlsOpen = false
                        event.accepted = true
                        return
                    }
                    if (!panelWindow.hasPlayer) return
                    if (event.key === Qt.Key_Space) {
                        if (!event.isAutoRepeat) mornyeCard.triggerPlayPause()
                        event.accepted = true
                    } else if (event.key === Qt.Key_Left) {
                        if (!event.isAutoRepeat) mornyeCard.triggerPrevious()
                        event.accepted = true
                    } else if (event.key === Qt.Key_Right) {
                        if (!event.isAutoRepeat) mornyeCard.triggerNext()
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
                MornyePlayerCard {
                    id: mornyeCard
                    visible: panelWindow.hasPlayer
                    popupOpen: GlobalStates.mediaControlsOpen
                    anchors.fill: parent
                    player: root.displayedPlayer ?? MprisController.activePlayer
                    players: root.meaningfulPlayers
                    trackQuality: root.trackQuality
                    qualityLoading: root.qualityLoading
                    radius: Math.max(0, panelWindow.animRadius)
                    contentReveal: 0.0
                    onSelectPlayer: targetPlayer => {
                        if (targetPlayer) MprisController.manualPlayer = targetPlayer
                    }
                }

                // No active player placeholder
                Rectangle {
                    id: placeholderBackground
                    visible: !panelWindow.hasPlayer
                    anchors.fill: parent
                    color: Appearance.colors.colLayer0
                    radius: Math.max(0, panelWindow.animRadius)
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
}
