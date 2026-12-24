pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Io
import qs.modules.common

Singleton {
    id: root

    property var translations: ({})
    property var generatedTranslations: ({})
    property var availableLanguages: ["en_US"]
    property var availableGeneratedLanguages: []
    property var allAvailableLanguages: {
        const combined = new Set([...root.availableLanguages, ...root.availableGeneratedLanguages]);
        return Array.from(combined).sort();
    }
    property bool isScanning: scanAllLanguagesProcess.running
    property bool isLoading: false
    property string translationKeepSuffix: "/*keep*/"
    property string translationsDir: Quickshell.shellPath("translations")
    property string generatedTranslationsDir: Directories.shellConfig + "/translations"

    function resolveLanguage(wanted) {
        const all = root.allAvailableLanguages;
        if (all.includes(wanted))
            return wanted;
        if (!wanted || wanted === "C" || wanted === "POSIX")
            return "en_US";
        const prefix = wanted.split(/[_.@-]/)[0];
        const sameLanguage = all.find(lang => lang.split("_")[0] === prefix);
        return sameLanguage ?? wanted;
    }

    property string languageCode: {
        const configLang = Config?.options.language.ui ?? "auto";
        return root.resolveLanguage(configLang !== "auto" ? configLang : Qt.locale().name);
    }

    Process {
        id: scanAllLanguagesProcess
        command: ["sh", "-c",
            "find \"$1\" -maxdepth 1 -name '*.json' -printf '%f\\n' 2>/dev/null; echo '---'; [ -d \"$2\" ] && find \"$2\" -maxdepth 1 -name '*.json' -printf '%f\\n' 2>/dev/null || true",
            "_",
            root.translationsDir,
            root.generatedTranslationsDir
        ]
        running: true

        stdout: StdioCollector {
            onStreamFinished: {
                const parts = text.split("---");
                const parseList = (chunk) => chunk.split("\n")
                    .map(f => f.trim())
                    .filter(f => f.endsWith(".json"))
                    .map(f => f.slice(0, -5));
                const main = parseList(parts[0] ?? "");
                const gen = parseList(parts[1] ?? "");
                root.availableLanguages = main.length > 0 ? main : ["en_US"];
                root.availableGeneratedLanguages = gen;
            }
        }

        onExited: (exitCode) => {
            if (exitCode !== 0 && root.availableLanguages.length === 0) {
                root.availableLanguages = ["en_US"];
            }
        }
    }

    onLanguageCodeChanged: {
        translationFileView.languageCode = root.languageCode;
        generatedTranslationFileView.languageCode = root.languageCode;
        translationFileView.reread();
        generatedTranslationFileView.reread();
    }

    TranslationReader {
        id: translationFileView
        translationsDir: root.translationsDir
        languageCode: root.languageCode
        onContentLoaded: (data) => {
            root.translations = data;
            root.isLoading = false;
        }
    }

    TranslationReader {
        id: generatedTranslationFileView
        translationsDir: root.generatedTranslationsDir
        languageCode: root.languageCode
        onContentLoaded: (data) => {
            root.generatedTranslations = data;
            root.isLoading = false;
        }
    }

    function tr(text) {
        if (!text) return "";
        const key = String(text);
        if (root.isLoading) return key;
        const val = root.translations[key] || root.generatedTranslations[key];
        return (typeof val === "string" && val.length > 0) ? val : key;
    }

    component TranslationReader: FileView {
        id: translationReader
        required property string translationsDir
        property string languageCode: root.languageCode
        signal contentLoaded(var data)
        printErrors: false

        function reread() { // Proper reload in case the file was incorrect before
            translationReader.path = "";
            translationReader.path = `${translationReader.translationsDir}/${translationReader.languageCode}.json`;
            translationReader.reload();
        }
        path: ""

        onLoaded: {
            try {
                const raw = JSON.parse(text());
                const cleaned = Object.create(null);
                const suffix = root.translationKeepSuffix;
                const suffixLen = suffix.length;
                for (const k in raw) {
                    if (!Object.prototype.hasOwnProperty.call(raw, k)) continue;
                    const v = raw[k];
                    if (typeof v === "string" && v.endsWith(suffix)) {
                        cleaned[k] = v.slice(0, v.length - suffixLen).trim();
                    } else {
                        cleaned[k] = v;
                    }
                }
                translationReader.contentLoaded(cleaned);
            } catch (e) {
                console.log("[Translation] Failed to load translations:", e);
                translationReader.contentLoaded(Object.create(null));
            }
        }
        onLoadFailed: error => {
            translationReader.contentLoaded(Object.create(null));
        }
    }
}
