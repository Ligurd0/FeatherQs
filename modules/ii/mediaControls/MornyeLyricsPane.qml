pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import Qt5Compat.GraphicalEffects
import Quickshell.Services.Mpris
import qs.modules.common
import qs.modules.common.widgets
import qs.services

/**
 * Mornye-inspired synced lyrics view with:
 * - Soft top/bottom edge fade (OpacityMask + native QtQuick Rectangle gradient)
 * - Smooth glide scrolling (550ms Mornye bezier curve) + staggered trailing cascade
 * - Word-by-word highlight sweep + subtle vertical lift on active & overlapping lines
 * - Collapsing instrumental gap dots with pulse breathing only while active
 * - Zero FPS idle: FrameAnimation stops when paused, line-only, or past line end
 */
Item {
    id: root

    required property MprisPlayer player
    required property QtObject scheme
    property bool popupOpen: true
    property real scrubSeconds: -1
    readonly property real horizontalInset: 14

    property bool _acquired: false
    property real currentPos: LyricsService.currentPosition()
    property bool userScrolling: false
    property int motionRevision: 0
    property real motionProgress: 1.0
    property real motionDistance: 0.0
    property int motionFocus: -1
    property real _prevMotionProgress: 1.0
    property real _prevMotionDistance: 0.0
    property int _prevMotionFocus: -1
    property int _lastScrolledIndex: -2
    property int _lastTrackRevision: -1
    property bool _initialScrollDone: false

    // Mornye _SoftSpringCurve(20, 550ms) & damped spring (stiffness=121, ratio=0.85)
    readonly property real _softScrollEnd: 1.0 - Math.exp(-11.0) * (1.0 + 11.0 + 60.5)

    function softScrollCurve(tSec) {
        const s = Math.max(0.0, Math.min(0.55, tSec))
        const x = 20.0 * s
        return (1.0 - Math.exp(-x) * (1.0 + x + (x * x) * 0.5)) / _softScrollEnd
    }

    function springFollow(dtSec) {
        if (dtSec <= 0.0) return 0.0
        const damp = Math.exp(-9.35 * dtSec)
        return 1.0 - damp * (Math.cos(5.79461 * dtSec) + 1.613569 * Math.sin(5.79461 * dtSec))
    }

    function rowScrollMotionOffset(rowsAfter, progress, distance) {
        if (progress >= 1.0 || rowsAfter <= 0 || distance === 0.0) return 0.0
        const t = progress * 0.800
        const scroll = softScrollCurve(t)
        const clampedRows = Math.min(6, rowsAfter)
        const delay = clampedRows * 0.035
        const following = t <= delay ? 0.0 : springFollow(t - delay)
        return distance * (scroll - following)
    }

    function resetScrollMotion() {
        motionAnim.stop()
        root._prevMotionProgress = 1.0
        root._prevMotionDistance = 0.0
        root._prevMotionFocus = -1
        root.motionDistance = 0.0
        root.motionFocus = -1
        root.motionProgress = 1.0
        root.motionRevision += 1
    }

    readonly property bool isScrubbing: root.scrubSeconds >= 0
    readonly property var scrubState: (root.isScrubbing && LyricsService.synced)
        ? LyricsService.computeStateAt(root.scrubSeconds)
        : null
    readonly property int displayChronIndex: {
        if (LyricsService.isPlain || !LyricsService.synced) return -1
        if (root.isScrubbing) return root.scrubState?.chronIdx ?? -1
        return LyricsService.chronActiveIndex
    }
    readonly property int displayFocusIndex: {
        if (LyricsService.isPlain || !LyricsService.synced) return -1
        if (root.isScrubbing) return root.scrubState?.focusRow ?? -1
        return LyricsService.focusIndex
    }
    readonly property var displayActiveMap: {
        if (LyricsService.isPlain || !LyricsService.synced) return ({})
        if (root.isScrubbing) return root.scrubState?.activeRowMap ?? ({})
        return LyricsService.activeRowMap
    }
    readonly property var displayActiveRows: {
        if (LyricsService.isPlain || !LyricsService.synced) return []
        if (root.isScrubbing) return root.scrubState?.activeRows ?? []
        return LyricsService.activeRows
    }

    function _wordVisualEnd(line) {
        if (!line || line.gap) return 0
        const ws = line.words
        if (!ws || ws.length === 0) return 0
        const last = ws[ws.length - 1]
        return Math.max(last.e ?? last.t, last.t + 0.56) + 0.04
    }

    // Precomputed stop time (does NOT depend on root.currentPos, so zero per-frame JS array scans).
    readonly property real _wordStopPos: {
        if (!LyricsService.synced || !LyricsService.wordSynced) return 0
        const lines = LyricsService.displayLines
        let maxEnd = 0
        const activeRows = root.displayActiveRows
        for (let i = 0; i < activeRows.length; i++) {
            const end = root._wordVisualEnd(lines[activeRows[i]])
            if (end > maxEnd) maxEnd = end
        }
        const focus = root.displayFocusIndex
        for (let r = focus - 1; r >= 0 && r >= focus - 2; r--) {
            const end = root._wordVisualEnd(lines[r])
            if (end > maxEnd) maxEnd = end
        }
        return maxEnd
    }

    readonly property var activeGapLine: {
        if (!LyricsService.synced) return null
        const lines = LyricsService.displayLines
        const activeRows = root.displayActiveRows
        for (let i = 0; i < activeRows.length; i++) {
            const line = lines[activeRows[i]]
            if (line && line.gap) return line
        }
        return null
    }

    readonly property int gapTickInterval: {
        const g = root.activeGapLine
        if (!g) return 120
        const dur = Math.max(0.5, (g.end ?? g.time) - (g.time ?? 0))
        return Math.max(66, Math.min(160, Math.round((dur / 3.0) * 1000 / 30)))
    }

    readonly property bool _canRunClocks: root.popupOpen && root.visible && LyricsService.playing && !root.isScrubbing && LyricsService.synced
    property bool _wordClockRunning: false

    function syncWordClock() {
        root._wordClockRunning = (
            root._canRunClocks
            && root._wordStopPos > 0
            && root.currentPos <= root._wordStopPos
        )
    }

    on_CanRunClocksChanged: root.syncWordClock()
    on_WordStopPosChanged: root.syncWordClock()

    FrameAnimation {
        id: wordClock
        running: root._wordClockRunning
        onTriggered: {
            const p = LyricsService.currentPosition() + LyricsService.leadSeconds
            root.currentPos = p
            if (p > root._wordStopPos) {
                root._wordClockRunning = false
            }
        }
    }

    // Adaptive low-frequency timer for instrumental gap dots (4x-10x fewer wakeups than 60 FPS).
    Timer {
        id: gapClock
        interval: root.gapTickInterval
        repeat: true
        running: root._canRunClocks && !root._wordClockRunning && root.activeGapLine !== null
        onTriggered: {
            root.currentPos = LyricsService.currentPosition() + LyricsService.leadSeconds
        }
    }

    onScrubSecondsChanged: {
        if (root.isScrubbing) {
            root.currentPos = root.scrubSeconds
            root.userScrolling = false
            userReturnTimer.stop()
            scrollToIndex(root.displayFocusIndex, false, 200)
        } else {
            root.currentPos = LyricsService.currentPosition() + LyricsService.leadSeconds
        }
        root.syncWordClock()
    }

    function snapToCurrentFocus() {
        if (!LyricsService.synced) return
        const target = root.displayFocusIndex
        root._lastTrackRevision = LyricsService.trackRevision
        root._lastScrolledIndex = target
        root._initialScrollDone = true
        scrollToIndex(target, true)
    }

    function scrollToIndex(idx, instant, customDuration, triggerCascade) {
        if (!LyricsService.synced || lyricsList.count === 0) return
        if (root.userScrolling && !instant) return
        const targetIdx = idx < 0 ? 0 : Math.min(idx, lyricsList.count - 1)
        let item = lyricsList.itemAtIndex(targetIdx)
        if (!item) {
            root.resetScrollMotion()
            lyricsList.positionViewAtIndex(targetIdx, ListView.Center)
            item = lyricsList.itemAtIndex(targetIdx)
            if (!item) return
        }
        const desiredOffset = Math.max(0, (lyricsList.height - item.height) * 0.42)
        let collapseCompensation = 0
        if (targetIdx > 0 && LyricsService.displayLines[targetIdx - 1]?.gap) {
            const prevItem = lyricsList.itemAtIndex(targetIdx - 1)
            if (prevItem && prevItem.height > 0.5) {
                collapseCompensation = prevItem.height
            }
        }
        const targetY = (item.y - collapseCompensation) - desiredOffset
        const minY = lyricsList.originY
        const maxY = Math.max(minY, lyricsList.originY + lyricsList.contentHeight - lyricsList.height)
        const clampedY = Math.max(minY, Math.min(maxY, targetY))

        scrollAnim.stop()
        if (instant) {
            root.resetScrollMotion()
            lyricsList.contentY = clampedY
            return
        }
        const delta = clampedY - lyricsList.contentY
        if (Math.abs(delta) < 0.5) return
        if (triggerCascade) {
            root._prevMotionProgress = root.motionProgress
            root._prevMotionDistance = root.motionDistance
            root._prevMotionFocus = root.motionFocus
            root.motionDistance = Math.max(-96, Math.min(96, delta))
            root.motionFocus = targetIdx
            root.motionRevision += 1
            motionAnim.restart()
        }
        scrollAnim.duration = customDuration ?? 550
        scrollAnim.from = lyricsList.contentY
        scrollAnim.to = clampedY
        scrollAnim.start()
    }

    Connections {
        target: LyricsService
        function onFocusIndexChanged() {
            const idx = LyricsService.focusIndex
            root.currentPos = LyricsService.currentPosition() + LyricsService.leadSeconds
            root.syncWordClock()
            if (root.isScrubbing) return
            const isNewTrack = (root._lastTrackRevision !== LyricsService.trackRevision)
            if (isNewTrack) {
                root._lastTrackRevision = LyricsService.trackRevision
                root._initialScrollDone = false
                root._lastScrolledIndex = -2
            }
            if (!root._initialScrollDone) {
                if (!LyricsService.hasPositionSync) return
                root._initialScrollDone = true
                root._lastScrolledIndex = idx
                Qt.callLater(() => scrollToIndex(idx, true))
                return
            }
            const deltaIdx = idx - root._lastScrolledIndex
            const isForwardStep = (root._lastScrolledIndex >= -1 && deltaIdx > 0 && deltaIdx <= 4)
            const shouldCascade = isForwardStep && !root.userScrolling
            root._lastScrolledIndex = idx
            Qt.callLater(() => scrollToIndex(idx, false, 550, shouldCascade))
        }
        function onChronActiveIndexChanged() {
            if (!root.isScrubbing) {
                root.currentPos = LyricsService.currentPosition() + LyricsService.leadSeconds
                root.syncWordClock()
            }
        }
        function onHasPositionSyncChanged() {
            if (LyricsService.hasPositionSync && LyricsService.synced && !root._initialScrollDone) {
                Qt.callLater(root.snapToCurrentFocus)
            }
        }
        function onBasePositionChanged() {
            if (!root.isScrubbing) {
                root.currentPos = LyricsService.currentPosition() + LyricsService.leadSeconds
                root.syncWordClock()
            }
        }
        function onBaseTimeChanged() {
            if (!root.isScrubbing) {
                root.currentPos = LyricsService.currentPosition() + LyricsService.leadSeconds
                root.syncWordClock()
            }
        }
        function onStatusChanged() {
            if (LyricsService.status === "ok") {
                root.userScrolling = false
                root._initialScrollDone = false
                root._lastScrolledIndex = -2
                root._lastTrackRevision = LyricsService.trackRevision
                root.resetScrollMotion()
                if (LyricsService.synced && LyricsService.hasPositionSync) {
                    Qt.callLater(root.snapToCurrentFocus)
                }
            }
        }
        function onTrackRevisionChanged() {
            root.userScrolling = false
            root._initialScrollDone = false
            root._lastScrolledIndex = -2
            root._lastTrackRevision = LyricsService.trackRevision
            scrollAnim.stop()
            root.resetScrollMotion()
            lyricsList.contentY = lyricsList.originY
            if (LyricsService.synced && LyricsService.hasPositionSync) {
                Qt.callLater(root.snapToCurrentFocus)
            }
        }
    }

    Timer {
        id: userReturnTimer
        interval: 4000
        onTriggered: {
            root.userScrolling = false
            scrollToIndex(root.displayFocusIndex, false)
        }
    }

    Component.onCompleted: {
        if (!root._acquired) {
            root._acquired = true
            LyricsService.acquire()
        }
        root.currentPos = LyricsService.currentPosition() + LyricsService.leadSeconds
        root.syncWordClock()
        if (LyricsService.status === "ok" && LyricsService.synced && LyricsService.hasPositionSync) {
            root._lastTrackRevision = LyricsService.trackRevision
            root._lastScrolledIndex = root.displayFocusIndex
            Qt.callLater(() => {
                root._initialScrollDone = true
                scrollToIndex(root.displayFocusIndex, true)
            })
        }
    }

    Component.onDestruction: {
        if (root._acquired) {
            root._acquired = false
            LyricsService.release()
        }
    }

    // Loading state (standard uncontained M3 Expressive loading indicator)
    Item {
        anchors.fill: parent
        visible: LyricsService.status === "loading"

        Loader {
            anchors.centerIn: parent
            active: LyricsService.status === "loading"
            sourceComponent: MaterialLoadingIndicator {
                loading: true
                colBg: "transparent"
                colShape: root.scheme.colPrimary
                implicitSize: 52
            }
        }
    }

    // Instrumental / No lyrics / No track info state (minimalist, no icon)
    ColumnLayout {
        anchors.centerIn: parent
        spacing: 14
        visible: LyricsService.status === "instrumental"
            || LyricsService.status === "not_found"
            || LyricsService.status === "no_info"

        StyledText {
            Layout.alignment: Qt.AlignHCenter
            horizontalAlignment: Text.AlignHCenter
            text: LyricsService.status === "instrumental"
                ? "Instrumental"
                : LyricsService.status === "no_info"
                    ? Translation.tr("No track info")
                    : "No lyrics"
            font.family: Appearance.font.family.main
            font.pixelSize: 22
            font.weight: Font.DemiBold
            color: root.scheme.colOnSurfaceVariant
        }

        RippleButton {
            visible: LyricsService.status === "not_found"
            Layout.alignment: Qt.AlignHCenter
            implicitWidth: retryLabel.implicitWidth + 32
            implicitHeight: 34
            buttonRadius: 17
            colBackground: root.scheme.colSecondaryContainer
            colBackgroundHover: Qt.lighter(root.scheme.colSecondaryContainer, 1.15)
            colRipple: Qt.alpha(root.scheme.colOnSecondaryContainer, 0.16)
            downAction: () => LyricsService.restartLyrics(true)

            contentItem: StyledText {
                id: retryLabel
                horizontalAlignment: Text.AlignHCenter
                verticalAlignment: Text.AlignVCenter
                text: Translation.tr("Retry")
                font.pixelSize: 13
                font.weight: Font.Medium
                color: root.scheme.colOnSecondaryContainer
            }
        }
    }

    // Soft vertical fade mask using a tiny 2x128 1D gradient FBO (~1 KB instead of 2.6 MB)
    Rectangle {
        id: fadeMask
        anchors.fill: maskHost
        visible: false
        layer.enabled: LyricsService.status === "ok"
        layer.smooth: true
        layer.textureSize: Qt.size(2, 128)
        gradient: Gradient {
            GradientStop { position: 0.00; color: "transparent" }
            GradientStop { position: 0.14; color: "#ffffffff" }
            GradientStop { position: 0.86; color: "#ffffffff" }
            GradientStop { position: 1.00; color: "transparent" }
        }
    }

    // Lyrics scrolling area
    Item {
        id: maskHost
        anchors.fill: parent
        visible: LyricsService.status === "ok"
        clip: true
        layer.enabled: LyricsService.status === "ok"
        layer.smooth: true
        layer.effect: OpacityMask {
            maskSource: fadeMask
        }

        NumberAnimation {
            id: motionAnim
            target: root
            property: "motionProgress"
            from: 0.0
            to: 1.0
            duration: 800
            easing.type: Easing.Linear
        }

        NumberAnimation {
            id: scrollAnim
            target: lyricsList
            property: "contentY"
            duration: 550
            easing.type: Easing.BezierSpline
            // Mornye soft double-damped spring curve: starts smoothly from rest, no overshoot
            easing.bezierCurve: [0.32, 0.0, 0.14, 1.0, 1, 1]
        }

        ListView {
            id: lyricsList
            anchors.fill: parent
            anchors.topMargin: 1
            anchors.bottomMargin: 1
            cacheBuffer: 200
            spacing: 0
            clip: true
            boundsBehavior: Flickable.DragAndOvershootBounds
            maximumFlickVelocity: 2400
            model: LyricsService.displayLines

            onMovementStarted: {
                if (dragging || flicking) {
                    scrollAnim.stop()
                    root.resetScrollMotion()
                    root.userScrolling = true
                    userReturnTimer.restart()
                }
            }
            onMovementEnded: {
                if (root.userScrolling) userReturnTimer.restart()
            }

            WheelHandler {
                onWheel: {
                    if (!LyricsService.synced) return
                    scrollAnim.stop()
                    root.resetScrollMotion()
                    root.userScrolling = true
                    userReturnTimer.restart()
                }
            }

            header: Item {
                width: lyricsList.width
                height: LyricsService.isPlain ? 36 : Math.max(28, (lyricsList.height - 64) * 0.42)
            }

            footer: Item {
                width: lyricsList.width
                height: LyricsService.isPlain ? 48 : Math.max(28, (lyricsList.height - 64) * 0.58)
            }

            delegate: Item {
                id: lineRoot
                required property var modelData
                required property int index

                property bool _ready: false
                Component.onCompleted: Qt.callLater(() => lineRoot._ready = true)

                readonly property bool isGap: Boolean(modelData.gap)
                readonly property bool isBackground: Boolean(modelData.bg)
                readonly property bool hasBackingBelow: Boolean(modelData.hasBackingBelow)
                readonly property int chronIdx: modelData._chronIdx ?? index
                readonly property bool isV2: Boolean(modelData.v2)
                readonly property bool isPlainMode: LyricsService.isPlain
                readonly property bool isActive: !isPlainMode && Boolean(root.displayActiveMap[index])
                readonly property bool isPast: !isPlainMode && root.displayChronIndex >= 0 && chronIdx < root.displayChronIndex && !isActive
                readonly property bool hasWords: !isGap && Boolean(modelData.words && modelData.words.length > 0)
                readonly property bool isBackingRevealed: !isBackground || (root.displayChronIndex >= 0 && chronIdx <= root.displayChronIndex)
                property real revealProgress: isBackground ? (isBackingRevealed ? 1.0 : 0.0) : 1.0

                Behavior on revealProgress {
                    enabled: lineRoot.isBackground && lineRoot._ready && root._initialScrollDone && !root.isScrubbing
                    NumberAnimation { duration: 420; easing.type: Easing.InOutCubic }
                }

                readonly property real backingOpacity: {
                    const p = Math.max(0.0, Math.min(1.0, lineRoot.revealProgress))
                    const inv = 1.0 - p
                    return 1.0 - inv * inv * inv
                }
                readonly property int lyricFontSize: isBackground ? 17 : 23
                readonly property real topPad: isBackground ? 4 : 8
                readonly property real bottomPad: hasBackingBelow ? 0 : 8
                readonly property real fullRowHeight: isPlainMode
                    ? (plainText.implicitHeight + 12)
                    : (Math.max(isBackground ? 24 : 30, lineTextHolder.implicitHeight) + topPad + bottomPad)

                readonly property real lineVisualEnd: {
                    if (!hasWords) return 0
                    const ws = modelData.words
                    const last = ws[ws.length - 1]
                    return Math.max(last.e ?? last.t, last.t + 0.56) + 0.04
                }
                readonly property bool _nearPast: (
                    !isPlainMode
                    && !isActive
                    && hasWords
                    && root.displayChronIndex >= 0
                    && chronIdx < root.displayChronIndex
                    && chronIdx >= root.displayChronIndex - 2
                )
                readonly property bool isFinishingSweep: (
                    _nearPast
                    && root.currentPos >= (modelData.time ?? 0)
                    && root.currentPos <= lineVisualEnd
                )

                width: lyricsList.width
                height: isGap ? (isActive ? 40 : 0) : (isBackground ? fullRowHeight * revealProgress : fullRowHeight)
                clip: isGap || (isBackground && revealProgress < 0.999)
                opacity: isGap ? (isActive ? 1.0 : 0.0) : (isBackground ? backingOpacity : 1.0)
                visible: isGap ? (isActive || height > 0.5) : (!isBackground || revealProgress > 0.001)

                Behavior on height {
                    enabled: lineRoot.isGap
                    NumberAnimation { duration: 320; easing.type: Easing.InOutCubic }
                }
                Behavior on opacity {
                    enabled: lineRoot.isGap
                    NumberAnimation { duration: 280; easing.type: Easing.OutCubic }
                }

                // Mornye shared LyricScrollMotion staggered spring cascade
                property real inheritedOffset: 0

                Connections {
                    target: root
                    function onMotionRevisionChanged() {
                        if (lineRoot.isPlainMode || lineRoot.isGap) {
                            lineRoot.inheritedOffset = 0
                            return
                        }
                        const prevT = root._prevMotionProgress * 0.800
                        const prevScroll = root.softScrollCurve(prevT)
                        const prevRa = root._prevMotionFocus >= 0 ? (lineRoot.index - root._prevMotionFocus) : 0
                        lineRoot.inheritedOffset = lineRoot.inheritedOffset * (1.0 - prevScroll)
                            + root.rowScrollMotionOffset(prevRa, root._prevMotionProgress, root._prevMotionDistance)
                    }
                }

                transform: Translate {
                    y: {
                        if (lineRoot.isPlainMode || lineRoot.isGap || root.motionProgress >= 1.0) return 0
                        const t = root.motionProgress * 0.800
                        const scroll = root.softScrollCurve(t)
                        const inherited = lineRoot.inheritedOffset * (1.0 - scroll)
                        const ra = root.motionFocus >= 0 ? (lineRoot.index - root.motionFocus) : 0
                        return inherited + root.rowScrollMotionOffset(ra, root.motionProgress, root.motionDistance)
                    }
                }

                // Subtle hover pill for clickable synced lines
                Rectangle {
                    anchors.fill: parent
                    anchors.leftMargin: 4
                    anchors.rightMargin: 4
                    anchors.topMargin: 1
                    anchors.bottomMargin: 1
                    radius: 12
                    color: root.scheme.colOnSurface
                    opacity: (!lineRoot.isPlainMode && !lineRoot.isGap && lineMouse.containsMouse) ? 0.08 : 0.0
                    Behavior on opacity {
                        NumberAnimation { duration: 150; easing.type: Easing.OutCubic }
                    }
                }

                // Instrumental gap indicator (3 stationary dots illuminated sequentially)
                Loader {
                    anchors.verticalCenter: parent.verticalCenter
                    anchors.left: lineRoot.isV2 ? undefined : parent.left
                    anchors.right: lineRoot.isV2 ? parent.right : undefined
                    anchors.leftMargin: lineRoot.isV2 ? 0 : root.horizontalInset
                    anchors.rightMargin: lineRoot.isV2 ? root.horizontalInset : 0
                    active: lineRoot.isGap && (lineRoot.isActive || lineRoot.height > 1)
                    sourceComponent: Row {
                        id: gapDots
                        spacing: 8
                        readonly property real startSec: lineRoot.modelData.time ?? 0
                        readonly property real endSec: Math.max(startSec + 0.1, lineRoot.modelData.end ?? (startSec + 5))
                        readonly property real progress: Math.max(0, Math.min(1, (root.currentPos - startSec) / (endSec - startSec)))

                        Repeater {
                            model: 3
                            delegate: Rectangle {
                                required property int index
                                width: 10
                                height: 10
                                radius: 5
                                readonly property real dotFill: Math.max(0, Math.min(1, gapDots.progress * 3.0 - index))
                                color: root.scheme.colOnSurface
                                opacity: 0.25 + 0.75 * dotFill
                            }
                        }
                    }
                }

                // Plain unsynced lyrics text
                Text {
                    id: plainText
                    visible: lineRoot.isPlainMode && !lineRoot.isGap
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.leftMargin: root.horizontalInset
                    anchors.rightMargin: root.horizontalInset
                    anchors.verticalCenter: parent.verticalCenter
                    renderType: Text.QtRendering
                    text: lineRoot.modelData.text ?? ""
                    wrapMode: Text.WordWrap
                    lineHeight: 1.30
                    font.family: Appearance.font.family.main
                    font.pixelSize: 18
                    font.weight: Font.DemiBold
                    color: root.scheme.colOnSurface
                    opacity: 0.88
                }

                // Synced lyric line container with crisp single-layer opacity emphasis
                Item {
                    id: lineTextHolder
                    visible: !lineRoot.isPlainMode && !lineRoot.isGap
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.leftMargin: root.horizontalInset
                    anchors.rightMargin: root.horizontalInset
                    anchors.top: parent.top
                    anchors.topMargin: lineRoot.topPad
                    implicitHeight: wordSweepLoader.active && wordSweepLoader.item
                        ? wordSweepLoader.item.implicitHeight
                        : staticLyricText.implicitHeight

                    scale: (lineRoot.isActive || lineRoot.isFinishingSweep) ? 1.0 : 0.96
                    opacity: (lineRoot.isActive || lineRoot.isFinishingSweep) ? 1.0 : (lineRoot.isPast ? 0.44 : 0.72)
                    transformOrigin: lineRoot.isV2 ? Item.Right : Item.Left
                    transform: Translate {
                        y: lineRoot.isBackground ? (lineRoot.revealProgress - 1.0) * lineRoot.fullRowHeight : 0
                    }

                    Behavior on scale {
                        NumberAnimation { duration: 420; easing.type: Easing.OutCubic }
                    }
                    Behavior on opacity {
                        NumberAnimation {
                            duration: (lineRoot.isActive && lineRoot.hasWords) ? 180 : 420
                            easing.type: Easing.OutCubic
                        }
                    }

                    // Lightweight static text for inactive lines or line-synced active lines
                    Text {
                        id: staticLyricText
                        width: parent.width
                        visible: !(wordSweepLoader.active && wordSweepLoader.item)
                        renderType: Text.QtRendering
                        horizontalAlignment: lineRoot.isV2 ? Text.AlignRight : Text.AlignLeft
                        text: lineRoot.modelData.text ?? ""
                        wrapMode: Text.WordWrap
                        lineHeight: 1.24
                        font.family: Appearance.font.family.main
                        font.pixelSize: lineRoot.lyricFontSize
                        font.weight: Font.Bold
                        color: (lineRoot.isActive || lineRoot.isFinishingSweep)
                            ? root.scheme.colOnSurface
                            : root.scheme.colOnSurfaceVariant

                        Behavior on color {
                            ColorAnimation { duration: 320; easing.type: Easing.OutCubic }
                        }
                    }

                    // Word-by-word sweep (active line + overlapping previous line until it finishes)
                    Loader {
                        id: wordSweepLoader
                        width: parent.width
                        active: lineRoot.hasWords && (lineRoot.isActive || lineRoot.isFinishingSweep)
                        sourceComponent: Flow {
                            id: wordFlow
                            width: lineTextHolder.width
                            spacing: 0
                            layoutDirection: lineRoot.isV2 ? Qt.RightToLeft : Qt.LeftToRight

                            Repeater {
                                model: lineRoot.modelData.words ?? []
                                delegate: Item {
                                    id: wordItem
                                    required property var modelData

                                    readonly property real wStart: modelData.t ?? 0
                                    readonly property real wEnd: Math.max(wStart + 0.16, modelData.e ?? (wStart + 0.4))
                                    readonly property real wDur: wEnd - wStart
                                    readonly property real sweepProgress: {
                                        if (root.currentPos <= wStart) return 0
                                        if (root.currentPos >= wEnd) return 1
                                        return (root.currentPos - wStart) / wDur
                                    }
                                    readonly property real liftProgress: {
                                        const elapsed = root.currentPos - wStart
                                        if (elapsed < -0.18) return 0
                                        if (elapsed > 0.54) return 1
                                        const t = Math.max(0, Math.min(1, (elapsed + 0.18) / 0.72))
                                        return t * t * (3 - 2 * t)
                                    }

                                    readonly property bool isPendingOnly: sweepProgress <= 0.001
                                    readonly property bool isFinishedOnly: sweepProgress >= 0.999

                                    width: pendingWord.implicitWidth + (modelData.sp ? (lineRoot.isBackground ? 4.5 : 6) : 0)
                                    height: pendingWord.implicitHeight

                                    Text {
                                        id: pendingWord
                                        visible: !wordItem.isFinishedOnly
                                        y: -1.5 * wordItem.liftProgress
                                        renderType: Text.QtRendering
                                        text: wordItem.modelData.w ?? ""
                                        font.family: Appearance.font.family.main
                                        font.pixelSize: lineRoot.lyricFontSize
                                        font.weight: Font.Bold
                                        lineHeight: 1.24
                                        color: Qt.alpha(root.scheme.colOnSurfaceVariant, 0.56)
                                    }

                                    Item {
                                        visible: !wordItem.isPendingOnly
                                        y: pendingWord.y
                                        height: pendingWord.implicitHeight
                                        width: wordItem.isFinishedOnly
                                            ? pendingWord.implicitWidth
                                            : pendingWord.implicitWidth * wordItem.sweepProgress
                                        clip: !wordItem.isFinishedOnly

                                        Text {
                                            renderType: Text.QtRendering
                                            text: wordItem.modelData.w ?? ""
                                            font.family: Appearance.font.family.main
                                            font.pixelSize: lineRoot.lyricFontSize
                                            font.weight: Font.Bold
                                            lineHeight: 1.24
                                            color: root.scheme.colOnSurface
                                        }
                                    }
                                }
                            }
                        }
                    }
                }

                MouseArea {
                    id: lineMouse
                    anchors.fill: parent
                    enabled: !lineRoot.isPlainMode && !lineRoot.isGap && (!lineRoot.isBackground || lineRoot.revealProgress >= 0.99) && (root.player?.canSeek ?? false)
                    hoverEnabled: enabled
                    cursorShape: enabled ? Qt.PointingHandCursor : Qt.ArrowCursor
                    onClicked: {
                        const targetSec = lineRoot.modelData.time ?? 0
                        const targetFocus = lineRoot.modelData._focusRow ?? lineRoot.index
                        if (root.player && targetSec >= 0) {
                            root.player.position = targetSec
                            LyricsService.notifySeek(targetSec)
                            root.currentPos = targetSec
                            root.userScrolling = false
                            userReturnTimer.stop()
                            if (targetFocus === root.displayFocusIndex) {
                                scrollToIndex(targetFocus, false, 380)
                            }
                        }
                    }
                }
            }
        }
    }
}
