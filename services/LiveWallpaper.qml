pragma Singleton
pragma ComponentBehavior: Bound

import qs
import qs.modules.common
import qs.modules.common.functions
import qs.services
import Quickshell
import Quickshell.Io
import Quickshell.Services.UPower
import QtQuick

/*
 * Event-driven controller for the mpvpaper live wallpaper.
 *
 * Uses zero idle polling timers: state is reconciled only when wallpaperPath,
 * PowerProfiles.profile, Battery policy, lock/sleep state, staticBlur toggle,
 * or explicit user commands change, with bounded probe retries only while
 * mpvpaper is starting.
 *
 * - Power Saver: pauses mpvpaper, captures exact current frame to tmpfs, shows
 *   freezeImage behind widgets, and kills mpvpaper (0% CPU / 0 MB RAM).
 * - Return to Balanced/Performance: restarts mpvpaper paused at the saved
 *   timestamp, seeks exact, commits a frame, then smoothly cross-fades out
 *   freezeImage while resuming playback.
 * - Wallpaper switch (Static->Live, Live->Live, Live->Static): freezes the
 *   outgoing live frame as previousWallpaper, starts incoming live wallpaper
 *   paused on frame 0, lets Background.qml play its transition shader cleanly
 *   with zero holes, then unpauses mpvpaper on the exact instant reveal begins.
 */
Singleton {
    id: root

    readonly property string scriptPath: `${FileUtils.trimFileProtocol(Directories.scriptPath)}/colors/livewallpaper.sh`
    readonly property string runtimeDir: Quickshell.env("XDG_RUNTIME_DIR") || "/run/user/1000"
    readonly property string wallpaperPath: FileUtils.trimFileProtocol(Config.options?.background?.wallpaperPath ?? "")
    readonly property bool hasVideoWallpaper: Images.isValidLiveByName(root.wallpaperPath)

    readonly property bool stopOnPowerSaver: Config.options?.background?.liveWallpaper?.stopOnPowerSaver ?? true
    readonly property bool powerSaverActive: root.stopOnPowerSaver && PowerProfiles.profile === PowerProfile.PowerSaver
    readonly property bool stopOnLock: Config.options?.background?.liveWallpaper?.stopOnLock ?? true

    readonly property bool staticBlurEnabled: Config.options?.background?.liveWallpaper?.staticBlur ?? false
    readonly property string staticBlurImagePath: WallpaperCache.liveAvgBasePath
    readonly property bool staticBlurComputing: WallpaperCache.blurComputing && root.hasVideoWallpaper && root.staticBlurEnabled
    readonly property bool staticBlurActive: root.hasVideoWallpaper
        && root.staticBlurEnabled
        && WallpaperCache.liveAvgReady
    // Fullscreen wallpaper stays crisp on thumbnailPath; effectiveBackdropPath is ONLY for blurred widget/glass surfaces.
    readonly property string effectiveBackdropPath: root.staticBlurActive
        ? root.staticBlurImagePath
        : (Config.options?.background?.thumbnailPath ?? "")

    readonly property bool pauseOnBattery: Config.options?.background?.liveWallpaper?.pauseOnBattery ?? false
    readonly property real pauseBelowPercent: Config.options?.background?.liveWallpaper?.pauseBelowPercent ?? 0
    readonly property bool batteryPolicyPause: Battery.available && !Battery.isPluggedIn
        && (root.pauseOnBattery
            || (root.pauseBelowPercent > 0 && Battery.percentage * 100 <= root.pauseBelowPercent))
    readonly property bool screenLockedPause: GlobalStates.screenLocked || (SleepTransition.isDimmed ?? false)
    readonly property bool lockFreezeActive: root.stopOnLock && root.screenLockedPause
    readonly property bool freezeStopActive: root.powerSaverActive || root.lockFreezeActive
    readonly property bool fullscreenPause: {
        if (WM.compositor !== "hyprland" || !(Config.options?.background?.hideWhenFullscreen ?? true))
            return false;
        const mons = HyprlandData.monitors;
        const wins = HyprlandData.windowList;
        if (!Array.isArray(mons) || mons.length === 0 || !Array.isArray(wins) || wins.length === 0)
            return false;
        for (let i = 0; i < mons.length; i++) {
            const activeWsId = mons[i]?.activeWorkspace?.id;
            if (activeWsId === undefined || activeWsId === null) return false;
            const hasTrueFs = wins.some(w => w?.workspace?.id === activeWsId && w.fullscreen === 2);
            if (!hasTrueFs) return false;
        }
        return true;
    }

    // True when mpvpaper is confirmed running and reachable over IPC
    property bool available: false
    // Effective pause state sent to or read from mpvpaper
    property bool paused: false
    // Explicit user pause request
    property bool userPaused: false
    // True while stopped because Power Saver or lockscreen freeze-stop policy is active
    property bool stoppedForPowerSaver: false
    property bool stoppedForLock: false
    readonly property bool stoppedByPolicy: root.stoppedForPowerSaver || root.stoppedForLock
    // Exact-frame freeze/resume & seamless switch state
    property string freezeFramePath: ""
    property string _freezeFrameWallpaper: ""
    property string switchSourceFrame: ""
    property bool holdingForSwitch: false
    property bool waitingForTransition: false
    property real savedTimePos: 0
    property string savedTimePosPath: ""
    property bool resumingFromFreeze: false
    property int _freezeSeq: 0
    property bool _freezeCapturing: false
    readonly property bool freezeCapturing: root._freezeCapturing
    property bool unlockAnimationActive: false
    property bool _preparingForLock: false
    property var _lockReadyCallback: null
    property bool _prewarmingForUnlock: false
    property bool _hyprBlurSuppressed: false
    property bool _hyprLayerRuleApplied: false
    property bool _maybeRunning: false
    property bool _pendingStartPaused: false
    property bool _unpausingAfterTransition: false
    property bool _preUnpausedForTransition: false
    property bool _resumingLiveAfterQuickToggle: false
    property var _pendingStartAfterStop: null

    // Pending prepared apply callback state
    property string _pendingTargetPath: ""
    property bool _pendingTargetDarkMode: true
    property bool _pendingTargetStartPaused: false
    property bool _pendingTargetWaitTransition: false
    property bool _pendingTargetKeepOutgoing: false
    property bool _pendingTargetDualLive: false
    property bool _hasPendingPrepare: false
    property int _startGen: 0

    // Dual-live & outgoing-live transition state (zero idle overhead)
    property bool _keepingOutgoingLiveForTransition: false
    readonly property bool keepingOutgoingLive: root._keepingOutgoingLiveForTransition
    property string _dualLiveTargetPath: ""
    readonly property string dualLiveTargetPath: root._dualLiveTargetPath
    property bool _dualLiveHandoffActive: false
    readonly property bool dualLiveHandoffActive: root._dualLiveHandoffActive
    property bool _dualLiveMpvReady: false
    readonly property bool dualLiveMpvReady: root._dualLiveMpvReady
    property int _dualLiveTargetSyncMs: 0
    property bool _completingDualLiveHandoff: false
    property bool _parallelMpvWarmup: false
    property int _parallelWarmupTargetMs: 1300
    property bool _dualLiveCatchupDone: false
    property var _blurDemandByScreen: ({})
    property bool anyScreenNeedsNativeBlur: false

    function setScreenNativeBlurDemand(screenName, needed) {
        if (!screenName) return;
        const val = Boolean(needed);
        if (Boolean(root._blurDemandByScreen[screenName]) === val) return;
        const next = Object.assign({}, root._blurDemandByScreen);
        if (val) next[screenName] = true;
        else delete next[screenName];
        root._blurDemandByScreen = next;
        root.anyScreenNeedsNativeBlur = Object.keys(next).length > 0;
    }

    signal dualLiveMpvBecameReady()

    // True once the shell can reveal mpvpaper underneath quickshell:background
    readonly property string effectiveLivePath: FileUtils.trimFileProtocol(Wallpapers.confirmedPath || root.wallpaperPath)
    readonly property bool videoVisible: Images.isValidLiveByName(root.effectiveLivePath)
        && !root._pendingApplyStatic
        && root.available
        && !root.stoppedByPolicy
        && !root.resumingFromFreeze
        && !root.holdingForSwitch
        && !root.waitingForTransition

    property int _probeRetriesLeft: 0
    property bool _autoStartOnProbeMiss: false
    property string _lastStartedPath: ""
    readonly property string activeLivePath: root._lastStartedPath
    property bool _pendingApplyStatic: false
    property bool _initialized: false

    function _isLivePath(path) {
        return Images.isValidLiveByName(path ?? "");
    }

    function _ensureHyprLayerRule() {
        if (WM.compositor !== "hyprland" || root._hyprLayerRuleApplied) return;
        root._hyprLayerRuleApplied = true;
        hyprLayerRuleProc.running = false;
        hyprLayerRuleProc.running = true;
    }

    function load() {
        root._initialized = true;
        root._ensureHyprLayerRule();
        if (Config.ready) {
            root.syncState(true);
            root.ensureStaticBlur(false);
            root.syncHyprBlur();
        }
    }

    function _markStoppedByPolicy() {
        root.stoppedForPowerSaver = root.powerSaverActive;
        root.stoppedForLock = root.lockFreezeActive || root._preparingForLock;
        root.paused = true;
    }

    function _scheduleFreezeKill() {
        if (root.powerSaverActive || (SleepTransition.isDimmed ?? false) || (SleepTransition.fadingOut ?? false)) {
            lockKillTimer.stop();
            prewarmIdleKillTimer.stop();
            stopDelayTimer.restart();
        } else if (root.lockFreezeActive || root._preparingForLock) {
            stopDelayTimer.stop();
            prewarmIdleKillTimer.stop();
            lockKillTimer.restart();
        }
    }

    function killForSleep() {
        stopDelayTimer.stop();
        lockKillTimer.stop();
        prewarmIdleKillTimer.stop();
        parallelWarmupTimer.stop();
        root._prewarmingForUnlock = false;
        if (root.available || root._maybeRunning || startProc.running) {
            root.available = false;
            root._stopMpvpaper();
        }
    }

    function prewarmForUnlock() {
        if (!Config.ready
            || !root.hasVideoWallpaper
            || !root.stopOnLock
            || !root.lockFreezeActive
            || root.powerSaverActive
            || (SleepTransition.fadingOut ?? false)
            || (SleepTransition.awaitingResume ?? false)
            || root.available
            || root._prewarmingForUnlock
            || startProc.running
            || stopProc.running) {
            return;
        }
        root._prewarmingForUnlock = true;
        const resumePos = (root.savedTimePosPath === root.wallpaperPath && root.savedTimePos > 0.05)
            ? root.savedTimePos
            : 0;
        root._startMpvpaper(root.wallpaperPath, resumePos, true, true);
        prewarmIdleKillTimer.restart();
    }

    function _shouldPreserveFreezeFrame() {
        return (root.freezeStopActive || root._preparingForLock || root.resumingFromFreeze || root.unlockAnimationActive)
            && root.freezeFramePath !== ""
            && root._freezeFrameWallpaper === root.wallpaperPath
            && !root._pendingApplyStatic
            && root._isLivePath(root.wallpaperPath);
    }

    function _finishLockPrepare() {
        lockPrepareTimeout.stop();
        if (!root._preparingForLock) return;
        root._preparingForLock = false;
        const cb = root._lockReadyCallback;
        root._lockReadyCallback = null;
        if (typeof cb === "function") cb();
    }

    function prepareForLock(onReady) {
        if (GlobalStates.screenLocked
            || !root.hasVideoWallpaper
            || !root.stopOnLock
            || root.powerSaverActive
            || !root.available
            || !root.videoVisible) {
            if (typeof onReady === "function") onReady();
            return;
        }
        if (root._preparingForLock) {
            root._lockReadyCallback = onReady;
            return;
        }
        root._preparingForLock = true;
        root._lockReadyCallback = onReady;
        stopDelayTimer.stop();
        lockKillTimer.stop();
        prewarmIdleKillTimer.stop();
        freezeCleanupTimer.stop();
        lockPrepareTimeout.restart();
        root._captureAndFreezeStop();
    }

    function _clearFreezeState(deleteFiles = true) {
        freezeCleanupTimer.stop();
        root.freezeFramePath = "";
        root._freezeFrameWallpaper = "";
        root.switchSourceFrame = "";
        root.holdingForSwitch = false;
        root.savedTimePos = 0;
        root.savedTimePosPath = "";
        root.resumingFromFreeze = false;
        root._freezeCapturing = false;
        if (deleteFiles) {
            cleanupFreezeProc.running = false;
            cleanupFreezeProc.running = true;
        }
    }

    function ensureStaticBlur(force = false) {
        WallpaperCache.ensureWidgetBlur(force);
    }

    function setStaticBlur(enabled) {
        const val = Boolean(enabled);
        if (Config.options?.background?.liveWallpaper) {
            Config.options.background.liveWallpaper.staticBlur = val;
        }
    }

    function syncHyprBlur() {
        if (WM.compositor !== "hyprland" || !Config.ready) return;
        const shouldSuppress = root.staticBlurEnabled && root.videoVisible && !GlobalStates.screenLocked;
        if (shouldSuppress === root._hyprBlurSuppressed) return;
        root._hyprBlurSuppressed = shouldSuppress;
        const restoreVal = (Config.options?.hyprland?.decoration?.blur?.enabled ?? true) ? "true" : "false";
        const targetVal = shouldSuppress ? "false" : restoreVal;
        hyprBlurProc.command = ["hyprctl", "eval", `hl.config({decoration={blur={enabled=${targetVal}}}})`];
        hyprBlurProc.running = false;
        hyprBlurProc.running = true;
    }

    function _cancelDualLiveState() {
        handoffFailsafeTimer.stop();
        dualLiveSyncTimer.stop();
        parallelWarmupTimer.stop();
        root._startGen++;
        root._keepingOutgoingLiveForTransition = false;
        root._dualLiveTargetPath = "";
        root._dualLiveHandoffActive = false;
        root._dualLiveMpvReady = false;
        root._dualLiveTargetSyncMs = 0;
        root._completingDualLiveHandoff = false;
        root._parallelMpvWarmup = false;
        root._dualLiveCatchupDone = false;
    }

    function _commitPreparedApply() {
        if (!root._hasPendingPrepare) return;
        const path = root._pendingTargetPath;
        const darkMode = root._pendingTargetDarkMode;
        const startPaused = root._pendingTargetStartPaused;
        const waitTransition = root._pendingTargetWaitTransition;
        const keepOutgoing = root._pendingTargetKeepOutgoing;
        const dualLive = root._pendingTargetDualLive;
        root._hasPendingPrepare = false;
        root._pendingTargetPath = "";
        root._pendingTargetWaitTransition = false;
        root._pendingTargetKeepOutgoing = false;
        root._pendingTargetDualLive = false;

        if (keepOutgoing || dualLive) {
            root._keepingOutgoingLiveForTransition = keepOutgoing;
            root._dualLiveTargetPath = dualLive ? path : "";
        } else {
            root._keepingOutgoingLiveForTransition = false;
            root._dualLiveTargetPath = "";
        }
        if (waitTransition) {
            root.waitingForTransition = true;
            transitionWaitTimer.restart();
        } else {
            root.waitingForTransition = false;
            transitionWaitTimer.stop();
        }
        Wallpapers.applyPrepared(path, darkMode, startPaused, keepOutgoing, dualLive);
    }

    function prepareAndApply(targetPath, darkMode) {
        const clean = FileUtils.trimFileProtocol(targetPath ?? "");
        if (!clean || clean.length === 0) return;

        const wasKeepingOutgoing = root._keepingOutgoingLiveForTransition;
        const wasInHandoff = root._dualLiveHandoffActive;
        const wasHandoffMpvReady = root._dualLiveMpvReady;
        const targetIsLive = root._isLivePath(clean);
        if (targetIsLive && (clean === root._dualLiveTargetPath
            || (clean === root.effectiveLivePath && !root._pendingApplyStatic && root.videoVisible && !root.waitingForTransition && !wasInHandoff))) {
            return;
        }
        const anim = Config.options?.background?.wallpaperAnimation ?? "random";
        const animEnabled = anim !== "";
        const outgoingReadyInMpv = root.available && !root.stoppedByPolicy && !root.freezeStopActive
            && (root.videoVisible || wasKeepingOutgoing || (wasInHandoff && wasHandoffMpvReady));
        const needQuickUnpauseForOutgoing = outgoingReadyInMpv && root.paused && wasInHandoff && wasHandoffMpvReady;
        const canKeepOutgoingLive = outgoingReadyInMpv && (!root.paused || needQuickUnpauseForOutgoing) && animEnabled;

        if (wasInHandoff) {
            handoffFailsafeTimer.stop();
            dualLiveSyncTimer.stop();
            parallelWarmupTimer.stop();
            root._dualLiveHandoffActive = false;
            root._dualLiveMpvReady = false;
            root._completingDualLiveHandoff = false;
            root._dualLiveTargetSyncMs = 0;
            root._startGen++;
            if (!canKeepOutgoingLive && (startProc.running || root._maybeRunning) && !targetIsLive) {
                root._stopMpvpaper();
            }
        }

        stopDelayTimer.stop();
        lockKillTimer.stop();
        prewarmIdleKillTimer.stop();
        freezeCleanupTimer.stop();
        root._ensureHyprLayerRule();

        const isVideoCodec = targetIsLive && !/\.(gif|webp)$/i.test(clean);

        if (needQuickUnpauseForOutgoing && canKeepOutgoingLive) {
            root.paused = false;
            commandProc.command = [root.scriptPath, "resume"];
            commandProc.running = false;
            commandProc.running = true;
        }

        // Unified incoming-live path: ALL 13 shaders support transparent alpha, so both
        // Static->Live and Live->Live video switches animate on top of the stack using
        // the single shared IncomingLiveTransition without churning mpvpaper mid-burst.
        if (animEnabled && !root.freezeStopActive && isVideoCodec) {
            root._parallelMpvWarmup = !canKeepOutgoingLive && !wasInHandoff;
            if (root._parallelMpvWarmup) {
                parallelWarmupTimer.restart();
            } else {
                parallelWarmupTimer.stop();
            }
            root._pendingTargetPath = clean;
            root._pendingTargetDarkMode = darkMode;
            root._pendingTargetStartPaused = false;
            root._pendingTargetWaitTransition = true;
            root._pendingTargetKeepOutgoing = canKeepOutgoingLive;
            root._pendingTargetDualLive = true;
            root._hasPendingPrepare = true;
            root._commitPreparedApply();
            return;
        }

        // Live -> Static with animation: keep outgoing live playing underneath until final layer settles.
        if (animEnabled && !root.freezeStopActive && !targetIsLive && canKeepOutgoingLive) {
            root._dualLiveTargetPath = "";
            root._pendingTargetPath = clean;
            root._pendingTargetDarkMode = darkMode;
            root._pendingTargetStartPaused = false;
            root._pendingTargetWaitTransition = true;
            root._pendingTargetKeepOutgoing = true;
            root._pendingTargetDualLive = false;
            root._hasPendingPrepare = true;
            root._commitPreparedApply();
            return;
        }

        // Cancel any lingering dual-live target when switching to static without outgoing live,
        // or to a GIF/WebP live wallpaper.
        if (root._dualLiveTargetPath !== "") {
            root._dualLiveTargetPath = "";
        }

        if (targetIsLive && !isVideoCodec && canKeepOutgoingLive) {
            // Defer GIF/WebP mpvpaper switch until the topmost parallel layer settles.
            root._pendingTargetPath = clean;
            root._pendingTargetDarkMode = darkMode;
            root._pendingTargetStartPaused = false;
            root._pendingTargetWaitTransition = true;
            root._pendingTargetKeepOutgoing = true;
            root._pendingTargetDualLive = false;
            root._hasPendingPrepare = true;
            root._commitPreparedApply();
            return;
        }

        if (wasKeepingOutgoing && !canKeepOutgoingLive) {
            root._keepingOutgoingLiveForTransition = false;
        }

        const useStartPaused = targetIsLive && !root.freezeStopActive && animEnabled;

        root._pendingTargetPath = clean;
        root._pendingTargetDarkMode = darkMode;
        root._pendingTargetStartPaused = useStartPaused;
        root._pendingTargetWaitTransition = targetIsLive && !root.freezeStopActive && animEnabled;
        root._pendingTargetKeepOutgoing = false;
        root._pendingTargetDualLive = false;
        root._hasPendingPrepare = true;

        // If switching while already frozen in Power Saver, preserve the frozen frame as transition source.
        if (root.freezeFramePath !== "" && animEnabled) {
            root.switchSourceFrame = root.freezeFramePath;
        }
        root._commitPreparedApply();
    }

    function notifyTransitionStarted() {
        root.holdingForSwitch = false;
        // Preserve active freeze frame during Power Saver / lock / unlock; otherwise clear it once transition begins.
        if (!root._shouldPreserveFreezeFrame()) {
            root.freezeFramePath = "";
            root._freezeFrameWallpaper = "";
        }
    }

    function preUnpauseForTransition() {
        if (!root.waitingForTransition || root._preUnpausedForTransition) return;
        const wantPaused = root.freezeStopActive || root.userPaused || root.batteryPolicyPause || root.screenLockedPause || root.fullscreenPause;
        if (root.available && !wantPaused) {
            root._preUnpausedForTransition = true;
            root.paused = false;
            commandProc.command = [root.scriptPath, "resume"];
            commandProc.running = false;
            commandProc.running = true;
        }
    }

    function beginDualLiveHandoff(targetPath, posSec, durSec, incomingReady) {
        parallelWarmupTimer.stop();
        const mpvAlreadyRunning = root.available && root._maybeRunning;
        root._keepingOutgoingLiveForTransition = false;
        root._dualLiveCatchupDone = false;
        if (root._parallelMpvWarmup && root._lastStartedPath === targetPath && !(durSec > 0 && durSec < 1.6)) {
            root._parallelMpvWarmup = false;
            if (root.available && root.paused) {
                root._dualLiveHandoffActive = true;
                root._dualLiveMpvReady = true;
                root._dualLiveTargetSyncMs = root._parallelWarmupTargetMs;
                handoffFailsafeTimer.restart();
                root.notifyDualLivePosition(Math.round(posSec * 1000));
                return;
            }
            if (startProc.running || stopProc.running) {
                root._dualLiveHandoffActive = true;
                root._dualLiveMpvReady = false;
                root._dualLiveTargetSyncMs = root._parallelWarmupTargetMs;
                handoffFailsafeTimer.restart();
                return;
            }
        }
        root._parallelMpvWarmup = false;
        if (!incomingReady || posSec < 0) {
            root._dualLiveTargetPath = "";
            root._dualLiveHandoffActive = false;
            root._dualLiveMpvReady = false;
            root.waitingForTransition = false;
            root.available = false;
            root._switchMpvpaperIpc(targetPath, 0, false);
            return;
        }
        root._dualLiveHandoffActive = true;
        root._dualLiveMpvReady = false;
        const leadSec = mpvAlreadyRunning ? 0.58 : 0.80;
        let targetPos = posSec + leadSec;
        if (durSec > 0.6 && targetPos >= durSec - 0.15) targetPos = 0.0;
        root._dualLiveTargetSyncMs = Math.round(targetPos * 1000);
        handoffFailsafeTimer.restart();
        root._switchMpvpaperIpc(targetPath, targetPos, true);
    }

    function notifyDualLivePosition(positionMs) {
        if (!root._dualLiveHandoffActive || !root._dualLiveMpvReady || root._completingDualLiveHandoff || positionMs < 0) return;
        const rem = root._dualLiveTargetSyncMs - positionMs;
        if (root._dualLiveTargetSyncMs === 0 && positionMs < 250) {
            dualLiveSyncTimer.stop();
            root.completeDualLiveHandoff();
            return;
        }
        // Never allow a backwards jump: if mpv finished behind QtMultimedia by >35ms, do a fast in-GOP forward catch-up.
        if (rem < -35 && !root._dualLiveCatchupDone && root._dualLiveTargetSyncMs > 0) {
            root._dualLiveCatchupDone = true;
            root._dualLiveMpvReady = false;
            dualLiveSyncTimer.stop();
            const nextMs = positionMs + 220;
            root._dualLiveTargetSyncMs = nextMs;
            root._seekPausedMpvpaper(nextMs / 1000.0);
            return;
        }
        // Trigger resume-sync ~12ms early to compensate for IPC socket connect + unpause startup.
        if (rem <= 14) {
            dualLiveSyncTimer.stop();
            root.completeDualLiveHandoff();
            return;
        }
        dualLiveSyncTimer.interval = Math.max(1, rem - 12);
        dualLiveSyncTimer.restart();
    }

    function _finishDualLiveHandoff() {
        dualLiveSyncTimer.stop();
        parallelWarmupTimer.stop();
        root.paused = false;
        root._dualLiveTargetPath = "";
        root._dualLiveMpvReady = false;
        root._completingDualLiveHandoff = false;
        root._parallelMpvWarmup = false;
        root._dualLiveCatchupDone = false;
        root.waitingForTransition = false;
        root._dualLiveHandoffActive = false;
        root.syncHyprBlur();
    }

    function completeDualLiveHandoff() {
        if (!root._dualLiveHandoffActive || root._completingDualLiveHandoff) return;
        root._completingDualLiveHandoff = true;
        handoffFailsafeTimer.stop();
        dualLiveSyncTimer.stop();
        const wantPaused = root.freezeStopActive || root.userPaused || root.batteryPolicyPause || root.screenLockedPause || root.fullscreenPause;
        if (root.paused && !wantPaused && root.available) {
            commandProc.command = [root.scriptPath, "resume-sync"];
            commandProc.running = false;
            commandProc.running = true;
            return;
        }
        root._finishDualLiveHandoff();
    }

    function notifyTransitionFinished(incomingPosSec = -1, incomingDurSec = -1, incomingReady = false) {
        transitionWaitTimer.stop();
        if (root._pendingApplyStatic) {
            root._keepingOutgoingLiveForTransition = false;
            root._pendingApplyStatic = false;
            root._dualLiveTargetPath = "";
            root.waitingForTransition = false;
            if (root.available || root._maybeRunning || startProc.running) {
                root._startGen++;
                startProc.running = false;
                root.available = false;
                root._lastStartedPath = "";
                root._stopMpvpaper();
            } else {
                root.available = false;
                root._lastStartedPath = "";
            }
            root.syncHyprBlur();
            return;
        }
        if (root._dualLiveTargetPath !== "") {
            root.beginDualLiveHandoff(root._dualLiveTargetPath, incomingPosSec, incomingDurSec, incomingReady);
            return;
        }
        if (root._keepingOutgoingLiveForTransition && root._isLivePath(root._lastStartedPath)) {
            root._keepingOutgoingLiveForTransition = false;
            root.waitingForTransition = false;
            root._switchMpvpaperIpc(root._lastStartedPath, 0, false);
            root.syncHyprBlur();
            return;
        }
        const preserveFreeze = root._shouldPreserveFreezeFrame();
        const hadSwitchFrame = (root.switchSourceFrame !== "" || (!preserveFreeze && root.freezeFramePath !== ""));
        root.holdingForSwitch = false;
        root.switchSourceFrame = "";
        if (!preserveFreeze) {
            root.freezeFramePath = "";
            root._freezeFrameWallpaper = "";
        }

        if (root.waitingForTransition) {
            const wantPaused = root.freezeStopActive || root.userPaused || root.batteryPolicyPause || root.screenLockedPause || root.fullscreenPause;
            if (root._preUnpausedForTransition) {
                if (!commandProc.running) {
                    root._preUnpausedForTransition = false;
                    root._unpausingAfterTransition = false;
                    root.waitingForTransition = false;
                } else {
                    root._unpausingAfterTransition = true;
                }
            } else if (root.available && !root.paused && !wantPaused) {
                // Already playing during alpha punch-through transition: reveal immediately with 0 ms delay.
                root._preUnpausedForTransition = false;
                root._unpausingAfterTransition = false;
                root.waitingForTransition = false;
            } else if (root.available && !wantPaused) {
                // Unpause mpvpaper first and reveal on commandProc exit (~15ms) so frame 0 moves seamlessly.
                root._unpausingAfterTransition = true;
                root.paused = false;
                commandProc.command = [root.scriptPath, "resume"];
                commandProc.running = false;
                commandProc.running = true;
            } else {
                root.waitingForTransition = false;
                root._unpausingAfterTransition = false;
            }
            freezeCleanupTimer.restart();
            root.syncHyprBlur();
            return;
        }

        root._preUnpausedForTransition = false;
        if (hadSwitchFrame) {
            freezeCleanupTimer.restart();
        }
    }

    function notifyApplying(path, startPaused = false, deferMpvStart = false) {
        root._pendingApplyStatic = false;
        stopDelayTimer.stop();
        lockKillTimer.stop();
        prewarmIdleKillTimer.stop();
        root._prewarmingForUnlock = false;
        root.userPaused = false;
        const clean = FileUtils.trimFileProtocol(path ?? "");
        root._lastStartedPath = clean;
        root.savedTimePos = 0;
        root.savedTimePosPath = "";
        root.resumingFromFreeze = false;

        if (root.freezeStopActive) {
            root._cancelDualLiveState();
            root._markStoppedByPolicy();
            root.available = false;
            root.waitingForTransition = false;
            transitionWaitTimer.stop();
            probeRetryTimer.stop();
            root._probeRetriesLeft = 0;
            root._autoStartOnProbeMiss = false;
            if (root._maybeRunning || startProc.running) {
                root._startGen++;
                startProc.running = false;
                root._stopMpvpaper();
            } else {
                root._maybeRunning = false;
            }
            root.syncHyprBlur();
            return;
        }

        if (deferMpvStart) {
            probeRetryTimer.stop();
            root._probeRetriesLeft = 0;
            root._autoStartOnProbeMiss = false;
            root.stoppedForPowerSaver = false;
            root.stoppedForLock = false;
            // Preserve actual mpvpaper running state so beginDualLiveHandoff knows cold start vs IPC switch.
            root.syncHyprBlur();
            return;
        }

        probeRetryTimer.stop();
        root._probeRetriesLeft = 0;
        root._autoStartOnProbeMiss = false;
        root.stoppedForPowerSaver = false;
        root.stoppedForLock = false;
        const wasAvailable = root.available;
        const wasMaybeRunning = root._maybeRunning;
        root.available = false;
        const isWarmup = root._parallelMpvWarmup;
        const warmupPos = isWarmup ? (root._parallelWarmupTargetMs / 1000.0) : 0;
        const effectiveStartPaused = isWarmup || startPaused || root.batteryPolicyPause || root.screenLockedPause || root.fullscreenPause;
        root.paused = effectiveStartPaused;
        root._preUnpausedForTransition = false;
        root._maybeRunning = true;
        // Launch mpvpaper directly at t=0ms in parallel with switchwall.sh (--skip-mpv).
        if (wasAvailable && wasMaybeRunning) {
            root._switchMpvpaperIpc(clean, warmupPos, effectiveStartPaused);
        } else {
            root._startMpvpaper(clean, warmupPos, effectiveStartPaused, false);
        }
        root.syncHyprBlur();
    }

    function notifyStaticApplying(preserveSwitchFrame = false, keepOutgoingLive = false) {
        root._pendingApplyStatic = true;
        stopDelayTimer.stop();
        lockKillTimer.stop();
        prewarmIdleKillTimer.stop();
        parallelWarmupTimer.stop();
        root._prewarmingForUnlock = false;
        probeRetryTimer.stop();
        root._probeRetriesLeft = 0;
        root._autoStartOnProbeMiss = false;
        if (keepOutgoingLive) {
            root._keepingOutgoingLiveForTransition = true;
            root.waitingForTransition = true;
            transitionWaitTimer.restart();
            root.syncHyprBlur();
            return;
        }
        root._cancelDualLiveState();
        transitionWaitTimer.stop();
        root._startGen++;
        startProc.running = false;
        const hadMpv = root.available || root._maybeRunning || startProc.running;
        root.available = false;
        root._maybeRunning = false;
        root.paused = false;
        root.userPaused = false;
        root.stoppedForPowerSaver = false;
        root.stoppedForLock = false;
        root.waitingForTransition = false;
        root._unpausingAfterTransition = false;
        root._preUnpausedForTransition = false;
        root._pendingStartAfterStop = null;
        root._lastStartedPath = "";
        if (hadMpv) {
            root._stopMpvpaper();
        }
        if (preserveSwitchFrame) {
            root.savedTimePos = 0;
            root.savedTimePosPath = "";
            root.resumingFromFreeze = false;
            root._freezeCapturing = false;
        } else {
            root._clearFreezeState(true);
        }
        root.syncHyprBlur();
    }

    function _scheduleProbeRetries(maxRetries) {
        root._probeRetriesLeft = maxRetries;
        probeRetryTimer.restart();
        root.probe();
    }

    function _startMpvpaper(path, resumePos = 0, startPaused = false, allowWhileLocked = false) {
        if (!path || path.length === 0) return;
        if (root.powerSaverActive) return;
        if (root.freezeStopActive && !allowWhileLocked) return;
        if (stopProc.running) {
            root._pendingStartAfterStop = { path: path, resumePos: resumePos, startPaused: startPaused };
            return;
        }
        root._pendingStartAfterStop = null;
        root._ensureHyprLayerRule();
        root._lastStartedPath = path;
        if (!allowWhileLocked) {
            root.stoppedForPowerSaver = false;
            root.stoppedForLock = false;
        } else {
            root.stoppedForLock = true;
        }
        root._maybeRunning = true;
        root._autoStartOnProbeMiss = false;
        root._pendingStartPaused = startPaused;

        const args = [root.scriptPath, "start", path, "--force"];
        const mons = Quickshell.screens.map(s => s.name).filter(n => n && n.length > 0);
        if (mons.length > 0) {
            args.push("--monitors", mons.join(","));
        }
        if (resumePos > 0.05) {
            args.push("--resume-at", resumePos.toFixed(3));
        }
        if (startPaused) {
            args.push("--paused");
        }
        root._startGen++;
        startProc.runGen = root._startGen;
        startProc.command = args;
        startProc.running = false;
        startProc.running = true;
    }

    function _switchMpvpaperIpc(path, resumePos = 0, startPaused = false) {
        if (!path || path.length === 0 || root.freezeStopActive) return;
        root._ensureHyprLayerRule();
        root._lastStartedPath = path;
        root._maybeRunning = true;
        root._autoStartOnProbeMiss = false;
        root._pendingStartPaused = startPaused;

        const args = [root.scriptPath, "switch-ipc", path];
        const mons = Quickshell.screens.map(s => s.name).filter(n => n && n.length > 0);
        if (mons.length > 0) {
            args.push("--monitors", mons.join(","));
        }
        if (resumePos > 0.05) {
            args.push("--resume-at", resumePos.toFixed(3));
        }
        if (startPaused) {
            args.push("--paused");
        }
        root._startGen++;
        startProc.runGen = root._startGen;
        startProc.command = args;
        startProc.running = false;
        startProc.running = true;
    }

    function _seekPausedMpvpaper(targetSec) {
        if (!root.available || root.freezeStopActive) return;
        root._pendingStartPaused = true;
        root._startGen++;
        startProc.runGen = root._startGen;
        startProc.command = [root.scriptPath, "seek-paused", targetSec.toFixed(3)];
        startProc.running = false;
        startProc.running = true;
    }

    function _stopMpvpaper() {
        root._pendingStartAfterStop = null;
        root._maybeRunning = false;
        stopProc.command = [root.scriptPath, "stop"];
        stopProc.running = false;
        stopProc.running = true;
    }

    function _captureAndFreezeStop() {
        if (root._freezeCapturing) return;
        root._freezeCapturing = true;
        root._freezeSeq++;
        const outPath = `${root.runtimeDir}/mpvpaper-freeze-${root._freezeSeq}.jpg`;
        freezeProc.command = [root.scriptPath, "freeze-capture", outPath, root.wallpaperPath];
        freezeProc.running = false;
        freezeProc.running = true;
    }

    function _sendPause(value) {
        if (!root.available) return;
        root.paused = value;
        root._unpausingAfterTransition = false;
        commandProc.command = [root.scriptPath, value ? "pause" : "resume"];
        commandProc.running = false;
        commandProc.running = true;
    }

    function _applyEffectivePause() {
        if (!root.available || root.stoppedByPolicy || root.freezeStopActive || root.waitingForTransition) return;
        const wantPaused = root.userPaused || root.batteryPolicyPause || root.screenLockedPause || root.fullscreenPause;
        if (root.paused !== wantPaused) {
            root._sendPause(wantPaused);
        }
    }

    function probe() {
        if (!root._isLivePath(root.wallpaperPath) || root.freezeStopActive) return;
        if (!probeProc.running) {
            probeProc.running = true;
        }
    }

    function syncState(allowAutoStart = false) {
        if (!Config.ready) return;

        if (!root._isLivePath(root.wallpaperPath)) {
            if (root._keepingOutgoingLiveForTransition && root._pendingApplyStatic) {
                root.syncHyprBlur();
                return;
            }
            root._cancelDualLiveState();
            stopDelayTimer.stop();
            lockKillTimer.stop();
            prewarmIdleKillTimer.stop();
            root._prewarmingForUnlock = false;
            probeRetryTimer.stop();
            transitionWaitTimer.stop();
            root._probeRetriesLeft = 0;
            root._autoStartOnProbeMiss = false;
            root._pendingApplyStatic = false;
            root.available = false;
            root._maybeRunning = false;
            root.paused = false;
            root.stoppedForPowerSaver = false;
            root.stoppedForLock = false;
            root.waitingForTransition = false;
            root._unpausingAfterTransition = false;
            root._lastStartedPath = "";
            if (root.switchSourceFrame === "") {
                root._clearFreezeState(true);
            }
            root.syncHyprBlur();
            return;
        }

        if (root._pendingApplyStatic) return;

        if (root.freezeStopActive) {
            root._cancelDualLiveState();
            root._pendingStartAfterStop = null;
            probeRetryTimer.stop();
            transitionWaitTimer.stop();
            root._probeRetriesLeft = 0;
            root._autoStartOnProbeMiss = false;
            if (root.freezeFramePath !== "" && root._freezeFrameWallpaper === root.wallpaperPath) {
                freezeCleanupTimer.stop();
            }
            root.resumingFromFreeze = false;
            root.waitingForTransition = false;
            root._unpausingAfterTransition = false;
            root._preUnpausedForTransition = false;

            if (root.stoppedByPolicy && root.freezeFramePath !== "" && root._freezeFrameWallpaper === root.wallpaperPath) {
                root._markStoppedByPolicy();
                if (root.available || root._maybeRunning) {
                    root._scheduleFreezeKill();
                }
            } else if (root.available) {
                root._captureAndFreezeStop();
            } else {
                root._markStoppedByPolicy();
                if (root._maybeRunning) {
                    root._scheduleFreezeKill();
                }
            }
            root.syncHyprBlur();
            return;
        }

        stopDelayTimer.stop();
        lockKillTimer.stop();
        prewarmIdleKillTimer.stop();
        if (root._freezeCapturing) return;

        const wasStopped = root.stoppedByPolicy;

        if (wasStopped) {
            const resumePos = (root.savedTimePosPath === root.wallpaperPath && root.savedTimePos > 0.05)
                ? root.savedTimePos
                : 0;
            const startPaused = root.userPaused || root.batteryPolicyPause || root.screenLockedPause || root.fullscreenPause;

            if (root.available) {
                // Quick toggle back within freeze window: mpvpaper is still alive and paused on exact frame.
                root._prewarmingForUnlock = false;
                root.resumingFromFreeze = (root.freezeFramePath !== "");
                root.stoppedForPowerSaver = false;
                root.stoppedForLock = false;
                if (!startPaused) {
                    root._resumingLiveAfterQuickToggle = true;
                    root.paused = false;
                    commandProc.command = [root.scriptPath, "resume"];
                    commandProc.running = false;
                    commandProc.running = true;
                } else {
                    root.resumingFromFreeze = false;
                    root.paused = true;
                    freezeCleanupTimer.restart();
                    root.syncHyprBlur();
                }
                return;
            }

            if (root._prewarmingForUnlock && startProc.running) {
                // Pre-warm is already launching mpvpaper in the background; let startProc finish and unpause.
                root.resumingFromFreeze = (root.freezeFramePath !== "");
                root.stoppedForPowerSaver = false;
                root.stoppedForLock = false;
                return;
            }

            root._prewarmingForUnlock = false;
            root.resumingFromFreeze = (root.freezeFramePath !== "");
            root.stoppedForPowerSaver = false;
            root.stoppedForLock = false;
            root._startMpvpaper(root.wallpaperPath, resumePos, startPaused, false);
            return;
        }

        root.stoppedForPowerSaver = false;
        root.stoppedForLock = false;

        if (!root.available) {
            if (allowAutoStart || root._lastStartedPath !== root.wallpaperPath) {
                root._autoStartOnProbeMiss = true;
                root.probe();
            }
            return;
        }

        root._applyEffectivePause();
    }

    function setPaused(value) {
        root.userPaused = Boolean(value);
        if (!root._isLivePath(root.wallpaperPath) || root.freezeStopActive || root.waitingForTransition) return;
        if (root.available) {
            const wantPaused = root.userPaused || root.batteryPolicyPause || root.screenLockedPause || root.fullscreenPause;
            root._sendPause(wantPaused);
        }
    }

    function toggle() { root.setPaused(!root.userPaused); }
    function pause()  { root.setPaused(true); }
    function resume() { root.setPaused(false); }

    onWallpaperPathChanged: {
        // Ignore stale config.json updates while a newer wallpaper switch is already confirmed in QML.
        if (Wallpapers.confirmedPath !== "" && FileUtils.trimFileProtocol(Wallpapers.confirmedPath) !== root.wallpaperPath) {
            return;
        }
        if (!root._keepingOutgoingLiveForTransition) {
            root._pendingApplyStatic = false;
        }
        const isLive = root._isLivePath(root.wallpaperPath);
        if (root.savedTimePosPath !== "" && root.savedTimePosPath !== root.wallpaperPath) {
            root.savedTimePos = 0;
            root.savedTimePosPath = "";
        }
        if (root._freezeFrameWallpaper !== "" && root._freezeFrameWallpaper !== root.wallpaperPath) {
            root.freezeFramePath = "";
            root._freezeFrameWallpaper = "";
            if (root.switchSourceFrame === "") {
                freezeCleanupTimer.restart();
            }
        }
        if (isLive) {
            root.userPaused = false;
            if (Config.ready) {
                root.ensureStaticBlur(false);
                if (root.freezeStopActive) {
                    root.syncState(false);
                } else {
                    if (root._lastStartedPath === root.wallpaperPath && (startProc.running || root.available || root._keepingOutgoingLiveForTransition || root._dualLiveHandoffActive || root.waitingForTransition || root._dualLiveTargetPath !== "")) {
                        return;
                    }
                    root.stoppedForPowerSaver = false;
                    root.stoppedForLock = false;
                    root._maybeRunning = true;
                    root._autoStartOnProbeMiss = true;
                    root._scheduleProbeRetries(16);
                }
            }
        } else {
            root.ensureStaticBlur(false);
            root.syncState(false);
        }
    }

    onStaticBlurEnabledChanged: {
        if (Config.ready) {
            root.ensureStaticBlur(false);
            root.syncHyprBlur();
        }
    }

    onVideoVisibleChanged: {
        if (Config.ready) root.syncHyprBlur();
    }

    onPowerSaverActiveChanged: {
        if (!Config.ready) return;
        if (root.powerSaverActive && root.stoppedByPolicy) {
            root.stoppedForPowerSaver = true;
            if (root.available || root._maybeRunning || lockKillTimer.running || prewarmIdleKillTimer.running || root._prewarmingForUnlock) {
                root._scheduleFreezeKill();
            }
        }
    }

    onFreezeStopActiveChanged: {
        if (Config.ready) root.syncState(true);
    }

    onBatteryPolicyPauseChanged: {
        if (Config.ready && root.available && !root.freezeStopActive) {
            root._applyEffectivePause();
        }
    }

    onScreenLockedPauseChanged: {
        if (Config.ready) {
            root.syncHyprBlur();
            if (root.lockFreezeActive && root.stoppedByPolicy) {
                root.stoppedForLock = true;
            }
            if (!root.stopOnLock && root.available && !root.freezeStopActive) {
                root._applyEffectivePause();
            }
        }
    }

    onUnlockAnimationActiveChanged: {
        if (!root.unlockAnimationActive && !root.freezeStopActive && !root._preparingForLock && !root.resumingFromFreeze && root.freezeFramePath !== "") {
            freezeCleanupTimer.restart();
        }
    }

    onFullscreenPauseChanged: {
        if (Config.ready && root.available && !root.freezeStopActive && !root.resumingFromFreeze && !root.waitingForTransition) {
            root._applyEffectivePause();
        }
    }

    Component.onDestruction: {
        if (root._hyprBlurSuppressed && WM.compositor === "hyprland") {
            const restoreVal = (Config.options?.hyprland?.decoration?.blur?.enabled ?? true) ? "true" : "false";
            Quickshell.execDetached(["hyprctl", "eval", `hl.config({decoration={blur={enabled=${restoreVal}}}})`]);
        }
    }

    Connections {
        target: Config
        function onReadyChanged() {
            if (Config.ready) {
                root._ensureHyprLayerRule();
                root.syncState(true);
                root.ensureStaticBlur(false);
                root.syncHyprBlur();
            }
        }
    }

    Connections {
        target: SleepTransition
        function onAboutToSleep() {
            root.killForSleep();
        }
        function onFadingOutChanged() {
            if (SleepTransition.fadingOut && (root.freezeStopActive || root._prewarmingForUnlock)) {
                root.killForSleep();
            }
        }
        function onIsDimmedChanged() {
            if (SleepTransition.isDimmed && (root.freezeStopActive || root._prewarmingForUnlock)) {
                root.killForSleep();
            }
        }
    }

    Timer {
        id: lockPrepareTimeout
        interval: 450
        repeat: false
        onTriggered: root._finishLockPrepare()
    }

    Timer {
        id: stopDelayTimer
        interval: 120
        repeat: false
        onTriggered: {
            if (root.freezeStopActive || root._preparingForLock) {
                root._prewarmingForUnlock = false;
                root.available = false;
                root._stopMpvpaper();
            }
        }
    }

    Timer {
        id: lockKillTimer
        interval: (Battery.available && !Battery.isPluggedIn) ? 15000 : 60000
        repeat: false
        onTriggered: {
            if (root.freezeStopActive || root._preparingForLock) {
                root._prewarmingForUnlock = false;
                root.available = false;
                root._stopMpvpaper();
            }
        }
    }

    Timer {
        id: prewarmIdleKillTimer
        interval: 20000
        repeat: false
        onTriggered: {
            if (root.lockFreezeActive && !root.videoVisible) {
                root._prewarmingForUnlock = false;
                root.available = false;
                root._stopMpvpaper();
            }
        }
    }

    Timer {
        id: parallelWarmupTimer
        interval: 240
        repeat: false
        onTriggered: {
            if (!root._parallelMpvWarmup || root._dualLiveTargetPath === "" || root.freezeStopActive || root._pendingApplyStatic) {
                return;
            }
            const target = root._dualLiveTargetPath;
            const warmupPos = root._parallelWarmupTargetMs / 1000.0;
            const wasAvail = root.available && root._maybeRunning;
            root.stoppedForPowerSaver = false;
            root.stoppedForLock = false;
            root.available = false;
            root.paused = true;
            root._preUnpausedForTransition = false;
            root._maybeRunning = true;
            if (wasAvail) {
                root._switchMpvpaperIpc(target, warmupPos, true);
            } else {
                root._startMpvpaper(target, warmupPos, true, false);
            }
            root.syncHyprBlur();
        }
    }

    Timer {
        id: dualLiveSyncTimer
        repeat: false
        onTriggered: {
            if (root._dualLiveHandoffActive && root._dualLiveMpvReady && !root._completingDualLiveHandoff) {
                root.completeDualLiveHandoff();
            }
        }
    }

    Timer {
        id: handoffFailsafeTimer
        interval: 3000
        repeat: false
        onTriggered: {
            if (root._dualLiveHandoffActive) {
                root.completeDualLiveHandoff();
            }
        }
    }

    Timer {
        id: transitionWaitTimer
        interval: 6000
        repeat: false
        onTriggered: {
            if (root.waitingForTransition) {
                root.notifyTransitionFinished();
            }
        }
    }

    Timer {
        id: freezeCleanupTimer
        interval: 220
        repeat: false
        onTriggered: {
            const staleFreeze = root.freezeFramePath === ""
                || (root._freezeFrameWallpaper !== "" && root._freezeFrameWallpaper !== root.wallpaperPath);
            const canClean = !root._isLivePath(root.wallpaperPath)
                || root._pendingApplyStatic
                || (staleFreeze && !root.holdingForSwitch && !root.waitingForTransition)
                || (!root.freezeStopActive && !root._preparingForLock && !root.resumingFromFreeze && !root.unlockAnimationActive && !root.holdingForSwitch && !root.waitingForTransition);
            if (canClean) {
                root.freezeFramePath = "";
                root._freezeFrameWallpaper = "";
                root.switchSourceFrame = "";
                cleanupFreezeProc.running = false;
                cleanupFreezeProc.running = true;
            }
        }
    }

    Timer {
        id: probeRetryTimer
        interval: 200
        repeat: true
        onTriggered: {
            if (!root._isLivePath(root.wallpaperPath) || root.freezeStopActive) {
                stop();
                root._probeRetriesLeft = 0;
                return;
            }
            if (root.available) {
                stop();
                root._probeRetriesLeft = 0;
                root._applyEffectivePause();
                return;
            }
            if (root._probeRetriesLeft <= 0) {
                stop();
                if (root._autoStartOnProbeMiss && !root.freezeStopActive && root._isLivePath(root.wallpaperPath)) {
                    root._startMpvpaper(root.wallpaperPath, 0, root.waitingForTransition || root.userPaused || root.batteryPolicyPause || root.screenLockedPause || root.fullscreenPause);
                }
                return;
            }
            root._probeRetriesLeft--;
            root.probe();
        }
    }

    Process {
        id: hyprLayerRuleProc
        command: ["hyprctl", "eval", 'hl.layer_rule({ match = { namespace = "mpvpaper" }, blur = false}); hl.layer_rule({ match = { namespace = "mpvpaper" }, no_anim = true})']
    }

    Process { id: hyprBlurProc }

    Process {
        id: commandProc
        onExited: {
            if (root._completingDualLiveHandoff) {
                root._finishDualLiveHandoff();
            }
            if (root._unpausingAfterTransition) {
                root._unpausingAfterTransition = false;
                root._preUnpausedForTransition = false;
                root.waitingForTransition = false;
                root.syncHyprBlur();
            }
            if (root._resumingLiveAfterQuickToggle) {
                root._resumingLiveAfterQuickToggle = false;
                root.resumingFromFreeze = false;
                if (!root.freezeStopActive) {
                    freezeCleanupTimer.restart();
                }
                root.syncHyprBlur();
            }
        }
    }

    Process {
        id: cleanupFreezeProc
        command: [root.scriptPath, "cleanup-freeze"]
    }

    Process {
        id: switchFreezeProc
        stdout: StdioCollector {
            onStreamFinished: {
                const line = text.trim();
                if (line.startsWith("FROZEN\t")) {
                    const framePath = line.split("\t")[2] || "";
                    if (framePath !== "") {
                        root._freezeFrameWallpaper = root.wallpaperPath;
                        root.freezeFramePath = framePath;
                        root.switchSourceFrame = framePath;
                    }
                }
                root.holdingForSwitch = true;
                root._commitPreparedApply();
            }
        }
        onExited: {
            if (root._hasPendingPrepare) {
                root.holdingForSwitch = true;
                root._commitPreparedApply();
            }
        }
    }

    Process {
        id: freezeProc
        stdout: StdioCollector {
            onStreamFinished: {
                const line = text.trim();
                root._freezeCapturing = false;

                if (line.startsWith("FROZEN\t")) {
                    const parts = line.split("\t");
                    const t = parseFloat(parts[1]);
                    const framePath = parts[2] || "";
                    if (!isNaN(t) && t >= 0) {
                        root.savedTimePos = t;
                        root.savedTimePosPath = root.wallpaperPath;
                    }
                    const wantFreeze = root.freezeStopActive || root._preparingForLock;
                    if (!wantFreeze) {
                        root.freezeFramePath = "";
                        root._freezeFrameWallpaper = "";
                        root.paused = true;
                        cleanupFreezeProc.running = false;
                        cleanupFreezeProc.running = true;
                        root._applyEffectivePause();
                        return;
                    }
                    root._freezeFrameWallpaper = root.wallpaperPath;
                    root.freezeFramePath = framePath;
                    root._markStoppedByPolicy();
                    if (root._preparingForLock) {
                        root._finishLockPrepare();
                    }
                    root._scheduleFreezeKill();
                    return;
                }

                if (line.startsWith("TIME\t")) {
                    const t = parseFloat(line.split("\t")[1]);
                    if (!isNaN(t) && t >= 0) {
                        root.savedTimePos = t;
                        root.savedTimePosPath = root.wallpaperPath;
                    }
                }

                const wantFreezeFallback = root.freezeStopActive || root._preparingForLock;
                if (!wantFreezeFallback) {
                    root.paused = true;
                    root._applyEffectivePause();
                    return;
                }
                root._markStoppedByPolicy();
                if (root._preparingForLock) {
                    root._finishLockPrepare();
                }
                root._scheduleFreezeKill();
            }
        }
        onExited: {
            if (root._freezeCapturing) {
                root._freezeCapturing = false;
                if (root.freezeStopActive || root._preparingForLock) {
                    root._markStoppedByPolicy();
                    if (root._preparingForLock) {
                        root._finishLockPrepare();
                    }
                    root._scheduleFreezeKill();
                } else {
                    root.paused = true;
                    root._applyEffectivePause();
                }
            }
        }
    }

    Process {
        id: stopProc
        onExited: {
            const pending = root._pendingStartAfterStop;
            root._pendingStartAfterStop = null;
            if (pending && !root.freezeStopActive && root._isLivePath(root.effectiveLivePath) && pending.path === root.effectiveLivePath) {
                root._startMpvpaper(pending.path, pending.resumePos, pending.startPaused);
                return;
            }
            if (root.freezeStopActive || !root._isLivePath(root.wallpaperPath)) {
                root.available = false;
                root._maybeRunning = false;
            }
        }
    }

    Process {
        id: startProc
        property int runGen: 0
        stdout: StdioCollector {
            onStreamFinished: {
                if (startProc.runGen !== root._startGen) {
                    const staleStatus = text.trim();
                    const stillLive = root._isLivePath(root.wallpaperPath)
                        || root._isLivePath(Wallpapers.confirmedPath)
                        || root._keepingOutgoingLiveForTransition
                        || root._dualLiveTargetPath !== "";
                    if (!stillLive) {
                        root._stopMpvpaper();
                    } else if (staleStatus === "RESUMED" || staleStatus === "STARTED" || staleStatus === "STARTED_PAUSED") {
                        root.available = true;
                        root._maybeRunning = true;
                        root.paused = (staleStatus === "STARTED_PAUSED") || root._pendingStartPaused;
                    }
                    return;
                }
                const status = text.trim();
                const wasPrewarm = root._prewarmingForUnlock;
                root._prewarmingForUnlock = false;
                if (status === "STOPPED_POWER_SAVER") {
                    prewarmIdleKillTimer.stop();
                    root._markStoppedByPolicy();
                    root.available = false;
                    root._maybeRunning = false;
                    root.resumingFromFreeze = false;
                    return;
                }
                if (status === "RESUMED" || status === "STARTED" || status === "STARTED_PAUSED") {
                    const targetIsLive = root._isLivePath(root.wallpaperPath)
                        || root._isLivePath(Wallpapers.confirmedPath)
                        || (!root._pendingApplyStatic && root._isLivePath(root._lastStartedPath));
                    if (wasPrewarm) {
                        if (!targetIsLive || root.powerSaverActive || (SleepTransition.fadingOut ?? false)) {
                            prewarmIdleKillTimer.stop();
                            root.available = false;
                            root.resumingFromFreeze = false;
                            if (root.freezeStopActive && targetIsLive) {
                                root._markStoppedByPolicy();
                            }
                            root._stopMpvpaper();
                            root.syncHyprBlur();
                            return;
                        }
                        if (root.lockFreezeActive) {
                            root.available = true;
                            root._maybeRunning = true;
                            root.paused = true;
                            root.stoppedForLock = true;
                            root.resumingFromFreeze = false;
                            root._autoStartOnProbeMiss = false;
                            root._probeRetriesLeft = 0;
                            probeRetryTimer.stop();
                            prewarmIdleKillTimer.restart();
                            root.syncHyprBlur();
                            return;
                        }
                        prewarmIdleKillTimer.stop();
                        root.available = true;
                        root._maybeRunning = true;
                        root.stoppedForPowerSaver = false;
                        root.stoppedForLock = false;
                        root._autoStartOnProbeMiss = false;
                        root._probeRetriesLeft = 0;
                        probeRetryTimer.stop();
                        const wantPaused = root.userPaused || root.batteryPolicyPause || root.screenLockedPause || root.fullscreenPause;
                        if (!wantPaused) {
                            root._resumingLiveAfterQuickToggle = true;
                            root.paused = false;
                            commandProc.command = [root.scriptPath, "resume"];
                            commandProc.running = false;
                            commandProc.running = true;
                        } else {
                            root.paused = true;
                            root.resumingFromFreeze = false;
                            freezeCleanupTimer.restart();
                            root.syncHyprBlur();
                        }
                        return;
                    }
                    if (root.freezeStopActive || !targetIsLive) {
                        root.available = false;
                        root.resumingFromFreeze = false;
                        if (root.freezeStopActive && targetIsLive) {
                            root._markStoppedByPolicy();
                        }
                        root._stopMpvpaper();
                        root.syncHyprBlur();
                        return;
                    }
                    if (root._dualLiveHandoffActive) {
                        root.available = true;
                        root._maybeRunning = true;
                        root.stoppedForPowerSaver = false;
                        root.stoppedForLock = false;
                        root.paused = (status === "STARTED_PAUSED") || root._pendingStartPaused;
                        root.resumingFromFreeze = false;
                        root._autoStartOnProbeMiss = false;
                        root._probeRetriesLeft = 0;
                        probeRetryTimer.stop();
                        root._dualLiveMpvReady = true;
                        root.dualLiveMpvBecameReady();
                        if (!root.paused) {
                            root.completeDualLiveHandoff();
                        }
                        return;
                    }
                    root.available = true;
                    root._maybeRunning = true;
                    root.stoppedForPowerSaver = false;
                    root.stoppedForLock = false;
                    root.paused = (status === "STARTED_PAUSED") || root._pendingStartPaused;
                    root.resumingFromFreeze = false;
                    root._autoStartOnProbeMiss = false;
                    root._probeRetriesLeft = 0;
                    probeRetryTimer.stop();
                    if (!root.waitingForTransition) {
                        freezeCleanupTimer.restart();
                    }
                    root._applyEffectivePause();
                    root.syncHyprBlur();
                }
            }
        }
        onExited: (exitCode) => {
            if (startProc.runGen !== root._startGen) {
                const stillLive = root._isLivePath(root.wallpaperPath)
                    || root._isLivePath(Wallpapers.confirmedPath)
                    || root._keepingOutgoingLiveForTransition
                    || root._dualLiveTargetPath !== "";
                if (!stillLive) {
                    root._stopMpvpaper();
                }
                return;
            }
            if (exitCode !== 0) {
                root._prewarmingForUnlock = false;
                prewarmIdleKillTimer.stop();
                root.resumingFromFreeze = false;
                if (!root.freezeStopActive && root._isLivePath(root.wallpaperPath)) {
                    root._autoStartOnProbeMiss = false;
                    root._scheduleProbeRetries(12);
                }
            }
        }
    }

    Process {
        id: probeProc
        command: [root.scriptPath, "probe"]
        stdout: StdioCollector {
            onStreamFinished: {
                const line = text.trim();
                if (line === "") {
                    root.available = false;
                    if (root._autoStartOnProbeMiss && !root.freezeStopActive && root._isLivePath(root.wallpaperPath) && !probeRetryTimer.running) {
                        root._startMpvpaper(root.wallpaperPath, 0, root.waitingForTransition || root.userPaused || root.batteryPolicyPause || root.screenLockedPause || root.fullscreenPause);
                    }
                    return;
                }
                try {
                    const reply = JSON.parse(line);
                    const ok = reply.error === "success";
                    root.available = ok;
                    root._maybeRunning = ok;
                    if (ok) {
                        root.paused = reply.data === true;
                        root._autoStartOnProbeMiss = false;
                        root._probeRetriesLeft = 0;
                        probeRetryTimer.stop();
                        root._applyEffectivePause();
                        root.syncHyprBlur();
                    }
                } catch (e) {
                    root.available = false;
                }
            }
        }
    }

    IpcHandler {
        target: "liveWallpaper"

        function toggle(): void { root.toggle(); }
        function pause(): void  { root.pause(); }
        function resume(): void { root.resume(); }
        function setStaticBlur(enabled: bool): void { root.setStaticBlur(enabled); }
        function openPicker(): void {
            GlobalStates.wallpaperSelectorInitialMode = "live";
            GlobalStates.wallpaperSelectorOpen = true;
        }
        function closePicker(): void {
            GlobalStates.wallpaperSelectorOpen = false;
        }
        function status(): string {
            return JSON.stringify({
                wallpaperPath: root.wallpaperPath,
                hasVideoWallpaper: root.hasVideoWallpaper,
                available: root.available,
                paused: root.paused,
                userPaused: root.userPaused,
                fullscreenPause: root.fullscreenPause,
                powerSaverActive: root.powerSaverActive,
                stopOnLock: root.stopOnLock,
                lockFreezeActive: root.lockFreezeActive,
                freezeStopActive: root.freezeStopActive,
                stoppedForPowerSaver: root.stoppedForPowerSaver,
                stoppedForLock: root.stoppedForLock,
                prewarmingForUnlock: root._prewarmingForUnlock,
                videoVisible: root.videoVisible,
                staticBlurEnabled: root.staticBlurEnabled,
                staticBlurActive: root.staticBlurActive,
                staticBlurComputing: root.staticBlurComputing,
                staticBlurImagePath: root.staticBlurImagePath,
                hyprBlurSuppressed: root._hyprBlurSuppressed,
                savedTimePos: root.savedTimePos,
                freezeFramePath: root.freezeFramePath,
                freezeFrameWallpaper: root._freezeFrameWallpaper,
                unlockAnimationActive: root.unlockAnimationActive,
                switchSourceFrame: root.switchSourceFrame,
                holdingForSwitch: root.holdingForSwitch,
                waitingForTransition: root.waitingForTransition,
                keepingOutgoingLive: root.keepingOutgoingLive,
                dualLiveTargetPath: root.dualLiveTargetPath,
                dualLiveHandoffActive: root.dualLiveHandoffActive,
                resumingFromFreeze: root.resumingFromFreeze
            });
        }
    }
}
