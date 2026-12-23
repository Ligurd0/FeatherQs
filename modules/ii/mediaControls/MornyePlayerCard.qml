pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Effects
import QtQuick.Layouts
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
    property string trackQuality: ""
    property bool qualityLoading: false
    property real radius: 22
    property real contentReveal: 1.0
    signal selectPlayer(var targetPlayer)

    function _flashTransportSlot(slot) {
        transportRow.pressedSlot = slot
        keyPressFeedbackTimer.restart()
    }
    function _invokePrevious() {
        if (!(root.player?.canGoPrevious ?? false)) return
        root.player.previous()
        if (root.player === LyricsService.activePlayer) {
            LyricsService.scheduleResync()
        }
    }
    function triggerPrevious() {
        if (!(root.player?.canGoPrevious ?? false)) return
        root._flashTransportSlot(0)
        root._invokePrevious()
    }
    function triggerPlayPause() {
        if (!(root.player?.canTogglePlaying ?? true)) return
        root._flashTransportSlot(1)
        root.player?.togglePlaying()
    }
    function triggerNext() {
        if (!(root.player?.canGoNext ?? false)) return
        root._flashTransportSlot(2)
        root.player.next()
    }

    // --- Cover Art Download & Stable Caching (no flash between tracks) ---
    readonly property string artUrl: root.player?.trackArtUrl ?? ""
    readonly property string artFilePath: root.artUrl.length > 0 ? `${Directories.coverArt}/${Qt.md5(root.artUrl)}` : ""

    property string displayedArtFilePath: ""
    property string colorSourceFilePath: ""
    readonly property bool hasArt: root.displayedArtFilePath.length > 0

    function syncArt() {
        if (!root.artUrl || root.artUrl.length === 0) {
            root.displayedArtFilePath = ""
            root.colorSourceFilePath = ""
            return
        }
        if (root.artUrl.startsWith("data:")) {
            root.displayedArtFilePath = root.artUrl
            root.colorSourceFilePath = root.artUrl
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

    onArtUrlChanged: root.syncArt()
    Component.onCompleted: {
        root.syncArt()
        root.syncPosition()
    }

    Process {
        id: coverArtDownloader
        property string targetUrl: ""
        property string targetPath: ""
        command: ["bash", "-c", "mkdir -p \"$(dirname \"$2\")\" && (test -f \"$2\" || curl -4 -sSL \"$1\" -o \"$2\")", "_", targetUrl, targetPath]
        onExited: (exitCode) => {
            if (exitCode === 0 && targetPath === root.artFilePath) {
                const resolved = Qt.resolvedUrl(targetPath)
                root.displayedArtFilePath = resolved
                root.colorSourceFilePath = resolved
            }
        }
    }

    // --- Artwork Color Palette ---
    ColorQuantizer {
        id: colorQuantizer
        source: root.colorSourceFilePath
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
    readonly property real trackLength: Math.max(0, root.player?.length ?? 0)
    readonly property bool isPlaying: root.player?.isPlaying ?? false

    function syncPosition() {
        if (!root.player) {
            root.displayedPos = 0
            root._posAnchor = 0
            root._posAnchorTime = Date.now()
            root._unsyncedSyncTick = 0
            return
        }
        const clamped = Math.max(0, Math.min(root.trackLength > 0 ? root.trackLength : 999999, root.player.position ?? 0))
        root.displayedPos = clamped
        root._posAnchor = clamped
        root._posAnchorTime = Date.now()
        root._unsyncedSyncTick = 0
    }

    Timer {
        interval: 1000
        repeat: true
        running: root.popupOpen && root.visible && root.isPlaying && !seekSlider.scrubbing
        onTriggered: {
            if (LyricsService.synced && root.player === LyricsService.activePlayer) {
                const pos = Math.max(0, LyricsService.currentPosition())
                root.displayedPos = root.trackLength > 0 ? Math.min(root.trackLength, pos) : pos
            } else if (root.player) {
                const elapsed = Math.max(0, (Date.now() - root._posAnchorTime) / 1000.0)
                const rate = (root.player.rate > 0 && isFinite(root.player.rate)) ? root.player.rate : 1.0
                const est = root._posAnchor + elapsed * rate
                root.displayedPos = root.trackLength > 0 ? Math.min(root.trackLength, est) : est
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
        function onPositionChanged() {
            if (!seekSlider.scrubbing) root.syncPosition()
        }
        function onTrackTitleChanged() {
            root.syncPosition()
        }
        function onPlaybackStateChanged() {
            root.syncPosition()
        }
    }

    // --- Main Card Surface (clean, no extra shadows) ---
    ClippingRectangle {
        id: cardSurface
        anchors.fill: parent
        radius: root.radius
        color: colorScheme.colSurface

        Behavior on color {
            ColorAnimation { duration: 380; easing.type: Easing.OutCubic }
        }

        // Direct low-res cached-layer blurred backdrop (renders on frame 1, 0 continuous GPU cost)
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
            opacity: root.hasArt && status === Image.Ready ? 0.28 : 0.0
            visible: opacity > 0.001

            Behavior on opacity {
                NumberAnimation { duration: 380; easing.type: Easing.OutCubic }
            }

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

        // Crisp 1px inner border
        Rectangle {
            anchors.fill: parent
            z: 20
            radius: root.radius
            color: "transparent"
            border.width: 1
            border.color: colorScheme.colBorder
        }

        // Subtle multi-player switcher pill (only shown when >1 player active)
        Rectangle {
            id: playerSwitcher
            visible: root.players && root.players.length > 1
            z: 15
            x: 16
            y: 12
            height: 24
            radius: 12
            width: switcherRow.implicitWidth + 12
            color: colorScheme.colSurfaceContainerHigh
            border.width: 1
            border.color: colorScheme.colBorder

            RowLayout {
                id: switcherRow
                anchors.centerIn: parent
                spacing: 4

                MouseArea {
                    implicitWidth: 18
                    implicitHeight: 18
                    cursorShape: Qt.PointingHandCursor
                    onClicked: {
                        const list = root.players
                        const idx = list.indexOf(root.player)
                        const prev = list[(idx - 1 + list.length) % list.length]
                        root.selectPlayer(prev)
                    }
                    MaterialSymbol {
                        anchors.centerIn: parent
                        text: "chevron_left"
                        iconSize: 15
                        color: colorScheme.colOnSurfaceVariant
                    }
                }

                StyledText {
                    Layout.maximumWidth: 110
                    text: root.player?.identity || Translation.tr("Player")
                    font.pixelSize: 11
                    font.weight: Font.Medium
                    elide: Text.ElideRight
                    color: colorScheme.colOnSurface
                }

                MouseArea {
                    implicitWidth: 18
                    implicitHeight: 18
                    cursorShape: Qt.PointingHandCursor
                    onClicked: {
                        const list = root.players
                        const idx = list.indexOf(root.player)
                        const next = list[(idx + 1) % list.length]
                        root.selectPlayer(next)
                    }
                    MaterialSymbol {
                        anchors.centerIn: parent
                        text: "chevron_right"
                        iconSize: 15
                        color: colorScheme.colOnSurfaceVariant
                    }
                }
            }
        }

        // --- Left Column: Flush 276px Cover, Title, Seek Bar, Centered Quality Pill, Transport ---
        Item {
            id: leftColumn
            width: 276
            anchors.left: parent.left
            anchors.leftMargin: 30
            anchors.verticalCenter: parent.verticalCenter
            anchors.verticalCenterOffset: playerSwitcher.visible ? 10 : 0
            implicitHeight: leftLayout.implicitHeight
            height: leftLayout.implicitHeight
            opacity: 0.25 + 0.75 * root.contentReveal
            transform: Translate {
                y: (1.0 - root.contentReveal) * 14
            }

            Column {
                id: leftLayout
                width: parent.width
                spacing: 0

                // Cover Art (clean, no drop shadow) with dual-slot crossfade, flush with controls
                ClippingRectangle {
                    id: coverClip
                    width: 276
                    height: 276
                    radius: 22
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
                        iconSize: 64
                        fill: 1
                        color: Qt.alpha(colorScheme.colOnSurface, 0.45)
                        visible: !root.hasArt
                    }

                    Image {
                        id: coverA
                        anchors.fill: parent
                        fillMode: Image.PreserveAspectCrop
                        sourceSize: Qt.size(300, 300)
                        asynchronous: true
                        cache: true
                        smooth: true
                        opacity: coverClip.slotAActive && status === Image.Ready ? 1.0 : 0.0
                        visible: opacity > 0.001
                        scale: coverClip.slotAActive ? 1.0 : 0.95
                        onOpacityChanged: {
                            if (opacity <= 0.001 && !coverClip.slotAActive) source = ""
                        }
                        Behavior on opacity { NumberAnimation { duration: 300; easing.type: Easing.OutCubic } }
                        Behavior on scale { NumberAnimation { duration: 320; easing.type: Easing.OutCubic } }
                    }

                    Image {
                        id: coverB
                        anchors.fill: parent
                        fillMode: Image.PreserveAspectCrop
                        sourceSize: Qt.size(300, 300)
                        asynchronous: true
                        cache: true
                        smooth: true
                        opacity: !coverClip.slotAActive && status === Image.Ready ? 1.0 : 0.0
                        visible: opacity > 0.001
                        scale: !coverClip.slotAActive ? 1.0 : 0.95
                        onOpacityChanged: {
                            if (opacity <= 0.001 && coverClip.slotAActive) source = ""
                        }
                        Behavior on opacity { NumberAnimation { duration: 300; easing.type: Easing.OutCubic } }
                        Behavior on scale { NumberAnimation { duration: 320; easing.type: Easing.OutCubic } }
                    }
                }

                // Spacer
                Item { width: 1; height: 12 }

                // Track Title
                AnimatedStyledText {
                    width: parent.width
                    text: StringUtils.cleanMusicTitle(root.player?.trackTitle) || Translation.tr("Untitled")
                    font.family: Appearance.font.family.title
                    font.pixelSize: 16
                    font.weight: Font.DemiBold
                    color: colorScheme.colOnSurface
                    elide: Text.ElideRight
                    maximumLineCount: 1
                    animateChange: true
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
                    font.pixelSize: 12
                    font.weight: Font.Normal
                    color: colorScheme.colOnSurfaceVariant
                    elide: Text.ElideRight
                    maximumLineCount: 1
                    animateChange: true
                    animationDistanceX: 4
                    animationDistanceY: 0
                }

                // Spacer
                Item { width: 1; height: 6 }

                // Seek Slider
                MornyeSeekSlider {
                    id: seekSlider
                    width: parent.width
                    canSeek: Boolean(root.player?.canSeek && root.trackLength > 0)
                    value: root.trackLength > 0 ? (root.displayedPos / root.trackLength) : 0
                    primaryColor: colorScheme.colPrimary
                    trackColor: colorScheme.colTrackInactive
                    onSeekCommitted: normalized => {
                        if (root.player && root.trackLength > 0) {
                            const targetSec = normalized * root.trackLength
                            root.player.position = targetSec
                            root.displayedPos = targetSec
                            root._posAnchor = targetSec
                            root._posAnchorTime = Date.now()
                            root._unsyncedSyncTick = 0
                            LyricsService.notifySeek(targetSec)
                        }
                    }
                }

                // Timestamps + Centered borderless Quality Pill row
                Item {
                    width: parent.width
                    height: 22

                    readonly property real shownSeconds: seekSlider.scrubbing
                        ? seekSlider.previewValue * root.trackLength
                        : root.displayedPos

                    StyledText {
                        id: elapsedText
                        anchors.left: parent.left
                        anchors.verticalCenter: parent.verticalCenter
                        text: StringUtils.friendlyTimeForSeconds(parent.shownSeconds)
                        font.pixelSize: 11
                        font.features: ({ "tnum": 1 })
                        color: colorScheme.colOnSurfaceVariant
                    }

                    StyledText {
                        id: totalText
                        anchors.right: parent.right
                        anchors.verticalCenter: parent.verticalCenter
                        text: StringUtils.friendlyTimeForSeconds(root.trackLength)
                        font.pixelSize: 11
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
                        height: 20
                        radius: 10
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
                                iconSize: 12
                                fill: 0
                                color: colorScheme.colOnSurfaceVariant
                            }

                            StyledText {
                                Layout.fillWidth: true
                                text: infoPill.labelText
                                font.pixelSize: 10
                                font.weight: Font.Medium
                                elide: Text.ElideRight
                                horizontalAlignment: Text.AlignHCenter
                                color: colorScheme.colOnSurfaceVariant
                            }
                        }
                    }
                }

                // Spacer
                Item { width: 1; height: 12 }

                // Flush 3-button M3 Expressive Transport Row (74 + 8 + 112 + 8 + 74 = 276px)
                Item {
                    id: transportRow
                    width: parent.width
                    height: 48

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
                    readonly property real rowSpacing: 8
                    readonly property real basePrev: 74
                    readonly property real basePlay: 112
                    readonly property real baseNext: 74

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
                            height: 48
                            radius: 15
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
                                iconSize: 26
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
                            height: 48
                            radius: root.isPlaying ? 15 : 24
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
                                iconSize: 30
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
                                onClicked: root.player?.togglePlaying()
                                onCanceled: transportRow.pressedSlot = -1
                            }
                        }

                        // Next (wide rounded square, press-squish)
                        Rectangle {
                            id: nextBtn
                            width: transportRow.targetNext
                            height: 48
                            radius: 15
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
                                iconSize: 26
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
                                onClicked: root.player?.next()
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
            anchors.leftMargin: 42
            anchors.right: parent.right
            anchors.rightMargin: 24
            anchors.top: parent.top
            anchors.bottom: parent.bottom
            opacity: 0.20 + 0.80 * root.contentReveal
            transform: Translate {
                y: (1.0 - root.contentReveal) * 18
            }
            player: root.player
            popupOpen: root.popupOpen
            scheme: colorScheme
            scrubSeconds: seekSlider.scrubbing ? seekSlider.previewValue * root.trackLength : -1
        }
    }
}
