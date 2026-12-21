pragma Singleton

import qs.modules.common
import qs.modules.common.functions
import QtQuick
import Quickshell
import Quickshell.Io

Singleton {
    id: root

    // Raw list loaded from JSON: [{name, tags, categories}]
    // Loaded the first time a search needs it and released after a while,
    // so the 1.7 MB JSON does not stay parsed in memory for the whole session.
    property var allSymbols: []
    readonly property int idleReleaseMs: 120000

    function ensureLoaded() {
        releaseTimer.restart();
        if (root.allSymbols.length > 0) return;
        symbolsFile.blockLoading = true;
        symbolsFile.path = `${Directories.assetsPath}/material_symbols_rounded.json`;
        try {
            const raw = JSON.parse(symbolsFile.text());
            for (let i = 0; i < raw.length; i++) {
                const sym = raw[i];
                sym.nameLower = sym.name.toLowerCase();
                sym.tagsLower = sym.tags.map(t => t.toLowerCase());
                sym.formatted = sym.name + "\t" + sym.tags.join(", ");
            }
            root.allSymbols = raw;
        } catch (e) {
            console.warn("MaterialSymbolsSearch: failed to parse JSON –", e);
            root.allSymbols = [];
        }
        symbolsFile.path = "";
    }

    Timer {
        id: releaseTimer
        interval: root.idleReleaseMs
        onTriggered: root.allSymbols = []
    }

    FileView {
        id: symbolsFile
        path: ""
        watchChanges: false
    }

    // ── Fuzzy search ──────────────────────────────────────────────────────
    // Returns a list of plain strings formatted as:
    //   "<name>\t<tag1>, <tag2>, ..."
    function fuzzyQuery(query, limit = 0) {
        root.ensureLoaded();
        if (!query || query.length === 0)
            return root.allSymbols.slice(0, limit > 0 ? limit : 30).map(sym => sym.formatted);

        const q = query.toLowerCase();
        const scored = [];

        for (let idx = 0; idx < root.allSymbols.length; idx++) {
            const sym = root.allSymbols[idx];
            const nameLower = sym.nameLower;

            // Exact name match → highest priority
            if (nameLower === q) {
                scored.push({ score: 100, sym });
                continue;
            }
            // Name starts-with
            if (nameLower.startsWith(q)) {
                scored.push({ score: 80, sym });
                continue;
            }
            // Name contains
            if (nameLower.includes(q)) {
                scored.push({ score: 60, sym });
                continue;
            }
            // Any tag exact / starts-with / contains
            let tagScore = 0;
            const tagsLower = sym.tagsLower;
            for (let t = 0; t < tagsLower.length; t++) {
                const tl = tagsLower[t];
                if (tl === q)           { tagScore = Math.max(tagScore, 50); break; }
                if (tl.startsWith(q))   { tagScore = Math.max(tagScore, 35); }
                else if (tl.includes(q)){ tagScore = Math.max(tagScore, 20); }
            }
            // Fuzzy character match on name as fallback
            if (tagScore === 0) {
                let qi = 0;
                for (let i = 0; i < nameLower.length && qi < q.length; i++) {
                    if (nameLower[i] === q[qi]) qi++;
                }
                if (qi === q.length) tagScore = Math.max(tagScore, 10);
            }

            if (tagScore > 0)
                scored.push({ score: tagScore, sym });
        }

        scored.sort((a, b) => b.score - a.score);
        const maxCount = limit > 0 ? limit : (q.length <= 2 ? 40 : 80);
        return scored.slice(0, maxCount).map(s => s.sym.formatted);
    }
}
