import QtQuick
import Quickshell
import Quickshell.Io
import qs
import qs.services
import qs.modules.common
import qs.modules.common.functions
import qs.modules.common.widgets.widgetCanvas

AbstractWidget {
    id: root

    required property string configEntryName
    required property int screenWidth
    required property int screenHeight
    required property int scaledScreenWidth
    required property int scaledScreenHeight
    required property real wallpaperScale

    property Item wallpaperItem: null
    property bool wallpaperSafetyTriggered: false
    property string screenName: ""

    property bool visibleWhenLocked: Config.options.lock.showWidgets
    property var configEntry: Config.options.background.widgets[configEntryName]
    property string placementStrategy: configEntry.placementStrategy
    property real targetX: Math.max(0, Math.min(configEntry.x, scaledScreenWidth - width))
    property real targetY : Math.max(0, Math.min(configEntry.y, scaledScreenHeight - height))
    property real targetZ: configEntry.z
    x: targetX
    y: targetY
    z: targetZ
    visible: opacity > 0
    opacity: (GlobalStates.screenLocked && !visibleWhenLocked) ? 0 : 1
    Behavior on opacity {
        animation: Appearance.animation.elementMoveFast.numberAnimation.createObject(this)
    }
    scale: (draggable && containsPress) ? 1.05 : 1
    Behavior on scale {
        animation: Appearance.animation.elementResize.numberAnimation.createObject(this)
    }

    draggable: placementStrategy === "free" && !Config.options.background.widgetsLocked

    function requestDelete() {
        Config.options.background.widgets[root.configEntryName].enable = false
    }
    function restoreXYBinding() {
        root.x = Qt.binding(() => root.targetX);
        root.y = Qt.binding(() => root.targetY);
        root.z = Qt.binding(() => root.targetZ);
    }

    function commitPosition() {
        configEntry.x = root.x;
        configEntry.y = root.y;
        configEntry.z = root.z;
        root.targetX = Qt.binding(() => Math.max(0, Math.min(configEntry.x, scaledScreenWidth - width)));
        root.targetY = Qt.binding(() => Math.max(0, Math.min(configEntry.y, scaledScreenHeight - height)));
        root.targetZ = Qt.binding(() => configEntry.z);
        root.restoreXYBinding();
    }

    onReleased: root.commitPosition()

    property bool needsColText: false

    readonly property string effectiveWallpaperPath: {
        if (GlobalStates.screenLocked && Config.options.background.lockWall !== "")
            return Config.options.background.lockWall;
        return Wallpapers.previewPath || Wallpapers.confirmedPath || Config.options.background.wallpaperPath;
    }
    property bool wallpaperIsVideo: Images.isValidLiveByName(root.effectiveWallpaperPath)
    property string wallpaperPath: Images.displayPathForWallpaper(root.effectiveWallpaperPath, LiveWallpaper.effectiveBackdropPath)

    function sampleBackgroundColor(regionX, regionY, regionW, regionH) {
        if (root.wallpaperSafetyTriggered)
            return ColorUtils.mix(Appearance.colors.colLayer0, Appearance.colors.colPrimary, 0.75);
        if (Collage.enabled) {
            const layout = Collage.layout(root.scaledScreenWidth, root.scaledScreenHeight, Collage.barInsets(root.screenName));
            const cx = regionX + regionW / 2;
            const cy = regionY + regionH / 2;
            for (let i = 0; i < layout.leaves.length; i++) {
                const leaf = layout.leaves[i];
                if (cx >= leaf.x && cx <= leaf.x + leaf.w && cy >= leaf.y && cy <= leaf.y + leaf.h) {
                    return WallpaperColorSampler.sampleRegion(
                        leaf.src, leaf.w, leaf.h,
                        regionX - leaf.x, regionY - leaf.y, regionW, regionH,
                        Appearance.wallpaperAverageColor
                    );
                }
            }
        }
        return WallpaperColorSampler.sampleRegion(
            root.wallpaperPath, root.scaledScreenWidth, root.scaledScreenHeight,
            regionX, regionY, regionW, regionH,
            Appearance.wallpaperAverageColor
        );
    }

    property real sampleAnchorX: root.dragging ? root.x : root.targetX
    property real sampleAnchorY: root.dragging ? root.y : root.targetY

    readonly property color localWallpaperColor: root.needsColText
        ? root.sampleBackgroundColor(root.sampleAnchorX, root.sampleAnchorY, root.width, root.height)
        : Appearance.colors.colLayer0

    readonly property color effectiveBackdropColor: {
        if (!root.needsColText) return Appearance.colors.colLayer0;
        let base = root.localWallpaperColor;
        if (GlobalStates.screenLocked && Config.options.lock.blur.enable) {
            base = ColorUtils.compositeOver(Appearance.colors.colLayer0, base, 0.3);
        }
        return base;
    }

    property color dominantColor: root.needsColText ? root.effectiveBackdropColor : Appearance.colors.colLayer0
    property bool dominantColorIsDark: root.needsColText
        ? ColorUtils.relativeLuminance(root.effectiveBackdropColor) < 0.24
        : true
    property color colText: root.needsColText
        ? ColorUtils.ensureContrast(
            ColorUtils.colorWithHsl(Appearance.colors.colPrimary, 0.35, root.dominantColorIsDark ? 0.88 : 0.12, 1.0),
            root.effectiveBackdropColor,
            5.5,
            root.dominantColorIsDark
        )
        : Appearance.colors.colOnLayer0
    Behavior on colText {
        enabled: root.needsColText
        ColorAnimation { duration: Appearance.animation.elementMoveFast.duration; easing.type: Easing.OutCubic }
    }

    onWallpaperPathChanged: refreshPlacementIfNeeded()
    onPlacementStrategyChanged: refreshPlacementIfNeeded()
    Connections {
        target: Config
        function onReadyChanged() { refreshPlacementIfNeeded() }
    }
    function refreshPlacementIfNeeded() {
        if (!Config.ready) return;
        if (root.placementStrategy === "free") return;
        leastBusyRegionProc.wallpaperPath = root.wallpaperPath;
        leastBusyRegionProc.running = false;
        leastBusyRegionProc.running = true;
    }
    Process {
        id: leastBusyRegionProc
        property string wallpaperPath: root.wallpaperPath
        // TODO: make these less arbitrary
        property int contentWidth: 300
        property int contentHeight: 300
        property int horizontalPadding: 200
        property int verticalPadding: 200
        command: [Quickshell.shellPath("scripts/images/least-busy-region-venv.sh")
            , "--screen-width", Math.round(root.scaledScreenWidth)
            , "--screen-height", Math.round(root.scaledScreenHeight)
            , "--width", contentWidth
            , "--height", contentHeight
            , "--horizontal-padding", horizontalPadding
            , "--vertical-padding", verticalPadding
            , wallpaperPath
            , ...(root.placementStrategy === "mostBusy" ? ["--busiest"] : [])
        ]
        stdout: StdioCollector {
            id: leastBusyRegionOutputCollector
            onStreamFinished: {
                const output = leastBusyRegionOutputCollector.text;
                if (output.length === 0) return;
                const parsedContent = JSON.parse(output);
                if (root.placementStrategy === "free") return;
                root.targetX = parsedContent.center_x * root.wallpaperScale - root.width / 2;
                root.targetY  = parsedContent.center_y * root.wallpaperScale - root.height / 2;
            }
        }
    }
}