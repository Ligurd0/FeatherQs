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
    property bool animatingPopup: false
    property string sizePreset: "medium"
    readonly property bool isSmall: root.sizePreset === "small"
    readonly property bool isLarge: root.sizePreset === "large"
    property real scrubSeconds: -1
    readonly property real horizontalInset: root.isSmall ? 10 : (root.isLarge ? 16 : 14)
    readonly property int leadFontSize: root.isSmall ? 19 : (root.isLarge ? 28 : 23)
    readonly property int bgFontSize: root.isSmall ? 14 : (root.isLarge ? 21 : 17)
    readonly property int translationFontSize: root.isSmall ? 13 : (root.isLarge ? 18 : 15)
    readonly property int bgTranslationFontSize: root.isSmall ? 11 : (root.isLarge ? 15 : 13)
    readonly property real translationTopGap: root.isSmall ? 1.5 : (root.isLarge ? 2.5 : 2)
    readonly property int plainFontSize: root.isSmall ? 15 : (root.isLarge ? 22 : 18)
    readonly property int statusFontSize: root.isSmall ? 19 : (root.isLarge ? 26 : 22)
    readonly property real loadingIndicatorSize: root.isSmall ? 44 : (root.isLarge ? 60 : 52)
    readonly property real retryBtnHeight: root.isSmall ? 30 : (root.isLarge ? 38 : 34)
    readonly property int retryFontSize: root.isSmall ? 12 : (root.isLarge ? 14 : 13)
    readonly property real leadTopPad: root.isSmall ? 6 : (root.isLarge ? 10 : 8)
    readonly property real bgTopPad: root.isSmall ? 3 : (root.isLarge ? 5 : 4)
    readonly property real plainRowPad: root.isSmall ? 10 : (root.isLarge ? 14 : 12)
    readonly property real leadMinRowH: root.isSmall ? 24 : (root.isLarge ? 36 : 30)
    readonly property real bgMinRowH: root.isSmall ? 20 : (root.isLarge ? 28 : 24)
    readonly property real gapRowHeight: root.isSmall ? 34 : (root.isLarge ? 48 : 40)
    readonly property real gapDotSize: root.isSmall ? 8 : (root.isLarge ? 12 : 10)
    readonly property real gapDotSpacing: root.isSmall ? 6 : (root.isLarge ? 10 : 8)
    readonly property real hoverPillRadius: root.isSmall ? 10 : (root.isLarge ? 14 : 12)
    readonly property real headerCenterSub: root.isSmall ? 52 : (root.isLarge ? 78 : 64)
    readonly property real plainHeaderH: root.isSmall ? 28 : (root.isLarge ? 44 : 36)
    readonly property real plainFooterH: root.isSmall ? 36 : (root.isLarge ? 58 : 48)
    readonly property real wordLiftPx: root.isSmall ? 1.2 : (root.isLarge ? 1.8 : 1.5)
    readonly property color _pendingWordColor: Qt.alpha(root.scheme.colOnSurfaceVariant, 0.62)
    readonly property real _leadSpaceWidth: leadSpaceMetrics.advanceWidth > 0 ? leadSpaceMetrics.advanceWidth : (root.isSmall ? 5.0 : (root.isLarge ? 7.3 : 6.0))
    readonly property real _bgSpaceWidth: bgSpaceMetrics.advanceWidth > 0 ? bgSpaceMetrics.advanceWidth : (root.isSmall ? 3.7 : (root.isLarge ? 5.5 : 4.5))

    TextMetrics {
        id: leadSpaceMetrics
        font.family: Appearance.font.family.main
        font.pixelSize: root.leadFontSize
        font.weight: Font.Bold
        text: " "
    }
    TextMetrics {
        id: bgSpaceMetrics
        font.family: Appearance.font.family.main
        font.pixelSize: root.bgFontSize
        font.weight: Font.Bold
        text: " "
    }

    onSizePresetChanged: {
        if (root.popupOpen && LyricsService.status === "ok" && LyricsService.synced && LyricsService.hasPositionSync && !root.userScrolling && !root.isScrubbing) {
            Qt.callLater(root.snapToCurrentFocus)
        }
    }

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
    property bool _scrollPending: false
    property bool _scrollForceInstant: false

    function _flushPendingScroll() {
        root._scrollPending = false
        if (root.isScrubbing) return
        const target = root.displayFocusIndex
        if (!root._initialScrollDone) {
            root._scrollForceInstant = false
            if (!LyricsService.hasPositionSync) return
            root.snapToCurrentFocus()
            return
        }
        if (root._scrollForceInstant || snapSettleTimer.running) {
            snapSettleTimer.stop()
            root._scrollForceInstant = false
            root._lastScrolledIndex = target
            scrollToIndex(target, true)
            return
        }
        const deltaIdx = target - root._lastScrolledIndex
        const isLargeJump = Math.abs(deltaIdx) > 4
        const isForwardStep = (root._lastScrolledIndex >= -1 && deltaIdx > 0 && deltaIdx <= 4)
        const shouldCascade = isForwardStep && !root.userScrolling
        root._lastScrolledIndex = target
        scrollToIndex(target, false, isLargeJump ? 220 : 550, shouldCascade)
    }

    // Mornye _SoftSpringCurve(20, 550ms) & damped spring (stiffness=121, ratio=0.85)
    readonly property real _softScrollEnd: 1.0 - Math.exp(-11.0) * (1.0 + 11.0 + 60.5)
    readonly property real _motionT: root.motionProgress * 0.800
    readonly property real _motionScroll: root.motionProgress >= 1.0 ? 1.0 : root.softScrollCurve(root._motionT)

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

    function rowScrollMotionOffset(rowsAfter, progress, distance, precomputedScroll) {
        if (progress >= 1.0 || rowsAfter <= 0 || distance === 0.0) return 0.0
        const t = progress * 0.800
        const scroll = (precomputedScroll !== undefined) ? precomputedScroll : softScrollCurve(t)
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

    readonly property bool _canRunClocks: root.popupOpen && root.visible && !root.animatingPopup && LyricsService.playing && !root.isScrubbing && LyricsService.synced && LyricsService.hasPositionSync
    property bool _wordClockRunning: false

    onAnimatingPopupChanged: {
        if (!root.animatingPopup && root.popupOpen) {
            if (LyricsService.synced) LyricsService.update()
            root.currentPos = LyricsService.currentPosition() + LyricsService.leadSeconds
            root.syncWordClock()
        }
    }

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
            if (LyricsService._nextBoundaryPos >= 0 && p >= LyricsService._nextBoundaryPos) {
                LyricsService.update()
            }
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
            snapSettleTimer.stop()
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
        if (lyricsList.height <= 0 || lyricsList.count === 0) return
        const target = root.displayFocusIndex
        root._lastTrackRevision = LyricsService.trackRevision
        root._lastScrolledIndex = target
        scrollToIndex(target, true)
        root._initialScrollDone = true
        snapSettleTimer.restart()
    }

    function scrollToIndex(idx, instant, customDuration, triggerCascade) {
        if (!LyricsService.synced || lyricsList.count === 0 || lyricsList.height <= 0) return
        if (root.userScrolling && !instant) return
        const targetIdx = idx < 0 ? 0 : Math.min(idx, lyricsList.count - 1)
        if (instant) {
            lyricsList.forceLayout()
        }
        let item = lyricsList.itemAtIndex(targetIdx)
        if (!item) {
            root.resetScrollMotion()
            lyricsList.positionViewAtIndex(targetIdx, ListView.Center)
            lyricsList.forceLayout()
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
            root.currentPos = LyricsService.currentPosition() + LyricsService.leadSeconds
            root.syncWordClock()
            if (root.isScrubbing) return
            const isNewTrack = (root._lastTrackRevision !== LyricsService.trackRevision)
            if (isNewTrack) {
                root._lastTrackRevision = LyricsService.trackRevision
                root._initialScrollDone = false
                root._lastScrolledIndex = -2
                root._scrollForceInstant = true
            }
            if (!root._scrollPending) {
                root._scrollPending = true
                Qt.callLater(root._flushPendingScroll)
            }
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
            if (!root.isScrubbing && LyricsService.hasPositionSync) {
                root.currentPos = LyricsService.currentPosition() + LyricsService.leadSeconds
                root.syncWordClock()
            }
        }
        function onBaseTimeChanged() {
            if (!root.isScrubbing && LyricsService.hasPositionSync) {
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
            } else {
                scrollAnim.stop()
                snapSettleTimer.stop()
                userReturnTimer.stop()
                root.resetScrollMotion()
            }
        }
        function onTrackRevisionChanged() {
            root.userScrolling = false
            root._initialScrollDone = false
            root._lastScrolledIndex = -2
            root._lastTrackRevision = LyricsService.trackRevision
            root.currentPos = LyricsService.hasPositionSync ? (LyricsService.currentPosition() + LyricsService.leadSeconds) : 0
            scrollAnim.stop()
            snapSettleTimer.stop()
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

    Timer {
        id: snapSettleTimer
        interval: 60
        repeat: false
        onTriggered: {
            if (root.popupOpen && !root.userScrolling && !root.isScrubbing && LyricsService.synced && LyricsService.hasPositionSync) {
                root.scrollToIndex(root.displayFocusIndex, true)
            }
        }
    }

    function _syncAcquisition() {
        if (root.popupOpen && !root._acquired) {
            root._acquired = true
            LyricsService.acquire()
        } else if (!root.popupOpen && root._acquired) {
            root._acquired = false
            LyricsService.release()
        }
    }

    onPopupOpenChanged: {
        root._syncAcquisition()
        if (root.popupOpen) {
            root.userScrolling = false
            userReturnTimer.stop()
            root.currentPos = LyricsService.currentPosition() + LyricsService.leadSeconds
            root.syncWordClock()
            if (LyricsService.status === "ok" && LyricsService.synced && LyricsService.hasPositionSync) {
                if (root._initialScrollDone && root._lastTrackRevision === LyricsService.trackRevision) {
                    Qt.callLater(() => root.scrollToIndex(root.displayFocusIndex, true))
                } else {
                    Qt.callLater(root.snapToCurrentFocus)
                }
            }
        } else {
            scrollAnim.stop()
            snapSettleTimer.stop()
            root.resetScrollMotion()
            userReturnTimer.stop()
        }
    }

    Component.onCompleted: {
        root._syncAcquisition()
        if (root.popupOpen) {
            root.currentPos = LyricsService.currentPosition() + LyricsService.leadSeconds
            root.syncWordClock()
            if (LyricsService.status === "ok" && LyricsService.synced && LyricsService.hasPositionSync) {
                if (root._initialScrollDone && root._lastTrackRevision === LyricsService.trackRevision) {
                    Qt.callLater(() => root.scrollToIndex(root.displayFocusIndex, true))
                } else {
                    Qt.callLater(root.snapToCurrentFocus)
                }
            }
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
            active: root.popupOpen && LyricsService.status === "loading"
            sourceComponent: MaterialLoadingIndicator {
                loading: true
                colBg: "transparent"
                colShape: root.scheme.colPrimary
                implicitSize: root.loadingIndicatorSize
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
            font.pixelSize: root.statusFontSize
            font.weight: Font.DemiBold
            color: root.scheme.colOnSurfaceVariant
        }

        RippleButton {
            visible: LyricsService.status === "not_found"
            Layout.alignment: Qt.AlignHCenter
            implicitWidth: retryLabel.implicitWidth + 32
            implicitHeight: root.retryBtnHeight
            buttonRadius: root.retryBtnHeight / 2
            colBackground: root.scheme.colSecondaryContainer
            colBackgroundHover: Qt.lighter(root.scheme.colSecondaryContainer, 1.15)
            colRipple: Qt.alpha(root.scheme.colOnSecondaryContainer, 0.16)
            downAction: () => LyricsService.restartLyrics(true)

            contentItem: StyledText {
                id: retryLabel
                horizontalAlignment: Text.AlignHCenter
                verticalAlignment: Text.AlignVCenter
                text: Translation.tr("Retry")
                font.pixelSize: root.retryFontSize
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
        opacity: (LyricsService.isPlain || root._initialScrollDone) ? 1.0 : 0.0
        clip: true
        layer.enabled: root.visible && LyricsService.status === "ok"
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

            onHeightChanged: {
                if (height > 0 && count > 0 && LyricsService.synced && LyricsService.hasPositionSync && !root._initialScrollDone) {
                    Qt.callLater(root.snapToCurrentFocus)
                }
            }
            onCountChanged: {
                if (count > 0 && height > 0 && LyricsService.synced && LyricsService.hasPositionSync && !root._initialScrollDone) {
                    Qt.callLater(root.snapToCurrentFocus)
                }
            }

            onMovementStarted: {
                if (dragging || flicking) {
                    scrollAnim.stop()
                    snapSettleTimer.stop()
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
                height: LyricsService.isPlain ? root.plainHeaderH : Math.max(28, (lyricsList.height - root.headerCenterSub) * 0.42)
            }

            footer: Item {
                width: lyricsList.width
                height: LyricsService.isPlain ? root.plainFooterH : Math.max(28, (lyricsList.height - root.headerCenterSub) * 0.58)
            }

            delegate: Item {
                id: lineRoot
                required property var modelData
                required property int index

                property bool _ready: false
                Component.onCompleted: Qt.callLater(() => { if (lineRoot) lineRoot._ready = true })

                readonly property bool isGap: Boolean(modelData.gap)
                readonly property bool isBackground: Boolean(modelData.bg)
                readonly property bool hasBackingBelow: Boolean(modelData.hasBackingBelow)
                readonly property int chronIdx: modelData._chronIdx ?? index
                readonly property bool isV2: Boolean(modelData.v2)
                readonly property bool isPlainMode: LyricsService.isPlain
                readonly property string translationTextStr: String(modelData.translation ?? "").trim()
                readonly property bool hasTranslation: !isGap && !isPlainMode && translationTextStr.length > 0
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
                readonly property int lyricFontSize: isBackground ? root.bgFontSize : root.leadFontSize
                readonly property real topPad: isBackground ? root.bgTopPad : root.leadTopPad
                readonly property real bottomPad: hasBackingBelow ? 0 : root.leadTopPad
                readonly property real fullRowHeight: isPlainMode
                    ? (plainText.implicitHeight + root.plainRowPad)
                    : (Math.max(isBackground ? root.bgMinRowH : root.leadMinRowH, lineTextHolder.implicitHeight) + topPad + bottomPad)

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
                readonly property bool _inWordWindow: (
                    lineRoot.hasWords
                    && !lineRoot.isPlainMode
                    && (
                        lineRoot.isActive
                        || lineRoot.isFinishingSweep
                        || (
                            root.displayChronIndex >= 0
                            && lineRoot.chronIdx >= root.displayChronIndex - 3
                            && lineRoot.chronIdx <= root.displayChronIndex + 4
                        )
                        || (
                            root.displayChronIndex < 0
                            && lineRoot.chronIdx >= 0
                            && lineRoot.chronIdx <= 4
                        )
                    )
                )
                // Constant for non-active pre-warmed rows so 60 FPS wordClock never re-evaluates them
                readonly property real _lineClockPos: (lineRoot.isActive || lineRoot.isFinishingSweep)
                    ? root.currentPos
                    : (lineRoot.isPast ? (lineRoot.lineVisualEnd + 1.0) : -1.0)
                readonly property bool _wordFlowReady: wordSweepLoader.active
                    && wordSweepLoader.status === Loader.Ready
                    && wordSweepLoader.item !== null
                    && wordSweepLoader.item.implicitHeight > 0

                width: lyricsList.width
                height: isGap ? (isActive ? root.gapRowHeight : 0) : (isBackground ? fullRowHeight * revealProgress : fullRowHeight)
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
                        const scroll = root._motionScroll
                        const inherited = lineRoot.inheritedOffset * (1.0 - scroll)
                        const ra = root.motionFocus >= 0 ? (lineRoot.index - root.motionFocus) : 0
                        return inherited + root.rowScrollMotionOffset(ra, root.motionProgress, root.motionDistance, scroll)
                    }
                }

                // Subtle hover pill for clickable synced lines
                Rectangle {
                    anchors.fill: parent
                    anchors.leftMargin: 4
                    anchors.rightMargin: 4
                    anchors.topMargin: 1
                    anchors.bottomMargin: 1
                    radius: root.hoverPillRadius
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
                        spacing: root.gapDotSpacing
                        readonly property real startSec: lineRoot.modelData.time ?? 0
                        readonly property real endSec: Math.max(startSec + 0.1, lineRoot.modelData.end ?? (startSec + 5))
                        readonly property real progress: Math.max(0, Math.min(1, (root.currentPos - startSec) / (endSec - startSec)))

                        Repeater {
                            model: 3
                            delegate: Rectangle {
                                required property int index
                                width: root.gapDotSize
                                height: root.gapDotSize
                                radius: root.gapDotSize / 2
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
                    x: root.horizontalInset
                    width: Math.max(1, lyricsList.width - root.horizontalInset * 2)
                    anchors.verticalCenter: parent.verticalCenter
                    renderType: Text.QtRendering
                    text: lineRoot.modelData.text ?? ""
                    wrapMode: Text.WordWrap
                    lineHeight: 1.30
                    font.family: Appearance.font.family.main
                    font.pixelSize: root.plainFontSize
                    font.weight: Font.DemiBold
                    color: root.scheme.colOnSurface
                    opacity: 0.88
                }

                // Synced lyric line container with crisp single-layer opacity emphasis
                Item {
                    id: lineTextHolder
                    visible: !lineRoot.isPlainMode && !lineRoot.isGap
                    x: root.horizontalInset
                    y: lineRoot.topPad
                    width: Math.max(1, lyricsList.width - root.horizontalInset * 2)
                    readonly property real mainContentHeight: lineRoot._wordFlowReady
                        ? wordSweepLoader.item.implicitHeight
                        : staticLyricText.implicitHeight
                    implicitHeight: mainContentHeight + (lineRoot.hasTranslation ? (root.translationTopGap + translationText.implicitHeight) : 0)

                    scale: (lineRoot.isActive || lineRoot.isFinishingSweep) ? 1.0 : 0.96
                    opacity: (lineRoot.isActive || lineRoot.isFinishingSweep) ? 1.0 : (lineRoot.isPast ? 0.44 : (lineRoot.hasWords ? 1.0 : 0.72))
                    transformOrigin: lineRoot.isV2 ? Item.Right : Item.Left
                    transform: Translate {
                        y: lineRoot.isBackground ? (lineRoot.revealProgress - 1.0) * lineRoot.fullRowHeight : 0
                    }

                    Behavior on scale {
                        enabled: lineRoot._ready && root._initialScrollDone && !root.isScrubbing
                        NumberAnimation { duration: 420; easing.type: Easing.OutCubic }
                    }
                    Behavior on opacity {
                        enabled: lineRoot._ready && root._initialScrollDone && !root.isScrubbing
                        NumberAnimation {
                            duration: 420
                            easing.type: Easing.OutCubic
                        }
                    }

                    // Lightweight static text for inactive lines or line-synced active lines
                    Text {
                        id: staticLyricText
                        width: lineTextHolder.width
                        visible: !lineRoot._wordFlowReady
                        renderType: Text.QtRendering
                        horizontalAlignment: lineRoot.isV2 ? Text.AlignRight : Text.AlignLeft
                        text: lineRoot.modelData.text ?? ""
                        wrapMode: Text.WordWrap
                        lineHeight: 1.24
                        font.family: Appearance.font.family.main
                        font.pixelSize: lineRoot.lyricFontSize
                        font.weight: Font.Bold
                        color: lineRoot.hasWords
                            ? ((lineRoot.isActive || lineRoot.isFinishingSweep || lineRoot.isPast)
                                ? root.scheme.colOnSurface
                                : root._pendingWordColor)
                            : ((lineRoot.isActive || lineRoot.isFinishingSweep)
                                ? root.scheme.colOnSurface
                                : root.scheme.colOnSurfaceVariant)

                        Behavior on color {
                            enabled: !lineRoot.hasWords && lineRoot._ready && root._initialScrollDone && !root.isScrubbing
                            ColorAnimation { duration: 320; easing.type: Easing.OutCubic }
                        }
                    }

                    // Word-by-word sweep (active line + overlapping previous line until it finishes)
                    Loader {
                        id: wordSweepLoader
                        width: lineTextHolder.width
                        active: lineRoot._inWordWindow
                        visible: lineRoot._wordFlowReady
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
                                        if (lineRoot._lineClockPos <= wStart) return 0
                                        if (lineRoot._lineClockPos >= wEnd) return 1
                                        return (lineRoot._lineClockPos - wStart) / wDur
                                    }
                                    readonly property real liftProgress: {
                                        const elapsed = lineRoot._lineClockPos - wStart
                                        if (elapsed <= 0.0) return 0
                                        if (elapsed >= 0.54) return 1
                                        const t = elapsed / 0.54
                                        return t * t * (3 - 2 * t)
                                    }

                                    readonly property bool isPendingOnly: sweepProgress <= 0.001
                                    readonly property bool isFinishedOnly: sweepProgress >= 0.999

                                    width: pendingWord.implicitWidth + (wordItem.modelData.sp ? (lineRoot.isBackground ? root._bgSpaceWidth : root._leadSpaceWidth) : 0)
                                    height: pendingWord.implicitHeight

                                    Text {
                                        id: pendingWord
                                        visible: !wordItem.isFinishedOnly
                                        y: -root.wordLiftPx * wordItem.liftProgress
                                        renderType: Text.QtRendering
                                        text: wordItem.modelData.w ?? ""
                                        font.family: Appearance.font.family.main
                                        font.pixelSize: lineRoot.lyricFontSize
                                        font.weight: Font.Bold
                                        lineHeight: 1.24
                                        color: root._pendingWordColor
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

                    // Secondary translation sub-line (Mornye 1:1 styling, explicit synchronous y/width)
                    Text {
                        id: translationText
                        visible: lineRoot.hasTranslation
                        y: lineTextHolder.mainContentHeight + root.translationTopGap
                        width: lineTextHolder.width
                        renderType: Text.QtRendering
                        horizontalAlignment: lineRoot.isV2 ? Text.AlignRight : Text.AlignLeft
                        text: lineRoot.translationTextStr
                        wrapMode: Text.WordWrap
                        lineHeight: 1.24
                        font.family: Appearance.font.family.main
                        font.pixelSize: lineRoot.isBackground ? root.bgTranslationFontSize : root.translationFontSize
                        font.weight: Font.Medium
                        color: (lineRoot.isActive || lineRoot.isFinishingSweep)
                            ? Qt.alpha(root.scheme.colOnSurface, 0.72)
                            : Qt.alpha(root.scheme.colOnSurfaceVariant, 0.68)

                        Behavior on color {
                            enabled: lineRoot.hasTranslation && lineRoot._ready && root._initialScrollDone && !root.isScrubbing
                            ColorAnimation { duration: 320; easing.type: Easing.OutCubic }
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
                            if (root.player === LyricsService.activePlayer) {
                                LyricsService.notifySeek(targetSec)
                            }
                            root.player.position = targetSec
                            root.currentPos = targetSec + LyricsService.leadSeconds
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
