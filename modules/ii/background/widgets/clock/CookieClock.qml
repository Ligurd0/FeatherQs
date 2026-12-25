pragma ComponentBehavior: Bound

import qs.services
import qs.modules.common
import qs.modules.common.widgets
import qs.modules.common.functions
import QtQuick
import QtQuick.Layouts
import Qt5Compat.GraphicalEffects
import Quickshell.Io

import qs.modules.ii.background.widgets.clock.dateIndicator
import qs.modules.ii.background.widgets.clock.minuteMarks

Item {
    id: root

    readonly property string clockStyle: Config.options.background.widgets.clock.style

    property real implicitSize: 230

    required property Item wallpaperItem
    property real originX: 0
    property real originY: 0
    property bool blurWidgets: Config.options.background.widgets.blurWidgets
    property color effectiveBackdropColor: Appearance.colors.colPrimaryContainer

    readonly property color effectiveCookieBg: root.blurWidgets
        ? ColorUtils.compositeOver(Appearance.colors.colLayer1, root.effectiveBackdropColor, 0.55)
        : root.colBackground
    readonly property bool cookieIsDark: ColorUtils.relativeLuminance(root.effectiveCookieBg) < 0.24

    property color colShadow: Appearance.colors.colShadow
    property color colBackground: Appearance.colors.colPrimaryContainer
    property color colOnBackground: root.blurWidgets
        ? ColorUtils.ensureContrast(
            ColorUtils.colorWithHsl(Appearance.colors.colSecondary, 0.35, root.cookieIsDark ? 0.85 : 0.16, 1.0),
            root.effectiveCookieBg, 4.5, root.cookieIsDark
        )
        : ColorUtils.mix(Appearance.colors.colSecondary, Appearance.colors.colPrimaryContainer, 0.15)
    property color colBackgroundInfo: root.blurWidgets
        ? ColorUtils.ensureContrast(
            ColorUtils.colorWithHsl(Appearance.colors.colPrimary, 0.55, root.cookieIsDark ? 0.82 : 0.22, 1.0),
            root.effectiveCookieBg, 4.5, root.cookieIsDark
        )
        : ColorUtils.mix(Appearance.colors.colPrimary, Appearance.colors.colPrimaryContainer, 0.55)
    property color colHourHand: root.blurWidgets
        ? ColorUtils.ensureContrast(
            ColorUtils.colorWithHsl(Appearance.colors.colPrimary, 0.60, root.cookieIsDark ? 0.84 : 0.22, 1.0),
            root.effectiveCookieBg, 4.5, root.cookieIsDark
        )
        : Appearance.colors.colPrimary
    property color colMinuteHand: root.blurWidgets
        ? ColorUtils.ensureContrast(
            ColorUtils.colorWithHsl(Appearance.colors.colTertiary, 0.55, root.cookieIsDark ? 0.86 : 0.20, 1.0),
            root.effectiveCookieBg, 4.5, root.cookieIsDark
        )
        : Appearance.colors.colTertiary
    property color colSecondHand: root.blurWidgets
        ? ColorUtils.ensureContrast(
            ColorUtils.colorWithHsl(Appearance.colors.colPrimary, 0.65, root.cookieIsDark ? 0.80 : 0.28, 1.0),
            root.effectiveCookieBg, 3.5, root.cookieIsDark
        )
        : Appearance.colors.colPrimary

    readonly property list<string> clockNumbers: DateTime.time.split(/[: ]/)
    readonly property int clockHour: parseInt(clockNumbers[0]) % 12
    readonly property int clockMinute: DateTime.clock.minutes
    readonly property int clockSecond: DateTime.clock.seconds

    implicitWidth: implicitSize
    implicitHeight: implicitSize

    function applyStyle(sides, dialStyle, hourHandStyle, minuteHandStyle, secondHandStyle, dateStyle) {
        Config.options.background.widgets.clock.cookie.sides = sides
        Config.options.background.widgets.clock.cookie.dialNumberStyle = dialStyle
        Config.options.background.widgets.clock.cookie.hourHandStyle = hourHandStyle
        Config.options.background.widgets.clock.cookie.minuteHandStyle = minuteHandStyle
        Config.options.background.widgets.clock.cookie.secondHandStyle = secondHandStyle
        Config.options.background.widgets.clock.cookie.dateStyle = dateStyle
    }

    function setClockPreset(category) {
        if (!Config.options.background.widgets.clock.cookie.aiStyling) return;
        if (category === "") return;
        print("[Cookie clock] Setting clock preset for category: " + category)
        // "abstract", "anime", "city", "minimalist", "landscape", "plants", "person", "space"
        if (category == "abstract") {
            applyStyle(9, "none", "fill", "medium", "dot", "bubble")
        } else if (category == "anime") {
            applyStyle(7, "none", "fill", "bold", "dot", "bubble")
        } else if (category == "city" || category == "space") {
            applyStyle(23, "full", "hollow", "thin", "classic", "bubble")
        } else if (category == "minimalist") {
            applyStyle(6, "none", "fill", "bold", "dot", "hide")
        } else if (category == "landscape") {
            applyStyle(14, "full", "hollow", "medium", "classic", "bubble")
        } else if (category == "plants") {
            applyStyle(9, "dots", "fill", "bold", "dot", "border")
        } else if (category == "person") {
            applyStyle(14, "full", "classic", "classic", "classic", "rect")
        }
    }

    FileView {
        id: categoryFileView
        path: Config.ready ? Directories.generatedWallpaperCategoryPath : ""
        watchChanges: true
        onFileChanged: reload()
        onLoaded: {
            root.setClockPreset(categoryFileView.text().trim())
        }
        onLoadFailed: (error) => {}
    }

    property bool useSineCookie: Config.options.background.widgets.clock.cookie.useSineCookie
    readonly property bool _nativeBlur: root.blurWidgets && Boolean(root.wallpaperItem?.isNativeLiveBlur)
    property int _nativeRegionId: -1
    property var _registeredSource: null

    function _clearNativeRegion() {
        if (root._registeredSource && root._nativeRegionId > 0 && typeof root._registeredSource.removeRegion === "function") {
            root._registeredSource.removeRegion(root._nativeRegionId);
        }
        root._registeredSource = null;
    }

    function _syncNativeRegion() {
        if (!root._nativeBlur || !root.visible || root.width <= 0 || root.height <= 0 || !root.wallpaperItem) {
            root._clearNativeRegion();
            return;
        }
        if (root._registeredSource !== root.wallpaperItem) {
            root._clearNativeRegion();
            if (typeof root.wallpaperItem.allocateRegionId === "function") {
                root._nativeRegionId = root.wallpaperItem.allocateRegionId();
                root._registeredSource = root.wallpaperItem;
            }
        }
        if (!root._registeredSource || root._nativeRegionId <= 0) return;
        const p0 = root.mapToItem(root.wallpaperItem, 0, 0);
        const p1 = root.mapToItem(root.wallpaperItem, root.width, root.height);
        const sides = Config.options.background.widgets.clock.cookie.sides;
        const rot = Math.round(cookieContainer.rotation);
        const key = `${root.useSineCookie ? 1 : 0}|${sides}|${rot}`;
        root._registeredSource.updateRegion(root._nativeRegionId, p0.x, p0.y, p1.x - p0.x, p1.y - p0.y, 0, "cookie", {
            useSine: root.useSineCookie,
            sides: sides,
            rotation: rot,
            key: key
        });
    }

    Component.onCompleted: Qt.callLater(() => { if (root) root._syncNativeRegion(); })
    Component.onDestruction: root._clearNativeRegion()
    on_NativeBlurChanged: root._syncNativeRegion()
    onWallpaperItemChanged: root._syncNativeRegion()
    onVisibleChanged: root._syncNativeRegion()
    onOriginXChanged: root._syncNativeRegion()
    onOriginYChanged: root._syncNativeRegion()
    onWidthChanged: root._syncNativeRegion()
    onHeightChanged: root._syncNativeRegion()
    onUseSineCookieChanged: root._syncNativeRegion()

    Connections {
        target: Config.options.background.widgets.clock.cookie
        function onSidesChanged() { root._syncNativeRegion(); }
    }

    Item {
        id: cookieContainer
        anchors.fill: parent
        onRotationChanged: root._syncNativeRegion()

        RotationAnimation on rotation {
            running: Config.options.background.widgets.clock.cookie.constantlyRotate && root.visible && !(SleepTransition.isDimmed ?? false)
            duration: 30000
            easing.type: Easing.Linear
            loops: Animation.Infinite
            from: 360
            to: 0
        }

        StyledDropShadow {
            target: cookieShapes
            visible: !root.blurWidgets && Config.options.background.widgets.shadow
        }

        Item {
            id: cookieShapes
            anchors.fill: parent

            Loader {
                id: sineCookieLoader
                anchors.fill: parent
                z: 0
                visible: !root.blurWidgets
                active: root.useSineCookie
                sourceComponent: SineCookie {
                    implicitSize: root.implicitSize
                    sides: Config.options.background.widgets.clock.cookie.sides
                    color: root.colBackground
                }
            }
            Loader {
                id: roundedPolygonCookieLoader
                anchors.fill: parent
                z: 0
                visible: !root.blurWidgets
                active: !root.useSineCookie
                sourceComponent: MaterialCookie {
                    implicitSize: root.implicitSize
                    sides: Config.options.background.widgets.clock.cookie.sides
                    color: root.colBackground
                }
            }
        }

        // Blurred wallpaper, masked by the cookie shape
        Loader {
            anchors.fill: parent
            z: 0
            active: root.blurWidgets
            sourceComponent: Item {
                anchors.fill: parent

                FastBlurred {
                    id: cookieBlur
                    anchors.fill: parent
                    blurSource: root.wallpaperItem
                    cardRadius: 0
                    tint: Appearance.colors.colLayer1
                    tintOpacity: 0.55
                    trackX: root.originX + root.x
                    trackY: root.originY + root.y
                    forceLive: Config.options.background.widgets.clock.cookie.constantlyRotate
                    registerNativeRegion: false
                    visible: false
                }
                OpacityMask {
                    anchors.fill: parent
                    source: cookieBlur
                    maskSource: root.useSineCookie ? sineCookieLoader.item : roundedPolygonCookieLoader.item
                }
            }
        }
    }

    // Hour/minutes numbers/dots/lines
    MinuteMarks {
        anchors.fill: parent
        color: root.colOnBackground
    }

    // Stupid extra hour marks in the middle
    FadeLoader {
        id: hourMarksLoader
        anchors.centerIn: parent
        shown: Config.options.background.widgets.clock.cookie.hourMarks
        sourceComponent: HourMarks {
            implicitSize: 135 * (1.75 - 0.75 * hourMarksLoader.opacity)
            color: root.colOnBackground
            colOnBackground: ColorUtils.mix(root.colBackgroundInfo, root.colOnBackground, 0.5)
        }
    }

    // Number column in the middle
    FadeLoader {
        id: timeColumnLoader
        anchors.centerIn: parent
        shown: Config.options.background.widgets.clock.cookie.timeIndicators
        scale: 1.4 - 0.4 * timeColumnLoader.shown
        Behavior on scale {
            animation: Appearance.animation.elementResize.numberAnimation.createObject(this)
        }

        sourceComponent: TimeColumn {
            color: root.colBackgroundInfo
        }
    }

    // Minute hand
    FadeLoader {
        anchors.fill: parent
        z: 1
        shown: Config.options.background.widgets.clock.cookie.minuteHandStyle !== "hide"
        sourceComponent: MinuteHand {
            anchors.fill: parent
            clockMinute: root.clockMinute
            style: Config.options.background.widgets.clock.cookie.minuteHandStyle
            color: root.colMinuteHand
        }
    }

    // Hour hand
    FadeLoader {
        anchors.fill: parent
        z: item?.style === "hollow" ? 0 : 2
        shown: Config.options.background.widgets.clock.cookie.hourHandStyle !== "hide"
        sourceComponent: HourHand {
            clockHour: root.clockHour
            clockMinute: root.clockMinute
            style: Config.options.background.widgets.clock.cookie.hourHandStyle
            color: root.colHourHand
        }
    }

    // Second hand
    FadeLoader {
        id: secondHandLoader
        z: (Config.options.background.widgets.clock.cookie.secondHandStyle === "line") ? 2 : 3
        shown: Config.options.time.secondPrecision && Config.options.background.widgets.clock.cookie.secondHandStyle !== "hide"
        anchors.fill: parent
        sourceComponent: SecondHand {
            id: secondHand
            clockSecond: root.clockSecond
            style: Config.options.background.widgets.clock.cookie.secondHandStyle
            color: root.colSecondHand
        }
    }

    // Center dot
    FadeLoader {
        z: 4
        anchors.centerIn: parent
        shown: Config.options.background.widgets.clock.cookie.minuteHandStyle !== "bold"
        sourceComponent: Rectangle {
            color: Config.options.background.widgets.clock.cookie.minuteHandStyle === "medium" ? root.colBackground : root.colMinuteHand
            implicitWidth: 6
            implicitHeight: implicitWidth
            radius: width / 2
        }
    }

    // Date
    FadeLoader {
        anchors.fill: parent
        shown: Config.options.background.widgets.clock.cookie.dateStyle !== "hide"

        sourceComponent: DateIndicator {
            color: root.colBackgroundInfo
            style: Config.options.background.widgets.clock.cookie.dateStyle
        }
    }
}