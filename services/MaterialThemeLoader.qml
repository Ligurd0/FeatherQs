pragma Singleton
pragma ComponentBehavior: Bound

import qs
import qs.modules.common
import qs.services
import QtQuick
import Quickshell
import Quickshell.Io

/**
 * Automatically reloads generated material colors.
 * It is necessary to run reapplyTheme() on startup because Singletons are lazily loaded.
 */
Singleton {
    id: root
    property string filePath: _usingLockTheme ? Directories.generatedLockMaterialThemePath : Directories.generatedMaterialThemePath
    property bool _usingLockTheme: false
    property var _liveColors: null
    property var _lockColors: null
    property string _lastLiveRaw: ""
    property string _lastLockRaw: ""

    function reapplyTheme() {
        root._lastLiveRaw = ""
        root._lastLockRaw = ""
        liveThemeView.reload()
        lockThemeView.reload()
    }

    function reloadLockTheme() {
        lockThemeView.reload()
    }

    function _parseColors(fileContent) {
        if (!fileContent) return null
        const trimmed = fileContent.trim()
        if (trimmed.length === 0) return null
        try {
            const json = JSON.parse(trimmed)
            return (json && typeof json === "object") ? json : null
        } catch (e) {
            return null
        }
    }

    function _applyParsedColors(json, isLock) {
        if (!json) return
        let anyChanged = false
        for (const key in json) {
            if (json.hasOwnProperty(key)) {
                // Convert snake_case to CamelCase
                const camelCaseKey = key.replace(/_([a-z])/g, (g) => g[1].toUpperCase())
                const m3Key = `m3${camelCaseKey}`
                const val = json[key]
                if (Appearance.m3colors[m3Key] != val) {
                    Appearance.m3colors[m3Key] = val
                    anyChanged = true
                }
            }
        }
        const nextDark = (Appearance.m3colors.m3background.hslLightness < 0.5)
        if (Appearance.m3colors.darkmode !== nextDark) {
            Appearance.m3colors.darkmode = nextDark
        }
        // Custom window border colors are stored as palette roles, so push them to Hyprland
        // only when applying the live desktop palette (never during lockscreen transitions).
        if (!isLock && !GlobalStates.screenLocked && anyChanged) {
            HyprlandConfig.applyBorderColors()
        }
    }

    function applyColors(fileContent) {
        const json = root._parseColors(fileContent)
        if (!json) return
        root._applyParsedColors(json, root._usingLockTheme)
    }

    function resetFilePathNextTime() {
        resetFilePathNextWallpaperChange.enabled = true
    }

    function useLockTheme() {
        root._usingLockTheme = true
        if (root._lockColors) {
            root._applyParsedColors(root._lockColors, true)
        } else {
            lockThemeView.reload()
        }
    }

    function useLiveTheme() {
        root._usingLockTheme = false
        if (root._liveColors) {
            root._applyParsedColors(root._liveColors, false)
        } else {
            liveThemeView.reload()
        }
    }

    Connections {
        id: resetFilePathNextWallpaperChange
        enabled: false
        target: Config.options.background
        function onWallpaperPathChanged() {
            root._usingLockTheme = false
            liveThemeView.reload()
            resetFilePathNextWallpaperChange.enabled = false
        }
    }

    Timer {
        id: delayedLiveRead
        interval: Config.options?.hacks?.arbitraryRaceConditionDelay ?? 100
        repeat: false
        running: false
        onTriggered: {
            const raw = liveThemeView.text()
            if (!raw || raw === root._lastLiveRaw) return
            const parsed = root._parseColors(raw)
            if (parsed) {
                root._lastLiveRaw = raw
                root._liveColors = parsed
                if (!root._usingLockTheme) root._applyParsedColors(parsed, false)
            }
        }
    }

    Timer {
        id: delayedLockRead
        interval: Config.options?.hacks?.arbitraryRaceConditionDelay ?? 100
        repeat: false
        running: false
        onTriggered: {
            const raw = lockThemeView.text()
            if (!raw || raw === root._lastLockRaw) return
            const parsed = root._parseColors(raw)
            if (parsed) {
                root._lastLockRaw = raw
                root._lockColors = parsed
                if (root._usingLockTheme) root._applyParsedColors(parsed, true)
            }
        }
    }

    FileView {
        id: liveThemeView
        path: Qt.resolvedUrl(Directories.generatedMaterialThemePath)
        watchChanges: true
        printErrors: false
        onFileChanged: {
            this.reload()
            delayedLiveRead.restart()
        }
        onLoaded: {
            const raw = liveThemeView.text()
            if (!raw || raw === root._lastLiveRaw) return
            const parsed = root._parseColors(raw)
            if (parsed) {
                root._lastLiveRaw = raw
                root._liveColors = parsed
                if (!root._usingLockTheme) root._applyParsedColors(parsed, false)
            }
        }
        onLoadFailed: root.resetFilePathNextTime()
    }

    FileView {
        id: lockThemeView
        path: Qt.resolvedUrl(Directories.generatedLockMaterialThemePath)
        watchChanges: true
        printErrors: false
        onFileChanged: {
            this.reload()
            delayedLockRead.restart()
        }
        onLoaded: {
            const raw = lockThemeView.text()
            if (!raw || raw === root._lastLockRaw) return
            const parsed = root._parseColors(raw)
            if (parsed) {
                root._lastLockRaw = raw
                root._lockColors = parsed
                if (root._usingLockTheme) root._applyParsedColors(parsed, true)
            }
        }
    }
}
