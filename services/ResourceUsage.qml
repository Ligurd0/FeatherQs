pragma Singleton
pragma ComponentBehavior: Bound

import qs
import qs.services
import qs.modules.common
import QtQuick
import Quickshell
import Quickshell.Io

/**
 * Simple polled resource usage service with RAM, Swap, CPU and Disk usage.
 */
Singleton {
    id: root
    property real memoryTotal: 1
    property real memoryFree: 0
    property real memoryUsed: memoryTotal - memoryFree
    property real memoryUsedPercentage: memoryUsed / memoryTotal
    property real swapTotal: 1
    property real swapFree: 0
    property real swapUsed: swapTotal - swapFree
    property real swapUsedPercentage: swapTotal > 0 ? (swapUsed / swapTotal) : 0
    property real cpuUsage: 0
    property var previousCpuStats
    property bool cpuLoaded: false
    property bool memoryLoaded: false
    property bool diskLoaded: false

    property string maxAvailableMemoryString: kbToGbString(ResourceUsage.memoryTotal)
    property string maxAvailableSwapString: kbToGbString(ResourceUsage.swapTotal)
    property string maxAvailableCpuString: "--"

    readonly property int historyLength: Config?.options.resources.historyLength ?? 60
    property list<real> cpuUsageHistory: []
    property list<real> memoryUsageHistory: []
    property list<real> swapUsageHistory: []

    property real cpuTemp: 0

    property int diskTick: 0
    property double _lastDiskRefreshMs: 0
    property int consumers: 0
    property int historyConsumers: 0
    property int tempConsumers: 0
    property int networkConsumers: 0
    property int _prevNetworkConsumers: 0
    property bool _thermalProbeDone: false
    readonly property bool _needsTemp: (Config.options?.bar?.resources?.alwaysShowCpuTemp ?? false) || root.tempConsumers > 0
    property real netDownloadSpeed: 0
    property real netUploadSpeed: 0
    property real netDownloadedBytes: 0
    property real netUploadedBytes: 0
    property real _prevRxBytes: -1
    property real _prevTxBytes: -1
    property double _prevNetSampleTime: 0

    readonly property bool _sleeping: (SleepTransition.isDimmed ?? false) || (SleepTransition.awaitingResume ?? false)

    function refreshDiskIfNeeded() {
        const now = Date.now()
        if (now - root._lastDiskRefreshMs < 15000 && root._lastDiskRefreshMs > 0) return
        if (!diskProc.running) {
            root._lastDiskRefreshMs = now
            diskProc.running = true
        }
    }

    function refreshTempNow() {
        if (root.thermalPath.length > 0) {
            fileTemp.reload()
        } else if (!root._thermalProbeDone && !findThermalPathProc.running) {
            findThermalPathProc.running = true
        } else if (root._thermalProbeDone && !tempProcFallback.running) {
            tempProcFallback.running = true
        }
    }

    on_NeedsTempChanged: {
        if (root._needsTemp && !root._sleeping) {
            root.refreshTempNow()
        }
    }

    onHistoryConsumersChanged: {
        if (root.historyConsumers > 0) {
            if (root.memoryUsageHistory.length === 0) root.memoryUsageHistory = [root.memoryUsedPercentage]
            if (root.swapUsageHistory.length === 0) root.swapUsageHistory = [root.swapUsedPercentage]
            if (root.cpuUsageHistory.length === 0) root.cpuUsageHistory = [root.cpuUsage]
            if (root.diskUsageHistory.length === 0) root.diskUsageHistory = [root.diskUsedPercentage]
        }
    }

    onNetworkConsumersChanged: {
        const prev = root._prevNetworkConsumers
        root._prevNetworkConsumers = networkConsumers
        if (networkConsumers <= 0) {
            netQuickSampleTimer.stop()
            _prevNetSampleTime = 0
            _prevRxBytes = -1
            _prevTxBytes = -1
            netDownloadSpeed = 0
            netUploadSpeed = 0
        } else if (prev <= 0 && !root._sleeping) {
            fileNetDev.reload()
            netQuickSampleTimer.restart()
        }
    }

    Component.onCompleted: {
        root.refreshDiskIfNeeded()
        fileCpuMaxFreq.reload()
        if (root._needsTemp && !root._sleeping) {
            root.refreshTempNow()
        }
    }
    property real diskTotal: 1
    property real diskUsed: 0
    property real diskFree: 0
    property real diskUsedPercentage: diskTotal > 0 ? diskUsed / diskTotal : 0
    property list<real> diskUsageHistory: []
    property string maxAvailableDiskString: kbToGbString(diskTotal)

    property string thermalPath: ""

    Process {
        id: findThermalPathProc
        running: false
        command: ["sh", "-c", "for h in /sys/class/hwmon/hwmon*; do [ -d \"$h\" ] || continue; for l in \"$h\"/temp*_label; do [ -f \"$l\" ] || continue; if grep -qE 'Package id 0|Tctl|Tdie' \"$l\" 2>/dev/null; then inp=\"${l%_label}_input\"; [ -f \"$inp\" ] && echo \"$inp\" && exit 0; fi; done; done; for z in /sys/class/thermal/thermal_zone*; do [ -d \"$z\" ] || continue; type=$(cat \"$z/type\" 2>/dev/null); case \"$type\" in x86_pkg_temp|cpu*|TCPU) [ -f \"$z/temp\" ] && echo \"$z/temp\" && exit 0;; esac; done; for t in /sys/class/hwmon/hwmon*/temp1_input /sys/class/thermal/thermal_zone0/temp; do [ -f \"$t\" ] && echo \"$t\" && exit 0; done"]
        stdout: StdioCollector {
            onStreamFinished: {
                const foundPath = text.trim();
                if (foundPath.length > 0) {
                    root.thermalPath = foundPath;
                    fileTemp.reload();
                }
            }
        }
        onExited: {
            root._thermalProbeDone = true;
            if (root.thermalPath.length === 0 && root._needsTemp && !tempProcFallback.running) {
                tempProcFallback.running = true;
            }
        }
    }

    FileView {
        id: fileTemp
        path: root.thermalPath
        printErrors: false
        onLoaded: {
            const raw = parseFloat(fileTemp.text().trim());
            if (!isNaN(raw) && raw > 0) {
                root.cpuTemp = raw > 200 ? Math.round(raw / 100) / 10 : raw;
            }
        }
    }

    Process {
        id: tempProcFallback
        command: ["bash", "-c", "sensors 2>/dev/null | grep -E 'Package id 0|Tctl|Tdie' | grep -oP '\\+\\K[0-9.]+(?=°C)' | head -1"]
        stdout: StdioCollector {
            onStreamFinished: {
                const parsed = parseFloat(text.trim());
                if (!isNaN(parsed) && parsed > 0) {
                    root.cpuTemp = parsed;
                }
            }
        }
    }

    Process {
        id: diskProc
        command: ["df", "-k", "/"]
        stdout: StdioCollector {
            onStreamFinished: {
                const lines = text.trim().split("\n");
                if (lines.length >= 2) {
                    const parts = lines[1].trim().split(/\s+/).map(Number);
                    if (parts.length >= 4) {
                        root.diskTotal = parts[1];
                        root.diskUsed  = parts[2];
                        root.diskFree  = parts[3];
                        root.diskLoaded = true;
                    }
                }
            }
        }
    }

    function kbToGbString(kb) {
        return (kb / (1024 * 1024)).toFixed(1) + " GB"
    }

    function formatBytes(bytes, suffix) {
        const units = ["B", "KB", "MB", "GB", "TB"]
        let value = Math.max(0, Number(bytes) || 0)
        let unitIndex = 0
        while (value >= 1024 && unitIndex < units.length - 1) {
            value /= 1024
            unitIndex++
        }
        const precision = unitIndex > 0 && value < 100 ? 1 : 0
        return `${value.toFixed(precision)} ${units[unitIndex]}${suffix}`
    }

    function formatNetRate(rate, compact) {
        const units = compact ? ["B", "K", "M", "G"] : ["B/s", "KB/s", "MB/s", "GB/s"]
        let value = Math.max(0, Number(rate) || 0)
        let unitIndex = 0
        while (value >= 1024 && unitIndex < units.length - 1) {
            value /= 1024
            unitIndex++
        }
        const precision = unitIndex > 0 && value < 100 ? 1 : 0
        return `${value.toFixed(precision)}${compact ? "" : " "}${units[unitIndex]}`
    }

    function _updateNetRate(contents) {
        let rxBytes = 0
        let txBytes = 0
        for (const line of contents.split("\n")) {
            const sep = line.indexOf(":")
            if (sep < 0) continue
            const iface = line.slice(0, sep).trim()
            if (!iface || iface === "lo") continue
            const fields = line.slice(sep + 1).trim().split(/\s+/)
            if (fields.length < 9) continue
            const rx = Number(fields[0])
            const tx = Number(fields[8])
            if (!Number.isFinite(rx) || !Number.isFinite(tx)) continue
            rxBytes += rx
            txBytes += tx
        }
        const now = Date.now()
        if (_prevNetSampleTime > 0 && now > _prevNetSampleTime) {
            const elapsed = now - _prevNetSampleTime
            const rxDelta = (_prevRxBytes >= 0 && rxBytes >= _prevRxBytes) ? (rxBytes - _prevRxBytes) : 0
            const txDelta = (_prevTxBytes >= 0 && txBytes >= _prevTxBytes) ? (txBytes - _prevTxBytes) : 0
            netDownloadSpeed = rxDelta * 1000 / elapsed
            netUploadSpeed = txDelta * 1000 / elapsed
            netDownloadedBytes += rxDelta
            netUploadedBytes += txDelta
        }
        _prevRxBytes = rxBytes
        _prevTxBytes = txBytes
        _prevNetSampleTime = now
    }

    function _pushHistory(list, value) {
        const limit = root.historyLength
        if (limit <= 0) return []
        return list.length >= limit
            ? [...list.slice(list.length - limit + 1), value]
            : [...list, value]
    }
    function updateMemoryUsageHistory() {
        memoryUsageHistory = root._pushHistory(memoryUsageHistory, memoryUsedPercentage)
    }
    function updateSwapUsageHistory() {
        swapUsageHistory = root._pushHistory(swapUsageHistory, swapUsedPercentage)
    }
    function updateCpuUsageHistory() {
        cpuUsageHistory = root._pushHistory(cpuUsageHistory, cpuUsage)
    }
    function updateDiskUsageHistory() {
        diskUsageHistory = root._pushHistory(diskUsageHistory, diskUsedPercentage)
    }
    function updateHistories() {
        if (root.historyConsumers <= 0) return
        updateMemoryUsageHistory()
        updateSwapUsageHistory()
        updateCpuUsageHistory()
        updateDiskUsageHistory()
    }

    Timer {
        id: resourceTimer
        interval: 1
        running: root.consumers > 0 && !root._sleeping
        repeat: true
        onTriggered: {
            fileMeminfo.reload()
            fileStat.reload()

            if (root._needsTemp) {
                root.refreshTempNow()
            }

            if (root.diskTick === 0 || (root.diskTick % 20 === 0 && ((Config.options?.bar?.resources?.alwaysShowDisk ?? false) || !Battery.available))) {
                root.refreshDiskIfNeeded()
            }
            root.diskTick++

            const textMeminfo = fileMeminfo.text()
            const memTotalMatch = textMeminfo.match(/MemTotal: *(\d+)/)
            if (memTotalMatch) {
                memoryTotal = Number(memTotalMatch[1])
                root.memoryLoaded = true
            }
            memoryFree  = Number(textMeminfo.match(/MemAvailable: *(\d+)/)?.[1] ?? 0)
            swapTotal   = Number(textMeminfo.match(/SwapTotal: *(\d+)/)?.[1] ?? 1)
            swapFree    = Number(textMeminfo.match(/SwapFree: *(\d+)/)?.[1] ?? 0)

            const textStat = fileStat.text()
            const cpuLine  = textStat.match(/^cpu\s+(\d+)\s+(\d+)\s+(\d+)\s+(\d+)\s+(\d+)\s+(\d+)\s+(\d+)/)
            if (cpuLine) {
                const stats = cpuLine.slice(1).map(Number)
                const total = stats.reduce((a, b) => a + b, 0)
                const idle  = stats[3]
                if (previousCpuStats) {
                    const totalDiff = total - previousCpuStats.total
                    const idleDiff  = idle  - previousCpuStats.idle
                    cpuUsage = totalDiff > 0 ? (1 - idleDiff / totalDiff) : 0
                    root.cpuLoaded = true
                }
                previousCpuStats = { total, idle }
            }

            root.updateHistories()
            interval = root.cpuLoaded ? (Config.options?.resources?.updateInterval ?? 3000) : 250
        }
    }

    FileView { id: fileMeminfo; path: "/proc/meminfo" }
    FileView { id: fileStat;    path: "/proc/stat" }
    FileView {
        id: fileNetDev
        path: "/proc/net/dev"
        printErrors: false
        onLoaded: root._updateNetRate(text())
    }

    Timer {
        id: netQuickSampleTimer
        interval: 300
        repeat: false
        onTriggered: {
            if (root.networkConsumers > 0 && !root._sleeping) fileNetDev.reload()
        }
    }

    Timer {
        id: netTimer
        interval: 1000
        repeat: true
        running: root.networkConsumers > 0 && !root._sleeping
        triggeredOnStart: true
        onTriggered: fileNetDev.reload()
    }

    FileView {
        id: fileCpuMaxFreq
        path: "/sys/devices/system/cpu/cpu0/cpufreq/cpuinfo_max_freq"
        printErrors: false
        onLoaded: {
            const khz = parseFloat(text().trim())
            if (!isNaN(khz) && khz > 0) {
                root.maxAvailableCpuString = (khz / 1000000).toFixed(0) + " GHz"
            } else {
                findCpuMaxFreqProc.running = true
            }
        }
        onLoadFailed: {
            findCpuMaxFreqProc.running = true
        }
    }

    Process {
        id: findCpuMaxFreqProc
        environment: ({ LANG: "C", LC_ALL: "C" })
        command: ["bash", "-c", "lscpu | grep 'CPU max MHz' | awk '{print $4}'"]
        running: false
        stdout: StdioCollector {
            id: outputCollector
            onStreamFinished: {
                root.maxAvailableCpuString = (parseFloat(outputCollector.text) / 1000).toFixed(0) + " GHz"
            }
        }
    }
}
