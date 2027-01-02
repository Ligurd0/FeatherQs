pragma ComponentBehavior: Bound
import QtQml
import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Hyprland
import qs.services
import qs.modules.common
import qs.modules.common.functions
import "../"

NestableObject {
    id: root

    property var monitors: HyprlandConfig.cachedMonitors.length > 0
        ? HyprlandConfig.cachedMonitors
        : root._mapHyprMonitors(HyprlandData.monitors, [])
    property var _pendingChanges: ({})
    property bool _needsCapsRefresh: false
    property bool _needsDumpRefresh: false
    readonly property bool capsChecked: HyprlandConfig.cachedMonitorsCapsChecked

    readonly property string configuratorScriptPath: Quickshell.shellPath("scripts/hyprland/monitor_configurator.py")
    readonly property string capsScriptPath: Quickshell.shellPath("scripts/hyprland/monitor_caps.py")
    readonly property string monitorsLuaPath: FileUtils.trimFileProtocol(`${Directories.config}/hypr/monitors.lua`)

    function _mapHyprMonitors(rawList, prevList) {
        const list = Array.isArray(rawList) ? rawList : []
        const prevByName = {}
        if (Array.isArray(prevList)) {
            for (const mon of prevList) {
                if (mon && mon.name) prevByName[mon.name] = mon
            }
        }
        return list.map(m => {
            const prev = prevByName[m.name] ?? null
            return {
                name:            m.name,
                description:     m.description,
                width:           m.width,
                height:          m.height,
                refreshRate:     m.refreshRate,
                x:               m.x,
                y:               m.y,
                scale:           m.scale,
                transform:       m.transform ?? 0,
                disabled:        m.disabled,
                availableModes:  m.availableModes,
                currentMode:     `${m.width}x${m.height}@${(m.refreshRate ?? 60).toFixed(2)}Hz`,
                cm:              m.colorManagementPreset ?? "auto",
                sdrBrightness:   m.sdrBrightness ?? 1.0,
                sdrSaturation:   m.sdrSaturation ?? 1.0,
                sdrMinLuminance: m.sdrMinLuminance ?? 0,
                sdrMaxLuminance: m.sdrMaxLuminance ?? 0,
                vrr:             m.vrr ?? false,
                bitdepth:        prev ? prev.bitdepth : null,
                minLuminance:    prev ? prev.minLuminance : null,
                maxLuminance:    prev ? prev.maxLuminance : null,
                maxAvgLuminance: prev ? prev.maxAvgLuminance : null,

                hdrSupported: prev ? prev.hdrSupported : null,
                maxBpc:       prev ? prev.maxBpc : null,
            }
        })
    }

    Component.onCompleted: {
        if (HyprlandConfig.cachedMonitors.length === 0 && root.monitors.length > 0) {
            const seeded = root.monitors.slice()
            root.monitors = seeded
            HyprlandConfig.cachedMonitors = seeded
        }
        if (root.monitors.length === 0) {
            fetchProc.running = true
        } else {
            initialFetchTimer.restart()
        }
    }

    Timer {
        id: initialFetchTimer
        interval: 290
        repeat: false
        onTriggered: {
            const age = Date.now() - HyprlandConfig.cachedMonitorsUpdatedMs
            if (!HyprlandConfig.cachedMonitorsDumped || age > 15000 || root._needsCapsRefresh || root._needsDumpRefresh) {
                fetchProc.running = true
            }
        }
    }

    Connections {
        target: Hyprland
        enabled: WM.compositor === "hyprland"
        function onRawEvent(event) {
            if (["monitoradded", "monitoraddedv2", "monitorremoved"].includes(event.name)) {
                root._needsCapsRefresh = true
                root._needsDumpRefresh = true
                HyprlandConfig.cachedMonitorsUpdatedMs = 0
                refreshTimer.restart()
            } else if (["monitorlayout", "configreloaded"].includes(event.name)) {
                root._needsDumpRefresh = true
                HyprlandConfig.cachedMonitorsUpdatedMs = 0
                refreshTimer.restart()
            }
        }
    }

    Timer {
        id: refreshTimer
        interval: 300
        repeat: false
        onTriggered: fetchProc.running = true
    }

    function updateMonitor(index, changes) {
        let m = root.monitors.slice()
        m[index] = Object.assign({}, m[index], changes)
        root.monitors = m
        HyprlandConfig.cachedMonitors = m

        let pending = Object.assign({}, root._pendingChanges)
        pending[index] = Object.assign({}, pending[index] || {}, changes)
        root._pendingChanges = pending
    }

    function _mergeByName(patchByName) {
        const merged = root.monitors.map(mon => {
            const patch = patchByName[mon.name]
            return patch ? Object.assign({}, mon, patch) : mon
        })
        if (JSON.stringify(merged) !== JSON.stringify(root.monitors)) {
            root.monitors = merged
            HyprlandConfig.cachedMonitors = merged
        }
    }

    function _modeToLua(m) {
        const parts = m.currentMode.match(/(\d+)x(\d+)@([\d.]+)Hz/)
        return parts ? `${parts[1]}x${parts[2]}@${parseFloat(parts[3])}` : m.currentMode
    }

    function _fieldsToWrite(m, changedKeys) {
        const setPairs = {}
        const resetKeys = []

        if (changedKeys.has("disabled")) {
            if (m.disabled) setPairs["disabled"] = "1"
            else resetKeys.push("disabled")
        }
        if (changedKeys.has("x") || changedKeys.has("y")) {
            setPairs["position"] = `${m.x}x${m.y}`
        }
        if (changedKeys.has("currentMode") || changedKeys.has("width") || changedKeys.has("height") || changedKeys.has("refreshRate")) {
            setPairs["mode"] = root._modeToLua(m)
        }
        if (changedKeys.has("scale")) setPairs["scale"] = m.scale
        if (changedKeys.has("transform")) {
            if (m.transform && m.transform !== 0) setPairs["transform"] = m.transform
            else resetKeys.push("transform")
        }
        if (changedKeys.has("bitdepth")) {
            if (m.bitdepth) setPairs["bitdepth"] = m.bitdepth
            else resetKeys.push("bitdepth")
        }
        if (changedKeys.has("cm")) {
            if (m.cm && m.cm !== "auto") setPairs["cm"] = m.cm
            else resetKeys.push("cm")
        }
        if (changedKeys.has("sdrBrightness")) setPairs["sdrbrightness"] = m.sdrBrightness
        if (changedKeys.has("sdrSaturation")) setPairs["sdrsaturation"] = m.sdrSaturation
        if (changedKeys.has("minLuminance")) setPairs["min_luminance"] = m.minLuminance
        if (changedKeys.has("maxLuminance")) setPairs["max_luminance"] = m.maxLuminance
        if (changedKeys.has("maxAvgLuminance")) setPairs["max_avg_luminance"] = m.maxAvgLuminance
        if (changedKeys.has("sdrMinLuminance")) setPairs["sdr_min_luminance"] = m.sdrMinLuminance
        if (changedKeys.has("sdrMaxLuminance")) setPairs["sdr_max_luminance"] = m.sdrMaxLuminance
        if (changedKeys.has("vrr")) setPairs["vrr"] = m.vrr ? "1" : "0"

        return { setPairs, resetKeys }
    }

    function save(index) {
        const m = root.monitors[index]
        if (!m || !m.name) return

        const changed = root._pendingChanges[index]
        if (!changed) return
        const changedKeys = new Set(Object.keys(changed))
        const { setPairs, resetKeys } = root._fieldsToWrite(m, changedKeys)

        if (Object.keys(setPairs).length === 0 && resetKeys.length === 0) return

        root._needsDumpRefresh = true
        HyprlandConfig.cachedMonitorsUpdatedMs = 0

        let args = ["python3", root.configuratorScriptPath, "--file", root.monitorsLuaPath, "--output", m.name]
        for (const key in setPairs) args.push("--set", key, String(setPairs[key]))
        for (const key of resetKeys) args.push("--reset", key)

        saveProc.command = args
        saveProc.running = true

        let pending = Object.assign({}, root._pendingChanges)
        delete pending[index]
        root._pendingChanges = pending
    }

    function applyMonitor(m) {
        if (!m.name) return

        const base = `${m.name},${m.currentMode},${m.x}x${m.y},${m.scale}`
        applyProc.command = ["hyprctl", "keyword", "monitor",
            m.disabled
                ? `${m.name},disable`
                : (m.transform && m.transform !== 0)
                    ? `${base},transform,${m.transform}`
                    : base]
        applyProc.running = true
    }

    function applyAndSave(index) {
        root.applyMonitor(root.monitors[index])
        root.save(index)
    }

    function saveHdr(index) {
        root.save(index)
    }

    function logicalWidth(m) {
        return (m.transform === 1 || m.transform === 3) ? m.height : m.width
    }

    function logicalHeight(m) {
        return (m.transform === 1 || m.transform === 3) ? m.width : m.height
    }

    Process {
        id: fetchProc
        command: ["hyprctl", "monitors", "all", "-j"]
        stdout: StdioCollector {
            onStreamFinished: {
                try {
                    const prevList = root.monitors.length > 0 ? root.monitors : HyprlandConfig.cachedMonitors
                    const next = root._mapHyprMonitors(JSON.parse(text), prevList)
                    HyprlandConfig.cachedMonitorsUpdatedMs = Date.now()
                    if (JSON.stringify(next) !== JSON.stringify(root.monitors)) {
                        root.monitors = next
                        HyprlandConfig.cachedMonitors = next
                    }
                    if (next.length > 0) {
                        if (root._needsCapsRefresh || next.some(mon => mon.hdrSupported === null)) {
                            root._needsCapsRefresh = false
                            capsProc.command = ["python3", root.capsScriptPath].concat(next.map(mon => mon.name))
                            capsProc.running = true
                        }
                        if (!HyprlandConfig.cachedMonitorsDumped || root._needsDumpRefresh) {
                            root._needsDumpRefresh = false
                            dumpProc.command = ["python3", root.configuratorScriptPath, "--file", root.monitorsLuaPath, "--dump-all"]
                            dumpProc.running = true
                        }
                    }
                } catch(e) {
                    console.log("[MonitorConfig] Error parseando JSON:", e)
                }
            }
        }
    }

    Process {
        id: capsProc
        stdout: StdioCollector {
            onStreamFinished: {
                try {
                    const caps = JSON.parse(text)
                    let patch = {}
                    for (const name in caps) {
                        patch[name] = { hdrSupported: caps[name].hdr, maxBpc: caps[name].maxBpc }
                    }
                    root._mergeByName(patch)
                } catch(e) {
                    console.log("[MonitorConfig] Error parsing caps JSON:", e)
                } finally {
                    HyprlandConfig.cachedMonitorsCapsChecked = true
                }
            }
        }
    }

    Process {
        id: dumpProc
        stdout: StdioCollector {
            onStreamFinished: {
                try {
                    const dump = JSON.parse(text)
                    let patch = {}
                    for (const name in dump) {
                        const d = dump[name]
                        patch[name] = {
                            bitdepth:        d.bitdepth ?? null,
                            minLuminance:    d.min_luminance ?? null,
                            maxLuminance:    d.max_luminance ?? null,
                            maxAvgLuminance: d.max_avg_luminance ?? null,
                        }
                    }
                    root._mergeByName(patch)
                    HyprlandConfig.cachedMonitorsDumped = true
                } catch(e) {
                    console.log("[MonitorConfig] Error parsing monitors.lua dump JSON:", e)
                }
            }
        }
    }

    Process { id: applyProc }

    Process {
        id: saveProc
        onRunningChanged: if (!running) reloadProc.running = true
    }

    Process {
        id: reloadProc
        command: ["hyprctl", "reload"]
    }
}
