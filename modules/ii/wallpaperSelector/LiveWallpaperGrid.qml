pragma ComponentBehavior: Bound

import qs
import qs.services
import qs.modules.common
import qs.modules.common.widgets
import qs.modules.common.functions
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import Qt.labs.folderlistmodel
import Qt5Compat.GraphicalEffects
import Quickshell
import Quickshell.Io
import Quickshell.Widgets
import Quickshell.Services.UPower

Item {
    id: root

    signal wallpaperSelected(string path)
    property int columns: Config.options.wallpaperSelector.columns || 4
    property real previewCellAspectRatio: 4 / 3
    property string searchQuery: ""
    property string sortMode: Config.options.wallpaperSelector?.sortMode || "time"

    readonly property string liveDir: `${FileUtils.trimFileProtocol(Directories.pictures).replace(/\/+$/, "")}/Wallpapers`
    readonly property string currentWallpaperPath: FileUtils.trimFileProtocol(Config.options.background.wallpaperPath ?? "")
    readonly property bool thumbnailsGenerating: WallpaperCache.thumbsGenerating

    property real cellWidth: grid.cellWidth
    property real cellHeight: grid.cellHeight
    property var _allItems: []

    function moveSelection(delta) {
        if (filteredModel.count === 0) return;
        grid.currentIndex = Math.max(0, Math.min(filteredModel.count - 1, grid.currentIndex + delta));
        grid.positionViewAtIndex(grid.currentIndex, GridView.Contain);
    }

    function activateCurrent() {
        if (filteredModel.count === 0 || grid.currentIndex < 0 || grid.currentIndex >= filteredModel.count) return;
        const item = filteredModel.get(grid.currentIndex);
        if (item && item.filePath) {
            root.wallpaperSelected(item.filePath);
        }
    }

    function selectRandom() {
        if (filteredModel.count === 0) return;
        const candidates = [];
        for (let i = 0; i < filteredModel.count; i++) {
            const p = filteredModel.get(i).filePath;
            if (p && p !== root.currentWallpaperPath) candidates.push(p);
        }
        const pool = candidates.length > 0 ? candidates : [filteredModel.get(Math.floor(Math.random() * filteredModel.count)).filePath];
        const chosen = pool[Math.floor(Math.random() * pool.length)];
        if (chosen) root.wallpaperSelected(chosen);
    }

    function regenerateThumbnails(force = false) {
        const known = root._allItems.map(it => it.filePath);
        WallpaperCache.ensureThumbsForDir(root.liveDir, known, force);
    }

    function formatBadgeFor(fileName) {
        const dot = (fileName || "").lastIndexOf(".");
        if (dot < 0) return "LIVE";
        return fileName.substring(dot + 1).toUpperCase();
    }

    function normalizeText(text) {
        return String(text ?? "").toLowerCase().normalize("NFD").replace(/[\u0300-\u036f]/g, "");
    }

    function rebuildItems() {
        const items = [];
        for (let i = 0; i < liveFolderModel.count; i++) {
            const fn = liveFolderModel.get(i, "fileName") || "";
            const fp = FileUtils.trimFileProtocol(liveFolderModel.get(i, "filePath") || "");
            if (!fp) continue;
            const mod = liveFolderModel.get(i, "fileModified");
            items.push({
                fileName: fn,
                filePath: fp,
                fileSize: liveFolderModel.get(i, "fileSize") || 0,
                fileModified: mod ? new Date(mod).getTime() : 0,
                formatBadge: root.formatBadgeFor(fn),
                searchKey: root.normalizeText(fn.replace(/\.[^.]+$/, "").replace(/[_\-.]+/g, " "))
            });
        }
        root._allItems = items;
        root.applyFilterAndSort();
    }

    function applyFilterAndSort() {
        const tokens = root.normalizeText(root.searchQuery).split(/\s+/).filter(t => t.length > 0);
        let list = root._allItems;
        if (tokens.length > 0) {
            list = list.filter(it => tokens.every(tok => it.searchKey.includes(tok)));
        }
        const sorted = list.slice();
        switch (root.sortMode) {
            case "name":
                sorted.sort((a, b) => a.fileName.localeCompare(b.fileName, undefined, { numeric: true, sensitivity: "base" }));
                break;
            case "name_rev":
                sorted.sort((a, b) => b.fileName.localeCompare(a.fileName, undefined, { numeric: true, sensitivity: "base" }));
                break;
            case "time_rev":
                sorted.sort((a, b) => a.fileModified - b.fileModified);
                break;
            case "size":
                sorted.sort((a, b) => b.fileSize - a.fileSize);
                break;
            case "size_rev":
                sorted.sort((a, b) => a.fileSize - b.fileSize);
                break;
            case "time":
            case "custom":
            default:
                sorted.sort((a, b) => b.fileModified - a.fileModified);
                break;
        }

        filteredModel.clear();
        for (let i = 0; i < sorted.length; i++) {
            filteredModel.append(sorted[i]);
        }
        if (filteredModel.count === 0) {
            grid.currentIndex = -1;
        } else if (grid.currentIndex < 0 || grid.currentIndex >= filteredModel.count) {
            const activeIdx = sorted.findIndex(it => it.filePath === root.currentWallpaperPath);
            grid.currentIndex = activeIdx >= 0 ? activeIdx : 0;
        }
    }

    onSearchQueryChanged: filterDebounce.restart()
    onSortModeChanged: root.applyFilterAndSort()

    Timer {
        id: filterDebounce
        interval: 80
        repeat: false
        onTriggered: root.applyFilterAndSort()
    }

    Timer {
        id: rebuildDebounce
        interval: 30
        repeat: false
        onTriggered: {
            root.rebuildItems();
            if (liveFolderModel.count > 0) root.regenerateThumbnails(false);
        }
    }

    FolderListModel {
        id: liveFolderModel
        folder: `file://${root.liveDir}`
        caseSensitive: false
        nameFilters: Images.validLiveExtensions.map(ext => `*.${ext}`)
        showDirs: false
        showDotAndDotDot: false
        showOnlyReadable: true
        sortField: FolderListModel.Time
        sortReversed: false
        onCountChanged: rebuildDebounce.restart()
        onStatusChanged: {
            if (status === FolderListModel.Ready) rebuildDebounce.restart();
        }
    }

    ListModel {
        id: filteredModel
    }

    Process {
        id: deleteProc
        property string filePath: ""
        function deleteFile(path) {
            filePath = path;
            command = ["gio", "trash", path];
            running = true;
        }
        onExited: (exitCode) => {
            if (exitCode !== 0) console.log("[LiveWallpaperGrid] Error deleting file:", filePath);
        }
    }

    Connections {
        target: Config.options?.wallpaperSelector ?? null
        function onSortModeChanged() {
            const next = Config.options.wallpaperSelector?.sortMode;
            if (next && root.sortMode !== next) root.sortMode = next;
        }
    }

    Component.onCompleted: {
        if (liveFolderModel.count > 0) {
            root.rebuildItems();
            root.regenerateThumbnails(false);
        } else {
            rebuildDebounce.restart();
        }
    }

    // Dismiss overlay for context menu
    MouseArea {
        anchors.fill: parent
        visible: contextMenu.open
        z: 105
        hoverEnabled: true
        acceptedButtons: Qt.LeftButton | Qt.RightButton
        onClicked: contextMenu.open = false
    }

    BouncyPopup {
        id: contextMenu
        transformOrigin: Item.TopLeft
        z: 110

        property string targetPath: ""
        property real targetX: 0
        property real targetY: 0

        x: Math.max(8, Math.min(root.width - width - 8, targetX))
        y: Math.max(8, Math.min(root.height - height - 8, targetY))
        width: 210
        implicitHeight: ctxCol.implicitHeight + 16

        Rectangle {
            anchors.fill: parent
            anchors.margins: 4
            color: Appearance.colors.colLayer1
            radius: Appearance.rounding.normal
            border.width: 1
            border.color: Appearance.colors.colLayer0Border

            StyledRectangularShadow {
                target: parent
            }

            ColumnLayout {
                id: ctxCol
                anchors { fill: parent; margins: 6 }
                spacing: 4

                RippleButton {
                    Layout.fillWidth: true
                    implicitHeight: 36
                    buttonRadius: Appearance.rounding.small
                    colBackground: Appearance.colors.colSecondaryContainer
                    onClicked: {
                        contextMenu.open = false;
                        root.wallpaperSelected(contextMenu.targetPath);
                    }
                    contentItem: RowLayout {
                        anchors { fill: parent; leftMargin: 10; rightMargin: 10 }
                        spacing: 8
                        MaterialSymbol {
                            text: "play_arrow"
                            iconSize: Appearance.font.pixelSize.normal
                            color: Appearance.colors.colOnSecondaryContainer
                        }
                        StyledText {
                            Layout.fillWidth: true
                            text: Translation.tr("Apply")
                            font.pixelSize: Appearance.font.pixelSize.small
                            color: Appearance.colors.colOnSecondaryContainer
                        }
                    }
                }

                RippleButton {
                    Layout.fillWidth: true
                    implicitHeight: 36
                    buttonRadius: Appearance.rounding.small
                    colBackground: Appearance.colors.colErrorContainer
                    onClicked: {
                        contextMenu.open = false;
                        deleteProc.deleteFile(contextMenu.targetPath);
                    }
                    contentItem: RowLayout {
                        anchors { fill: parent; leftMargin: 10; rightMargin: 10 }
                        spacing: 8
                        MaterialSymbol {
                            text: "delete"
                            iconSize: Appearance.font.pixelSize.normal
                            color: Appearance.colors.colOnErrorContainer
                        }
                        StyledText {
                            Layout.fillWidth: true
                            text: Translation.tr("Delete wallpaper")
                            font.pixelSize: Appearance.font.pixelSize.small
                            color: Appearance.colors.colOnErrorContainer
                        }
                    }
                }
            }
        }
    }

    ColumnLayout {
        anchors.fill: parent
        spacing: 8

        // Always-visible compact control bar (stays dimmed & inactive when no live wallpaper is set)
        Rectangle {
            id: statusBanner
            readonly property bool isInactive: !LiveWallpaper.powerSaverActive && !LiveWallpaper.hasVideoWallpaper
            Layout.fillWidth: true
            Layout.leftMargin: 12
            Layout.rightMargin: 12
            implicitHeight: 42
            radius: Appearance.rounding.normal
            opacity: statusBanner.isInactive ? 0.58 : 1.0
            color: LiveWallpaper.powerSaverActive
                ? ColorUtils.transparentize(Appearance.colors.colTertiaryContainer, 0.15)
                : statusBanner.isInactive
                    ? ColorUtils.transparentize(Appearance.colors.colLayer1, 0.25)
                    : Appearance.colors.colLayer1
            border.width: 1
            border.color: Appearance.colors.colLayer0Border

            Behavior on opacity {
                NumberAnimation { duration: 150; easing.type: Easing.OutCubic }
            }

            RowLayout {
                anchors { fill: parent; leftMargin: 12; rightMargin: 8 }
                spacing: 8

                MaterialSymbol {
                    text: LiveWallpaper.powerSaverActive
                        ? "energy_savings_leaf"
                        : statusBanner.isInactive
                            ? "play_circle"
                            : LiveWallpaper.paused
                                ? "pause_circle"
                                : "play_circle"
                    iconSize: Appearance.font.pixelSize.larger
                    fill: statusBanner.isInactive ? 0 : 1
                    color: LiveWallpaper.powerSaverActive
                        ? Appearance.colors.colOnTertiaryContainer
                        : statusBanner.isInactive
                            ? Appearance.colors.colSubtext
                            : Appearance.colors.colPrimary
                }

                StyledText {
                    Layout.fillWidth: true
                    elide: Text.ElideMiddle
                    font.pixelSize: Appearance.font.pixelSize.small
                    color: LiveWallpaper.powerSaverActive
                        ? Appearance.colors.colOnTertiaryContainer
                        : statusBanner.isInactive
                            ? Appearance.colors.colSubtext
                            : Appearance.colors.colOnLayer1
                    text: LiveWallpaper.powerSaverActive
                        ? Translation.tr("Power Saver active: live wallpapers are stopped")
                        : statusBanner.isInactive
                            ? Translation.tr("No live wallpaper active")
                            : LiveWallpaper.wallpaperPath.split("/").pop()
                }

                RippleButton {
                    visible: LiveWallpaper.powerSaverActive
                    implicitHeight: 28
                    implicitWidth: balancedLabel.implicitWidth + 20
                    buttonRadius: height / 2
                    colBackground: Appearance.colors.colPrimary
                    onClicked: PowerProfiles.profile = PowerProfile.Balanced
                    contentItem: StyledText {
                        id: balancedLabel
                        anchors.centerIn: parent
                        text: Translation.tr("Switch to Balanced")
                        font.pixelSize: Appearance.font.pixelSize.smaller
                        color: Appearance.colors.colOnPrimary
                    }
                }

                RippleButton {
                    visible: !LiveWallpaper.powerSaverActive
                    enabled: LiveWallpaper.available && !statusBanner.isInactive
                    opacity: enabled ? 1.0 : 0.45
                    implicitHeight: 28
                    implicitWidth: toggleRow.implicitWidth + 20
                    buttonRadius: height / 2
                    colBackground: statusBanner.isInactive
                        ? Appearance.colors.colLayer2
                        : Appearance.colors.colSecondaryContainer
                    onClicked: LiveWallpaper.toggle()
                    contentItem: RowLayout {
                        id: toggleRow
                        anchors.centerIn: parent
                        spacing: 4
                        MaterialSymbol {
                            text: (!statusBanner.isInactive && LiveWallpaper.userPaused) ? "play_arrow" : "pause"
                            iconSize: Appearance.font.pixelSize.normal
                            color: statusBanner.isInactive
                                ? Appearance.colors.colSubtext
                                : Appearance.colors.colOnSecondaryContainer
                        }
                        StyledText {
                            text: (!statusBanner.isInactive && LiveWallpaper.userPaused) ? Translation.tr("Resume") : Translation.tr("Pause")
                            font.pixelSize: Appearance.font.pixelSize.smaller
                            color: statusBanner.isInactive
                                ? Appearance.colors.colSubtext
                                : Appearance.colors.colOnSecondaryContainer
                        }
                    }
                }
            }
        }

        // Static average blur toggle row (placed directly under statusBanner so it never overlaps bottom search bar)
        Rectangle {
            id: staticBlurBanner
            Layout.fillWidth: true
            Layout.leftMargin: 12
            Layout.rightMargin: 12
            implicitHeight: 44
            radius: Appearance.rounding.normal
            color: Appearance.colors.colLayer1
            border.width: 1
            border.color: Appearance.colors.colLayer0Border

            MouseArea {
                anchors.fill: parent
                cursorShape: Qt.PointingHandCursor
                onClicked: LiveWallpaper.setStaticBlur(!LiveWallpaper.staticBlurEnabled)
            }

            RowLayout {
                anchors { fill: parent; leftMargin: 12; rightMargin: 10 }
                spacing: 8

                MaterialSymbol {
                    text: LiveWallpaper.staticBlurComputing ? "hourglass_top" : "blur_on"
                    iconSize: Appearance.font.pixelSize.larger
                    fill: LiveWallpaper.staticBlurEnabled ? 1 : 0
                    color: LiveWallpaper.staticBlurEnabled
                        ? Appearance.colors.colPrimary
                        : Appearance.colors.colSubtext
                }

                ColumnLayout {
                    Layout.fillWidth: true
                    spacing: 0

                    StyledText {
                        Layout.fillWidth: true
                        text: Translation.tr("Static blur")
                        font.pixelSize: Appearance.font.pixelSize.small
                        font.weight: Font.Medium
                        color: Appearance.colors.colOnLayer1
                        elide: Text.ElideRight
                    }

                    StyledText {
                        Layout.fillWidth: true
                        font.pixelSize: Appearance.font.pixelSize.smaller - 1
                        color: Appearance.colors.colSubtext
                        elide: Text.ElideRight
                        text: LiveWallpaper.staticBlurComputing
                            ? Translation.tr("Calculating average blur...")
                            : Translation.tr("Good for static live wallpapers, improves battery life")
                    }
                }

                StyledSwitch {
                    checked: LiveWallpaper.staticBlurEnabled
                    onClicked: LiveWallpaper.setStaticBlur(checked)
                }
            }
        }

        StyledIndeterminateProgressBar {
            Layout.fillWidth: true
            Layout.leftMargin: 12
            Layout.rightMargin: 12
            visible: root.thumbnailsGenerating
        }

        Item {
            Layout.fillWidth: true
            Layout.fillHeight: true

            StyledGridView {
                id: grid
                anchors.fill: parent
                visible: filteredModel.count > 0
                cellWidth: width / root.columns
                cellHeight: cellWidth / root.previewCellAspectRatio
                interactive: true
                acceptedButtons: Qt.NoButton
                clip: true
                keyNavigationWraps: true
                boundsBehavior: Flickable.StopAtBounds
                ScrollBar.vertical: StyledScrollBar {}
                model: filteredModel
                property int currentIndex: 0

                delegate: Item {
                    id: cell
                    required property int index
                    required property string fileName
                    required property string filePath
                    required property string formatBadge

                    width: grid.cellWidth
                    height: grid.cellHeight

                    readonly property bool isActive: cell.filePath === root.currentWallpaperPath
                    readonly property bool isSelected: cell.index === grid.currentIndex || cellMouse.containsMouse

                    Rectangle {
                        id: cardBg
                        anchors.fill: parent
                        anchors.margins: Appearance.sizes.wallpaperSelectorItemMargins
                        radius: Appearance.rounding.normal
                        color: cell.isSelected
                            ? Appearance.colors.colPrimary
                            : cell.isActive
                                ? Appearance.colors.colSecondaryContainer
                                : ColorUtils.transparentize(Appearance.colors.colPrimaryContainer)

                        Behavior on color {
                            animation: Appearance.animation.elementMoveFast.colorAnimation.createObject(this)
                        }

                        ColumnLayout {
                            anchors.fill: parent
                            anchors.margins: Appearance.sizes.wallpaperSelectorItemPadding
                            spacing: 4

                            Item {
                                Layout.fillWidth: true
                                Layout.fillHeight: true

                                ClippingRectangle {
                                    anchors.fill: parent
                                    radius: Appearance.rounding.small
                                    color: Appearance.colors.colLayer2

                                    MaterialSymbol {
                                        anchors.centerIn: parent
                                        visible: thumbImg.status !== Image.Ready
                                        text: "movie"
                                        iconSize: 36
                                        color: Appearance.colors.colSubtext
                                        opacity: 0.6
                                    }

                                    Image {
                                        id: thumbImg
                                        anchors.fill: parent
                                        fillMode: Image.PreserveAspectCrop
                                        asynchronous: true
                                        cache: true
                                        smooth: true
                                        source: WallpaperCache.thumbMap[cell.filePath] ? `file://${WallpaperCache.thumbMap[cell.filePath]}` : ""
                                        sourceSize.width: Math.max(1, Math.round(parent.width))
                                        sourceSize.height: Math.max(1, Math.round(parent.height))
                                        opacity: status === Image.Ready ? 1 : 0
                                        Behavior on opacity {
                                            enabled: thumbImg.status !== Image.Ready
                                            NumberAnimation { duration: 100 }
                                        }
                                        Connections {
                                            target: WallpaperCache
                                            function onThumbnailReady(fp) {
                                                if (fp === cell.filePath) {
                                                    const ready = WallpaperCache.thumbMap[cell.filePath];
                                                    if (ready) {
                                                        const u = `file://${ready}`;
                                                        if (thumbImg.source.toString() !== u) {
                                                            thumbImg.source = u;
                                                        }
                                                    }
                                                }
                                            }
                                        }
                                    }

                                    // Active state badge (top-left)
                                    Rectangle {
                                        visible: cell.isActive
                                        anchors { top: parent.top; left: parent.left; margins: 6 }
                                        width: 24
                                        height: 24
                                        radius: 12
                                        color: LiveWallpaper.powerSaverActive
                                            ? Appearance.colors.colTertiaryContainer
                                            : Appearance.colors.colPrimary

                                        MaterialSymbol {
                                            anchors.centerIn: parent
                                            text: LiveWallpaper.powerSaverActive
                                                ? "energy_savings_leaf"
                                                : LiveWallpaper.paused
                                                    ? "pause"
                                                    : "play_arrow"
                                            iconSize: 15
                                            fill: 1
                                            color: LiveWallpaper.powerSaverActive
                                                ? Appearance.colors.colOnTertiaryContainer
                                                : Appearance.colors.colOnPrimary
                                        }
                                    }

                                    // Format badge pill (top-right)
                                    Rectangle {
                                        anchors { top: parent.top; right: parent.right; margins: 6 }
                                        height: 20
                                        width: badgeText.implicitWidth + 12
                                        radius: 10
                                        color: Qt.rgba(0, 0, 0, 0.62)

                                        StyledText {
                                            id: badgeText
                                            anchors.centerIn: parent
                                            text: cell.formatBadge
                                            font.pixelSize: 10
                                            font.weight: Font.DemiBold
                                            color: "#ffffff"
                                        }
                                    }
                                }
                            }

                            StyledText {
                                Layout.fillWidth: true
                                Layout.leftMargin: 10
                                Layout.rightMargin: 10
                                horizontalAlignment: Text.AlignHCenter
                                elide: Text.ElideRight
                                font.pixelSize: Appearance.font.pixelSize.smaller
                                text: cell.fileName
                                color: cell.isSelected
                                    ? Appearance.colors.colOnPrimary
                                    : cell.isActive
                                        ? Appearance.colors.colOnSecondaryContainer
                                        : Appearance.colors.colOnLayer0
                            }
                        }
                    }

                    MouseArea {
                        id: cellMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        acceptedButtons: Qt.LeftButton | Qt.RightButton
                        onEntered: grid.currentIndex = cell.index
                        onClicked: (mouse) => {
                            if (mouse.button === Qt.RightButton) {
                                const pos = cellMouse.mapToItem(root, mouse.x, mouse.y);
                                contextMenu.targetPath = cell.filePath;
                                contextMenu.targetX = pos.x;
                                contextMenu.targetY = pos.y;
                                contextMenu.open = true;
                                return;
                            }
                            grid.currentIndex = cell.index;
                            if (!Config.options.background.enableWallpaperPreview) {
                                root.wallpaperSelected(cell.filePath);
                            }
                        }
                        onDoubleClicked: (mouse) => {
                            if (mouse.button === Qt.LeftButton) {
                                root.wallpaperSelected(cell.filePath);
                            }
                        }
                    }
                }

                layer.enabled: true
                layer.effect: OpacityMask {
                    maskSource: Rectangle {
                        width: grid.width
                        height: grid.height
                        radius: Appearance.rounding.screenRounding + 5
                    }
                }
            }

            // Empty state
            ColumnLayout {
                anchors.centerIn: parent
                visible: filteredModel.count === 0
                spacing: 8

                MaterialSymbol {
                    Layout.alignment: Qt.AlignHCenter
                    text: "video_library"
                    iconSize: 48
                    color: Appearance.colors.colSubtext
                    opacity: 0.7
                }
                StyledText {
                    Layout.alignment: Qt.AlignHCenter
                    text: root.searchQuery.trim().length > 0
                        ? Translation.tr("No live wallpapers match your search")
                        : Translation.tr("No live wallpapers found in Wallpapers folder")
                    font.pixelSize: Appearance.font.pixelSize.normal
                    color: Appearance.colors.colOnLayer1
                }
                StyledText {
                    Layout.alignment: Qt.AlignHCenter
                    text: `${Translation.tr("Supported formats")}: MP4, WEBM, MKV, AVI, MOV, GIF, M4V, OGV`
                    font.pixelSize: Appearance.font.pixelSize.smaller
                    color: Appearance.colors.colSubtext
                }
            }
        }
    }
}
