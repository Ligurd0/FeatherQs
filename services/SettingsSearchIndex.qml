pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Io
import qs.services
import qs.modules.common.functions

Singleton {
    id: root

    property var entriesByPage: ({})
    property int revision: 0
    readonly property var _cache: ({ dirty: true, flat: null })

    onEntriesByPageChanged: {
        root._cache.dirty = true;
        root.revision++;
    }

    Connections {
        target: Translation
        function onTranslationsChanged() {
            root._cache.dirty = true;
            root.revision++;
        }
        function onGeneratedTranslationsChanged() {
            root._cache.dirty = true;
            root.revision++;
        }
    }

    readonly property var labelledTypes: [
        "ConfigSwitch", "ConfigSpinBox", "ConfigTextArea", "ConfigSelectionArray",
        "ConfigComboBox", "ConfigSlider", "ConfigSelectionShapeArray", "ConfigRow",
        "ColorSelectionArray", "ContentSubsection", "OcrLanguageConstructor"
    ]

    function parsePage(source) {
        const typeOpen = /^\s*([A-Z][\w.]*)\s*\{/;
        const labelProp = /^\s*(title|text):\s*Translation\.tr\(\s*(?:"((?:[^"\\]|\\.)*)"|'((?:[^'\\]|\\.)*)')\s*\)/;
        const entries = [];
        const stack = [];
        let section = "";
        let subsection = "";
        for (const line of source.split("\n")) {
            const prop = line.match(labelProp);
            const type = stack.length > 0 ? stack[stack.length - 1] : null;
            if (prop && type) {
                const label = (prop[2] ?? prop[3]).replace(/\\(["'])/g, "$1");
                if (type === "ContentSection" && prop[1] === "title") {
                    section = label;
                    subsection = "";
                    entries.push({ kind: "section", section: label, subsection: "", label: label });
                } else if (root.labelledTypes.includes(type)) {
                    entries.push({ kind: "option", section: section, subsection: type === "ContentSubsection" ? "" : subsection, label: label });
                    if (type === "ContentSubsection") subsection = label;
                }
            }
            const opens = (line.match(/\{/g) || []).length;
            const closes = (line.match(/\}/g) || []).length;
            for (let i = 0; i < closes; i++) stack.pop();
            const typeMatch = line.match(typeOpen);
            for (let i = 0; i < opens; i++) stack.push(i === 0 && typeMatch ? typeMatch[1] : null);
        }
        return entries;
    }

    function indexPage(pageId, source) {
        const next = Object.assign({}, root.entriesByPage);
        next[pageId] = root.parsePage(source);
        root.entriesByPage = next;
    }

    function _ensureIndex() {
        if (!root._cache.dirty && root._cache.flat) return;
        const pages = [];
        const options = [];
        for (const page of SettingsPages.pages) {
            const pageNameLower = page.name.toLowerCase();
            pages.push({
                pageId: page.id,
                pageName: page.name,
                pageNameLower: pageNameLower,
                icon: page.icon
            });
            for (const entry of (root.entriesByPage[page.id] ?? [])) {
                const label = Translation.tr(entry.label);
                const section = Translation.tr(entry.section);
                const subsection = Translation.tr(entry.subsection ?? "");
                options.push({
                    pageId: page.id,
                    pageName: page.name,
                    icon: page.icon,
                    kind: entry.kind,
                    label: label,
                    rawLabel: entry.label,
                    labelLower: label.toLowerCase(),
                    rawLabelLower: entry.label.toLowerCase(),
                    section: section,
                    rawSection: entry.section,
                    subsection: subsection,
                    rawSubsection: entry.subsection ?? "",
                    haystack: (label + " " + entry.label + " " + section + " " + pageNameLower).toLowerCase()
                });
            }
        }
        root._cache.flat = { pages: pages, options: options };
        root._cache.dirty = false;
    }

    function search(query, limit) {
        const tokens = query.toLowerCase().trim().split(/\s+/).filter(t => t.length > 0);
        if (tokens.length === 0) return [];

        root._ensureIndex();
        const index = root._cache.flat;
        const results = [];
        for (const page of index.pages) {
            const pageScore = root.scoreText(page.pageNameLower, tokens);
            if (pageScore > 0) {
                results.push({
                    pageId: page.pageId, pageName: page.pageName, icon: page.icon,
                    kind: "page", section: "", label: page.pageName, score: pageScore + 50
                });
            }
        }
        for (const entry of index.options) {
            if (!tokens.every(t => entry.haystack.includes(t))) continue;
            const labelScore = Math.max(
                root.scoreText(entry.labelLower, tokens),
                root.scoreText(entry.rawLabelLower, tokens)
            );
            results.push({
                pageId: entry.pageId, pageName: entry.pageName, icon: entry.icon,
                kind: entry.kind, section: entry.section, label: entry.label, rawLabel: entry.rawLabel, rawSection: entry.rawSection, subsection: entry.subsection, rawSubsection: entry.rawSubsection,
                score: labelScore + (entry.kind === "section" ? 10 : 0)
            });
        }
        results.sort((a, b) => b.score - a.score);
        return results.slice(0, limit);
    }

    function scoreText(text, tokens) {
        let score = 0;
        for (const token of tokens) {
            const at = text.indexOf(token);
            if (at < 0) continue;
            if (text === token) score += 100;
            else if (at === 0) score += 60;
            else if (text[at - 1] === " ") score += 40;
            else score += 20;
        }
        return score;
    }

    Instantiator {
        model: SettingsPages.pages
        delegate: FileView {
            required property var modelData
            path: FileUtils.trimFileProtocol(Quickshell.shellPath(modelData.path))
            onLoaded: root.indexPage(modelData.id, text())
        }
    }
}
