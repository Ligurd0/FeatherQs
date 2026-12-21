pragma Singleton

import QtQuick
import qs.modules.common
import qs.services
import Quickshell
import Quickshell.Io
import Quickshell.Hyprland

Singleton {
    id: root
    signal gammaChangeAttempt()

    readonly property real gammaLowerLimit: 25
    readonly property bool isNiri: WM.compositor === "niri"

    property string from: Config.options?.light?.night?.from ?? "19:00"
    property string to: Config.options?.light?.night?.to ?? "06:30"
    property bool automatic: (Config.options?.light?.night?.automatic ?? false) && (Config?.ready ?? true)
    property int colorTemperature: Config.options?.light?.night?.colorTemperature ?? 5000
    property int gamma: 100
    property bool shouldBeOn
    property bool firstEvaluation: true
    property bool temperatureActive: false
    property bool _daemonReady: false
    property bool _stateFetched: false

    property int fromHour: Number(from.split(":")[0])
    property int fromMinute: Number(from.split(":")[1])
    property int toHour: Number(to.split(":")[0])
    property int toMinute: Number(to.split(":")[1])

    property int clockHour: DateTime.clock.hours
    property int clockMinute: DateTime.clock.minutes

    property var manualActive
    property int manualActiveHour
    property int manualActiveMinute

    onClockMinuteChanged: reEvaluate()
    onAutomaticChanged: {
        root.manualActive = undefined;
        root.firstEvaluation = true;
        reEvaluate();
    }
    Connections {
        target: Config
        function onReadyChanged() {
            if (!Config.ready) return;
            root.reEvaluate();
        }
    }

    function inBetween(t, from, to) {
        if (from < to) {
            return (t >= from && t <= to);
        } else {
            return (t >= from || t <= to);
        }
    }

    function reEvaluate() {
        const t = clockHour * 60 + clockMinute;
        const from = fromHour * 60 + fromMinute;
        const to = toHour * 60 + toMinute;
        const manualActive = manualActiveHour * 60 + manualActiveMinute;

        if (root.manualActive !== undefined && (inBetween(from, manualActive, t) || inBetween(to, manualActive, t))) {
            root.manualActive = undefined;
        }
        root.shouldBeOn = inBetween(t, from, to);

        if (!Config.ready || !root._daemonReady || !root._stateFetched) {
            return;
        }
        firstEvaluation = false;
        root.ensureState();
    }

    onShouldBeOnChanged: {
        if (!root.firstEvaluation)
            root.ensureState();
    }

    function ensureState() {
        if (!root.automatic || root.manualActive !== undefined)
            return;
        if (root.shouldBeOn === root.temperatureActive)
            return;
        if (root.shouldBeOn) {
            root.enableTemperature();
        } else {
            root.disableTemperature();
        }
    }

    function startHyprsunset() {
        if (root.isNiri) return;
        Quickshell.execDetached(["bash", "-c", `pidof hyprsunset || hyprsunset`]);
    }

    function load() {
        if (root.isNiri) {
            root._daemonReady = true;
            root._stateFetched = true;
            root.disableTemperature();
            return;
        }
        if (!startupProc.running) startupProc.running = true;
    }

    function enableTemperature() {
        if (root.isNiri) {
            root.startNiriSunset(root.colorTemperature);
        } else {
            Quickshell.execDetached([
                "sh", "-c",
                'if ! pidof hyprsunset >/dev/null; then nohup hyprsunset >/dev/null 2>&1 & sleep 0.25; fi; exec hyprctl hyprsunset temperature "$1"',
                "_", `${root.colorTemperature}`
            ]);
        }
        root.temperatureActive = true;
    }

    function disableTemperature() {
        if (root.isNiri) {
            root.stopNiriSunset();
        } else {
            Quickshell.execDetached(["hyprctl", "hyprsunset", "identity"]);
        }
        root.temperatureActive = false;
    }

    function setGamma(gamma) {
        root.gamma = Math.max(root.gammaLowerLimit, Math.min(100, gamma));
        root.gammaChangeAttempt();

        if (root.isNiri) {
            return;
        }
        Quickshell.execDetached([
            "sh", "-c",
            'if ! pidof hyprsunset >/dev/null; then nohup hyprsunset >/dev/null 2>&1 & sleep 0.25; fi; exec hyprctl hyprsunset gamma "$1"',
            "_", `${root.gamma}`
        ]);
    }

    function syncGammaSilent(newGamma) {
        if (newGamma === undefined || newGamma === null || isNaN(newGamma)) return;
        root.gamma = Math.max(root.gammaLowerLimit, Math.min(100, Math.round(newGamma)));
    }

    function startNiriSunset(temp) {
        const low = temp;
        const high = temp + 50;
        Quickshell.execDetached(["bash", "-c",
            `pkill -x wlsunset; sleep 0.05; wlsunset -T ${high} -t ${low} -S 23:59 -s 00:00 -d 1 & disown`]);
    }

    function stopNiriSunset() {
        Quickshell.execDetached(["bash", "-c", "pkill -x wlsunset"]);
    }

    function fetchState() {
        if (root.isNiri) {
            niriFetchProc.running = true;
        } else {
            fetchProc.running = true;
        }
    }

    Process {
        id: startupProc
        running: false
        command: ["bash", "-c", "if ! pidof hyprsunset >/dev/null; then nohup hyprsunset >/dev/null 2>&1 & fi; for i in $(seq 1 20); do hyprctl hyprsunset gamma >/dev/null 2>&1 && break; sleep 0.05; done"]
        onExited: {
            root._daemonReady = true;
            fetchProc.running = true;
        }
    }

    Process {
        id: fetchProc
        running: false
        // identity mode keeps the old temperature value, so check it first
        command: ["bash", "-c", "id=$(hyprctl hyprsunset identity get 2>/dev/null); [ \"$id\" = true ] && temp=6500 || temp=$(hyprctl hyprsunset temperature 2>/dev/null); gamma=$(hyprctl hyprsunset gamma 2>/dev/null); printf '%s\\n%s\\n' \"$temp\" \"$gamma\""]
        stdout: StdioCollector {
            id: stateCollector
            onStreamFinished: {
                const lines = stateCollector.text.trim().split(/\r?\n/);
                const tempOut = (lines[0] ?? "").trim();
                const gammaOut = (lines[1] ?? "").trim();
                if (tempOut.length === 0 || tempOut.startsWith("Couldn't"))
                    root.temperatureActive = false;
                else
                    root.temperatureActive = (tempOut != "6500");
                const parsedGamma = parseFloat(gammaOut);
                if (!isNaN(parsedGamma) && parsedGamma > 0)
                    root.syncGammaSilent(parsedGamma);
                root._stateFetched = true;
                if (Config.ready) {
                    root.reEvaluate();
                }
            }
        }
    }

    Process {
        id: niriFetchProc
        running: false
        command: ["bash", "-c", "pgrep -x wlsunset"]
        stdout: StdioCollector {
            id: niriStateCollector
            onStreamFinished: {
                root.temperatureActive = niriStateCollector.text.trim().length > 0;
            }
        }
    }

    function toggleTemperature(active = undefined) {
        if (root.manualActive === undefined) {
            root.manualActive = root.temperatureActive;
            root.manualActiveHour = root.clockHour;
            root.manualActiveMinute = root.clockMinute;
        }

        root.manualActive = active !== undefined ? active : !root.manualActive;
        if (root.manualActive) {
            root.enableTemperature();
        } else {
            root.disableTemperature();
        }
    }

    Connections {
        target: Config.options.light.night
        function onColorTemperatureChanged() {
            if (!root.temperatureActive) return;
            if (root.isNiri) {
                root.startNiriSunset(Config.options.light.night.colorTemperature);
            } else {
                Quickshell.execDetached(["hyprctl", "hyprsunset", "temperature", `${Config.options.light.night.colorTemperature}`]);
            }
        }
    }
}
