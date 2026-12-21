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

    property real energyRate: root.liveEnergyRate >= 0 ? root.liveEnergyRate : UPower.displayDevice.changeRate
    property real timeToEmpty: UPower.displayDevice.timeToEmpty
    property real timeToFull: UPower.displayDevice.timeToFull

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
            root.refreshPowerNow();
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
                root.liveEnergyRate = Math.abs(v) / 1000000.0;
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
                    root.liveEnergyRate = (root._liveCurrentUa * root._liveVoltageUv) / 1e12;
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
