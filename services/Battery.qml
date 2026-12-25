pragma Singleton

import qs.services
import qs.modules.common
import qs.modules.common.functions
import Quickshell
import Quickshell.Services.UPower
import QtQuick
import Quickshell.Io

Singleton {
    id: root
    property bool available: UPower.displayDevice.isLaptopBattery
    property var chargeState: UPower.displayDevice.state
    property bool isCharging: chargeState == UPowerDeviceState.Charging
    property bool isDischarging: chargeState == UPowerDeviceState.Discharging
    property bool isPluggedIn: isCharging || chargeState == UPowerDeviceState.PendingCharge
    property real percentage: UPower.displayDevice?.percentage ?? 1
    readonly property bool allowAutomaticSuspend: Config.options.battery.automaticSuspend
    readonly property bool soundEnabled: Config.options.sounds.battery

    property bool isLow: available && (percentage <= Config.options.battery.low / 100)
    property bool isCritical: available && (percentage <= Config.options.battery.critical / 100)
    property bool isSuspending: available && (percentage <= Config.options.battery.suspend / 100)
    property bool isFull: available && (percentage >= Config.options.battery.full / 100)

    property bool isLowAndNotCharging: isLow && !isCharging
    property bool isCriticalAndNotCharging: isCritical && !isCharging
    property bool isSuspendingAndNotCharging: allowAutomaticSuspend && isSuspending && !isCharging
    property bool isFullAndCharging: isFull && isCharging

    property int fastPollConsumers: 0
    property string sysfsPath: ""
    property bool _useCurrentVoltage: false
    property real _liveCurrentUa: -1
    property real _liveVoltageUv: -1
    property real liveEnergyRate: -1

    readonly property bool _sleeping: (SleepTransition.isDimmed ?? false) || (SleepTransition.awaitingResume ?? false)

    readonly property bool useAccurateTime: Config.options?.bar?.battery?.accurateTimeEstimation ?? false
    property real averageEnergyRate: 0
    property real _accurateTimeToEmpty: 0
    property real _accurateTimeToFull: 0

    // O(1) continuous-time estimator state (mutated in place to avoid allocations)
    property var _est: ({
        activeMode: 0, // 0: none, 1: discharging, 2: charging
        modeStartMs: 0,
        disLastMs: 0, disLastW: 0, disEmaW: 0, disCumWs: 0, disCumSec: 0, disAnchorWh: -1, disAnchorSec: 0,
        chgLastMs: 0, chgLastW: 0, chgEmaW: 0, chgCumWs: 0, chgCumSec: 0, chgAnchorWh: -1, chgAnchorSec: 0
    })

    property real energyRate: root.liveEnergyRate >= 0 ? root.liveEnergyRate : (UPower.displayDevice.changeRate ?? 0)
    property real timeToEmpty: (root.useAccurateTime && root._accurateTimeToEmpty > 0)
        ? root._accurateTimeToEmpty
        : (UPower.displayDevice.timeToEmpty ?? 0)
    property real timeToFull: (root.useAccurateTime && root._accurateTimeToFull > 0)
        ? root._accurateTimeToFull
        : (UPower.displayDevice.timeToFull ?? 0)

    function _resetDis() {
        const s = root._est;
        s.disLastMs = 0;
        s.disLastW = 0;
        s.disEmaW = 0;
        s.disCumWs = 0;
        s.disCumSec = 0;
        s.disAnchorWh = -1;
        s.disAnchorSec = 0;
        if (root.isDischarging) {
            root._accurateTimeToEmpty = 0;
            root.averageEnergyRate = 0;
        }
    }

    function _resetChg() {
        const s = root._est;
        s.chgLastMs = 0;
        s.chgLastW = 0;
        s.chgEmaW = 0;
        s.chgCumWs = 0;
        s.chgCumSec = 0;
        s.chgAnchorWh = -1;
        s.chgAnchorSec = 0;
        if (root.isCharging) {
            root._accurateTimeToFull = 0;
            root.averageEnergyRate = 0;
        }
    }

    function _recomputeAccurateTimes() {
        if (!root.available) return;
        const e = root._est;
        const eFull = root.energyCapacity;
        const eNow = root.energyNow;
        const soc = eFull > 0 ? Math.max(0, Math.min(1, eNow / eFull)) : Math.max(0, Math.min(1, root.percentage));

        if (root.chargeState == UPowerDeviceState.FullyCharged) {
            root.averageEnergyRate = 0;
            root._accurateTimeToEmpty = 0;
            root._accurateTimeToFull = 0;
            return;
        }

        if (root.isDischarging && e.disEmaW > 0.05) {
            const pCum = e.disCumSec > 0 ? (e.disCumWs / e.disCumSec) : e.disEmaW;
            let pLong = pCum;
            if (e.disAnchorWh >= 0 && e.disAnchorSec >= 180) {
                const dWh = e.disAnchorWh - eNow;
                if (dWh >= 0.15) {
                    const pGauge = (dWh * 3600) / e.disAnchorSec;
                    if (pGauge >= 0.25 * pCum && pGauge <= 4.0 * pCum) {
                        pLong = 0.5 * pCum + 0.5 * pGauge;
                    }
                }
            }
            const pEff = 0.60 * e.disEmaW + 0.40 * pLong;
            root.averageEnergyRate = pEff;
            root._accurateTimeToEmpty = (pEff > 0.05 && eNow > 0) ? ((eNow / pEff) * 3600) : 0;
            return;
        }

        if (root.isCharging && e.chgEmaW > 0.05) {
            const sK = 0.80;
            const c = 0.18;
            const pCum = e.chgCumSec > 0 ? (e.chgCumWs / e.chgCumSec) : e.chgEmaW;
            let pLong = pCum;
            if (e.chgAnchorWh >= 0 && e.chgAnchorSec >= 180) {
                const dWh = eNow - e.chgAnchorWh;
                if (dWh >= 0.15) {
                    const pGauge = (dWh * 3600) / e.chgAnchorSec;
                    if (pGauge >= 0.25 * pCum && pGauge <= 4.0 * pCum) {
                        pLong = 0.5 * pCum + 0.5 * pGauge;
                    }
                }
            }
            const wLong = (soc <= sK) ? 0.40 : 0.40 * Math.max(0, 1 - (soc - sK) / 0.12);
            const pEff = (1 - wLong) * e.chgEmaW + wLong * pLong;
            root.averageEnergyRate = pEff;

            if (pEff > 0.05 && eFull > 0 && eNow < eFull) {
                let eEff;
                if (soc < sK) {
                    const kappa0 = Math.log(1 / c) / (1 - c);
                    eEff = (sK - soc) * eFull + kappa0 * (1 - sK) * eFull;
                } else {
                    const r = c / (c + (1 - c) * ((1 - soc) / (1 - sK)));
                    const kappa = (1 - r < 1e-6) ? 1.0 : (Math.log(1 / r) / (1 - r));
                    eEff = Math.max(0, eFull - eNow) * kappa;
                }
                root._accurateTimeToFull = (eEff / pEff) * 3600;
            } else {
                root._accurateTimeToFull = 0;
            }
            return;
        }

        root.averageEnergyRate = 0;
    }

    function _recordPowerSample(watts) {
        if (!root.available || isNaN(watts) || watts <= 0.05) return;
        const now = Date.now();
        const e = root._est;

        if (root.chargeState == UPowerDeviceState.FullyCharged) {
            e.activeMode = 0;
            e.modeStartMs = 0;
            root._resetDis();
            root._resetChg();
            return;
        }

        const mode = root.isCharging ? 2 : (root.isDischarging ? 1 : 0);
        if (mode === 0) return;

        if (e.activeMode !== mode) {
            e.activeMode = mode;
            e.modeStartMs = now;
        } else if (now - e.modeStartMs >= 60000) {
            if (mode === 1 && e.chgLastMs > 0) root._resetChg();
            if (mode === 2 && e.disLastMs > 0) root._resetDis();
        }

        const eNow = root.energyNow;
        if (mode === 1) {
            if (e.disLastMs === 0) {
                e.disLastMs = now;
                e.disLastW = watts;
                e.disEmaW = watts;
                e.disAnchorWh = eNow;
                e.disAnchorSec = 0;
            } else {
                const dt = (now - e.disLastMs) / 1000.0;
                if (dt < 0.2) return;
                if (dt > 90.0) {
                    // Sleep/suspend gap: re-anchor without integrating idle sleep time
                    e.disLastMs = now;
                    e.disLastW = watts;
                    e.disAnchorWh = eNow;
                    e.disAnchorSec = 0;
                } else {
                    const pMid = 0.5 * (e.disLastW + watts);
                    e.disCumWs += pMid * dt;
                    e.disCumSec += dt;
                    const alpha = 1.0 - Math.exp(-dt / 180.0);
                    e.disEmaW += alpha * (pMid - e.disEmaW);
                    e.disLastMs = now;
                    e.disLastW = watts;
                    if (e.disAnchorWh < 0) {
                        e.disAnchorWh = eNow;
                        e.disAnchorSec = 0;
                    } else {
                        e.disAnchorSec += dt;
                    }
                }
            }
        } else {
            const soc = root.energyCapacity > 0
                ? Math.max(0, Math.min(1, eNow / root.energyCapacity))
                : Math.max(0, Math.min(1, root.percentage));
            if (e.chgLastMs === 0) {
                e.chgLastMs = now;
                e.chgLastW = watts;
                e.chgEmaW = watts;
                e.chgAnchorWh = eNow;
                e.chgAnchorSec = 0;
            } else {
                const dt = (now - e.chgLastMs) / 1000.0;
                if (dt < 0.2) return;
                if (dt > 90.0) {
                    // Sleep/suspend gap: re-anchor without integrating idle sleep time
                    e.chgLastMs = now;
                    e.chgLastW = watts;
                    e.chgAnchorWh = eNow;
                    e.chgAnchorSec = 0;
                } else {
                    const pMid = 0.5 * (e.chgLastW + watts);
                    e.chgCumWs += pMid * dt;
                    e.chgCumSec += dt;
                    const tau = soc < 0.80 ? 150.0 : 75.0;
                    const alpha = 1.0 - Math.exp(-dt / tau);
                    e.chgEmaW += alpha * (pMid - e.chgEmaW);
                    e.chgLastMs = now;
                    e.chgLastW = watts;
                    if (e.chgAnchorWh < 0) {
                        e.chgAnchorWh = eNow;
                        e.chgAnchorSec = 0;
                    } else {
                        e.chgAnchorSec += dt;
                    }
                }
            }
        }

        if (root.useAccurateTime) {
            root._recomputeAccurateTimes();
        }
    }

    onUseAccurateTimeChanged: {
        if (root.useAccurateTime) {
            root._recomputeAccurateTimes();
        }
    }

    function refreshPowerNow() {
        if (!root.available || root.sysfsPath === "") return;
        if (!root._useCurrentVoltage) {
            filePowerNow.reload();
        } else {
            fileCurrentNow.reload();
            fileVoltageNow.reload();
        }
    }

    onFastPollConsumersChanged: {
        if (root.fastPollConsumers > 0 && !root._sleeping) {
            root.refreshPowerNow();
            powerPollTimer.restart();
        }
    }

    onChargeStateChanged: {
        if (root.available && !root._sleeping) {
            if (root.chargeState == UPowerDeviceState.FullyCharged) {
                root._est.activeMode = 0;
                root._est.modeStartMs = 0;
                root._resetDis();
                root._resetChg();
            }
            root._recomputeAccurateTimes();
            root.refreshPowerNow();
        }
    }

    Connections {
        target: UPower.displayDevice
        function onChangeRateChanged() {
            if (root.sysfsPath === "" && !root._sleeping) {
                const rate = UPower.displayDevice?.changeRate ?? 0;
                if (rate > 0) root._recordPowerSample(rate);
            }
        }
    }

    Process {
        id: detectBatProc
        running: true
        command: ["sh", "-c", 'for b in /sys/class/power_supply/BAT*; do [ -d "$b" ] && echo "$b" && exit 0; done']
        stdout: StdioCollector {
            onStreamFinished: {
                const p = text.trim();
                if (p.length > 0) {
                    root.sysfsPath = p;
                    root.refreshPowerNow();
                }
            }
        }
    }

    FileView {
        id: filePowerNow
        path: root.sysfsPath ? (root.sysfsPath + "/power_now") : ""
        printErrors: false
        onLoaded: {
            const v = parseFloat(text().trim());
            if (!isNaN(v) && v >= 0) {
                const watts = Math.abs(v) / 1000000.0;
                root.liveEnergyRate = watts;
                root._recordPowerSample(watts);
            }
        }
        onLoadFailed: {
            root._useCurrentVoltage = true;
            fileCurrentNow.reload();
            fileVoltageNow.reload();
        }
    }

    FileView {
        id: fileCurrentNow
        path: root.sysfsPath ? (root.sysfsPath + "/current_now") : ""
        printErrors: false
        onLoaded: {
            const v = parseFloat(text().trim());
            if (!isNaN(v) && v >= 0) {
                root._liveCurrentUa = Math.abs(v);
                if (root._liveVoltageUv >= 0) {
                    root.liveEnergyRate = (root._liveCurrentUa * root._liveVoltageUv) / 1e12;
                }
            }
        }
    }

    FileView {
        id: fileVoltageNow
        path: root.sysfsPath ? (root.sysfsPath + "/voltage_now") : ""
        printErrors: false
        onLoaded: {
            const v = parseFloat(text().trim());
            if (!isNaN(v) && v >= 0) {
                root._liveVoltageUv = v;
                if (root._liveCurrentUa >= 0) {
                    const watts = (root._liveCurrentUa * root._liveVoltageUv) / 1e12;
                    root.liveEnergyRate = watts;
                    root._recordPowerSample(watts);
                }
            }
        }
    }

    Timer {
        id: powerPollTimer
        interval: root.fastPollConsumers > 0 ? 500 : 30000
        running: root.available && root.sysfsPath !== "" && !root._sleeping
        repeat: true
        triggeredOnStart: true
        onTriggered: root.refreshPowerNow()
    }

    property real health: (function() {
        const devList = UPower.devices.values;
        for (let i = 0; i < devList.length; ++i) {
            const dev = devList[i];
            if (dev.isLaptopBattery && dev.healthSupported) {
                const health = dev.healthPercentage;
                if (health === 0) {
                    return 0.01;
                } else if (health < 1) {
                    return health * 100;
                } else {
                    return health;
                }
            }
        }
        return 0;
    })()

    property int chargeCycles: (function() {
        const devList = UPower.devices.values;
        for (let i = 0; i < devList.length; ++i) {
            const dev = devList[i];
            if (dev.isLaptopBattery) {
                return dev.chargeCycles ?? -1
            }
        }
        return -1
    })()

    property real energyCapacity: (function() {
        const devList = UPower.devices.values;
        for (let i = 0; i < devList.length; ++i) {
            const dev = devList[i];
            if (dev.isLaptopBattery && dev.energyCapacity > 0) {
                return dev.energyCapacity;
            }
        }
        return UPower.displayDevice?.energyCapacity ?? 0;
    })()

    property real energyNow: (function() {
        const disp = UPower.displayDevice?.energy;
        if (disp !== undefined && disp > 0) return disp;
        const devList = UPower.devices.values;
        for (let i = 0; i < devList.length; ++i) {
            const dev = devList[i];
            if (dev.isLaptopBattery && dev.energy >= 0) {
                return dev.energy;
            }
        }
        return root.energyCapacity > 0 ? root.percentage * root.energyCapacity : 0;
    })()

    onEnergyNowChanged: {
        if (root.useAccurateTime) {
            root._recomputeAccurateTimes();
        }
    }

    property real energyFullDesign: (energyCapacity > 0 && health >= 1)
        ? (energyCapacity / (health / 100))
        : 0

    onIsLowAndNotChargingChanged: {
        if (!root.available || !isLowAndNotCharging) return;
        Quickshell.execDetached([
            "notify-send", 
            Translation.tr("Low battery"), 
            Translation.tr("Consider plugging in your device"), 
            "-u", "critical",
            "-a", "Shell",
            "--hint=int:transient:1",
        ])

        if (root.soundEnabled) Audio.playSystemSound("dialog-warning");
    }

    onIsCriticalAndNotChargingChanged: {
        if (!root.available || !isCriticalAndNotCharging) return;
        Quickshell.execDetached([
            "notify-send", 
            Translation.tr("Critically low battery"), 
            Translation.tr("Please charge!\nAutomatic suspend triggers at %1%").arg(Config.options.battery.suspend), 
            "-u", "critical",
            "-a", "Shell",
            "--hint=int:transient:1",
        ]);

        if (root.soundEnabled) Audio.playSystemSound("suspend-error");
    }

    onIsSuspendingAndNotChargingChanged: {
        if (root.available && isSuspendingAndNotCharging) {
            Session.suspend();
        }
    }

    onIsFullAndChargingChanged: {
        if (!root.available || !isFullAndCharging) return;
        Quickshell.execDetached([
            "notify-send",
            Translation.tr("Battery full"),
            Translation.tr("Please unplug the charger"),
            "-a", "Shell",
            "--hint=int:transient:1",
        ]);

        if (root.soundEnabled) Audio.playSystemSound("complete");
    }

    onIsPluggedInChanged: {
        if (!root.available || !root.soundEnabled) return;
        if (isPluggedIn) {
            Audio.playSystemSound("power-plug")
        } else {
            Audio.playSystemSound("power-unplug")
        }
    }
}
