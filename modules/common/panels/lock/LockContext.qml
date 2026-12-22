import qs
import qs.services
import qs.modules.common
import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Services.Pam

Scope {
    id: root

    enum ActionEnum { Unlock, Poweroff, Reboot }

    signal shouldReFocus()
    signal unlocked(targetAction: var)
    signal failed()

    // These properties are in the context and not individual lock surfaces
    // so all surfaces can share the same state.
    property string currentText: ""
    property bool unlockInProgress: false
    property bool showFailure: false
    property bool fingerprintsConfigured: false
    property var targetAction: LockContext.ActionEnum.Unlock
    property bool alsoInhibitIdle: false

    property bool _pamAborting: false
    property bool _fingerAborting: false
    property int _wakeRefocusCount: 0

    function resetTargetAction() {
        root.targetAction = LockContext.ActionEnum.Unlock;
    }

    function clearText() {
        root.currentText = "";
    }

    function resetClearTimer() {
        passwordClearTimer.restart();
    }

    function abortPamSilently() {
        if (pam.active) {
            root._pamAborting = true;
            pam.abort();
        }
        root.unlockInProgress = false;
    }

    function reset() {
        passwordClearTimer.stop();
        wakeRefocusTimer.stop();
        root.resetTargetAction();
        root.clearText();
        root.abortPamSilently();
        root.showFailure = false;
        GlobalStates.screenUnlockFailed = false;
        root.stopFingerPam();
    }

    function prepareForSleep() {
        LiveWallpaper.killForSleep();
        root.reset();
    }

    function handleWakeFromSleep() {
        root.abortPamSilently();
        fingerRetryTimer.stop();
        root.showFailure = false;
        GlobalStates.screenUnlockFailed = false;
        root._wakeRefocusCount = 0;
        root.shouldReFocus();
        wakeRefocusTimer.interval = 60;
        wakeRefocusTimer.restart();
        if (GlobalStates.screenLocked && root.fingerprintsConfigured) {
            fingerRetryTimer.interval = 250;
            fingerRetryTimer.restart();
        }
    }

    Timer {
        id: passwordClearTimer
        interval: 10000
        onTriggered: {
            if (!root.unlockInProgress) {
                root.reset();
            }
        }
    }

    Timer {
        id: fingerRetryTimer
        interval: 350
        repeat: false
        onTriggered: root.tryFingerUnlock()
    }

    Timer {
        id: wakeRefocusTimer
        interval: 60
        repeat: false
        onTriggered: {
            if (!GlobalStates.screenLocked) return;
            root.shouldReFocus();
            root._wakeRefocusCount++;
            if (root._wakeRefocusCount === 1) {
                interval = 120;
                start();
            } else if (root._wakeRefocusCount === 2) {
                interval = 220;
                start();
            } else {
                interval = 60;
            }
        }
    }

    onCurrentTextChanged: {
        if (currentText.length === 1 && GlobalStates.screenLocked) {
            LiveWallpaper.prewarmForUnlock();
        }
        if (currentText.length > 0) {
            showFailure = false;
            GlobalStates.screenUnlockFailed = false;
            passwordClearTimer.restart();
        } else {
            passwordClearTimer.stop();
        }
        GlobalStates.screenLockContainsCharacters = currentText.length > 0;
    }

    onUnlockInProgressChanged: {
        if (unlockInProgress && GlobalStates.screenLocked) {
            LiveWallpaper.prewarmForUnlock();
        }
    }

    function tryUnlock(alsoInhibitIdle = false) {
        if (root.unlockInProgress || pam.active) return;
        if (root.currentText.length === 0) {
            root.shouldReFocus();
            return;
        }
        root.showFailure = false;
        GlobalStates.screenUnlockFailed = false;
        root.alsoInhibitIdle = alsoInhibitIdle;
        root.unlockInProgress = true;
        root._pamAborting = false;

        stopFingerPam();

        pam.start();
    }

    function tryFingerUnlock() {
        if (!root.fingerprintsConfigured || !GlobalStates.screenLocked || root.unlockInProgress || SleepTransition.fadingOut || SleepTransition.awaitingResume) {
            return;
        }
        if (!fingerPam.active) {
            root._fingerAborting = false;
            fingerPam.start();
        }
    }

    function stopFingerPam() {
        fingerRetryTimer.stop();
        if (fingerPam.active) {
            root._fingerAborting = true;
            fingerPam.abort();
        }
    }

    Process {
        id: fingerprintCheckProc
        running: true
        command: ["bash", "-c", "fprintd-list $(whoami)"]
        stdout: StdioCollector {
            id: fingerprintOutputCollector
            onStreamFinished: {
                root.fingerprintsConfigured = fingerprintOutputCollector.text.includes("Fingerprints for user");
                if (GlobalStates.screenLocked) {
                    root.tryFingerUnlock();
                }
            }
        }
        onExited: (exitCode, exitStatus) => {
            if (exitCode !== 0) {
                // console.warn("[LockContext] fprintd-list command exited with error:", exitCode, exitStatus);
                root.fingerprintsConfigured = false;
            }
        }
    }
    
    PamContext {
        id: pam

        // pam_unix will ask for a response for the password prompt
        onPamMessage: {
            if (this.responseRequired) {
                this.respond(root.currentText);
            }
        }

        // pam_unix won't send any important messages so all we need is the completion status.
        onCompleted: result => {
            if (root._pamAborting) {
                root._pamAborting = false;
                root.unlockInProgress = false;
                return;
            }
            if (result == PamResult.Success) {
                root.unlockInProgress = false;
                root.showFailure = false;
                GlobalStates.screenUnlockFailed = false;
                root.unlocked(root.targetAction);
            } else {
                root.clearText();
                root.unlockInProgress = false;
                GlobalStates.screenUnlockFailed = true;
                root.showFailure = true;
                root.failed();
                root.shouldReFocus();

                root.tryFingerUnlock();
            }
        }
    }

    PamContext {
        id: fingerPam

        configDirectory: "pam"
        config: "fprintd.conf"

        onCompleted: result => {
            if (root._fingerAborting) {
                root._fingerAborting = false;
                return;
            }
            if (result == PamResult.Success) {
                root.unlocked(root.targetAction);
                stopFingerPam();
            } else if (result == PamResult.Error) { // if timeout or etc..
                if (GlobalStates.screenLocked && !root.unlockInProgress && !SleepTransition.fadingOut && !SleepTransition.awaitingResume) {
                    fingerRetryTimer.interval = 350;
                    fingerRetryTimer.restart();
                }
            }
        }
    }
}
