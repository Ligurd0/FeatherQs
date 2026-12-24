pragma Singleton
pragma ComponentBehavior: Bound

// Took many bits from https://github.com/caelestia-dots/shell (GPLv3)

import Quickshell
import Quickshell.Io
import QtQuick
import qs.services
import qs.services.network

/**
 * Network service with nmcli.
 */
Singleton {
    id: root

    property bool wifi: true
    property bool ethernet: false

    property bool wifiEnabled: false
    property bool wifiScanning: false
    property bool wifiConnecting: connectProc.running
    property WifiAccessPoint wifiConnectTarget
    readonly property list<WifiAccessPoint> wifiNetworks: []
    readonly property WifiAccessPoint active: wifiNetworks.find(n => n.active) ?? null
    readonly property list<var> friendlyWifiNetworks: [...wifiNetworks].sort((a, b) => {
        if (a.active && !b.active)
            return -1;
        if (!a.active && b.active)
            return 1;
        return b.strength - a.strength;
    })
    property string wifiStatus: "disconnected"

    property string networkName: ""
    property int networkStrength
    property string networkInterface: ""
    property string ipAddress: ""
    property string publicIpAddress: ""
    property string gateway: ""
    property string macAddress: ""
    property string materialSymbol: root.ethernet
        ? "lan"
        : (root.wifiEnabled && root.wifiStatus === "connected")
            ? (
                (root.active?.strength || root.networkStrength || 0) > 83 ? "signal_wifi_4_bar" :
                (root.active?.strength || root.networkStrength || 0) > 67 ? "network_wifi" :
                (root.active?.strength || root.networkStrength || 0) > 50 ? "network_wifi_3_bar" :
                (root.active?.strength || root.networkStrength || 0) > 33 ? "network_wifi_2_bar" :
                (root.active?.strength || root.networkStrength || 0) > 17 ? "network_wifi_1_bar" :
                "signal_wifi_0_bar"
            )
            : (root.wifiStatus === "connecting")
                ? "signal_wifi_statusbar_not_connected"
                : (root.wifiStatus === "disconnected")
                    ? "wifi_find"
                    : (root.wifiStatus === "disabled")
                        ? "signal_wifi_off"
                        : "signal_wifi_bad"

    // Control
    function enableWifi(enabled = true): void {
        const cmd = enabled ? "on" : "off";
        enableWifiProc.exec(["nmcli", "radio", "wifi", cmd]);
    }

    function toggleWifi(): void {
        enableWifi(!wifiEnabled);
    }

    function rescanWifi(): void {
        wifiScanning = true;
        rescanProcess.running = true;
    }

    function refreshNetworks(): void {
        if (!getNetworks.running) getNetworks.running = true;
    }

    function connectToWifiNetwork(accessPoint: WifiAccessPoint): void {
        accessPoint.askingPassword = false;
        root.wifiConnectTarget = accessPoint;
        // We use this instead of `nmcli connection up SSID` because this also creates a connection profile
        connectProc.exec(["nmcli", "dev", "wifi", "connect", accessPoint.ssid])

    }

    function disconnectWifiNetwork(): void {
        if (active) disconnectProc.exec(["nmcli", "connection", "down", active.ssid]);
    }

    function openPublicWifiPortal() {
        Quickshell.execDetached(["xdg-open", "https://nmcheck.gnome.org/"]) // From some StackExchange thread, seems to work
    }

    function changePassword(network: WifiAccessPoint, password: string, username = ""): void {
        // TODO: enterprise wifi with username
        network.askingPassword = false;
        changePasswordProc.exec({
            "environment": {
                "PASSWORD": password,
                "SSID": network.ssid
            },
            "command": ["bash", "-c", 'nmcli connection modify "$SSID" wifi-sec.psk "$PASSWORD"']
        })
    }

    Process {
        id: enableWifiProc
    }

    Process {
        id: connectProc
        environment: ({
            LANG: "C",
            LC_ALL: "C"
        })
        stdout: SplitParser {
            onRead: line => {
                // print(line)
                getNetworks.running = true
            }
        }
        stderr: SplitParser {
            onRead: line => {
                // print("err:", line)
                if (line.includes("Secrets were required") && root.wifiConnectTarget) {
                    root.wifiConnectTarget.askingPassword = true
                }
            }
        }
        onExited: (exitCode, exitStatus) => {
            if (root.wifiConnectTarget) {
                root.wifiConnectTarget.askingPassword = (exitCode !== 0)
            }
            root.wifiConnectTarget = null
        }
    }

    Process {
        id: disconnectProc
        stdout: SplitParser {
            onRead: getNetworks.running = true
        }
    }

    Process {
        id: changePasswordProc
        onExited: { // Re-attempt connection after changing password
            connectProc.running = false
            connectProc.running = true
        }
    }

    Process {
        id: rescanProcess
        command: ["nmcli", "dev", "wifi", "list", "--rescan", "yes"]
        stdout: SplitParser {
            onRead: {
                wifiScanning = false;
                getNetworks.running = true;
            }
        }
    }

    // Status update
    property int _publicIpRetries: 0
    property bool _hadConnectivity: false

    Timer {
        id: updateDebounceTimer
        interval: 350
        repeat: false
        onTriggered: root._doUpdate()
    }

    function update() {
        updateDebounceTimer.restart();
    }

    function _doUpdate() {
        if (!statusProc.running) statusProc.running = true;
    }

    function _splitEscapedColons(line) {
        const PLACEHOLDER = "\x01";
        return line.replace(/\\:/g, PLACEHOLDER).split(":").map(part => part.replace(/\x01/g, ":"));
    }

    Connections {
        target: SleepTransition
        function onIsDimmedChanged() {
            if (!(SleepTransition.isDimmed ?? false)) root.update();
        }
    }

    function fetchPublicIp() {
        if (!root.wifi && !root.ethernet) {
            root.publicIpAddress = "";
            publicIpRetryTimer.stop();
            return;
        }
        const xhr = new XMLHttpRequest();
        xhr.timeout = 5000;
        xhr.onreadystatechange = function() {
            if (xhr.readyState !== XMLHttpRequest.DONE) return;
            if (xhr.status === 200) {
                const candidate = (xhr.responseText ?? "").trim();
                if (/^[0-9a-fA-F:.]+$/.test(candidate)) {
                    root.publicIpAddress = candidate;
                    root._publicIpRetries = 0;
                    publicIpRetryTimer.stop();
                    return;
                }
            }
            if (root._publicIpRetries < 3 && (root.wifi || root.ethernet)) {
                const delays = [30000, 60000, 120000];
                publicIpRetryTimer.interval = delays[root._publicIpRetries];
                root._publicIpRetries++;
                publicIpRetryTimer.restart();
            }
        };
        xhr.open("GET", "https://api.ipify.org");
        xhr.send();
    }

    Process {
        id: subscriber
        running: true
        command: ["nmcli", "monitor"]
        stdout: SplitParser {
            onRead: {
                if (!(SleepTransition.isDimmed ?? false)) root.update();
            }
        }
    }

    Process {
        id: statusProc
        running: true
        environment: ({ LANG: "C", LC_ALL: "C" })
        command: ["sh", "-c",
            "printf '===STATUS===\\n';" +
            "status=$(nmcli -t -f DEVICE,TYPE,STATE,CONNECTION d status 2>/dev/null);" +
            "printf '%s\\n' \"$status\";" +
            "printf '===CONN===\\n';" +
            "nmcli -t -f CONNECTIVITY g 2>/dev/null;" +
            "printf '===RADIO===\\n';" +
            "nmcli radio wifi 2>/dev/null;" +
            "dev=$(printf '%s\\n' \"$status\" | awk -F: '$3 == \"connected\" && $2 ~ /^(wifi|ethernet)$/ { print $1; exit }');" +
            "wdev=$(printf '%s\\n' \"$status\" | awk -F: '$3 == \"connected\" && $2 == \"wifi\" { print $1; exit }');" +
            "printf '===DEV===\\n';" +
            "[ -n \"$dev\" ] && nmcli -t -f GENERAL.DEVICE,GENERAL.HWADDR,IP4.ADDRESS,IP4.GATEWAY device show \"$dev\" 2>/dev/null;" +
            "printf '===SIGNAL===\\n';" +
            "[ -n \"$wdev\" ] && nmcli -t -f IN-USE,SIGNAL d w 2>/dev/null | awk -F: '$1 == \"*\" { print $2; exit }'"
        ]
        stdout: StdioCollector {
            onStreamFinished: {
                const sections = { STATUS: [], CONN: [], RADIO: [], DEV: [], SIGNAL: [] };
                let current = "";
                for (const raw of text.split("\n")) {
                    const m = raw.match(/^===([A-Z]+)===$/);
                    if (m) {
                        current = m[1];
                        continue;
                    }
                    if (current && current in sections && raw.length > 0) {
                        sections[current].push(raw);
                    }
                }

                const connectivity = (sections.CONN[0] ?? "").trim();
                let hasEthernet = false;
                let hasWifi = false;
                let wifiStatus = "disconnected";
                let activeName = "";
                for (const line of sections.STATUS) {
                    const parts = root._splitEscapedColons(line);
                    const type = parts[1] ?? "";
                    const state = parts[2] ?? "";
                    const conn = parts[3] ?? "";
                    if (type === "ethernet" && state === "connected") {
                        hasEthernet = true;
                        if (!activeName && conn) activeName = conn;
                    } else if (type === "wifi") {
                        if (state === "disconnected") {
                            wifiStatus = "disconnected";
                        } else if (state === "connected") {
                            hasWifi = true;
                            wifiStatus = "connected";
                            if (conn) activeName = conn;
                            if (connectivity === "limited") {
                                hasWifi = false;
                                wifiStatus = "limited";
                            }
                        } else if (state === "connecting") {
                            wifiStatus = "connecting";
                        } else if (state === "unavailable") {
                            wifiStatus = "disabled";
                        }
                    }
                }

                let networkInterface = "";
                let ipAddress = "";
                let gateway = "";
                let macAddress = "";
                for (const line of sections.DEV) {
                    const separator = line.indexOf(":");
                    if (separator < 0) continue;
                    const key = line.slice(0, separator);
                    const value = line.slice(separator + 1);
                    if (key === "GENERAL.DEVICE") networkInterface = value;
                    else if (key === "GENERAL.HWADDR") macAddress = value;
                    else if (key.startsWith("IP4.ADDRESS") && ipAddress === "") ipAddress = value.split("/")[0];
                    else if (key === "IP4.GATEWAY") gateway = value;
                }

                const prevConnected = root._hadConnectivity;
                const prevIp = root.ipAddress;
                const prevGw = root.gateway;
                const prevIface = root.networkInterface;

                root.wifiEnabled = (sections.RADIO[0] ?? "").trim() === "enabled";
                root.wifiStatus = wifiStatus;
                root.ethernet = hasEthernet;
                root.wifi = hasWifi;
                root.networkName = activeName;
                if (sections.SIGNAL.length > 0) {
                    const sig = parseInt(sections.SIGNAL[0], 10);
                    if (!isNaN(sig)) root.networkStrength = sig;
                } else if (!hasWifi) {
                    root.networkStrength = 0;
                }
                root.networkInterface = networkInterface;
                root.ipAddress = ipAddress;
                root.gateway = gateway;
                root.macAddress = macAddress;

                const connected = hasEthernet || hasWifi;
                root._hadConnectivity = connected;
                if (!connected) {
                    root.publicIpAddress = "";
                    root._publicIpRetries = 0;
                    publicIpRetryTimer.stop();
                } else if (!prevConnected || prevIp !== ipAddress || prevGw !== gateway || prevIface !== networkInterface || root.publicIpAddress === "") {
                    root._publicIpRetries = 0;
                    root.fetchPublicIp();
                }
            }
        }
    }

    Timer {
        id: publicIpRetryTimer
        interval: 30000
        repeat: false
        onTriggered: root.fetchPublicIp()
    }

    Process {
        id: getNetworks
        running: false
        command: ["nmcli", "-g", "ACTIVE,SIGNAL,FREQ,SSID,BSSID,SECURITY", "d", "w"]
        environment: ({
            LANG: "C",
            LC_ALL: "C"
        })
        stdout: StdioCollector {
            onStreamFinished: {
                const PLACEHOLDER = "STRINGWHICHHOPEFULLYWONTBEUSED";
                const rep = new RegExp("\\\\:", "g");
                const rep2 = new RegExp(PLACEHOLDER, "g");

                const allNetworks = text.trim().split("\n").map(n => {
                    const net = n.replace(rep, PLACEHOLDER).split(":");
                    return {
                        active: net[0] === "yes",
                        strength: parseInt(net[1]),
                        frequency: parseInt(net[2]),
                        ssid: net[3],
                        bssid: net[4]?.replace(rep2, ":") ?? "",
                        security: net[5] || ""
                    };
                }).filter(n => n.ssid && n.ssid.length > 0);

                // Group networks by SSID and prioritize connected ones
                const networkMap = new Map();
                for (const network of allNetworks) {
                    const existing = networkMap.get(network.ssid);
                    if (!existing) {
                        networkMap.set(network.ssid, network);
                    } else {
                        // Prioritize active/connected networks
                        if (network.active && !existing.active) {
                            networkMap.set(network.ssid, network);
                        } else if (!network.active && !existing.active) {
                            // If both are inactive, keep the one with better signal
                            if (network.strength > existing.strength) {
                                networkMap.set(network.ssid, network);
                            }
                        }
                        // If existing is active and new is not, keep existing
                    }
                }

                const wifiNetworks = Array.from(networkMap.values());

                const rNetworks = root.wifiNetworks;

                const destroyed = rNetworks.filter(rn => !wifiNetworks.find(n => n.frequency === rn.frequency && n.ssid === rn.ssid && n.bssid === rn.bssid));
                for (const network of destroyed)
                    rNetworks.splice(rNetworks.indexOf(network), 1).forEach(n => n.destroy());

                for (const network of wifiNetworks) {
                    const match = rNetworks.find(n => n.frequency === network.frequency && n.ssid === network.ssid && n.bssid === network.bssid);
                    if (match) {
                        match.lastIpcObject = network;
                    } else {
                        rNetworks.push(apComp.createObject(root, {
                            lastIpcObject: network
                        }));
                    }
                }
            }
        }
    }

    Component {
        id: apComp

        WifiAccessPoint {}
    }
}
