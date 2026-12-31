pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Effects
import QtQuick.Layouts
import Qt5Compat.GraphicalEffects
import Quickshell
import Quickshell.Io
import Quickshell.Widgets
import Quickshell.Services.Mpris
import qs.modules.common
import qs.modules.common.widgets
import qs.modules.common.functions
import qs.services

/**
 * 1:1 Mornye Material 3 Expressive Now Playing card for the bottom bar popup:
 * - Clean low-resolution blurred artwork backdrop (cached layer texture, no shadows)
 * - Left column: rounded album cover with crossfade, title/subtitle, straight M3
 *   seek bar, timestamps + track info pill, wide 3-button press-squish transport row
 * - Right column: MornyeLyricsPane with soft edge fade & word-by-word sweep
 */
Item {
    id: root

    required property MprisPlayer player
    property var players: []
    property bool popupOpen: true
    property bool animatingPopup: false
    property string trackQuality: ""
    property bool qualityLoading: false
    property real radius: 22
    property string sizePreset: "medium"
    readonly property bool isSmall: root.sizePreset === "small"
    readonly property bool isLarge: root.sizePreset === "large"
    readonly property real leftMarginPx: root.isSmall ? 22 : (root.isLarge ? 36 : 30)
    readonly property real lyricsLeftMarginPx: root.isSmall ? 28 : (root.isLarge ? 48 : 42)
    readonly property real rightMarginPx: root.isSmall ? 18 : (root.isLarge ? 28 : 24)
    readonly property real presetCoverSize: root.isSmall ? 220 : (root.isLarge ? 344 : 276)
    readonly property real nonCoverBudget: root.isSmall ? 166 : (root.isLarge ? 224 : 190)
    readonly property real coverSize: cardSurface.height > 0 ? Math.max(140, Math.min(root.presetCoverSize, Math.floor(cardSurface.height - root.nonCoverBudget))) : root.presetCoverSize
    readonly property real coverRadius: root.isSmall ? 18 : (root.isLarge ? 26 : 22)
    readonly property int coverSourcePx: root.isSmall ? 260 : (root.isLarge ? 440 : 300)
    readonly property real coverPlaceholderIconSize: root.isSmall ? 52 : (root.isLarge ? 78 : 64)
    readonly property real spacerAfterCover: root.isSmall ? 9 : (root.isLarge ? 14 : 12)
    readonly property int titleFontSize: root.isSmall ? 14 : (root.isLarge ? 19 : 16)
    readonly property int subtitleFontSize: root.isSmall ? 11 : (root.isLarge ? 14 : 12)
    readonly property real spacerBeforeSeek: root.isSmall ? 4 : (root.isLarge ? 8 : 6)
    readonly property real timeRowHeight: root.isSmall ? 20 : (root.isLarge ? 24 : 22)
    readonly property int timeFontSize: root.isSmall ? 10 : (root.isLarge ? 12 : 11)
    readonly property real infoPillHeight: root.isSmall ? 18 : (root.isLarge ? 22 : 20)
    readonly property int infoPillIconSize: root.isSmall ? 11 : (root.isLarge ? 13 : 12)
    readonly property int infoPillFontSize: root.isSmall ? 10 : (root.isLarge ? 11 : 10)
    readonly property real spacerBeforeTransport: root.isSmall ? 9 : (root.isLarge ? 14 : 12)
    readonly property real transportHeight: root.isSmall ? 40 : (root.isLarge ? 56 : 48)
    readonly property real transportSpacing: root.isSmall ? 6 : (root.isLarge ? 10 : 8)
    readonly property real transportRadius: root.isSmall ? 13 : (root.isLarge ? 17 : 15)
    readonly property real transportPlayPausedRadius: root.transportHeight / 2
    readonly property int transportSideIconSize: root.isSmall ? 22 : (root.isLarge ? 30 : 26)
    readonly property int transportPlayIconSize: root.isSmall ? 26 : (root.isLarge ? 35 : 30)
    readonly property real switcherHeight: root.isSmall ? 28 : (root.isLarge ? 36 : 32)
    readonly property real switcherTopMargin: root.isSmall ? 14 : (root.isLarge ? 22 : 18)
    readonly property real switcherTabHeight: root.switcherHeight - 6
    readonly property real switcherTabPadH: root.isSmall ? 16 : (root.isLarge ? 24 : 20)
    readonly property int switcherFontSize: root.isSmall ? 11 : (root.isLarge ? 13 : 12)
    readonly property real switcherDotSize: root.isSmall ? 4 : (root.isLarge ? 6 : 5)
    readonly property real switcherMaxTabCap: root.isSmall ? 120 : (root.isLarge ? 168 : 140)
    property string barEdge: "bottom"
    property real contentReveal: 1.0
    readonly property real _revealDirX: barEdge === "left" ? -1 : (barEdge === "right" ? 1 : 0)
    readonly property real _revealDirY: barEdge === "top" ? -1 : (barEdge === "bottom" ? 1 : 0)
    readonly property real _revealDelta: 1.0 - root.contentReveal
    signal selectPlayer(var targetPlayer)

    function _flashTransportSlot(slot) {
        transportRow.pressedSlot = slot
        keyPressFeedbackTimer.restart()
    }
    function _captureTrackIdentity() {
        root._trackedPlayer = root.player
        root._trackedTitle = String(root.player?.trackTitle ?? "")
        root._trackedTrackId = String(root.player?.metadata?.["mpris:trackid"] ?? "")
        root._trackedUrl = String(root.player?.metadata?.["xesam:url"] ?? "")
    }
    function _beginTrackReset(expectPendingSwitch) {
        const prevPos = Math.max(root.displayedPos, root._posAnchor)
        const now = Date.now()
        root.displayedPos = 0
        root._posAnchor = 0
        root._posAnchorTime = now
        root._unsyncedSyncTick = 0
        root._trackResetAt = now
        seekSlider.resetForTrackChange()
        root._resetHoldUntil = seekSlider.returningToStart ? (now + 360) : 0
        if (root.popupOpen && root.player === LyricsService.activePlayer) {
            LyricsService.notifyTrackReset(prevPos)
        }
        if (expectPendingSwitch) {
            trackSkipFallbackTimer.restart()
        } else {
            trackSkipFallbackTimer.stop()
        }
    }
    function _invokePrevious() {
        if (!(root.player?.canGoPrevious ?? false)) return
        root._beginTrackReset(true)
        root.player.previous()
        if (root.player === LyricsService.activePlayer) {
            LyricsService.scheduleResync()
        }
    }
    function _invokeNext() {
        if (!(root.player?.canGoNext ?? false)) return
        root._beginTrackReset(true)
        root.player.next()
    }
    function triggerPrevious() {
        if (!(root.player?.canGoPrevious ?? false)) return
        root._flashTransportSlot(0)
        root._invokePrevious()
    }
    function triggerPlayPause() {
        if (!(root.player?.canTogglePlaying ?? true)) return
        root._flashTransportSlot(1)
        MprisController.togglePlayer(root.player)
    }
    function triggerNext() {
        if (!(root.player?.canGoNext ?? false)) return
        root._flashTransportSlot(2)
        root._invokeNext()
    }
    function triggerSeekBy(deltaSeconds, isAutoRepeat) {
        if (!root.player || !(root.player.canSeek ?? false)) return
        if (isAutoRepeat && seekSlider.returningToStart && Date.now() < root._resetHoldUntil) {
            return
        }
        if (!isAutoRepeat) {
            seekSlider.returningToStart = false
            root._resetHoldUntil = 0
        }
        let basePos = root.displayedPos
        if (root.player === LyricsService.activePlayer && LyricsService.hasPositionSync) {
            basePos = Math.max(0, LyricsService.currentPosition())
        } else if (root.isPlaying) {
            const elapsed = Math.max(0, (Date.now() - root._posAnchorTime) / 1000.0)
            const rate = (root.player.rate > 0 && isFinite(root.player.rate)) ? root.player.rate : 1.0
            basePos = root._posAnchor + elapsed * rate
        }
        const maxSec = root.trackLength > 0 ? Math.max(0, root.trackLength - 0.1) : 999999
        const targetSec = Math.max(0, Math.min(maxSec, basePos + deltaSeconds))
        const actualDelta = targetSec - basePos
        if ((deltaSeconds > 0 && actualDelta < 0.05) || (deltaSeconds < 0 && actualDelta > -0.05)) {
            return
        }
        root._trackResetAt = 0
        if (root.player === LyricsService.activePlayer) {
            LyricsService.notifySeek(targetSec)
        }
        root.player.position = targetSec
        root.displayedPos = targetSec
        root._posAnchor = targetSec
        root._posAnchorTime = Date.now()
        root._unsyncedSyncTick = 0
        if (Math.round(Math.abs(actualDelta)) >= 1) {
            seekSlider.showSeekFeedback(actualDelta)
        }
    }

    function shortPlayerName(p) {
        let raw = String(p?.identity || p?.desktopEntry || Translation.tr("Player")).trim()
        raw = raw.replace(/^Mozilla\s+/i, "")
                 .replace(/^Google\s+/i, "")
                 .replace(/\s+(Desktop|Web Browser|Browser|Media Player)$/i, "")
                 .trim()
        if (raw.length === 0) return Translation.tr("Player")
        return raw.charAt(0).toUpperCase() + raw.slice(1)
    }

    // --- Cover Art Download & Stable Caching (no flash between tracks) ---
    readonly property string artUrl: root.player?.trackArtUrl ?? ""
    readonly property string artFilePath: root.artUrl.length > 0 ? `${Directories.coverArt}/${Qt.md5(root.artUrl)}` : ""

    property string displayedArtFilePath: ""
    property string colorSourceFilePath: ""
    property bool _pendingArtSync: false
    readonly property bool hasArt: root.displayedArtFilePath.length > 0

    function syncArt() {
        if (!root.popupOpen) {
            root._pendingArtSync = true
            return
        }
        root._pendingArtSync = false
        if (!root.artUrl || root.artUrl.length === 0) {
            root.displayedArtFilePath = ""
            root.colorSourceFilePath = ""
            return
        }
        if (root.artUrl.startsWith("data:")) {
            root.displayedArtFilePath = root.artUrl
            root.colorSourceFilePath = ""
            return
        }
        if (root.artUrl.startsWith("file:/")) {
            root.displayedArtFilePath = root.artUrl
            root.colorSourceFilePath = root.artUrl
            return
        }
        if (root.artUrl.startsWith("/")) {
            const url = "file://" + root.artUrl
            root.displayedArtFilePath = url
            root.colorSourceFilePath = url
            return
        }
        // Keep previous local cover visible until download completes -> zero flash
        if (root.artUrl.startsWith("http://") || root.artUrl.startsWith("https://")) {
            coverArtDownloader.targetUrl = root.artUrl
            coverArtDownloader.targetPath = root.artFilePath
            coverArtDownloader.running = false
            coverArtDownloader.running = true
            return
        }
        root.displayedArtFilePath = root.artUrl
        root.colorSourceFilePath = root.artUrl
    }

    onPopupOpenChanged: {
        if (root.popupOpen) {
            root.syncPosition()
            if (root._pendingArtSync) root.syncArt()
        } else {
            root._resetHoldUntil = 0
            seekSlider.returningToStart = false
            trackSkipFallbackTimer.stop()
            seekSlider.hideSeekFeedback()
        }
    }

    onPlayerChanged: {
        root._captureTrackIdentity()
        root._trackResetAt = 0
        root._resetHoldUntil = 0
        seekSlider.returningToStart = false
        trackSkipFallbackTimer.stop()
        if (root.popupOpen) {
            root.syncPosition()
            seekSlider.hideSeekFeedback()
        } else {
            root._pendingArtSync = true
        }
    }

    onArtUrlChanged: root.syncArt()
    Component.onCompleted: {
        root._captureTrackIdentity()
        root.syncArt()
        root.syncPosition()
    }

    Process {
        id: coverArtDownloader
        property string targetUrl: ""
        property string targetPath: ""
        command: ["bash", "-c", "mkdir -p \"$(dirname \"$2\")\" && (test -f \"$2\" || curl -4 -sSL \"$1\" -o \"$2\")", "_", targetUrl, targetPath]
        onExited: (exitCode) => {
            if (!root.popupOpen) {
                root._pendingArtSync = true
                return
            }
            if (exitCode === 0 && targetPath === root.artFilePath) {
                const resolved = Qt.resolvedUrl(targetPath)
                root.displayedArtFilePath = resolved
                root.colorSourceFilePath = resolved
            } else if (targetPath === root.artFilePath) {
                root.displayedArtFilePath = ""
                root.colorSourceFilePath = ""
            }
        }
    }

    // --- Artwork Color Palette ---
    ColorQuantizer {
        id: colorQuantizer
        source: root.colorSourceFilePath.startsWith("data:") ? "" : root.colorSourceFilePath
        depth: 2
        rescaleSize: 24
    }

    MornyeColorScheme {
        id: colorScheme
        paletteColors: colorQuantizer.colors
        dark: Appearance.m3colors.darkmode
        fallbackColor: Appearance.colors.colPrimary
    }

    // --- Lightweight Position Clock (1 Hz only while playing & not scrubbing) ---
    property real displayedPos: 0
    property real _posAnchor: 0
    property real _posAnchorTime: Date.now()
    property int _unsyncedSyncTick: 0
    property double _trackResetAt: 0
    property double _resetHoldUntil: 0
    property var _trackedPlayer: null
    property string _trackedTitle: ""
    property string _trackedTrackId: ""
    property string _trackedUrl: ""
    readonly property string _trackIdentityKey: `${root.player?.trackTitle ?? ""}|${String(root.player?.metadata?.["mpris:trackid"] ?? "")}|${String(root.player?.metadata?.["xesam:url"] ?? "")}`
    readonly property real trackLength: Math.max(0, root.player?.length ?? 0)
    readonly property bool isPlaying: root.player?.isPlaying ?? false

    onIsPlayingChanged: {
        if (root.player === LyricsService.activePlayer && LyricsService.hasPositionSync) return
        if (!root.isPlaying) {
            root._posAnchor = root.displayedPos
        }
        root._posAnchorTime = Date.now()
    }

    on_TrackIdentityKeyChanged: {
        if (root._trackedPlayer !== root.player) {
            root._captureTrackIdentity()
            return
        }
        const newTitle = String(root.player?.trackTitle ?? "")
        const newId = String(root.player?.metadata?.["mpris:trackid"] ?? "")
        const newUrl = String(root.player?.metadata?.["xesam:url"] ?? "")
        const titleChanged = (newTitle !== root._trackedTitle)
        const idChanged = (root._trackedTrackId.length > 0 && newId.length > 0 && newId !== root._trackedTrackId)
        const urlChanged = (root._trackedUrl.length > 0 && newUrl.length > 0 && newUrl !== root._trackedUrl)
        root._trackedTitle = newTitle
        if (newId.length > 0) root._trackedTrackId = newId
        if (newUrl.length > 0) root._trackedUrl = newUrl
        if (titleChanged || idChanged || urlChanged) {
            if (root.popupOpen) {
                root._beginTrackReset(false)
            } else {
                const now = Date.now()
                root.displayedPos = 0
                root._posAnchor = 0
                root._posAnchorTime = now
                root._unsyncedSyncTick = 0
                root._trackResetAt = now
            }
        }
    }

    Timer {
        id: trackSkipFallbackTimer
        interval: 500
        repeat: false
        onTriggered: {
            if (!root.popupOpen || !root.player) return
            if (root.player === LyricsService.activePlayer && String(root.player.dbusName ?? "").length > 0) {
                LyricsService.resync()
            } else {
                root.syncPosition()
            }
        }
    }

    function syncPosition() {
        if (!root.player) {
            root.displayedPos = 0
            root._posAnchor = 0
            root._posAnchorTime = Date.now()
            root._unsyncedSyncTick = 0
            return
        }
        const useAuthoritative = (root.player === LyricsService.activePlayer && LyricsService.hasPositionSync)
        if (!useAuthoritative && root._trackResetAt > 0 && (Date.now() - root._trackResetAt) < 800) {
            root.displayedPos = 0
            root._posAnchor = 0
            root._posAnchorTime = Date.now()
            root._unsyncedSyncTick = 0
            return
        }
        const rawPos = useAuthoritative ? LyricsService.currentPosition() : (root.player.position ?? 0)
        const clamped = Math.max(0, Math.min(root.trackLength > 0 ? root.trackLength : 999999, rawPos))
        root.displayedPos = clamped
        root._posAnchor = clamped
        root._posAnchorTime = Date.now()
        root._unsyncedSyncTick = 0
    }

    Connections {
        target: LyricsService
        enabled: root.popupOpen && root.player === LyricsService.activePlayer
        function onBasePositionChanged() {
            if (!seekSlider.scrubbing && LyricsService.hasPositionSync) {
                const p = Math.max(0, LyricsService.currentPosition())
                const clamped = root.trackLength > 0 ? Math.min(root.trackLength, p) : p
                root.displayedPos = clamped
                root._posAnchor = clamped
                root._posAnchorTime = Date.now()
            }
        }
        function onBaseTimeChanged() {
            if (!seekSlider.scrubbing && LyricsService.hasPositionSync) {
                const p = Math.max(0, LyricsService.currentPosition())
                const clamped = root.trackLength > 0 ? Math.min(root.trackLength, p) : p
                root.displayedPos = clamped
                root._posAnchor = clamped
                root._posAnchorTime = Date.now()
            }
        }
    }

    Timer {
        interval: 1000
        repeat: true
        running: root.popupOpen && root.visible && root.isPlaying && !seekSlider.scrubbing
        onTriggered: {
            if (root.player === LyricsService.activePlayer && LyricsService.hasPositionSync) {
                const pos = Math.max(0, LyricsService.currentPosition())
                root.displayedPos = root.trackLength > 0 ? Math.min(root.trackLength, pos) : pos
            } else if (root.player) {
                const elapsed = Math.max(0, (Date.now() - root._posAnchorTime) / 1000.0)
                const rate = (root.player.rate > 0 && isFinite(root.player.rate)) ? root.player.rate : 1.0
                const est = root._posAnchor + elapsed * rate
                root.displayedPos = root.trackLength > 0 ? Math.min(root.trackLength, est) : est
                if (root.player === LyricsService.activePlayer && String(root.player.dbusName ?? "").length > 0) return
                root._unsyncedSyncTick += 1
                if (root._unsyncedSyncTick >= 6) {
                    root._unsyncedSyncTick = 0
                    root.player.positionChanged()
                }
            }
        }
    }

    Connections {
        target: root.player
        enabled: root.popupOpen
        function onPositionChanged() {
            if (root.player === LyricsService.activePlayer && String(root.player?.dbusName ?? "").length > 0) return
            if (!seekSlider.scrubbing) root.syncPosition()
        }
        function onPlaybackStateChanged() {
            if (root.player === LyricsService.activePlayer && String(root.player?.dbusName ?? "").length > 0) return
            root.syncPosition()
        }
    }

    // --- Main Card Surface (native rounded rect, zero full-card FBOs) ---
    Rectangle {
        id: cardSurface
        anchors.fill: parent
        radius: root.radius
        color: colorScheme.colSurface
        antialiasing: true

        Behavior on color {
            enabled: root.popupOpen
            ColorAnimation { duration: 380; easing.type: Easing.OutCubic }
        }

        // Static cached low-res blurred backdrop (0ms MultiEffect stall on open, 0 re-renders while animating)
        Item {
            id: blurredBackdropStage
            anchors.fill: parent
            clip: true

            Image {
                id: blurredBackdrop
                anchors.fill: parent
                anchors.margins: -32
                source: root.displayedArtFilePath
                sourceSize: Qt.size(128, 128)
                fillMode: Image.PreserveAspectCrop
                asynchronous: true
                cache: true
                smooth: true
                visible: root.hasArt
                layer.enabled: root.hasArt
                layer.smooth: true
                layer.textureSize: Qt.size(128, 128)
                layer.effect: MultiEffect {
                    blurEnabled: true
                    blurMax: 48
                    blur: 1.0
                    saturation: 0.0
                    autoPaddingEnabled: false
                }
            }
        }

        ShaderEffectSource {
            id: blurredBackdropCached
            anchors.fill: parent
            sourceItem: blurredBackdropStage
            hideSource: true
            live: root.hasArt
            smooth: true
            textureSize: Qt.size(128, 128)
            visible: false
        }

        // Tiny rounded mask (320x192, ~240 KB VRAM) clips backdrop glow to card corners
        Rectangle {
            id: backdropMask
            anchors.fill: parent
            anchors.margins: 1
            radius: Math.max(0, root.radius - 1)
            color: "#ffffffff"
            antialiasing: true
            visible: false
            layer.enabled: root.hasArt
            layer.smooth: true
            layer.textureSize: Qt.size(320, 192)
        }

        OpacityMask {
            anchors.fill: parent
            anchors.margins: 1
            source: blurredBackdropCached
            maskSource: backdropMask
            opacity: root.hasArt && blurredBackdrop.status === Image.Ready ? 0.28 : 0.0
            visible: opacity > 0.001

            Behavior on opacity {
                enabled: root.popupOpen
                NumberAnimation { duration: 380; easing.type: Easing.OutCubic }
            }
        }

        // Crisp 1px inner border
        Rectangle {
            anchors.fill: parent
            z: 20
            radius: root.radius
            color: "transparent"
            antialiasing: true
            border.width: 1
            border.color: colorScheme.colBorder
        }

        // Material 3 Expressive segmented multi-player source switcher (top-right, above lyrics)
        Rectangle {
            id: playerSwitcher
            property var stablePlayers: []
            function syncStablePlayers() {
                const next = root.players ?? []
                const cur = playerSwitcher.stablePlayers ?? []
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
                playerSwitcher.stablePlayers = next.slice()
            }
            Connections {
                target: root
                function onPlayersChanged() {
                    playerSwitcher.syncStablePlayers()
                }
            }

            visible: playerSwitcher.stablePlayers.length > 1
            z: 15
            anchors.top: parent.top
            anchors.topMargin: root.switcherTopMargin
            anchors.right: parent.right
            anchors.rightMargin: root.rightMarginPx
            height: root.switcherHeight
            radius: root.switcherHeight / 2
            antialiasing: true
            readonly property real maxSwitcherWidth: Math.max(140, cardSurface.width - leftColumn.width - root.leftMarginPx - root.lyricsLeftMarginPx - root.rightMarginPx)
            readonly property real maxTabWidth: {
                const count = Math.max(1, playerSwitcher.stablePlayers.length)
                const avail = Math.max(80, maxSwitcherWidth - 6 - (count - 1) * 2)
                return Math.min(root.switcherMaxTabCap, Math.floor(avail / count))
            }
            readonly property int activeIndex: {
                const list = playerSwitcher.stablePlayers
                if (list.length === 0) return -1
                const idx = list.indexOf(root.player)
                return idx >= 0 ? idx : 0
            }
            property int layoutRev: 0
            property bool pillAnimReady: false
            readonly property bool animActive: root.popupOpen && playerSwitcher.visible
            readonly property Item activeTabItem: {
                const _r = playerSwitcher.layoutRev
                const idx = playerSwitcher.activeIndex
                if (idx < 0 || idx >= switcherRepeater.count) return null
                return switcherRepeater.itemAt(idx)
            }
            onAnimActiveChanged: {
                if (!playerSwitcher.animActive) {
                    playerSwitcher.pillAnimReady = false
                    activeSourcePill.snapToActive()
                } else {
                    activeSourcePill.snapToActive()
                    Qt.callLater(() => {
                        if (playerSwitcher.animActive) {
                            activeSourcePill.snapToActive()
                            playerSwitcher.pillAnimReady = true
                        }
                    })
                }
            }
            onActiveTabItemChanged: activeSourcePill.transitionTo(playerSwitcher.activeTabItem, playerSwitcher.pillAnimReady)
            Component.onCompleted: {
                playerSwitcher.syncStablePlayers()
                activeSourcePill.snapToActive()
                if (playerSwitcher.animActive) {
                    Qt.callLater(() => {
                        if (playerSwitcher.animActive) {
                            activeSourcePill.snapToActive()
                            playerSwitcher.pillAnimReady = true
                        }
                    })
                }
            }

            width: Math.min(maxSwitcherWidth, switcherRow.implicitWidth + 6)
            color: colorScheme.colSurfaceContainerHigh
            border.width: 1
            border.color: colorScheme.colBorder
            clip: true
            opacity: Math.min(1.0, Math.max(0.0, root.contentReveal * 1.25))
            transform: Translate {
                x: root._revealDelta * 18 * root._revealDirX
                y: root._revealDelta * 18 * root._revealDirY
            }

            WheelHandler {
                acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad
                onWheel: event => {
                    const list = playerSwitcher.stablePlayers
                    if (list.length < 2) return
                    const delta = event.angleDelta.y !== 0 ? event.angleDelta.y : event.angleDelta.x
                    if (delta === 0) return
                    const idx = Math.max(0, list.indexOf(root.player))
                    const step = delta > 0 ? -1 : 1
                    root.selectPlayer(list[(idx + step + list.length) % list.length])
                    event.accepted = true
                }
            }

            // Sliding active tab pill (screen-space lerp tracks live target width/x with zero lag or overshoot)
            Rectangle {
                id: activeSourcePill
                z: 0
                height: root.switcherTabHeight
                radius: root.switcherTabHeight / 2
                antialiasing: true
                anchors.verticalCenter: parent.verticalCenter

                property Item targetItem: null
                readonly property real targetX: activeSourcePill.targetItem ? (3 + activeSourcePill.targetItem.x) : 3
                readonly property real targetW: activeSourcePill.targetItem ? activeSourcePill.targetItem.width : 0
                property real slideProgress: 1.0
                property real fromRightDist: 0.0
                property real fromW: 0.0
                readonly property real liveFromX: playerSwitcher.width - activeSourcePill.fromRightDist
                readonly property real interpW: activeSourcePill.targetItem ? Math.max(0, activeSourcePill.fromW + (activeSourcePill.targetW - activeSourcePill.fromW) * activeSourcePill.slideProgress) : 0
                readonly property real interpX: activeSourcePill.targetItem ? (activeSourcePill.liveFromX + (activeSourcePill.targetX - activeSourcePill.liveFromX) * activeSourcePill.slideProgress) : 3

                width: activeSourcePill.slideProgress >= 0.9999 ? activeSourcePill.targetW : Math.min(Math.max(0, playerSwitcher.width - 6), activeSourcePill.interpW)
                x: activeSourcePill.slideProgress >= 0.9999 ? activeSourcePill.targetX : Math.max(3, Math.min(playerSwitcher.width - 3 - activeSourcePill.width, activeSourcePill.interpX))
                visible: activeSourcePill.targetItem !== null && activeSourcePill.width > 0
                color: colorScheme.colPrimary

                function snapToActive() {
                    pillSlideAnim.stop()
                    activeSourcePill.targetItem = playerSwitcher.activeTabItem
                    activeSourcePill.slideProgress = 1.0
                }

                function transitionTo(nextTab, shouldAnimate) {
                    if (!nextTab) {
                        pillSlideAnim.stop()
                        activeSourcePill.targetItem = null
                        activeSourcePill.slideProgress = 1.0
                        return
                    }
                    const prevTab = activeSourcePill.targetItem
                    if (prevTab === nextTab) return
                    const samePlayer = Boolean(prevTab && nextTab && prevTab.modelData === nextTab.modelData)
                    if (shouldAnimate && !samePlayer && prevTab && prevTab.width > 0 && activeSourcePill.width > 0) {
                        activeSourcePill.fromRightDist = playerSwitcher.width - activeSourcePill.x
                        activeSourcePill.fromW = activeSourcePill.width
                        activeSourcePill.slideProgress = 0.0
                        activeSourcePill.targetItem = nextTab
                        pillSlideAnim.restart()
                    } else {
                        pillSlideAnim.stop()
                        activeSourcePill.targetItem = nextTab
                        activeSourcePill.slideProgress = 1.0
                    }
                }

                NumberAnimation {
                    id: pillSlideAnim
                    target: activeSourcePill
                    property: "slideProgress"
                    from: 0.0
                    to: 1.0
                    duration: Math.round(280 / Appearance.animation.speedScale)
                    easing.type: Easing.BezierSpline
                    easing.bezierCurve: Appearance.animationCurves.standard
                }
                Behavior on color { ColorAnimation { duration: 200; easing.type: Easing.OutCubic } }
            }

            Row {
                id: switcherRow
                z: 1
                x: 3
                anchors.verticalCenter: parent.verticalCenter
                spacing: 2

                Repeater {
                    id: switcherRepeater
                    model: playerSwitcher.stablePlayers
                    onItemAdded: playerSwitcher.layoutRev += 1
                    onItemRemoved: playerSwitcher.layoutRev += 1
                    onCountChanged: playerSwitcher.layoutRev += 1

                    Item {
                        id: tabItem
                        required property var modelData
                        required property int index
                        readonly property bool isActive: tabItem.index === playerSwitcher.activeIndex
                        readonly property bool rawPlaying: Boolean(tabItem.modelData?.isPlaying)
                        readonly property bool stoppingIntent: MprisController.isPlayerStopping(tabItem.modelData)
                        readonly property bool startingIntent: MprisController.isPlayerStarting(tabItem.modelData)
                        readonly property bool effectivePlaying: !tabItem.stoppingIntent && (tabItem.rawPlaying || tabItem.startingIntent)
                        readonly property string trackSignature: `${tabItem.modelData?.trackTitle ?? ""}|${String(tabItem.modelData?.metadata?.["mpris:trackid"] ?? "")}|${String(tabItem.modelData?.metadata?.["xesam:url"] ?? "")}`
                        property double lastTrackChangeAt: 0
                        property bool shownPlaying: tabItem.effectivePlaying

                        Timer {
                            id: dotHideTimer
                            repeat: false
                            onTriggered: {
                                if (!tabItem.effectivePlaying) {
                                    tabItem.shownPlaying = false
                                }
                            }
                        }

                        onTrackSignatureChanged: {
                            tabItem.lastTrackChangeAt = Date.now()
                            if (dotHideTimer.running && !tabItem.effectivePlaying && !tabItem.stoppingIntent) {
                                dotHideTimer.interval = 340
                                dotHideTimer.restart()
                            }
                        }

                        onStoppingIntentChanged: {
                            if (tabItem.stoppingIntent) {
                                dotHideTimer.stop()
                                tabItem.shownPlaying = false
                            }
                        }

                        onEffectivePlayingChanged: {
                            if (tabItem.effectivePlaying) {
                                dotHideTimer.stop()
                                tabItem.shownPlaying = true
                            } else if (!playerSwitcher.animActive || tabItem.stoppingIntent) {
                                dotHideTimer.stop()
                                tabItem.shownPlaying = false
                            } else {
                                const now = Date.now()
                                const recentTrackSwitch = (now - tabItem.lastTrackChangeAt) < 700
                                    || (tabItem.isActive && root._trackResetAt > 0 && (now - root._trackResetAt) < 700)
                                dotHideTimer.interval = recentTrackSwitch ? 340 : 120
                                dotHideTimer.restart()
                            }
                        }

                        Connections {
                            target: playerSwitcher
                            function onAnimActiveChanged() {
                                if (!playerSwitcher.animActive) {
                                    dotHideTimer.stop()
                                    tabItem.shownPlaying = tabItem.effectivePlaying
                                }
                            }
                        }

                        property real dotProgress: tabItem.shownPlaying ? 1.0 : 0.0
                        Behavior on dotProgress {
                            enabled: playerSwitcher.pillAnimReady && playerSwitcher.animActive
                            NumberAnimation {
                                duration: Math.round(280 / Appearance.animation.speedScale)
                                easing.type: Easing.BezierSpline
                                easing.bezierCurve: Appearance.animationCurves.standard
                            }
                        }

                        height: root.switcherTabHeight
                        implicitWidth: Math.min(playerSwitcher.maxTabWidth, tabContent.width + root.switcherTabPadH)
                        width: implicitWidth

                        Rectangle {
                            anchors.fill: parent
                            radius: root.switcherTabHeight / 2
                            color: colorScheme.colOnSurface
                            opacity: (!tabItem.isActive && tabMouse.containsMouse) ? 0.08 : 0.0
                            Behavior on opacity { NumberAnimation { duration: 120 } }
                        }

                        Item {
                            id: tabContent
                            anchors.centerIn: parent
                            width: dotSlot.width + labelText.width
                            height: parent.height

                            Item {
                                id: dotSlot
                                readonly property real gap: 5
                                readonly property real fullWidth: root.switcherDotSize + dotSlot.gap
                                x: 0
                                width: dotSlot.fullWidth * tabItem.dotProgress
                                height: parent.height

                                Rectangle {
                                    id: playingDot
                                    width: root.switcherDotSize
                                    height: root.switcherDotSize
                                    radius: root.switcherDotSize / 2
                                    antialiasing: true
                                    x: 0
                                    anchors.verticalCenter: parent.verticalCenter
                                    transformOrigin: Item.Left
                                    scale: Math.max(0.0, Math.min(1.0, tabItem.dotProgress))
                                    opacity: Math.max(0.0, Math.min(1.0, (tabItem.dotProgress - 0.12) / 0.88))
                                    visible: opacity > 0.001
                                    color: tabItem.isActive ? colorScheme.colOnPrimary : colorScheme.colPrimary
                                    Behavior on color { ColorAnimation { duration: 180; easing.type: Easing.OutCubic } }
                                }
                            }

                            StyledText {
                                id: labelMeasure
                                visible: false
                                text: root.shortPlayerName(tabItem.modelData)
                                font.pixelSize: root.switcherFontSize
                                font.weight: Font.DemiBold
                            }

                            StyledText {
                                id: labelText
                                x: dotSlot.width
                                anchors.verticalCenter: parent.verticalCenter
                                text: labelMeasure.text
                                font.pixelSize: root.switcherFontSize
                                font.weight: tabItem.isActive ? Font.DemiBold : Font.Medium
                                elide: Text.ElideRight
                                horizontalAlignment: Text.AlignHCenter
                                readonly property real stableImplicitWidth: Math.ceil(Math.max(labelText.implicitWidth, labelMeasure.implicitWidth))
                                width: Math.min(labelText.stableImplicitWidth, Math.max(24, playerSwitcher.maxTabWidth - root.switcherTabPadH - dotSlot.width))
                                color: tabItem.isActive ? colorScheme.colOnPrimary : colorScheme.colOnSurfaceVariant
                                Behavior on color { ColorAnimation { duration: 180; easing.type: Easing.OutCubic } }
                            }
                        }

                        MouseArea {
                            id: tabMouse
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: root.selectPlayer(tabItem.modelData)
                        }
                    }
                }
            }
        }

        // --- Left Column: Flush Cover, Title, Seek Bar, Centered Quality Pill, Transport ---
        Item {
            id: leftColumn
            width: root.coverSize
            anchors.left: parent.left
            anchors.leftMargin: root.leftMarginPx
            anchors.verticalCenter: parent.verticalCenter
            implicitHeight: leftLayout.implicitHeight
            height: leftLayout.implicitHeight
            opacity: Math.min(1.0, Math.max(0.0, root.contentReveal * 1.35))
            transform: Translate {
                x: root._revealDelta * 14 * root._revealDirX
                y: root._revealDelta * 14 * root._revealDirY
            }

            Column {
                id: leftLayout
                width: parent.width
                spacing: 0

                // Cover Art (clean, no drop shadow) with dual-slot crossfade, flush with controls
                ClippingRectangle {
                    id: coverClip
                    width: root.coverSize
                    height: root.coverSize
                    radius: root.coverRadius
                    color: colorScheme.colSurfaceContainerHigh

                    property bool slotAActive: true
                    property string lastUrl: ""

                    function updateCover(url) {
                        if (url === lastUrl) return
                        lastUrl = url
                        if (!url) {
                            coverA.source = ""
                            coverB.source = ""
                            return
                        }
                        if (slotAActive) {
                            coverB.source = url
                            slotAActive = false
                        } else {
                            coverA.source = url
                            slotAActive = true
                        }
                    }

                    Connections {
                        target: root
                        function onDisplayedArtFilePathChanged() {
                            coverClip.updateCover(root.displayedArtFilePath)
                        }
                    }

                    Component.onCompleted: {
                        if (root.displayedArtFilePath) {
                            coverClip.lastUrl = root.displayedArtFilePath
                            coverA.source = root.displayedArtFilePath
                            coverClip.slotAActive = true
                        }
                    }

                    MaterialSymbol {
                        anchors.centerIn: parent
                        text: "music_note"
                        iconSize: root.coverPlaceholderIconSize
                        fill: 1
                        color: Qt.alpha(colorScheme.colOnSurface, 0.45)
                        visible: !root.hasArt
                    }

                    Image {
                        id: coverA
                        anchors.fill: parent
                        fillMode: Image.PreserveAspectCrop
                        sourceSize: Qt.size(root.coverSourcePx, root.coverSourcePx)
                        asynchronous: true
                        cache: true
                        smooth: true
                        opacity: coverClip.slotAActive && status === Image.Ready ? 1.0 : 0.0
                        visible: opacity > 0.001
                        scale: coverClip.slotAActive ? 1.0 : 0.95
                        onOpacityChanged: {
                            if (opacity <= 0.001 && !coverClip.slotAActive) source = ""
                        }
                        Behavior on opacity {
                            enabled: root.popupOpen
                            NumberAnimation { duration: 300; easing.type: Easing.OutCubic }
                        }
                        Behavior on scale {
                            enabled: root.popupOpen
                            NumberAnimation { duration: 320; easing.type: Easing.OutCubic }
                        }
                    }

                    Image {
                        id: coverB
                        anchors.fill: parent
                        fillMode: Image.PreserveAspectCrop
                        sourceSize: Qt.size(root.coverSourcePx, root.coverSourcePx)
                        asynchronous: true
                        cache: true
                        smooth: true
                        opacity: !coverClip.slotAActive && status === Image.Ready ? 1.0 : 0.0
                        visible: opacity > 0.001
                        scale: !coverClip.slotAActive ? 1.0 : 0.95
                        onOpacityChanged: {
                            if (opacity <= 0.001 && coverClip.slotAActive) source = ""
                        }
                        Behavior on opacity {
                            enabled: root.popupOpen
                            NumberAnimation { duration: 300; easing.type: Easing.OutCubic }
                        }
                        Behavior on scale {
                            enabled: root.popupOpen
                            NumberAnimation { duration: 320; easing.type: Easing.OutCubic }
                        }
                    }
                }

                // Spacer
                Item { width: 1; height: root.spacerAfterCover }

                // Track Title
                AnimatedStyledText {
                    width: parent.width
                    text: StringUtils.cleanMusicTitle(root.player?.trackTitle) || Translation.tr("Untitled")
                    font.family: Appearance.font.family.title
                    font.pixelSize: root.titleFontSize
                    font.weight: Font.DemiBold
                    color: colorScheme.colOnSurface
                    elide: Text.ElideRight
                    maximumLineCount: 1
                    animateChange: root.popupOpen
                    animationDistanceX: 4
                    animationDistanceY: 0
                }

                // Subtitle: Artist · Album
                AnimatedStyledText {
                    width: parent.width
                    topPadding: 1
                    text: {
                        const parts = []
                        const a = root.player?.trackArtist ?? ""
                        const alb = root.player?.trackAlbum ?? ""
                        if (a.trim().length > 0) parts.push(a.trim())
                        if (alb.trim().length > 0) parts.push(alb.trim())
                        return parts.join(" · ")
                    }
                    visible: text.length > 0
                    font.pixelSize: root.subtitleFontSize
                    font.weight: Font.Normal
                    color: colorScheme.colOnSurfaceVariant
                    elide: Text.ElideRight
                    maximumLineCount: 1
                    animateChange: root.popupOpen
                    animationDistanceX: 4
                    animationDistanceY: 0
                }

                // Spacer
                Item { width: 1; height: root.spacerBeforeSeek }

                // Seek Slider
                MornyeSeekSlider {
                    id: seekSlider
                    width: parent.width
                    implicitHeight: root.isSmall ? 20 : (root.isLarge ? 24 : 22)
                    trackHeight: root.isSmall ? 3.5 : (root.isLarge ? 5 : 4)
                    restThumbHeight: root.isSmall ? 14 : (root.isLarge ? 19 : 16)
                    activeThumbHeight: root.isSmall ? 18 : (root.isLarge ? 23 : 20)
                    minSquashHeight: root.isSmall ? 6.5 : (root.isLarge ? 8.5 : 7.5)
                    squashDrop: root.isSmall ? 12.0 : (root.isLarge ? 15.5 : 13.5)
                    badgeHeight: root.isSmall ? 22 : (root.isLarge ? 26 : 24)
                    badgePadH: root.isSmall ? 12 : (root.isLarge ? 16 : 14)
                    badgeIconSize: root.isSmall ? 14 : (root.isLarge ? 18 : 16)
                    badgeFontSize: root.isSmall ? 11 : (root.isLarge ? 13 : 12)
                    animateMotion: root.popupOpen
                    canSeek: Boolean(root.player?.canSeek && root.trackLength > 0)
                    value: root.trackLength > 0 ? (root.displayedPos / root.trackLength) : 0
                    primaryColor: colorScheme.colPrimary
                    badgeTextColor: colorScheme.colOnPrimary
                    trackColor: colorScheme.colTrackInactive
                    onSeekCommitted: normalized => {
                        if (root.player && root.trackLength > 0) {
                            const targetSec = normalized * root.trackLength
                            if (root.player === LyricsService.activePlayer) {
                                LyricsService.notifySeek(targetSec)
                            }
                            root.player.position = targetSec
                            root.displayedPos = targetSec
                            root._posAnchor = targetSec
                            root._posAnchorTime = Date.now()
                            root._unsyncedSyncTick = 0
                        }
                    }
                }

                // Timestamps + Centered borderless Quality Pill row
                Item {
                    width: parent.width
                    height: root.timeRowHeight

                    readonly property real shownSeconds: seekSlider.scrubbing
                        ? seekSlider.previewValue * root.trackLength
                        : root.displayedPos

                    StyledText {
                        id: elapsedText
                        anchors.left: parent.left
                        anchors.verticalCenter: parent.verticalCenter
                        text: StringUtils.friendlyTimeForSeconds(parent.shownSeconds)
                        font.pixelSize: root.timeFontSize
                        font.features: ({ "tnum": 1 })
                        color: colorScheme.colOnSurfaceVariant
                    }

                    StyledText {
                        id: totalText
                        anchors.right: parent.right
                        anchors.verticalCenter: parent.verticalCenter
                        text: StringUtils.friendlyTimeForSeconds(root.trackLength)
                        font.pixelSize: root.timeFontSize
                        font.features: ({ "tnum": 1 })
                        color: colorScheme.colOnSurfaceVariant
                    }

                    Rectangle {
                        id: infoPill
                        readonly property string qualityLabel: root.trackQuality
                        readonly property string fallbackLabel: root.qualityLoading ? "" : (root.player?.identity ?? "")
                        readonly property string labelText: qualityLabel.length > 0 ? qualityLabel : fallbackLabel
                        visible: labelText.length > 0
                        anchors.centerIn: parent
                        height: root.infoPillHeight
                        radius: root.infoPillHeight / 2
                        width: Math.min(Math.max(0, parent.width - elapsedText.implicitWidth - totalText.implicitWidth - 16), infoRow.implicitWidth + 16)
                        color: colorScheme.colSurfaceContainerHigh

                        RowLayout {
                            id: infoRow
                            anchors.centerIn: parent
                            width: Math.min(implicitWidth, infoPill.width - 14)
                            spacing: 5

                            MaterialSymbol {
                                visible: infoPill.qualityLabel.length > 0
                                text: "graphic_eq"
                                iconSize: root.infoPillIconSize
                                fill: 0
                                color: colorScheme.colOnSurfaceVariant
                            }

                            StyledText {
                                Layout.fillWidth: true
                                text: infoPill.labelText
                                font.pixelSize: root.infoPillFontSize
                                font.weight: Font.Medium
                                elide: Text.ElideRight
                                horizontalAlignment: Text.AlignHCenter
                                color: colorScheme.colOnSurfaceVariant
                            }
                        }
                    }
                }

                // Spacer
                Item { width: 1; height: root.spacerBeforeTransport }

                // Flush 3-button M3 Expressive Transport Row
                Item {
                    id: transportRow
                    width: parent.width
                    height: root.transportHeight

                    property int pressedSlot: -1 // 0: prev, 1: play/pause, 2: next

                    Timer {
                        id: keyPressFeedbackTimer
                        interval: 130
                        onTriggered: {
                            if (!prevMouse.pressed && !playMouse.pressed && !nextMouse.pressed) {
                                transportRow.pressedSlot = -1
                            }
                        }
                    }
                    readonly property real squishRatio: 0.12
                    readonly property real rowSpacing: root.transportSpacing
                    readonly property real _availTransportW: Math.max(120, transportRow.width - rowSpacing * 2)
                    readonly property real basePlay: Math.round(_availTransportW * (112.0 / 260.0))
                    readonly property real basePrev: Math.floor((_availTransportW - basePlay) / 2)
                    readonly property real baseNext: _availTransportW - basePlay - basePrev

                    readonly property real targetPrev: {
                        if (pressedSlot === 0) return basePrev + basePrev * squishRatio
                        if (pressedSlot === 1) return basePrev - (basePlay * squishRatio) / 2
                        return basePrev
                    }
                    readonly property real targetPlay: {
                        if (pressedSlot === 1) return basePlay + basePlay * squishRatio
                        if (pressedSlot === 0) return basePlay - basePrev * squishRatio
                        if (pressedSlot === 2) return basePlay - baseNext * squishRatio
                        return basePlay
                    }
                    readonly property real targetNext: {
                        if (pressedSlot === 2) return baseNext + baseNext * squishRatio
                        if (pressedSlot === 1) return baseNext - (basePlay * squishRatio) / 2
                        return baseNext
                    }

                    Row {
                        anchors.centerIn: parent
                        spacing: transportRow.rowSpacing

                        // Previous (wide rounded square, press-squish)
                        Rectangle {
                            id: prevBtn
                            width: transportRow.targetPrev
                            height: root.transportHeight
                            radius: root.transportRadius
                            color: prevMouse.containsMouse && (root.player?.canGoPrevious ?? false)
                                ? Qt.lighter(colorScheme.colSecondaryContainer, 1.15)
                                : colorScheme.colSecondaryContainer
                            opacity: (root.player?.canGoPrevious ?? false) ? 1.0 : 0.45

                            Behavior on width {
                                NumberAnimation {
                                    duration: 280
                                    easing.type: Easing.BezierSpline
                                    easing.bezierCurve: Appearance.animationCurves.expressiveFastSpatial
                                }
                            }
                            Behavior on color { ColorAnimation { duration: 160 } }

                            MaterialSymbol {
                                anchors.centerIn: parent
                                text: "skip_previous"
                                iconSize: root.transportSideIconSize
                                fill: 1
                                color: colorScheme.colOnSecondaryContainer
                            }

                            MouseArea {
                                id: prevMouse
                                anchors.fill: parent
                                enabled: root.player?.canGoPrevious ?? false
                                hoverEnabled: enabled
                                cursorShape: enabled ? Qt.PointingHandCursor : Qt.ArrowCursor
                                onPressed: transportRow.pressedSlot = 0
                                onReleased: transportRow.pressedSlot = -1
                                onClicked: root._invokePrevious()
                                onCanceled: transportRow.pressedSlot = -1
                            }
                        }

                        // Play/Pause (wide pill <-> rounded square, press-squish)
                        Rectangle {
                            id: playBtn
                            width: transportRow.targetPlay
                            height: root.transportHeight
                            radius: root.isPlaying ? root.transportRadius : root.transportPlayPausedRadius
                            color: playMouse.containsMouse
                                ? (colorScheme.dark ? Qt.lighter(colorScheme.colPrimary, 1.08) : Qt.darker(colorScheme.colPrimary, 1.08))
                                : colorScheme.colPrimary

                            Behavior on width {
                                NumberAnimation {
                                    duration: 280
                                    easing.type: Easing.BezierSpline
                                    easing.bezierCurve: Appearance.animationCurves.expressiveFastSpatial
                                }
                            }
                            Behavior on radius {
                                NumberAnimation {
                                    duration: 320
                                    easing.type: Easing.BezierSpline
                                    easing.bezierCurve: Appearance.animationCurves.expressiveFastSpatial
                                }
                            }
                            Behavior on color { ColorAnimation { duration: 160 } }

                            MaterialSymbol {
                                anchors.centerIn: parent
                                text: root.isPlaying ? "pause" : "play_arrow"
                                iconSize: root.transportPlayIconSize
                                fill: 1
                                color: colorScheme.colOnPrimary
                            }

                            MouseArea {
                                id: playMouse
                                anchors.fill: parent
                                enabled: root.player?.canTogglePlaying ?? true
                                hoverEnabled: enabled
                                cursorShape: enabled ? Qt.PointingHandCursor : Qt.ArrowCursor
                                onPressed: transportRow.pressedSlot = 1
                                onReleased: transportRow.pressedSlot = -1
                                onClicked: MprisController.togglePlayer(root.player)
                                onCanceled: transportRow.pressedSlot = -1
                            }
                        }

                        // Next (wide rounded square, press-squish)
                        Rectangle {
                            id: nextBtn
                            width: transportRow.targetNext
                            height: root.transportHeight
                            radius: root.transportRadius
                            color: nextMouse.containsMouse && (root.player?.canGoNext ?? false)
                                ? Qt.lighter(colorScheme.colSecondaryContainer, 1.15)
                                : colorScheme.colSecondaryContainer
                            opacity: (root.player?.canGoNext ?? false) ? 1.0 : 0.45

                            Behavior on width {
                                NumberAnimation {
                                    duration: 280
                                    easing.type: Easing.BezierSpline
                                    easing.bezierCurve: Appearance.animationCurves.expressiveFastSpatial
                                }
                            }
                            Behavior on color { ColorAnimation { duration: 160 } }

                            MaterialSymbol {
                                anchors.centerIn: parent
                                text: "skip_next"
                                iconSize: root.transportSideIconSize
                                fill: 1
                                color: colorScheme.colOnSecondaryContainer
                            }

                            MouseArea {
                                id: nextMouse
                                anchors.fill: parent
                                enabled: root.player?.canGoNext ?? false
                                hoverEnabled: enabled
                                cursorShape: enabled ? Qt.PointingHandCursor : Qt.ArrowCursor
                                onPressed: transportRow.pressedSlot = 2
                                onReleased: transportRow.pressedSlot = -1
                                onClicked: root._invokeNext()
                                onCanceled: transportRow.pressedSlot = -1
                            }
                        }
                    }
                }
            }
        }

        // --- Right Column: Mornye Synced Lyrics ---
        MornyeLyricsPane {
            anchors.left: leftColumn.right
            anchors.leftMargin: root.lyricsLeftMarginPx
            anchors.right: parent.right
            anchors.rightMargin: root.rightMarginPx
            anchors.top: parent.top
            anchors.topMargin: playerSwitcher.visible ? (root.switcherTopMargin + root.switcherHeight + 6) : 0
            anchors.bottom: parent.bottom
            opacity: Math.min(1.0, Math.max(0.0, root.contentReveal * 1.20))
            transform: Translate {
                x: root._revealDelta * 22 * root._revealDirX
                y: root._revealDelta * 22 * root._revealDirY
            }
            sizePreset: root.sizePreset
            player: root.player
            popupOpen: root.popupOpen
            animatingPopup: root.animatingPopup
            scheme: colorScheme
            scrubSeconds: seekSlider.scrubbing ? seekSlider.previewValue * root.trackLength : -1
        }
    }
}
