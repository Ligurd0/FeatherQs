import QtQuick
import qs
import qs.modules.common
import qs.modules.common.functions

Rectangle {
    id: root
    required property var widget
    property bool blurred: Config.options.background.widgets.blurWidgets
    property bool shadowed: Config.options.background.widgets.shadow
    property color tint: Appearance.colors.colLayer1
    property real tintOpacity: 0.55
    property color surfaceColor: Appearance.colors.colPrimaryContainer
    property bool glass: true

    property color onContainerColor: Appearance.colors.colOnPrimaryContainer
    property color accentColor: Appearance.colors.colPrimary
    property color onAccentColor: Appearance.colors.colOnPrimary

    readonly property bool useGlass: root.glass && Config.options.background.widgets.glass.enable
    readonly property bool useBlur: root.blurred && !root.useGlass
    readonly property bool _nativeBlur: root.useBlur && Boolean(root.widget?.wallpaperItem?.isNativeLiveBlur)
    readonly property bool isTranslucent: root.useBlur || root.useGlass

    readonly property color sampledWallpaperColor: {
        if (!root.isTranslucent) return root.color;
        if (root.widget && typeof root.widget.sampleBackgroundColor === "function") {
            return root.widget.sampleBackgroundColor(
                root.widget.x + root.x,
                root.widget.y + root.y,
                root.width,
                root.height
            );
        }
        return Appearance.wallpaperAverageColor;
    }

    readonly property color effectiveBackgroundColor: {
        if (!root.isTranslucent) return root.color;
        let bg = root.sampledWallpaperColor;
        if (GlobalStates.screenLocked && Config.options.lock.blur.enable) {
            bg = ColorUtils.compositeOver(Appearance.colors.colLayer0, bg, 0.3);
        }
        if (root.useBlur) {
            bg = ColorUtils.compositeOver(root.tint, bg, root.tintOpacity);
        } else if (root.useGlass) {
            const tintChoice = Config.options.background.widgets.glass.tint ?? "transparent";
            if (tintChoice !== "transparent") {
                const washColor = Appearance.getColorFromName(tintChoice);
                bg = ColorUtils.compositeOver(washColor, bg, Config.options.background.widgets.glass.tintStrength);
            }
        }
        return bg;
    }

    readonly property bool surfaceIsDark: ColorUtils.relativeLuminance(root.effectiveBackgroundColor) < 0.24

    property color colText: root.isTranslucent
        ? ColorUtils.ensureContrast(
            ColorUtils.colorWithHsl(root.accentColor, 0.22, root.surfaceIsDark ? 0.93 : 0.11, 1.0),
            root.effectiveBackgroundColor,
            5.5,
            root.surfaceIsDark
        )
        : root.onContainerColor
    property color colTextMuted: ColorUtils.applyAlpha(root.colText, root.isTranslucent ? 0.72 : 0.65)
    property color colAccent: root.isTranslucent
        ? ColorUtils.ensureContrast(
            ColorUtils.colorWithHsl(root.accentColor, 0.65, root.surfaceIsDark ? 0.80 : 0.24, 1.0),
            root.effectiveBackgroundColor,
            4.5,
            root.surfaceIsDark
        )
        : root.accentColor
    property color colBadgeBg: root.isTranslucent
        ? ColorUtils.ensureContrast(
            ColorUtils.colorWithHsl(root.accentColor, 0.60, root.surfaceIsDark ? 0.78 : 0.28, 1.0),
            root.effectiveBackgroundColor,
            3.0,
            root.surfaceIsDark
        )
        : root.accentColor
    property color colBadgeFg: root.isTranslucent
        ? ColorUtils.colorWithHsl(root.accentColor, 0.25, root.surfaceIsDark ? 0.12 : 0.95, 1.0)
        : root.onAccentColor
    property color colSubSurface: root.isTranslucent
        ? (root.surfaceIsDark
            ? ColorUtils.colorWithHsl(root.accentColor, 0.15, 0.08, 0.30)
            : ColorUtils.colorWithHsl(root.accentColor, 0.18, 0.12, 0.11))
        : ColorUtils.transparentize(Appearance.colors.colLayer0, 0.78)
    property color colOnSubSurface: root.colText
    property color colOnSubSurfaceMuted: root.colTextMuted
    property color colSubSurfaceAccent: root.colAccent
    property color colOutline: ColorUtils.applyAlpha(root.colText, root.isTranslucent ? 0.38 : 0.5)
    property color colSkeleton: ColorUtils.applyAlpha(root.colText, root.isTranslucent ? (root.surfaceIsDark ? 0.26 : 0.20) : 0.22)

    Behavior on colText {
        ColorAnimation { duration: Appearance.animation.elementMoveFast.duration; easing.type: Easing.OutCubic }
    }
    Behavior on colAccent {
        ColorAnimation { duration: Appearance.animation.elementMoveFast.duration; easing.type: Easing.OutCubic }
    }
    Behavior on colBadgeBg {
        ColorAnimation { duration: Appearance.animation.elementMoveFast.duration; easing.type: Easing.OutCubic }
    }
    Behavior on colBadgeFg {
        ColorAnimation { duration: Appearance.animation.elementMoveFast.duration; easing.type: Easing.OutCubic }
    }
    Behavior on colSubSurface {
        ColorAnimation { duration: Appearance.animation.elementMoveFast.duration; easing.type: Easing.OutCubic }
    }

    radius: Appearance.rounding?.verylarge ?? 30
    color: (root.useGlass || root._nativeBlur) ? "transparent" : root.surfaceColor

    Loader {
        anchors.fill: parent
        z: -2
        active: root.shadowed
        sourceComponent: root._nativeBlur ? outerShadowComp : rectShadowComp
    }

    Component {
        id: rectShadowComp
        StyledRectangularShadow {
            target: root
            anchors.fill: parent
        }
    }

    Component {
        id: outerShadowComp
        StyledOuterShadow {
            target: root
        }
    }

    Loader {
        anchors.fill: parent
        active: root.useGlass
        sourceComponent: FrostedGlass {
            blurSource: root.widget.wallpaperItem
            cardRadius: root.radius
            tint: Appearance.colors.colPrimaryContainer
            trackX: root.widget.x + root.x
            trackY: root.widget.y + root.y
        }
    }

    Loader {
        anchors.fill: parent
        anchors.margins: root.useBlur ? -1 : 0
        active: root.useBlur
        sourceComponent: FastBlurred {
            blurSource: root.widget.wallpaperItem
            cardRadius: root.radius + 1
            tint: root.tint
            tintOpacity: root.tintOpacity
            trackX: root.widget.x + root.x
            trackY: root.widget.y + root.y
            trackScale: root.widget ? root.widget.scale : 1
        }
    }
}
