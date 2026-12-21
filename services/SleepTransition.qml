pragma Singleton

import qs
import qs.modules.common
import qs.modules.common.functions
import qs.services
import QtQuick
import Quickshell
import Quickshell.Io

Singleton {
    id: root

    property bool active: false
    property bool fadingOut: false
    property bool awaitingResume: false
    property bool fadingIn: false
    property bool isDimmed: false
    property bool sleepUiHidden: false
    property real curtainOpacity: 0
    property bool suppressOsd: false
    property bool externalSleepInProgress: false

    readonly property string stateFile: "/tmp/quickshell-sleep-state.json"
    readonly property string fadeScript: FileUtils.trimFileProtocol(Quickshell.shellPath("scripts/sleep/display_fade.py"))
    readonly property string inhibitorScript: FileUtils.trimFileProtocol(Quickshell.shellPath("scripts/sleep/sleep_inhibitor.py"))

    signal aboutToSleep()
    signal wokeFromSleep()

    property bool _initialized: false
    property bool _externalHold: false
    property double _lockedAtMs: 0
    property double _lastTickMs: 0
    property int _monitorRetries: 0

    NumberAnimation {
        id: curtainAnim
        target: root
        property: "curtainOpacity"
        easing.type: Easing.BezierSpline
    }

    function animateCurtain(toValue, durMs, curve) {
        curtainAnim.stop();
        curtainAnim.duration = durMs;
        curtainAnim.easing.bezierCurve = curve;
        curtainAnim.to = toValue;
        curtainAnim.start();
    }

    Connections {
        target: GlobalStates
        function onScreenLockedChanged() {
            if (GlobalStates.screenLocked) {
                root._lockedAtMs = Date.now();
            }
        }
    }

    function computeLockSettleMs() {
        const desiredLockMs = Config.options.background.centeredWallpaper ? 440 : 300;
        if (!GlobalStates.screenLocked) {
            return desiredLockMs;
        }
        const elapsed = Date.now() - root._lockedAtMs;
        return Math.max(50, desiredLockMs - elapsed);
    }

    function releaseInhibitor() {
        if (inhibitorProc.running) {
            inhibitorProc.write("RELEASE\n");
        }
    }

    function init() {
        if (root._initialized) return;
        root._initialized = true;
        inhibitorProc.running = true;
        crashRecoveryProc.running = true;
    }

    function suspend() {
        if (root.fadingOut || root.awaitingResume) return;
        root.startFadeOutSequence(false);
    }

    function startFadeOutSequence(isExternal) {
        root.init();

        fadeInProc.running = false;
        curtainAnim.stop();
        osdQuietTimer.stop();
        lockSettleTimer.stop();
        curtainOutTimer.stop();
        fadeOutWatchdog.stop();
        preSuspendBeatTimer.stop();
        suspendFailsafeTimer.stop();
        resumeClockWatchTimer.stop();

        root._externalHold = isExternal;
        root.active = true;
        root.fadingOut = true;
        root.awaitingResume = false;
        root.fadingIn = false;
        root.externalSleepInProgress = isExternal;
        root.suppressOsd = true;

        GlobalStates.sessionOpen = false;
        GlobalStates.diSessionOpen = false;
        GlobalStates.osdVolumeOpen = false;
        GlobalStates.osdBrightnessOpen = false;

        root.aboutToSleep();

        const settleMs = root.computeLockSettleMs();
        if (!GlobalStates.screenLocked) {
            if (Config.options.lock.useHyprlock) {
                Quickshell.execDetached(["bash", "-c", "pidof hyprlock || hyprlock"]);
            } else {
                GlobalStates.screenLocked = true;
            }
        }

        lockSettleTimer.interval = settleMs;
        lockSettleTimer.restart();
    }

    function beginDisplayFadeOut() {
        if (!root.fadingOut) return;
        root.isDimmed = true;
        root.sleepUiHidden = true;

        const bMs = root._externalHold ? "300" : "320";
        const gMs = root._externalHold ? "320" : "340";

        fadeOutProc.exec([
            "python3", "-u",
            root.fadeScript,
            "--mode", "out",
            "--state-file", root.stateFile,
            "--start-gamma", String(Math.round(Hyprsunset.gamma)),
            "--brightness-ms", bMs,
            "--gamma-ms", gMs,
            "--compositor", WM.compositor
        ]);

        if (WM.compositor === "niri") {
            curtainOutTimer.interval = 50;
            curtainOutTimer.restart();
        }
        fadeOutWatchdog.restart();
    }

    function finishFadeOutAndSuspend() {
        if (!root.fadingOut) return;
        fadeOutWatchdog.stop();
        curtainOutTimer.stop();

        if (root.curtainOpacity < 1) {
            root.animateCurtain(1, 70, Appearance.animationCurves.emphasizedAccel);
        }

        root.fadingOut = false;
        root.awaitingResume = true;
        root._lastTickMs = Date.now();
        resumeClockWatchTimer.start();

        if (root._externalHold) {
            preSuspendBeatTimer.restart();
        } else {
            suspendFailsafeTimer.restart();
            preSuspendBeatTimer.restart();
        }
    }

    function handlePrepareForSleep(sleeping) {
        if (sleeping) {
            root.aboutToSleep();
            if (root.awaitingResume) {
                suspendFailsafeTimer.stop();
                root.releaseInhibitor();
            } else if (root.fadingOut) {
                suspendFailsafeTimer.stop();
                root._externalHold = true;
            } else if (!root.active) {
                root.startFadeOutSequence(true);
            }
        } else {
            root.wakeNow();
        }
    }

    function wakeNow() {
        lockSettleTimer.stop();
        curtainOutTimer.stop();
        preSuspendBeatTimer.stop();
        fadeOutWatchdog.stop();
        suspendFailsafeTimer.stop();
        resumeClockWatchTimer.stop();

        if (fadeOutProc.running) {
            fadeOutProc.running = false;
        }

        const needsRestore = root.isDimmed;
        const wasSleeping = root.active || root.isDimmed || root.awaitingResume || root.externalSleepInProgress;

        // Notify listeners (e.g. LockContext/LockSurface) synchronously at t=0ms
        root.wokeFromSleep();

        if (!wasSleeping) return;

        root._externalHold = false;
        root.fadingOut = false;
        root.awaitingResume = false;
        root.fadingIn = true;
        root.sleepUiHidden = false;

        root.animateCurtain(0, 180, Appearance.animationCurves.emphasizedDecel);

        if (needsRestore) {
            root.suppressOsd = true;
            fadeInProc.exec([
                "python3", "-u",
                root.fadeScript,
                "--mode", "in",
                "--state-file", root.stateFile,
                "--gamma-ms", "190",
                "--brightness-ms", "220",
                "--compositor", WM.compositor
            ]);
        } else {
            root.fadingIn = false;
            root.active = false;
            root.externalSleepInProgress = false;
            root.suppressOsd = false;
        }
    }

    Timer {
        id: lockSettleTimer
        repeat: false
        onTriggered: root.beginDisplayFadeOut()
    }

    Timer {
        id: curtainOutTimer
        repeat: false
        onTriggered: {
            if (root.fadingOut) {
                root.animateCurtain(1, 180, Appearance.animationCurves.emphasizedAccel);
            }
        }
    }

    Timer {
        id: fadeOutWatchdog
        interval: 3200
        repeat: false
        onTriggered: root.finishFadeOutAndSuspend()
    }

    Timer {
        id: preSuspendBeatTimer
        interval: 30
        repeat: false
        onTriggered: {
            if (root._externalHold) {
                root.releaseInhibitor();
            } else {
                suspendProc.running = true;
            }
        }
    }

    Timer {
        id: suspendFailsafeTimer
        interval: 6000
        repeat: false
        onTriggered: {
            if (root.awaitingResume) {
                root.wakeNow();
            }
        }
    }

    Timer {
        id: resumeClockWatchTimer
        interval: 500
        repeat: true
        running: false
        onTriggered: {
            const now = Date.now();
            const delta = now - root._lastTickMs;
            root._lastTickMs = now;
            if (delta > 2000 && root.awaitingResume) {
                root.wakeNow();
            }
        }
    }

    Timer {
        id: osdQuietTimer
        interval: 250
        repeat: false
        onTriggered: root.suppressOsd = false
    }

    Timer {
        id: monitorRestartTimer
        interval: 5000
        repeat: false
        onTriggered: {
            if (root._monitorRetries <= 5 && !inhibitorProc.running) {
                inhibitorProc.running = true;
            }
        }
    }

    Process {
        id: inhibitorProc
        running: false
        stdinEnabled: true
        command: ["python3", "-u", root.inhibitorScript]
        stdout: SplitParser {
            onRead: line => {
                const msg = line.trim();
                if (msg === "PREPARE_SLEEP") {
                    root.handlePrepareForSleep(true);
                } else if (msg === "WAKE_SLEEP") {
                    root.handlePrepareForSleep(false);
                }
            }
        }
        onExited: (exitCode, exitStatus) => {
            if (root._monitorRetries < 5) {
                root._monitorRetries++;
                monitorRestartTimer.restart();
            }
        }
    }

    Process {
        id: fadeOutProc
        running: false
        stdout: SplitParser {
            onRead: line => {
                const msg = line.trim();
                if (msg === "PHASE gamma" && root.fadingOut && WM.compositor !== "niri") {
                    curtainOutTimer.interval = 160;
                    curtainOutTimer.restart();
                }
            }
        }
        onExited: (exitCode, exitStatus) => {
            root.finishFadeOutAndSuspend();
        }
    }

    Process {
        id: suspendProc
        running: false
        command: ["bash", "-c", "systemctl suspend || loginctl suspend"]
        onExited: (exitCode, exitStatus) => {
            if (exitCode !== 0 && root.awaitingResume) {
                root.wakeNow();
            }
        }
    }

    Process {
        id: fadeInProc
        running: false
        stdout: StdioCollector {
            id: fadeInCollector
        }
        onExited: (exitCode, exitStatus) => {
            const rawText = fadeInCollector.text.trim();
            if (rawText.length > 0) {
                try {
                    const data = JSON.parse(rawText);
                    if (data && data.restored) {
                        Hyprsunset.syncGammaSilent(data.gamma);
                        Brightness.syncBacklightSilent(data.brightness);
                    }
                } catch (e) {
                }
            }
            root.isDimmed = false;
            root.fadingIn = false;
            root.active = false;
            root.externalSleepInProgress = false;
            osdQuietTimer.restart();
        }
    }

    Process {
        id: crashRecoveryProc
        running: false
        command: [
            "python3",
            root.fadeScript,
            "--mode", "restore-immediate",
            "--state-file", root.stateFile,
            "--compositor", WM.compositor
        ]
        stdout: StdioCollector {
            id: recoveryCollector
        }
        onExited: (exitCode, exitStatus) => {
            const rawText = recoveryCollector.text.trim();
            if (rawText.length > 0) {
                try {
                    const data = JSON.parse(rawText);
                    if (data && data.restored) {
                        Hyprsunset.syncGammaSilent(data.gamma);
                        Brightness.syncBacklightSilent(data.brightness);
                    }
                } catch (e) {
                }
            }
        }
    }
}
