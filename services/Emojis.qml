pragma Singleton
pragma ComponentBehavior: Bound

import qs.modules.common
import qs.modules.common.functions
import QtQuick
import Quickshell
import Quickshell.Io

/**
 * Emojis.
 */
Singleton {
    id: root
    property string emojiScriptPath: `${Directories.config}/hypr/hyprland/scripts/fuzzel-emoji.sh`
	property string lineBeforeData: "### DATA ###"
    property bool sloppySearch: Config.options?.search.sloppy ?? false
    property real scoreThreshold: 0.2
    property list<var> list
    readonly property var _prepCache: ({ source: null, entries: [] })

    function _getPreparedEntries() {
        if (root._prepCache.source !== root.list) {
            root._prepCache.entries = root.list.map(a => ({
                name: Fuzzy.prepare(`${a}`),
                entry: a
            }));
            root._prepCache.source = root.list;
        }
        return root._prepCache.entries;
    }

    function fuzzyQuery(search: string, limit = 80): var {
        const effectiveLimit = limit > 0 ? limit : 80;
        if (!search || search.trim() === "") {
            return limit > 0 ? root.list.slice(0, effectiveLimit) : root.list;
        }
        if (root.sloppySearch) {
            const searchLower = search.toLowerCase();
            const results = root.list.slice(0, 100).map(str => ({
                entry: str,
                score: Levendist.computeTextMatchScore(str.toLowerCase(), searchLower)
            })).filter(item => item.score > root.scoreThreshold)
                .sort((a, b) => b.score - a.score)
            return results.slice(0, effectiveLimit).map(item => item.entry)
        }

        return Fuzzy.go(search, root._getPreparedEntries(), {
            limit: effectiveLimit,
            key: "name"
        }).map(r => {
            return r.obj.entry
        });
    }

    function load() {
        emojiFileView.reload()
    }

    function updateEmojis(fileContent) {
        const lines = fileContent.split("\n")
        const dataIndex = lines.indexOf(root.lineBeforeData)
        if (dataIndex === -1) {
            console.warn("No data section found in emoji script file.")
            return
        }
        const emojis = lines.slice(dataIndex + 1).filter(line => line.trim() !== "")
        root.list = emojis.map(line => line.trim())
    }

    FileView { 
        id: emojiFileView
        path: Qt.resolvedUrl(root.emojiScriptPath)
        onLoadedChanged: {
            const fileContent = emojiFileView.text()
            root.updateEmojis(fileContent)
        }
    }
}
