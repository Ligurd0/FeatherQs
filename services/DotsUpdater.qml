pragma Singleton

import qs
import QtQuick
import Quickshell

Singleton {
    id: root

    function runSystemUpdate() {
        Quickshell.execDetached([
            "kitty", "--hold",
            "fish", "-i", "-l", "-c",
            "if type -q yay; yay -Syu --combinedupgrade=false; else if type -q paru; paru -Syu; else; sudo pacman -Syu; end"
        ])
        Qt.callLater(() => GlobalStates.settingsOpen = false)
    }

    function runUpdateDots() {
        const updateScript = `
            set -e
            DIR="$HOME/.config/quickshell"
            CONFIG_NAME="\${qsConfig:-FeatherQs}"

            rm -rf "$DIR/\${CONFIG_NAME}-tmp"
            git clone https://github.com/Ligurd0/FeatherQs.git "$DIR/\${CONFIG_NAME}-tmp"

            rm -rf "$DIR/\${CONFIG_NAME}-old"
            [ -d "$DIR/$CONFIG_NAME" ] && mv "$DIR/$CONFIG_NAME" "$DIR/\${CONFIG_NAME}-old"
            mv "$DIR/\${CONFIG_NAME}-tmp" "$DIR/$CONFIG_NAME"

            killall qs 2>/dev/null || true
            sleep 0.5
            setsid qs -c "$CONFIG_NAME" >/tmp/qs.log 2>&1 < /dev/null &
            disown

            rm -rf "$DIR/\${CONFIG_NAME}-old"
        `

        Quickshell.execDetached(["kitty", "--hold", "bash", "-c", updateScript])
        Qt.callLater(() => GlobalStates.settingsOpen = false)
    }
}
