pragma ComponentBehavior: Bound
import QtQuick
import qs.modules.common
import qs.modules.common.widgets

/**
 * Pure QtQuick Material 3 Expressive straight seek slider (0 Canvas/CPU repaints).
 * Matches Mornye's desktop seek bar: thin rounded active/inactive tracks, vertical
 * pill thumb with clean 3px gap on both sides, and 3px end stop dot.
 */
Item {
    id: root

    property real value: 0
    property bool canSeek: true
    property bool animateMotion: true
    property color primaryColor: "#ffffff"
    property color badgeTextColor: "#000000"
    property color trackColor: Qt.rgba(1, 1, 1, 0.22)

    property bool _scrubActive: false
    readonly property bool scrubbing: root._scrubActive

    property bool _motionReady: false
    onAnimateMotionChanged: {
        if (!animateMotion) {
            root._scrubActive = false
            root._motionReady = false
            root.returningToStart = false
            root._snapPhysics()
        } else {
            Qt.callLater(() => {
                if (root.animateMotion) {
                    root._snapPhysics()
                    root._motionReady = true
                }
            })
        }
    }
    onVisibleChanged: {
        if (!visible) {
            root._scrubActive = false
            root.returningToStart = false
            root._snapPhysics()
        }
    }
    onWidthChanged: {
        if (!root._physicsActive || !root.visible || !root._motionReady) {
            root._snapPhysics()
        }
    }
    Component.onCompleted: {
        root._snapPhysics()
        if (root.animateMotion) {
            Qt.callLater(() => {
                if (root.animateMotion) {
                    root._snapPhysics()
                    root._motionReady = true
                }
            })
        }
    }
    property real previewValue: 0
    readonly property real effectiveValue: {
        const raw = root.scrubbing ? root.previewValue : root.value
        if (isNaN(raw) || !isFinite(raw)) return 0
        return Math.max(0, Math.min(1, raw))
    }

    signal seekCommitted(real normalizedValue)

    property real trackHeight: 4
    property real restThumbHeight: 16
    property real activeThumbHeight: 20
    property real minSquashHeight: 7.5
    property real squashDrop: 13.5
    property real badgeHeight: 24
    property real badgePadH: 14
    property real badgeIconSize: 16
    property real badgeFontSize: 12

    implicitHeight: 22

    readonly property real padX: 2
    readonly property real trackH: root.trackHeight
    readonly property real thumbGap: 3.5
    readonly property real usableWidth: Math.max(0, root.width - root.padX * 2)
    readonly property real targetX: root.padX + root.usableWidth * root.effectiveValue

    // Continuous vsync-locked spring-damper physics (0% idle CPU when settled):
    //   targetX --(Fast Spatial spring)--> headX --(tethered viscous spring)--> tailX
    // While scrubbing, headX locks directly to the pointer (0ms latency) and tailX trails behind.
    property real headX: 0
    property real tailX: 0
    property real _headVel: 0
    property real _tailVel: 0
    property real _visualLag: 0
    property bool _physicsActive: false
    property bool returningToStart: false

    readonly property real _maxTether: 20.0

    function _clampTailToTether() {
        if (root.headX - root.tailX > root._maxTether) {
            root.tailX = root.headX - root._maxTether
            if (root._tailVel < 0) root._tailVel = 0
        } else if (root.tailX - root.headX > root._maxTether) {
            root.tailX = root.headX + root._maxTether
            if (root._tailVel > 0) root._tailVel = 0
        }
    }

    function _snapPhysics() {
        root.headX = root.targetX
        root.tailX = root.targetX
        root._headVel = 0
        root._tailVel = 0
        root._visualLag = 0
        root.returningToStart = false
        root._physicsActive = false
    }

    onTargetXChanged: {
        if (!root.visible || !root._motionReady) {
            root._snapPhysics()
        } else if (!root.scrubbing) {
            if (!root._physicsActive && Math.abs(root.targetX - root.headX) < 2.2) {
                root.headX = root.targetX
                root.tailX = root.targetX
            } else {
                root._physicsActive = true
            }
        }
    }

    FrameAnimation {
        id: thumbPhysics
        running: root._physicsActive && root.visible && root._motionReady
        onTriggered: {
            const dt = Math.min(0.033, Math.max(0.001, frameTime > 0 ? frameTime : 0.016))
            const sdt = dt * 0.5
            const target = root.targetX
            let hx = root.headX
            let hv = root._headVel
            let tx = root.tailX
            let tv = root._tailVel
            let vlag = root._visualLag

            // Nearly critically damped springs (zero oscillation / zero edge-swap twitch)
            const kH = root.returningToStart ? 820.0 : 540.0
            const cH = root.returningToStart ? 54.4 : 44.15 // 2 * 0.95 * sqrt(kH)
            const kT = root.scrubbing ? 340.0 : (root.returningToStart ? 820.0 : 540.0)
            const cT = root.scrubbing ? 34.67 : (root.returningToStart ? 53.3 : 43.22) // zeta=0.94 scrub, zeta=0.93 free
            const maxTether = root._maxTether

            for (let s = 0; s < 2; ++s) {
                if (root.scrubbing) {
                    hx = target
                    hv = 0
                } else {
                    hv += ((target - hx) * kH - hv * cH) * sdt
                    hx += hv * sdt
                }

                tv += ((hx - tx) * kT - tv * cT) * sdt
                tx += tv * sdt

                if (hx - tx > maxTether) {
                    tx = hx - maxTether
                    if (tv < 0) tv = 0
                } else if (tx - hx > maxTether) {
                    tx = hx + maxTether
                    if (tv > 0) tv = 0
                }

                const rawLag = hx - tx
                if (rawLag * vlag < 0.0) {
                    const nextLag = vlag + (rawLag - vlag) * (1.0 - Math.exp(-40.0 * sdt))
                    vlag = (nextLag * vlag < 0.0) ? 0.0 : nextLag
                } else {
                    const rate = Math.abs(rawLag) > Math.abs(vlag) ? 6.8 : 40.0
                    vlag += (rawLag - vlag) * (1.0 - Math.exp(-rate * sdt))
                }
            }

            if (root.returningToStart && hx <= target + 2.5) {
                root.returningToStart = false
            }

            const headSettled = root.scrubbing || (Math.abs(target - hx) < 0.05 && Math.abs(hv) < 0.5)
            const tailSettled = Math.abs(hx - tx) < 0.05 && Math.abs(tv) < 0.5 && Math.abs(vlag) < 0.05
            if (headSettled && tailSettled) {
                root.headX = target
                root.tailX = target
                root._headVel = 0
                root._tailVel = 0
                root._visualLag = 0
                root.returningToStart = false
                root._physicsActive = false
            } else {
                root.headX = hx
                root._headVel = hv
                root.tailX = tx
                root._tailVel = tv
                root._visualLag = vlag
            }
        }
    }

    // C-infinity smooth threshold keeps 1Hz playback ticks calm without any kink at 0
    readonly property real smoothLag: root._visualLag * (root._visualLag * root._visualLag) / (root._visualLag * root._visualLag + 1.5)
    readonly property real maxStretch: 15.0
    // Signed trailing stretch: >0 moving right (tail stretches LEFT), <0 moving left (tail stretches RIGHT)
    readonly property real stretchDelta: root.maxStretch * Math.tanh(root.smoothLag / 11.5)
    readonly property real stretchMag: Math.abs(root.stretchDelta)
    readonly property real squashRatio: Math.min(1.0, root.stretchMag / root.maxStretch)

    property real animatedBaseWidth: root.scrubbing ? 3.0 : 4.0
    Behavior on animatedBaseWidth {
        enabled: root.visible && root._motionReady
        NumberAnimation { duration: 150; easing.type: Easing.OutCubic }
    }
    property real animatedBaseHeight: (dragArea.containsMouse || root.scrubbing || root._seekBadgeVisible) ? root.activeThumbHeight : root.restThumbHeight
    Behavior on animatedBaseHeight {
        enabled: root.visible && root._motionReady
        NumberAnimation { duration: 150; easing.type: Easing.OutCubic }
    }

    // Leading edge stays at headX; liquid trailing edge stretches BEHIND headX (opposite to movement)
    readonly property real thumbLeftRaw: root.stretchDelta >= 0
        ? (root.headX - root.stretchDelta - root.animatedBaseWidth / 2)
        : (root.headX - root.animatedBaseWidth / 2)
    readonly property real thumbRightRaw: root.stretchDelta >= 0
        ? (root.headX + root.animatedBaseWidth / 2)
        : (root.headX - root.stretchDelta + root.animatedBaseWidth / 2)

    readonly property real thumbLeft: Math.max(root.padX, Math.min(root.width - root.padX - root.animatedBaseWidth, thumbLeftRaw))
    readonly property real thumbRight: Math.max(thumbLeft + root.animatedBaseWidth, Math.min(root.width - root.padX, thumbRightRaw))
    readonly property real thumbWidth: thumbRight - thumbLeft
    // Volume-preserving liquid squash: deeper flattening at peak velocity, smooth monotonic return
    readonly property real thumbHeight: Math.max(root.minSquashHeight, root.animatedBaseHeight - root.squashDrop * Math.pow(root.squashRatio, 1.45))
    readonly property real thumbCenterX: (thumbLeft + thumbRight) / 2

    // Active left track
    Rectangle {
        id: activeTrack
        x: root.padX
        anchors.verticalCenter: parent.verticalCenter
        height: root.trackH
        radius: height / 2
        width: Math.max(0, root.thumbLeft - root.thumbGap - root.padX)
        visible: width > 0.5
        color: root.primaryColor
    }

    // Inactive right track
    Rectangle {
        id: inactiveTrack
        x: root.thumbRight + root.thumbGap
        anchors.verticalCenter: parent.verticalCenter
        height: root.trackH
        radius: height / 2
        width: Math.max(0, (root.width - root.padX) - x)
        visible: width > 0.5
        color: root.trackColor
    }

    // End stop indicator dot
    Rectangle {
        anchors.verticalCenter: parent.verticalCenter
        anchors.right: parent.right
        anchors.rightMargin: root.padX + 0.5
        width: Math.max(3, Math.round(root.trackH * 0.75))
        height: width
        radius: width / 2
        visible: root.effectiveValue < 0.985
        color: root.primaryColor
        opacity: 0.72
    }

    // Vertical pill thumb
    Rectangle {
        id: thumb
        x: root.thumbLeft
        anchors.verticalCenter: parent.verticalCenter
        width: root.thumbWidth
        height: root.thumbHeight
        radius: Math.min(width, height) / 2
        color: root.primaryColor
    }

    MouseArea {
        id: dragArea
        anchors.fill: parent
        enabled: root.canSeek
        hoverEnabled: true
        cursorShape: root.canSeek ? (root.scrubbing ? Qt.ClosedHandCursor : Qt.PointingHandCursor) : Qt.ArrowCursor
        preventStealing: true

        function updateFromX(px) {
            if (root.usableWidth <= 0) return 0
            return Math.max(0, Math.min(1, (px - root.padX) / root.usableWidth))
        }

        onPressed: mouse => {
            if (root._seekBadgeVisible) root.hideSeekFeedback()
            root.returningToStart = false
            root.previewValue = updateFromX(mouse.x)
            root._scrubActive = true
            root.headX = root.targetX
            root._headVel = 0
            root._clampTailToTether()
            root._physicsActive = true
        }
        onPositionChanged: mouse => {
            if (!root._scrubActive) return
            root.previewValue = updateFromX(mouse.x)
            root.headX = root.targetX
            root._headVel = 0
            root._clampTailToTether()
            root._physicsActive = true
        }
        onReleased: mouse => {
            const finalVal = updateFromX(mouse.x)
            root.previewValue = finalVal
            root.seekCommitted(finalVal)
            root._scrubActive = false
            root._physicsActive = true
        }
        onCanceled: {
            root._scrubActive = false
            root.previewValue = root.value
            root._physicsActive = true
        }
    }

    property int _seekDir: 1
    property int _seekAccumulatedSeconds: 0
    property bool _seekBadgeVisible: false

    function showSeekFeedback(deltaSeconds) {
        const dir = deltaSeconds < 0 ? -1 : 1
        const secs = Math.round(Math.abs(deltaSeconds))
        if (secs <= 0) return

        const continuingBurst = root._seekBadgeVisible && seekBadgeHideTimer.running && root._seekDir === dir
        root._seekDir = dir
        root._seekAccumulatedSeconds = continuingBurst ? (root._seekAccumulatedSeconds + secs) : secs

        if (root.visible && root._motionReady && !root.scrubbing) {
            if (dir > 0 ? (root.targetX >= root.headX - 8) : (root.targetX <= root.headX + 8)) {
                root._tailVel = Math.max(-480.0, Math.min(480.0, root._tailVel - dir * 330.0))
            }
            root._physicsActive = true
        }
        seekBadgeHideTimer.restart()
        if (!root._seekBadgeVisible) {
            seekBadgeOutAnim.stop()
            seekBadgePulseAnim.stop()
            seekBadge.opacity = 0
            seekBadge.scale = 0.72
            seekBadgeShift.x = -dir * 5
            seekBadgeShift.y = 6
            root._seekBadgeVisible = true
            seekBadgeInAnim.restart()
        } else {
            seekBadgeOutAnim.stop()
            seekBadgeInAnim.stop()
            seekBadge.opacity = 1
            seekBadgeShift.y = 0
            seekBadgePulseAnim.restart()
        }
    }

    function hideSeekFeedback() {
        seekBadgeHideTimer.stop()
        seekBadgeInAnim.stop()
        seekBadgePulseAnim.stop()
        seekBadgeOutAnim.stop()
        root._seekBadgeVisible = false
        root._seekAccumulatedSeconds = 0
        seekBadge.opacity = 0
        seekBadge.scale = 0.72
        seekBadgeShift.x = 0
        seekBadgeShift.y = 6
    }

    function resetForTrackChange() {
        root.hideSeekFeedback()
        if (!root.scrubbing) {
            if (root._headVel > 0) root._headVel = 0
            if (root._tailVel < 0) root._tailVel = 0
            if (root.visible && root._motionReady && root.headX > root.targetX + 4.0) {
                root.returningToStart = true
                root._physicsActive = true
            } else {
                root.returningToStart = false
            }
        }
    }

    Timer {
        id: seekBadgeHideTimer
        interval: 750
        repeat: false
        onTriggered: {
            seekBadgeInAnim.stop()
            seekBadgePulseAnim.stop()
            seekBadgeOutAnim.restart()
        }
    }

    ParallelAnimation {
        id: seekBadgeInAnim
        NumberAnimation {
            target: seekBadge
            property: "opacity"
            to: 1.0
            duration: 110
            easing.type: Easing.OutCubic
        }
        NumberAnimation {
            target: seekBadge
            property: "scale"
            to: 1.0
            duration: 240
            easing.type: Easing.BezierSpline
            easing.bezierCurve: Appearance.animationCurves.expressiveFastSpatial
        }
        NumberAnimation {
            target: seekBadgeShift
            property: "x"
            to: 0
            duration: 240
            easing.type: Easing.BezierSpline
            easing.bezierCurve: Appearance.animationCurves.expressiveFastSpatial
        }
        NumberAnimation {
            target: seekBadgeShift
            property: "y"
            to: 0
            duration: 240
            easing.type: Easing.BezierSpline
            easing.bezierCurve: Appearance.animationCurves.expressiveFastSpatial
        }
    }

    ParallelAnimation {
        id: seekBadgePulseAnim
        SequentialAnimation {
            NumberAnimation {
                target: seekBadge
                property: "scale"
                to: 1.08
                duration: 70
                easing.type: Easing.OutCubic
            }
            NumberAnimation {
                target: seekBadge
                property: "scale"
                to: 1.0
                duration: 160
                easing.type: Easing.BezierSpline
                easing.bezierCurve: Appearance.animationCurves.expressiveDefaultSpatial
            }
        }
        SequentialAnimation {
            NumberAnimation {
                target: seekBadgeShift
                property: "x"
                to: root._seekDir * 4
                duration: 65
                easing.type: Easing.OutCubic
            }
            NumberAnimation {
                target: seekBadgeShift
                property: "x"
                to: 0
                duration: 160
                easing.type: Easing.OutCubic
            }
        }
    }

    ParallelAnimation {
        id: seekBadgeOutAnim
        onFinished: {
            root._seekBadgeVisible = false
            root._seekAccumulatedSeconds = 0
            seekBadge.opacity = 0
        }
        NumberAnimation {
            target: seekBadge
            property: "opacity"
            to: 0.0
            duration: 160
            easing.type: Easing.InCubic
        }
        NumberAnimation {
            target: seekBadge
            property: "scale"
            to: 0.80
            duration: 180
            easing.type: Easing.BezierSpline
            easing.bezierCurve: Appearance.animationCurves.emphasizedAccel
        }
        NumberAnimation {
            target: seekBadgeShift
            property: "y"
            to: 4
            duration: 180
            easing.type: Easing.BezierSpline
            easing.bezierCurve: Appearance.animationCurves.emphasizedAccel
        }
    }

    // Floating M3 Expressive 5s seek pill right above the thumb
    Rectangle {
        id: seekBadge
        z: 10
        height: root.badgeHeight
        width: seekBadgeRow.implicitWidth + root.badgePadH
        Behavior on width {
            enabled: root._seekBadgeVisible && root.visible
            NumberAnimation {
                duration: 120
                easing.type: Easing.OutCubic
            }
        }
        radius: height / 2
        color: root.primaryColor
        x: Math.max(0, Math.min(Math.max(0, root.width - width), root.headX - width / 2))
        y: -height - 3
        opacity: 0
        scale: 0.72
        visible: opacity > 0.001
        transformOrigin: Item.Bottom
        transform: Translate {
            id: seekBadgeShift
            x: 0
            y: 6
        }

        Row {
            id: seekBadgeRow
            anchors.centerIn: parent
            spacing: 3
            layoutDirection: root._seekDir < 0 ? Qt.LeftToRight : Qt.RightToLeft

            MaterialSymbol {
                anchors.verticalCenter: parent.verticalCenter
                text: root._seekDir < 0 ? "fast_rewind" : "fast_forward"
                iconSize: root.badgeIconSize
                fill: 1
                color: root.badgeTextColor
            }

            StyledText {
                anchors.verticalCenter: parent.verticalCenter
                text: `${root._seekAccumulatedSeconds}`
                font.pixelSize: root.badgeFontSize
                font.weight: Font.Bold
                font.features: ({ "tnum": 1 })
                color: root.badgeTextColor
            }
        }
    }
}
