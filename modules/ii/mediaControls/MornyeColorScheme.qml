pragma ComponentBehavior: Bound
import QtQuick
import qs.modules.common

/**
 * Derives a Mornye Material 3 Expressive tonal palette from cover art colors.
 * Matches Mornye's CoverPalette (neutralGrayscale: true) for both dark & light themes.
 */
QtObject {
    id: root

    property var paletteColors: []
    property bool dark: Appearance.m3colors.darkmode
    property color fallbackColor: Appearance.colors.colPrimary

    readonly property real coverLightness: {
        const cols = root.paletteColors
        if (!cols || cols.length === 0) return 0.35
        let sum = 0.0
        let count = 0
        for (let i = 0; i < cols.length; ++i) {
            const c = cols[i]
            if (!c) continue
            const l = c.hslLightness
            if (isFinite(l) && !isNaN(l)) {
                sum += l
                count += 1
            }
        }
        return count > 0 ? (sum / count) : 0.35
    }

    readonly property color seedColor: {
        const cols = root.paletteColors
        if (!cols || cols.length === 0) return root.fallbackColor

        let best = null
        let bestScore = -1
        for (let i = 0; i < cols.length; ++i) {
            const c = cols[i]
            if (!c) continue
            const rawS = c.hslSaturation
            const rawL = c.hslLightness
            const s = (isFinite(rawS) && !isNaN(rawS)) ? rawS : 0.0
            const l = (isFinite(rawL) && !isNaN(rawL)) ? rawL : 0.5
            if (s < 0.08) continue
            const score = s * (1.0 - Math.abs(l - 0.5) * 1.35)
            if (score > bestScore) {
                bestScore = score
                best = c
            }
        }
        return best !== null ? best : (cols[0] ?? root.fallbackColor)
    }

    readonly property bool isGrayscale: {
        const s = root.seedColor.hslSaturation
        return !isFinite(s) || isNaN(s) || s < 0.08
    }

    readonly property real seedHue: {
        const h = root.seedColor.hslHue
        return (!isFinite(h) || isNaN(h) || h < 0) ? 0.0 : h
    }

    readonly property real seedSat: isGrayscale ? 0.0 : Math.min(0.85, Math.max(0.28, root.seedColor.hslSaturation))

    // Surface / Backdrop tone (matches Material 3 Neutral T6 dark / T98 light in Mornye)
    readonly property color colSurface: {
        if (root.dark) {
            return Qt.hsla(root.seedHue, root.isGrayscale ? 0.0 : Math.min(0.22, root.seedSat * 0.30), 0.08, 1.0)
        }
        return Qt.hsla(root.seedHue, root.isGrayscale ? 0.0 : Math.min(0.30, root.seedSat * 0.42), 0.96, 1.0)
    }

    readonly property color colSurfaceContainerHigh: {
        if (root.dark) {
            return Qt.hsla(root.seedHue, root.isGrayscale ? 0.0 : Math.min(0.16, root.seedSat * 0.22), 0.175, 0.90)
        }
        return Qt.hsla(root.seedHue, root.isGrayscale ? 0.0 : Math.min(0.24, root.seedSat * 0.34), 0.89, 0.90)
    }

    readonly property color colOnSurface: {
        if (root.dark) return "#ffffff"
        return Qt.hsla(root.seedHue, root.isGrayscale ? 0.0 : 0.12, 0.12, 0.96)
    }

    readonly property color colOnSurfaceVariant: {
        if (root.dark) return Qt.hsla(root.seedHue, root.isGrayscale ? 0.0 : 0.10, 0.82, 0.86)
        return Qt.hsla(root.seedHue, root.isGrayscale ? 0.0 : 0.12, 0.28, 0.78)
    }

    // Primary Expressive accent (play/pause button, active slider track, handle)
    readonly property color colPrimary: {
        if (root.dark) {
            return Qt.hsla(root.seedHue, root.isGrayscale ? 0.0 : Math.min(0.68, root.seedSat * 0.85), 0.84, 1.0)
        }
        return Qt.hsla(root.seedHue, root.isGrayscale ? 0.0 : Math.min(0.68, root.seedSat * 0.88), 0.34, 1.0)
    }

    readonly property color colOnPrimary: {
        if (root.dark) {
            return Qt.hsla(root.seedHue, root.isGrayscale ? 0.0 : Math.min(0.45, root.seedSat * 0.55), 0.18, 1.0)
        }
        return "#ffffff"
    }

    readonly property color colPrimaryContainer: {
        if (root.dark) {
            return Qt.hsla(root.seedHue, root.isGrayscale ? 0.0 : Math.min(0.36, root.seedSat * 0.48), 0.28, 0.95)
        }
        return Qt.hsla(root.seedHue, root.isGrayscale ? 0.0 : Math.min(0.48, root.seedSat * 0.62), 0.84, 0.95)
    }

    readonly property color colOnPrimaryContainer: {
        if (root.dark) {
            return Qt.hsla(root.seedHue, root.isGrayscale ? 0.0 : Math.min(0.65, root.seedSat * 0.85), 0.92, 1.0)
        }
        return Qt.hsla(root.seedHue, root.isGrayscale ? 0.0 : Math.min(0.50, root.seedSat * 0.65), 0.20, 1.0)
    }

    // Secondary container (prev/next rounded square buttons)
    readonly property color colSecondaryContainer: {
        if (root.dark) {
            return Qt.hsla(root.seedHue, root.isGrayscale ? 0.0 : Math.min(0.24, root.seedSat * 0.34), 0.27, 0.88)
        }
        return Qt.hsla(root.seedHue, root.isGrayscale ? 0.0 : Math.min(0.36, root.seedSat * 0.48), 0.86, 0.92)
    }

    readonly property color colOnSecondaryContainer: {
        if (root.dark) return Qt.hsla(root.seedHue, root.isGrayscale ? 0.0 : 0.20, 0.92, 1.0)
        return Qt.hsla(root.seedHue, root.isGrayscale ? 0.0 : 0.24, 0.16, 0.95)
    }

    readonly property color colTrackInactive: {
        return root.dark ? Qt.rgba(1.0, 1.0, 1.0, 0.22) : Qt.rgba(0.0, 0.0, 0.0, 0.16)
    }

    readonly property color colBorder: {
        return root.dark ? Qt.rgba(1.0, 1.0, 1.0, 0.12) : Qt.rgba(0.0, 0.0, 0.0, 0.09)
    }
}
