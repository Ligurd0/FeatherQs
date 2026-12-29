import QtQuick

MouseArea { // Right side | scroll to change volume
    id: root

    signal scrollUp(delta: int, isTouchpad: bool, steps: int)
    signal scrollDown(delta: int, isTouchpad: bool, steps: int)
    signal movedAway()

    property bool hovered: false
    property real lastScrollX: 0
    property real lastScrollY: 0
    property bool trackingScroll: false
    property real moveThreshold: 20

    property bool touchpadNaturalScroll: false
    property real touchpadStepThreshold: 10
    property int touchpadMaxStepsPerEvent: 4
    property real _touchpadAccum: 0
    property bool _sawPixelDelta: false

    acceptedButtons: Qt.LeftButton
    hoverEnabled: true

    function _resetTouchpadState(): void {
        root._touchpadAccum = 0;
        root._sawPixelDelta = false;
        touchpadResetTimer.stop();
    }

    Timer {
        id: touchpadResetTimer
        interval: 180
        repeat: false
        onTriggered: root._resetTouchpadState()
    }

    onEntered: {
        root.hovered = true;
    }

    onExited: {
        root.hovered = false;
        root.trackingScroll = false;
        root._resetTouchpadState();
    }

    onWheel: event => {
        const phase = event.phase;
        const px = event.pixelDelta.x;
        const py = event.pixelDelta.y;
        const ax = event.angleDelta.x;
        const ay = event.angleDelta.y;

        if (phase === Qt.ScrollEnd) {
            root._resetTouchpadState();
            event.accepted = true;
            return;
        }

        // On Wayland/Qt 6, touchpad 2-finger scroll (axis_source_finger) carries
        // ScrollBegin/Update/Momentum with angleDelta ≈ 12 * pixelDelta, whereas
        // physical mouse wheels (axis_source_wheel) send NoScrollPhase (and
        // axis_value120 notches where |angleDelta.y| % 120 === 0).
        const hasScrollPhase = phase === Qt.ScrollBegin
            || phase === Qt.ScrollUpdate
            || phase === Qt.ScrollMomentum;
        const isWheelValue120Notch = ax === 0 && px === 0 && ay !== 0
            && (Math.abs(ay) % 120 === 0)
            && (py === 0 || Math.abs(Math.abs(ay) - Math.abs(py) * 12) >= 20);
        const isTouchpad = hasScrollPhase && !isWheelValue120Notch;

        if (isTouchpad) {
            if (phase === Qt.ScrollMomentum) {
                event.accepted = true;
                return;
            }

            if (phase === Qt.ScrollBegin) {
                root._touchpadAccum = 0;
                root._sawPixelDelta = (px !== 0 || py !== 0);
                touchpadResetTimer.restart();
                if (px === 0 && py === 0 && ax === 0 && ay === 0) {
                    event.accepted = true;
                    return;
                }
            } else {
                if (px !== 0 || py !== 0)
                    root._sawPixelDelta = true;
                touchpadResetTimer.restart();
            }

            const rawY = root._sawPixelDelta ? py : (ay / 12);
            if (rawY === 0) {
                event.accepted = true;
                return;
            }

            // Match physical finger direction: up -> positive (increase), down -> negative (decrease).
            const invertDirection = event.inverted || root.touchpadNaturalScroll;
            const physicalDeltaY = invertDirection ? -rawY : rawY;

            // Clear leftover fractional accumulator immediately when reversing direction.
            if ((root._touchpadAccum > 0 && physicalDeltaY < 0)
                || (root._touchpadAccum < 0 && physicalDeltaY > 0)) {
                root._touchpadAccum = 0;
            }

            root._touchpadAccum += physicalDeltaY;

            const threshold = Math.max(1, root.touchpadStepThreshold);
            const rawSteps = Math.trunc(root._touchpadAccum / threshold);
            if (rawSteps !== 0) {
                const maxSteps = Math.max(1, root.touchpadMaxStepsPerEvent);
                const clampedSteps = Math.max(-maxSteps, Math.min(maxSteps, rawSteps));
                if (Math.abs(rawSteps) > maxSteps)
                    root._touchpadAccum = 0;
                else
                    root._touchpadAccum -= rawSteps * threshold;

                if (clampedSteps > 0)
                    root.scrollUp(Math.round(physicalDeltaY), true, clampedSteps);
                else
                    root.scrollDown(Math.round(physicalDeltaY), true, -clampedSteps);

                root.lastScrollX = event.x;
                root.lastScrollY = event.y;
                root.trackingScroll = true;
            }

            event.accepted = true;
            return;
        }

        // Physical mouse wheel: preserve exact existing behavior.
        root._resetTouchpadState();
        if (event.angleDelta.y < 0)
            root.scrollDown(event.angleDelta.y, false, 1);
        else if (event.angleDelta.y > 0)
            root.scrollUp(event.angleDelta.y, false, 1);
        // Store the mouse position and start tracking
        root.lastScrollX = event.x;
        root.lastScrollY = event.y;
        root.trackingScroll = true;
    }

    onPositionChanged: mouse => {
        if (root.trackingScroll) {
            const dx = mouse.x - root.lastScrollX;
            const dy = mouse.y - root.lastScrollY;
            if (Math.sqrt(dx * dx + dy * dy) > root.moveThreshold) {
                root.movedAway();
                root.trackingScroll = false;
            }
        }
    }

    onContainsMouseChanged: {
        if (!root.containsMouse && root.trackingScroll) {
            root.movedAway();
            root.trackingScroll = false;
        }
    }
}
