pragma ComponentBehavior: Bound
import qs.modules.common
import qs.modules.common.utils
import qs.modules.common.functions
import qs.modules.common.widgets
import qs.services
import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import Quickshell.Hyprland

Scope {
    id: root

    property bool prewarm: false
    property var targetScreen: null
    property int currentAction: RegionSelection.SnipAction.CharRecognition
    property int activeTaskCount: 0
    property bool showing: false
    property bool minDwellElapsed: true
    property bool keepMounted: false
    property real progress: 0

    readonly property bool shouldMount: root.prewarm || root.activeTaskCount > 0 || root.showing || root.keepMounted
    readonly property string statusText: {
        switch (root.currentAction) {
            case RegionSelection.SnipAction.Search:
                return Translation.tr("Opening Google Lens…");
            case RegionSelection.SnipAction.QrCode:
                return Translation.tr("Scanning QR code…");
            case RegionSelection.SnipAction.CharRecognition:
            default:
                return Translation.tr("Recognizing text…");
        }
    }

    function setShowing(nextShowing) {
        if (root.showing === nextShowing) return;
        root.showing = nextShowing;
        progressAnim.stop();
        if (nextShowing) {
            unmountTimer.stop();
            root.keepMounted = true;
            const rem = Math.max(0.05, 1.0 - root.progress);
            progressAnim.duration = Math.max(90, Math.round(Appearance.animation.overlayEnter.duration * rem));
            progressAnim.easing.type = Appearance.animation.overlayEnter.type;
            progressAnim.easing.bezierCurve = Appearance.animation.overlayEnter.bezierCurve;
            progressAnim.to = 1.0;
            progressAnim.start();
        } else {
            const rem = Math.max(0.05, root.progress);
            progressAnim.duration = Math.max(80, Math.round(Appearance.animation.overlayExit.duration * rem));
            progressAnim.easing.type = Appearance.animation.overlayExit.type;
            progressAnim.easing.bezierCurve = Appearance.animation.overlayExit.bezierCurve;
            progressAnim.to = 0.0;
            progressAnim.start();
            unmountTimer.interval = progressAnim.duration + 120;
            unmountTimer.restart();
        }
    }

    function startTask(snipAction, command, screenObj) {
        if (!command || command.length === 0) return;
        root.currentAction = snipAction;
        if (screenObj) root.targetScreen = screenObj;
        root.activeTaskCount += 1;
        root.minDwellElapsed = false;
        minDisplayTimer.restart();
        safetyTimer.restart();
        root.setShowing(true);

        const proc = taskProcComponent.createObject(root, { command: command });
        proc.running = true;
    }

    function _onSingleTaskFinished() {
        root.activeTaskCount = Math.max(0, root.activeTaskCount - 1);
        if (root.currentAction === RegionSelection.SnipAction.CharRecognition) {
            ScreenshotAction.refreshInstalledOcrModels();
        }
        if (root.activeTaskCount === 0) {
            safetyTimer.stop();
            if (root.minDwellElapsed) {
                root.setShowing(false);
            }
        }
    }

    onPrewarmChanged: {
        if (root.prewarm) {
            unmountTimer.stop();
            root.keepMounted = true;
        } else if (!root.showing && root.activeTaskCount === 0 && root.progress <= 0.001) {
            unmountTimer.interval = 250;
            unmountTimer.restart();
        }
    }

    NumberAnimation {
        id: progressAnim
        target: root
        property: "progress"
    }

    Timer {
        id: minDisplayTimer
        interval: 420
        repeat: false
        onTriggered: {
            root.minDwellElapsed = true;
            if (root.activeTaskCount === 0) {
                root.setShowing(false);
            }
        }
    }

    Timer {
        id: unmountTimer
        interval: 300
        repeat: false
        onTriggered: {
            if (!root.prewarm && !root.showing && root.activeTaskCount === 0 && root.progress <= 0.001) {
                root.keepMounted = false;
            }
        }
    }

    Timer {
        id: safetyTimer
        interval: 25000
        repeat: false
        onTriggered: {
            root.activeTaskCount = 0;
            root.minDwellElapsed = true;
            root.setShowing(false);
        }
    }

    Component {
        id: taskProcComponent
        Process {
            id: dynProc
            onExited: {
                root._onSingleTaskFinished();
                dynProc.destroy();
            }
        }
    }

    LazyLoader {
        active: root.shouldMount

        PanelWindow {
            id: windowRoot
            screen: root.targetScreen
                ?? Quickshell.screens.find(s => s.name === Hyprland.focusedMonitor?.name)
                ?? Quickshell.screens[0]
                ?? null
            visible: true
            color: "transparent"

            WlrLayershell.namespace: "quickshell:screenshot"
            WlrLayershell.layer: WlrLayer.Overlay
            WlrLayershell.keyboardFocus: WlrKeyboardFocus.None
            exclusionMode: ExclusionMode.Ignore
            exclusiveZone: 0

            anchors {
                top: true
            }
            margins {
                top: Config.options.bar.bottom ? 12 : (Appearance.sizes.barHeight + 10)
            }

            // Fixed click-through surface dimensions prevent Wayland buffer resize stalls
            implicitWidth: 360
            implicitHeight: 68
            mask: Region {}

            Item {
                id: pillWrap
                readonly property bool spinnerRunning: root.shouldMount && root.progress > 0.001
                anchors.horizontalCenter: parent.horizontalCenter
                y: Appearance.sizes.elevationMargin
                width: pillCard.width
                height: pillCard.height
                visible: root.progress > 0.001
                opacity: root.progress

                transform: [
                    Scale {
                        origin.x: pillWrap.width / 2
                        origin.y: 0
                        xScale: 0.93 + 0.07 * root.progress
                        yScale: 0.93 + 0.07 * root.progress
                    },
                    Translate {
                        y: -14 * (1.0 - root.progress)
                    }
                ]

                StyledRectangularShadow {
                    target: pillCard
                    opacity: root.progress * root.progress
                }

                Rectangle {
                    id: pillCard
                    implicitWidth: pillRow.implicitWidth + 24
                    implicitHeight: 36
                    radius: Appearance.rounding.full
                    color: Appearance.colors.colUiPopupBackground
                    border.width: 1
                    border.color: ColorUtils.transparentize(Appearance.colors.colOutlineVariant, 0.55)

                    Behavior on implicitWidth {
                        enabled: root.progress > 0.95
                        animation: Appearance.animation.elementMoveSmall.numberAnimation.createObject(this)
                    }

                    Row {
                        id: pillRow
                        anchors.centerIn: parent
                        spacing: 9

                        CircularProgress {
                            id: spinner
                            anchors.verticalCenter: parent.verticalCenter
                            implicitSize: 18
                            lineWidth: 2
                            gapAngle: 18
                            enableAnimation: false
                            value: 0.22
                            colPrimary: Appearance.colors.colPrimary
                            colSecondary: ColorUtils.transparentize(Appearance.colors.colPrimary, 0.78)

                            RotationAnimation on rotation {
                                running: pillWrap.spinnerRunning
                                from: 0
                                to: 360
                                duration: 900
                                easing.type: Easing.Linear
                                loops: Animation.Infinite
                            }

                            SequentialAnimation on value {
                                running: pillWrap.spinnerRunning
                                loops: Animation.Infinite
                                NumberAnimation {
                                    from: 0.18
                                    to: 0.62
                                    duration: 850
                                    easing.type: Easing.InOutSine
                                }
                                NumberAnimation {
                                    from: 0.62
                                    to: 0.18
                                    duration: 850
                                    easing.type: Easing.InOutSine
                                }
                            }
                        }

                        StyledText {
                            id: labelText
                            anchors.verticalCenter: parent.verticalCenter
                            text: root.statusText
                            font.pixelSize: Appearance.font.pixelSize.small
                            font.weight: Font.Medium
                            color: Appearance.colors.colOnLayer1
                        }
                    }
                }
            }
        }
    }
}
