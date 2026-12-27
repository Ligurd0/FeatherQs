pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import Quickshell
import Quickshell.Wayland

import qs.modules.common
import qs.modules.common.utils
import qs.modules.common.widgets
import qs.services

PanelWindow {
    id: root

    // Interface
    signal dismiss

    // Window props
    visible: false
    // color: Appearance.colors.colLayer0
    color: "black"
    WlrLayershell.namespace: "quickshell:regionSelector"
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.keyboardFocus: WlrKeyboardFocus.OnDemand
    exclusionMode: ExclusionMode.Ignore
    anchors {
        left: true
        right: true
        top: true
        bottom: true
    }

    // Config
    readonly property string screenshotDir: Directories.screenshotTemp
    readonly property bool withoutApi: Config.options?.regionSelector?.screenTranslator?.withoutApi ?? true
    readonly property string screenshotPath: `${root.screenshotDir}/image-${screen.name}.${root.withoutApi ? "ppm" : "png"}`
    readonly property string ocrCachePath: `${root.screenshotDir}/ocr-cache-${screen.name}.json`
    readonly property bool streamingActive: {
        const item = overlayLoader.item;
        return Boolean(item && item.translating && !item.ocrLoading && !item.error);
    }
    readonly property int streamingDone: overlayLoader.item?.translatedCount ?? 0
    readonly property int streamingTotal: overlayLoader.item?.pendingTotal ?? 0

    function normalizeTargetLanguage(rawCode: string): string {
        const cleaned = String(rawCode ?? "ru").trim().replace(/-/g, "_");
        const low = cleaned.toLowerCase();
        if (low === "zh" || low === "zh_cn" || low === "zh_hans" || low === "zh_sg") return "zh-CN";
        if (low === "zh_tw" || low === "zh_hant" || low === "zh_hk") return "zh-TW";
        if (low === "he" || low === "he_he" || low === "he_il") return "he";
        const prefix = low.split(/[_.@-]/)[0];
        return prefix.length > 0 ? prefix : "ru";
    }

    property string targetLanguage: root.normalizeTargetLanguage(Translation.languageCode)
    readonly property var baseTargetLanguages: [
        { code: "ru", name: "Русский" },
        { code: "en", name: "English" },
        { code: "uk", name: "Українська" },
        { code: "be", name: "Беларуская" },
        { code: "de", name: "Deutsch" },
        { code: "fr", name: "Français" },
        { code: "es", name: "Español" },
        { code: "it", name: "Italiano" },
        { code: "pt", name: "Português" },
        { code: "pl", name: "Polski" },
        { code: "tr", name: "Türkçe" },
        { code: "cs", name: "Čeština" },
        { code: "ja", name: "日本語" },
        { code: "zh-CN", name: "简体中文" },
        { code: "zh-TW", name: "繁體中文" },
        { code: "ko", name: "한국어" },
        { code: "ar", name: "العربية" },
        { code: "he", name: "עברית" },
        { code: "hi", name: "हिन्दी" },
        { code: "th", name: "ไทย" },
        { code: "vi", name: "Tiếng Việt" },
        { code: "id", name: "Bahasa Indonesia" }
    ]
    readonly property var targetLanguages: {
        if (root.baseTargetLanguages.some(entry => entry.code === root.targetLanguage))
            return root.baseTargetLanguages;
        return [{ code: root.targetLanguage, name: root.targetLanguage.toUpperCase() }].concat(root.baseTargetLanguages);
    }
    readonly property string targetLanguageName: {
        const found = root.targetLanguages.find(entry => entry.code === root.targetLanguage);
        return found ? found.name : root.targetLanguage.toUpperCase();
    }

    Component.onDestruction: {
        Quickshell.execDetached(["rm", "-f", root.screenshotPath, root.ocrCachePath]);
    }

    // Preparation
    property bool screenshotReady: false

    function performTranslation() {
        screenshotReady = true;
    }

    TempScreenshotProcess {
        id: screenshotProc
        running: true
        screen: root.screen
        format: root.withoutApi ? "ppm" : "png"
        screenshotDir: root.screenshotDir
        screenshotPath: root.screenshotPath
        onExited: (_, __) => {
            root.visible = true;
            root.performTranslation();
        }
    }

    // Actual content
    property real scale: 1.0
    property real contentX: 0
    property real contentY: 0
    readonly property real minScale: 0.1
    readonly property real maxScale: 6.0
    readonly property real doubleTapZoomScale: 2.2
    readonly property real zoomSensitivity: Math.max(0.2, Math.min(4.0, Config.options?.regionSelector?.screenTranslator?.zoomSensitivity ?? 1.0))
    readonly property real panSensitivity: Math.max(0.2, Math.min(4.0, Config.options?.regionSelector?.screenTranslator?.panSensitivity ?? 1.0))

    Item {
        id: viewport
        anchors.fill: parent
        clip: true

        property string zoomCursorDirection: "" // "", "in", "out"
        property real zoomBadgeX: 0
        property real zoomBadgeY: 0
        readonly property bool isZoomingCursor: zoomCursorDirection.length > 0 || pinchHandler.active || zoomAnim.running
        readonly property int activeCursorShape: {
            if (mouseDragHandler.active) return Qt.ClosedHandCursor;
            if (isZoomingCursor) return Qt.SizeFDiagCursor;
            if (wheelArea.touchpadGestureActive) return Qt.SizeAllCursor;
            return Qt.OpenHandCursor;
        }

        Timer {
            id: zoomCursorResetTimer
            interval: 420
            repeat: false
            onTriggered: {
                if (!pinchHandler.active && !zoomAnim.running) {
                    viewport.zoomCursorDirection = "";
                }
            }
        }

        function notifyZoomFeedback(deltaScale, focalX, focalY) {
            if (deltaScale > 1e-6) zoomCursorDirection = "in";
            else if (deltaScale < -1e-6) zoomCursorDirection = "out";
            else if (zoomCursorDirection.length === 0) zoomCursorDirection = "in";
            zoomBadgeX = focalX;
            zoomBadgeY = focalY;
            zoomCursorResetTimer.restart();
        }

        function clearZoomFeedback() {
            zoomCursorResetTimer.stop();
            zoomCursorDirection = "";
        }

        ParallelAnimation {
            id: zoomAnim
            property real toScale: 1.0
            property real toX: 0
            property real toY: 0
            onStopped: {
                if (!pinchHandler.active) {
                    zoomCursorResetTimer.restart();
                }
            }
            NumberAnimation {
                target: root; property: "scale"; to: zoomAnim.toScale
                duration: 260
                easing.type: Easing.BezierSpline
                easing.bezierCurve: Appearance.animationCurves.expressiveDropExpand
            }
            NumberAnimation {
                target: root; property: "contentX"; to: zoomAnim.toX
                duration: 260
                easing.type: Easing.BezierSpline
                easing.bezierCurve: Appearance.animationCurves.expressiveDropExpand
            }
            NumberAnimation {
                target: root; property: "contentY"; to: zoomAnim.toY
                duration: 260
                easing.type: Easing.BezierSpline
                easing.bezierCurve: Appearance.animationCurves.expressiveDropExpand
            }
        }

        function clampOffsetX(x, s) {
            const vw = viewport.width;
            if (vw <= 0) return x;
            const imgW = vw * s;
            const keepVisible = Math.min(120, imgW * 0.5, vw * 0.5);
            return Math.max(-(imgW - keepVisible), Math.min(vw - keepVisible, x));
        }

        function clampOffsetY(y, s) {
            const vh = viewport.height;
            if (vh <= 0) return y;
            const imgH = vh * s;
            const keepVisible = Math.min(120, imgH * 0.5, vh * 0.5);
            return Math.max(-(imgH - keepVisible), Math.min(vh - keepVisible, y));
        }

        function panBy(dx, dy) {
            zoomAnim.stop();
            clearZoomFeedback();
            root.contentX = clampOffsetX(root.contentX + dx, root.scale);
            root.contentY = clampOffsetY(root.contentY + dy, root.scale);
        }

        function zoomAt(targetScale, focalX, focalY) {
            zoomAnim.stop();
            const oldScale = root.scale;
            const newScale = Math.min(root.maxScale, Math.max(root.minScale, targetScale));
            notifyZoomFeedback(targetScale - oldScale, focalX, focalY);
            if (Math.abs(newScale - oldScale) < 1e-6) return false;
            const localX = (focalX - root.contentX) / oldScale;
            const localY = (focalY - root.contentY) / oldScale;
            root.scale = newScale;
            root.contentX = clampOffsetX(focalX - localX * newScale, newScale);
            root.contentY = clampOffsetY(focalY - localY * newScale, newScale);
            return true;
        }

        function toggleDoubleTapZoom(focalX, focalY) {
            zoomAnim.stop();
            if (Math.abs(root.scale - 1.0) < 0.08) {
                const targetScale = root.doubleTapZoomScale;
                const localX = (focalX - root.contentX) / root.scale;
                const localY = (focalY - root.contentY) / root.scale;
                zoomAnim.toScale = targetScale;
                zoomAnim.toX = clampOffsetX(focalX - localX * targetScale, targetScale);
                zoomAnim.toY = clampOffsetY(focalY - localY * targetScale, targetScale);
            } else {
                zoomAnim.toScale = 1.0;
                zoomAnim.toX = 0;
                zoomAnim.toY = 0;
            }
            notifyZoomFeedback(zoomAnim.toScale - root.scale, focalX, focalY);
            zoomAnim.restart();
        }

        HoverHandler {
            id: hoverHandler
            acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad | PointerDevice.Stylus
            cursorShape: viewport.activeCursorShape
        }

        TapHandler {
            id: doubleTapHandler
            target: null
            acceptedButtons: Qt.LeftButton
            acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchScreen | PointerDevice.TouchPad | PointerDevice.Stylus
            gesturePolicy: TapHandler.DragThreshold
            onDoubleTapped: (eventPoint, button) => {
                viewport.toggleDoubleTapZoom(eventPoint.position.x, eventPoint.position.y);
            }
        }

        Timer {
            id: pinchEndCooldownTimer
            interval: 90
            repeat: false
        }

        Timer {
            id: nativePinchIdleTimer
            interval: 200
            repeat: false
            onTriggered: {
                if (!pinchHandler.active) {
                    pinchHandler.gestureInitialized = false;
                    pinchHandler.gestureIsTouchScreen = false;
                }
            }
        }

        PinchHandler {
            id: pinchHandler
            target: null
            minimumPointCount: 2
            maximumPointCount: 2
            acceptedDevices: PointerDevice.TouchScreen | PointerDevice.TouchPad | PointerDevice.Mouse
            rotationAxis.enabled: false
            grabPermissions: PointerHandler.CanTakeOverFromHandlersOfDifferentType
                | PointerHandler.CanTakeOverFromItems
            cursorShape: Qt.SizeFDiagCursor

            property real startScale: 1.0
            property real touchpadWlScale: 1.0
            property real anchorViewportX: 0
            property real anchorViewportY: 0
            property real anchorLocalX: 0
            property real anchorLocalY: 0
            property bool gestureInitialized: false
            property bool gestureIsTouchScreen: false

            function isTouchScreenDevice() {
                return Boolean(pinchHandler.centroid.device
                    && pinchHandler.centroid.device.type === PointerDevice.TouchScreen);
            }

            function beginGesture() {
                zoomAnim.stop();
                wheelArea.touchpadGestureActive = false;
                wheelArea.sawPixelDelta = false;
                touchpadGestureResetTimer.stop();
                pinchEndCooldownTimer.stop();
                nativePinchIdleTimer.stop();

                gestureIsTouchScreen = isTouchScreenDevice();
                const c = pinchHandler.centroid.position;
                let pt;
                if (gestureIsTouchScreen) {
                    pt = c;
                } else if (hoverHandler.hovered) {
                    pt = hoverHandler.point.position;
                } else if (c && (Math.abs(c.x) > 0.5 || Math.abs(c.y) > 0.5)) {
                    pt = c;
                } else {
                    pt = Qt.point(viewport.width / 2, viewport.height / 2);
                }

                anchorViewportX = pt.x;
                anchorViewportY = pt.y;
                anchorLocalX = (pt.x - root.contentX) / root.scale;
                anchorLocalY = (pt.y - root.contentY) / root.scale;

                if (gestureIsTouchScreen) {
                    const initS = pinchHandler.activeScale > 0 ? pinchHandler.activeScale : 1.0;
                    const effInit = Math.abs(root.zoomSensitivity - 1.0) < 1e-4 ? initS : Math.pow(initS, root.zoomSensitivity);
                    startScale = root.scale / effInit;
                } else {
                    startScale = root.scale;
                    touchpadWlScale = 1.0;
                }
                gestureInitialized = true;
            }

            function applyTouchScreenGesture() {
                if (!pinchHandler.active) return;
                if (!gestureInitialized || !gestureIsTouchScreen) beginGesture();

                const pt = pinchHandler.centroid.position;
                const activeS = pinchHandler.activeScale > 0 ? pinchHandler.activeScale : 1.0;
                const effS = Math.abs(root.zoomSensitivity - 1.0) < 1e-4 ? activeS : Math.pow(activeS, root.zoomSensitivity);
                const unclamped = startScale * effS;
                const newScale = Math.min(root.maxScale, Math.max(root.minScale, unclamped));
                if (newScale !== unclamped) {
                    startScale = newScale / effS;
                }

                const prevScale = root.scale;
                const nextX = viewport.clampOffsetX(pt.x - anchorLocalX * newScale, newScale);
                const nextY = viewport.clampOffsetY(pt.y - anchorLocalY * newScale, newScale);
                if (Math.abs(newScale - root.scale) > 1e-6) root.scale = newScale;
                if (Math.abs(nextX - root.contentX) > 1e-4) root.contentX = nextX;
                if (Math.abs(nextY - root.contentY) > 1e-4) root.contentY = nextY;
                if (Math.abs(newScale - prevScale) > 1e-6) {
                    viewport.notifyZoomFeedback(newScale - prevScale, pt.x, pt.y);
                }
            }

            function applyTouchPadScaleDelta(delta) {
                if (!Number.isFinite(delta)) return;
                const step = delta - 1.0;
                if (Math.abs(step) < 1e-6 || Math.abs(step) > 2.5) return;

                if (!gestureInitialized || gestureIsTouchScreen) {
                    beginGesture();
                    gestureIsTouchScreen = false;
                }
                if (!pinchHandler.active) {
                    nativePinchIdleTimer.restart();
                }

                // Reconstruct linear Wayland wl_scale (QtWayland emits additive scale - mLastScale)
                touchpadWlScale = Math.max(0.05, Math.min(20.0, touchpadWlScale + step));
                const effectiveScale = Math.pow(touchpadWlScale, 1.15 * root.zoomSensitivity);
                const unclamped = startScale * effectiveScale;
                const newScale = Math.min(root.maxScale, Math.max(root.minScale, unclamped));
                if (newScale !== unclamped) {
                    startScale = newScale / effectiveScale;
                }

                const prevScale = root.scale;
                const nextX = viewport.clampOffsetX(anchorViewportX - anchorLocalX * newScale, newScale);
                const nextY = viewport.clampOffsetY(anchorViewportY - anchorLocalY * newScale, newScale);
                if (Math.abs(newScale - root.scale) > 1e-6) root.scale = newScale;
                if (Math.abs(nextX - root.contentX) > 1e-4) root.contentX = nextX;
                if (Math.abs(nextY - root.contentY) > 1e-4) root.contentY = nextY;
                viewport.notifyZoomFeedback(
                    Math.abs(newScale - prevScale) > 1e-6 ? (newScale - prevScale) : step,
                    anchorViewportX,
                    anchorViewportY
                );
            }

            onActiveChanged: {
                if (active) {
                    beginGesture();
                } else {
                    const wasTouchPad = gestureInitialized && !gestureIsTouchScreen;
                    gestureInitialized = false;
                    gestureIsTouchScreen = false;
                    nativePinchIdleTimer.stop();
                    zoomCursorResetTimer.restart();
                    if (wasTouchPad) {
                        pinchEndCooldownTimer.restart();
                    }
                }
            }
            onScaleChanged: delta => {
                if (isTouchScreenDevice() || gestureIsTouchScreen) {
                    applyTouchScreenGesture();
                } else {
                    applyTouchPadScaleDelta(delta);
                }
            }
            onTranslationChanged: {
                if (active && (gestureIsTouchScreen || isTouchScreenDevice())) {
                    applyTouchScreenGesture();
                }
            }
            onCentroidChanged: {
                if (active && (gestureIsTouchScreen || isTouchScreenDevice())) {
                    applyTouchScreenGesture();
                }
            }
        }

        DragHandler {
            id: mouseDragHandler
            target: null
            minimumPointCount: 1
            maximumPointCount: 1
            dragThreshold: 2
            acceptedButtons: Qt.LeftButton
            acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad
            grabPermissions: PointerHandler.CanTakeOverFromHandlersOfDifferentType
                | PointerHandler.CanTakeOverFromItems
                | PointerHandler.ApprovesTakeOverByHandlersOfDifferentType
                | PointerHandler.ApprovesCancellation
            cursorShape: Qt.ClosedHandCursor

            onActiveChanged: {
                if (active) {
                    zoomAnim.stop();
                    viewport.clearZoomFeedback();
                }
            }

            onTranslationChanged: delta => {
                if (!active || pinchHandler.active) return;
                if (delta.x !== 0 || delta.y !== 0) {
                    viewport.panBy(delta.x, delta.y);
                }
            }
        }

        DragHandler {
            id: touchDragHandler
            target: null
            minimumPointCount: 1
            maximumPointCount: 1
            dragThreshold: 4
            acceptedButtons: Qt.LeftButton
            acceptedDevices: PointerDevice.TouchScreen | PointerDevice.Stylus
            grabPermissions: PointerHandler.CanTakeOverFromHandlersOfDifferentType
                | PointerHandler.CanTakeOverFromItems
                | PointerHandler.ApprovesTakeOverByHandlersOfDifferentType
                | PointerHandler.ApprovesCancellation

            onActiveChanged: {
                if (active) {
                    zoomAnim.stop();
                }
            }

            onTranslationChanged: delta => {
                if (!active || pinchHandler.active) return;
                if (delta.x !== 0 || delta.y !== 0) {
                    viewport.panBy(delta.x, delta.y);
                }
            }
        }

        MouseArea {
            id: wheelArea
            anchors.fill: parent
            acceptedButtons: Qt.NoButton
            hoverEnabled: true
            cursorShape: viewport.activeCursorShape

            property bool touchpadGestureActive: false
            property bool sawPixelDelta: false
            readonly property real panMultiplier: {
                const sens = Config.options?.interactions?.scrolling?.touchpadSensitivity ?? 1.0;
                const rawFactor = Config.options?.interactions?.scrolling?.touchpadScrollFactor ?? 1.0;
                const factor = rawFactor > 10 ? rawFactor / 450 : Math.max(0, rawFactor);
                const base = Math.max(1.3, Math.min(3.2, sens * factor * 0.72));
                return base * root.panSensitivity;
            }

            Timer {
                id: touchpadGestureResetTimer
                interval: 150
                repeat: false
                onTriggered: {
                    wheelArea.touchpadGestureActive = false;
                    wheelArea.sawPixelDelta = false;
                }
            }

            onWheel: event => {
                if (pinchHandler.active) {
                    event.accepted = true;
                    return;
                }

                const phase = event.phase;
                const px = event.pixelDelta.x;
                const py = event.pixelDelta.y;
                const ax = event.angleDelta.x;
                const ay = event.angleDelta.y;

                if (phase === Qt.ScrollEnd) {
                    touchpadGestureActive = false;
                    sawPixelDelta = false;
                    touchpadGestureResetTimer.stop();
                    event.accepted = true;
                    return;
                }

                if (event.modifiers & Qt.ControlModifier) {
                    const rawDelta = ay !== 0 ? (ay / 120) : (py / 60);
                    if (rawDelta !== 0) {
                        viewport.zoomAt(root.scale * Math.pow(1.15, rawDelta * root.zoomSensitivity), event.x, event.y);
                    }
                    event.accepted = true;
                    return;
                }

                // On Wayland/Qt 6.12 with zwp_pointer_gestures_v1, primaryPointingDevice("seat0")
                // is DeviceType::TouchPad even for physical mice, so event.device.type cannot
                // distinguish mouse wheel from touchpad.
                // - Touchpad 2-finger pan (axis_source_finger) sends ScrollBegin/Update/Momentum
                //   with angleDelta ≈ 12 * pixelDelta.
                // - Physical mouse wheel (axis_source_wheel) sends NoScrollPhase (and axis_value120
                //   notches where |angleDelta.y| % 120 === 0 and != 12 * |pixelDelta.y|).
                const hasScrollPhase = phase === Qt.ScrollBegin
                    || phase === Qt.ScrollUpdate
                    || phase === Qt.ScrollMomentum;
                const isWheelValue120Notch = ax === 0 && px === 0 && ay !== 0
                    && (Math.abs(ay) % 120 === 0)
                    && (py === 0 || Math.abs(Math.abs(ay) - Math.abs(py) * 12) >= 20);
                const isTouchpadPan = hasScrollPhase && !isWheelValue120Notch;

                if (isTouchpadPan) {
                    if (pinchEndCooldownTimer.running) {
                        event.accepted = true;
                        return;
                    }
                    if (phase === Qt.ScrollBegin) {
                        touchpadGestureActive = true;
                        sawPixelDelta = (px !== 0 || py !== 0);
                        touchpadGestureResetTimer.restart();
                        if (px === 0 && py === 0 && ax === 0 && ay === 0) {
                            event.accepted = true;
                            return;
                        }
                    } else {
                        touchpadGestureActive = true;
                        if (px !== 0 || py !== 0) sawPixelDelta = true;
                        touchpadGestureResetTimer.restart();
                    }
                    if (px === 0 && py === 0 && sawPixelDelta) {
                        event.accepted = true;
                        return;
                    }
                    const dx = (sawPixelDelta ? px : (ax / 8)) * panMultiplier;
                    const dy = (sawPixelDelta ? py : (ay / 8)) * panMultiplier;
                    if (dx !== 0 || dy !== 0) {
                        viewport.panBy(dx, dy);
                    }
                    event.accepted = true;
                    return;
                }

                // Physical mouse wheel: always zoom around cursor (notched 120-step or hi-res).
                const wheelSteps = ay !== 0 ? (ay / 120) : (py !== 0 ? (py / 15) : 0);
                if (wheelSteps !== 0) {
                    viewport.zoomAt(root.scale * Math.pow(1.15, wheelSteps * root.zoomSensitivity), event.x, event.y);
                }
                event.accepted = true;
            }
        }

        Item {
            id: canvas
            width: viewport.width
            height: viewport.height
            x: root.contentX
            y: root.contentY
            scale: root.scale
            transformOrigin: Item.TopLeft

            ScreencopyView { // Freeze screen
                id: screencopy
                anchors.fill: parent
                live: false
                captureSource: root.screen
            }

            Loader {
                id: overlayLoader
                anchors.fill: parent
                active: root.screenshotReady
                sourceComponent: ScreenTextOverlay {
                    screenshotPath: root.screenshotPath
                    ocrCachePath: root.ocrCachePath
                    targetLanguage: root.targetLanguage
                    scaleFactor: 1
                    screenWidth: root.screen?.width ?? root.width
                    screenHeight: root.screen?.height ?? root.height
                }
            }
        }

        Rectangle {
            id: zoomBadge
            z: 20
            readonly property bool shown: viewport.isZoomingCursor
            x: Math.max(12, Math.min(viewport.width - width - 12, viewport.zoomBadgeX + 20))
            y: Math.max(12, Math.min(viewport.height - height - 72, viewport.zoomBadgeY + 20))
            implicitWidth: zoomBadgeRow.implicitWidth + 16
            implicitHeight: 28
            radius: height / 2
            color: Appearance.m3colors.m3surfaceContainerHigh
            border.width: 1
            border.color: Appearance.colors.colOutlineVariant
            opacity: shown ? 0.95 : 0
            scale: shown ? 1.0 : 0.88
            visible: opacity > 0
            enabled: false
            transformOrigin: Item.TopLeft

            Behavior on opacity {
                NumberAnimation {
                    duration: zoomBadge.shown ? 110 : 180
                    easing.type: Easing.OutCubic
                }
            }
            Behavior on scale {
                NumberAnimation {
                    duration: zoomBadge.shown ? 160 : 150
                    easing.type: Easing.BezierSpline
                    easing.bezierCurve: zoomBadge.shown
                        ? Appearance.animationCurves.expressiveDropExpand
                        : Appearance.animationCurves.expressiveSmoothExit
                }
            }

            RowLayout {
                id: zoomBadgeRow
                anchors.centerIn: parent
                spacing: 4

                MaterialSymbol {
                    Layout.alignment: Qt.AlignVCenter
                    iconSize: 16
                    text: viewport.zoomCursorDirection === "out" ? "zoom_out" : "zoom_in"
                    color: Appearance.colors.colOnSurface
                }
                StyledText {
                    Layout.alignment: Qt.AlignVCenter
                    text: `${Math.round(root.scale * 100)}%`
                    font.pixelSize: Appearance.font.pixelSize.smaller
                    font.weight: Font.Medium
                    color: Appearance.colors.colOnSurface
                }
            }
        }
    }

    Item {
        id: streamingPillWrap
        anchors {
            horizontalCenter: parent.horizontalCenter
            bottom: bottomControlsRow.top
            bottomMargin: 10
        }
        implicitWidth: streamingPill.implicitWidth
        implicitHeight: streamingPill.implicitHeight
        opacity: root.streamingActive ? 1 : 0
        scale: root.streamingActive ? 1.0 : 0.90
        visible: opacity > 0
        transformOrigin: Item.Bottom

        Behavior on opacity {
            NumberAnimation {
                duration: root.streamingActive
                    ? Appearance.animation.overlayFadeEnter.duration
                    : Appearance.animation.overlayFadeExit.duration
                easing.type: Easing.BezierSpline
                easing.bezierCurve: root.streamingActive
                    ? Appearance.animationCurves.standardDecel
                    : Appearance.animationCurves.expressiveSmoothExit
            }
        }
        Behavior on scale {
            NumberAnimation {
                duration: root.streamingActive
                    ? Appearance.animation.elementMoveSmall.duration
                    : 160
                easing.type: Easing.BezierSpline
                easing.bezierCurve: root.streamingActive
                    ? Appearance.animationCurves.expressiveDropExpand
                    : Appearance.animationCurves.expressiveSmoothExit
            }
        }

        StyledRectangularShadow {
            target: streamingPill
            radius: streamingPill.radius
        }

        Rectangle {
            id: streamingPill
            implicitWidth: streamingPillRow.implicitWidth + 24
            implicitHeight: 36
            radius: height / 2
            color: Appearance.m3colors.m3surfaceContainerHigh

            RowLayout {
                id: streamingPillRow
                anchors.centerIn: parent
                spacing: 8

                MaterialLoadingIndicator {
                    Layout.alignment: Qt.AlignVCenter
                    implicitSize: 22
                    loading: root.streamingActive
                    colBg: Appearance.colors.colPrimaryContainer
                    colShape: Appearance.colors.colOnPrimaryContainer
                }
                StyledText {
                    Layout.alignment: Qt.AlignVCenter
                    text: root.streamingTotal > 0
                        ? `${Translation.tr("Translating")} · ${root.streamingDone}/${root.streamingTotal}`
                        : Translation.tr("Translating")
                    font.pixelSize: Appearance.font.pixelSize.smaller
                    font.weight: Font.Medium
                    color: Appearance.colors.colOnSurface
                }
            }
        }
    }

    Row {
        id: bottomControlsRow
        anchors {
            horizontalCenter: parent.horizontalCenter
            bottom: parent.bottom
            bottomMargin: -height
        }
        Behavior on anchors.bottomMargin {
            animation: Appearance.animation.elementMove.numberAnimation.createObject(this)
        }
        Component.onCompleted: {
            anchors.bottomMargin = 8;
        }

        spacing: 6

        Toolbar {
            id: toolbar
            anchors.verticalCenter: parent.verticalCenter
            visible: true
            focus: root.visible
            Keys.onPressed: event => { // Esc to close
                if (event.key === Qt.Key_Escape && !langPopup.visible) {
                    root.dismiss();
                }
            }
            spacing: 0

            ToolbarButton {
                id: langButton
                horizontalPadding: 14
                implicitWidth: langBtnRow.implicitWidth + 28
                colBackground: langPopup.visible ? Appearance.colors.colSecondaryContainer : "transparent"
                colBackgroundHover: Appearance.colors.colLayer1Hover
                onClicked: {
                    if (langPopup.visible) langPopup.close();
                    else langPopup.open();
                }

                contentItem: RowLayout {
                    id: langBtnRow
                    anchors.centerIn: parent
                    spacing: 6

                    MaterialSymbol {
                        Layout.alignment: Qt.AlignVCenter
                        iconSize: 20
                        text: "translate"
                        color: langPopup.visible ? Appearance.colors.colOnSecondaryContainer : Appearance.colors.colOnSurfaceVariant
                    }
                    StyledText {
                        Layout.alignment: Qt.AlignVCenter
                        text: root.targetLanguageName
                        font.pixelSize: Appearance.font.pixelSize.small
                        font.weight: Font.Medium
                        color: langPopup.visible ? Appearance.colors.colOnSecondaryContainer : Appearance.colors.colOnSurfaceVariant
                    }
                    MaterialSymbol {
                        Layout.alignment: Qt.AlignVCenter
                        iconSize: 20
                        text: langPopup.visible ? "keyboard_arrow_down" : "keyboard_arrow_up"
                        color: langPopup.visible ? Appearance.colors.colOnSecondaryContainer : Appearance.colors.colOnSurfaceVariant
                    }
                }

                StyledToolTip {
                    z: 9999
                    text: Translation.tr("Target language")
                }
            }

            Popup {
                id: langPopup
                parent: toolbar
                x: Math.round((toolbar.width - width) / 2)
                y: -height - 8
                width: 220
                height: Math.min(langListView.contentHeight + topPadding + bottomPadding, 320)
                padding: 8
                closePolicy: Popup.CloseOnEscape | Popup.CloseOnPressOutsideParent
                transformOrigin: Item.Bottom

                enter: Transition {
                    ParallelAnimation {
                        NumberAnimation {
                            property: "opacity"
                            from: 0
                            to: 1
                            duration: Appearance.animation.elementMoveFast.duration
                            easing.type: Easing.BezierSpline
                            easing.bezierCurve: Appearance.animation.elementMoveFast.bezierCurve
                        }
                        NumberAnimation {
                            property: "scale"
                            from: 0.95
                            to: 1.0
                            duration: 210
                            easing.type: Easing.BezierSpline
                            easing.bezierCurve: Appearance.animationCurves.expressiveDropExpand
                        }
                    }
                }

                exit: Transition {
                    ParallelAnimation {
                        NumberAnimation {
                            property: "opacity"
                            to: 0
                            duration: 140
                            easing.type: Easing.BezierSpline
                            easing.bezierCurve: Appearance.animationCurves.expressiveSmoothExit
                        }
                        NumberAnimation {
                            property: "scale"
                            to: 0.97
                            duration: 140
                            easing.type: Easing.BezierSpline
                            easing.bezierCurve: Appearance.animationCurves.expressiveSmoothExit
                        }
                    }
                }

                background: Item {
                    StyledRectangularShadow {
                        target: langPopupBg
                    }
                    Rectangle {
                        id: langPopupBg
                        anchors.fill: parent
                        radius: Appearance.rounding.normal
                        color: Appearance.m3colors.m3surfaceContainerHigh
                    }
                }

                contentItem: StyledListView {
                    id: langListView
                    clip: true
                    implicitHeight: contentHeight
                    spacing: 2
                    model: langPopup.visible ? root.targetLanguages : null
                    delegate: RippleButton {
                        id: langDelegate
                        required property var modelData
                        readonly property bool selected: modelData.code === root.targetLanguage
                        width: ListView.view ? ListView.view.width : 204
                        implicitHeight: 38
                        buttonRadius: selected ? (height / 2) : Appearance.rounding.small
                        colBackground: selected ? Appearance.colors.colSecondaryContainer : "transparent"
                        colBackgroundHover: selected ? Appearance.colors.colSecondaryContainerHover : Appearance.colors.colLayer3Hover
                        colRipple: selected ? Appearance.colors.colSecondaryContainerActive : Appearance.colors.colLayer3Active
                        onClicked: {
                            root.targetLanguage = modelData.code;
                            langPopup.close();
                        }
                        contentItem: RowLayout {
                            anchors.fill: parent
                            anchors.leftMargin: 12
                            anchors.rightMargin: 12
                            spacing: 8

                            StyledText {
                                Layout.fillWidth: true
                                Layout.alignment: Qt.AlignVCenter
                                text: langDelegate.modelData.name
                                elide: Text.ElideRight
                                font.pixelSize: Appearance.font.pixelSize.small
                                font.weight: langDelegate.selected ? Font.Medium : Font.Normal
                                color: langDelegate.selected ? Appearance.colors.colOnSecondaryContainer : Appearance.colors.colOnLayer3
                            }
                            MaterialSymbol {
                                Layout.alignment: Qt.AlignVCenter
                                visible: langDelegate.selected
                                text: "check"
                                iconSize: 18
                                color: Appearance.colors.colOnSecondaryContainer
                            }
                        }
                    }
                }
            }

            Loader {
                active: !root.withoutApi
                visible: active
                Layout.fillHeight: true
                sourceComponent: RowLayout {
                    spacing: 0

                    IconToolbarButton {
                        id: sleepButton
                        onClicked: {
                            toggled = !toggled
                            if (toggled) keyInput.forceActiveFocus()
                        }
                        text: "key"

                        StyledToolTip {
                            z: 9999
                            text: Translation.tr("Key input")
                        }
                    }

                    Revealer {
                        reveal: sleepButton.toggled
                        Layout.fillHeight: true

                        RowLayout {
                            anchors.left: parent.left
                            spacing: 6
                            Item {} // extra padding
                            ToolbarTextField {
                                id: keyInput
                                implicitWidth: 400
                                placeholderText: Translation.tr("Paste service account key JSON here")
                                inputMethodHints: Qt.ImhSensitiveData
                                onAccepted: submit()

                                function submit() {
                                    const success = GoogleCloud.setKeyJson(text);
                                    if (!success) {
                                        invalidJsonAnimation.restart();
                                    } else {
                                        text = "";
                                        sleepButton.toggled = false;
                                    }
                                }

                                ErrorShakeAnimation {
                                    id: invalidJsonAnimation
                                    target: keyInput
                                }
                            }
                            IconToolbarButton {
                                id: submitButton
                                onClicked: keyInput.submit()
                                text: "check"
                                toggled: keyInput.text.length > 0

                                StyledToolTip {
                                    z: 9999
                                    text: Translation.tr("Confirm")
                                }
                            }
                        }
                    }
                }
            }
        }

        ToolbarPairedFab {
            anchors.verticalCenter: parent.verticalCenter
            iconText: "close"
            onClicked: root.dismiss()
            StyledToolTip {
                text: Translation.tr("Close")
            }
        }
    }
}
