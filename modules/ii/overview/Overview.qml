import qs
import qs.services
import qs.modules.common
import qs.modules.common.widgets
import Qt.labs.synchronizer
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import Quickshell.Hyprland

Scope {
    id: overviewScope
    property bool dontAutoCancelSearch: false
    property string pendingSearchText: ""
    property bool panelLoaded: GlobalStates.overviewOpen

    Connections {
        target: GlobalStates
        function onOverviewOpenChanged() {
            if (GlobalStates.overviewOpen) {
                prewarmTimer.stop();
                overviewScope.panelLoaded = true;
            } else {
                overviewScope.dontAutoCancelSearch = false;
            }
        }
    }

    Timer {
        id: prewarmTimer
        interval: 600
        repeat: false
        running: !overviewScope.panelLoaded
        onTriggered: {
            overviewScope.panelLoaded = true;
        }
    }

    Loader {
        id: panelLoader
        active: overviewScope.panelLoaded

        sourceComponent: PanelWindow {
            id: panelWindow
            property string searchingText: ""
            property bool isClosing: false
            onSearchingTextChanged: {
                if (GlobalStates.overviewOpen && !panelWindow.isClosing) {
                    panelWindow.syncOverviewVisibility(true);
                }
            }
            readonly property HyprlandMonitor monitor: Hyprland.monitorFor(panelWindow.screen)
            readonly property bool barCenterOnly: Config.options.bar.layouts.leftLayout.length === 0
                && Config.options.bar.layouts.rightLayout.length === 0
                && !Config.options.bar.vertical

            readonly property bool barOverlapActive: panelWindow.barCenterOnly
                && Config.options.bar.centerOnlyReserveFrame
                && !Config.options.bar.bottom
                && !Config.options.bar.autoHide.enable
            property bool monitorIsFocused: (Hyprland.focusedMonitor?.id == monitor?.id)
            visible: GlobalStates.overviewOpen || panelWindow.isClosing || columnLayout.opacity > 0.005

            WlrLayershell.namespace: "quickshell:overview"
            WlrLayershell.layer: WlrLayer.Top
            WlrLayershell.keyboardFocus: GlobalStates.overviewOpen ? WlrKeyboardFocus.OnDemand : WlrKeyboardFocus.None
            color: "transparent"

            // While a window preview is being dragged, take input over the whole screen.
            // Otherwise the pointer leaves the mask, Hyprland ends the focus grab and the overview closes.
            readonly property bool windowDragging: (overviewLoader.item?.draggingFromWorkspace ?? -1) !== -1
            mask: Region {
                item: GlobalStates.overviewOpen ? (panelWindow.windowDragging ? fullscreenMask : columnMask) : null
                Region {
                    item: GlobalStates.overviewOpen && searchWidget.clipboardPopover.visible ? searchWidget.clipboardPopover : null
                }
            }

            anchors {
                top: true
                bottom: true
                left: true
                right: true
            }

            function syncOverviewVisibility(animate) {
                const shouldShow = panelWindow.searchingText === "";
                overviewShowAnim.stop();
                overviewHideAnim.stop();
                if (!animate) {
                    overviewLoader.opacity = shouldShow ? 1 : 0;
                    overviewLoader.scale = shouldShow ? 1.0 : 0.94;
                    overviewSlide.y = shouldShow ? 0 : -10;
                    return;
                }
                if (shouldShow) {
                    if (overviewLoader.opacity <= 0.005) {
                        overviewLoader.opacity = 0;
                        overviewLoader.scale = 0.93;
                        overviewSlide.y = -12;
                    }
                    overviewShowAnim.start();
                } else {
                    overviewHideAnim.start();
                }
            }

            function playOpen() {
                const wasHidden = !panelWindow.visible || columnLayout.opacity <= 0.005;
                closeAnim.stop();
                panelWindow.isClosing = false;
                if (overviewScope.pendingSearchText !== "") {
                    const text = overviewScope.pendingSearchText;
                    overviewScope.pendingSearchText = "";
                    searchWidget.disableExpandAnimation();
                    panelWindow.setSearchingText(text);
                    Qt.callLater(() => searchWidget.enableExpandAnimation());
                } else if (!overviewScope.dontAutoCancelSearch) {
                    searchWidget.disableExpandAnimation();
                    searchWidget.cancelSearch();
                    Qt.callLater(() => searchWidget.enableExpandAnimation());
                }
                panelWindow.syncOverviewVisibility(false);
                GlobalFocusGrab.addDismissable(panelWindow);
                searchWidget.focusSearchInput();
                if (wasHidden) {
                    columnLayout.opacity = 0;
                    columnLayout.scale = 0.94;
                    slideTranslate.y = -18;
                    Qt.callLater(() => {
                        if (GlobalStates.overviewOpen) {
                            searchWidget.focusSearchInput();
                            openAnim.start();
                        }
                    });
                } else {
                    openAnim.start();
                }
            }

            function playClose() {
                openAnim.stop();
                overviewScope.dontAutoCancelSearch = false;
                GlobalFocusGrab.removeDismissable(panelWindow);
                panelWindow.isClosing = true;
                closeAnim.start();
            }

            Component.onCompleted: {
                if (GlobalStates.overviewOpen) {
                    panelWindow.playOpen();
                }
            }

            Component.onDestruction: {
                GlobalFocusGrab.removeDismissable(panelWindow);
            }

            Connections {
                target: GlobalStates
                function onOverviewOpenChanged() {
                    if (GlobalStates.overviewOpen) {
                        panelWindow.playOpen();
                    } else {
                        panelWindow.playClose();
                    }
                }
            }

            Connections {
                target: GlobalFocusGrab
                function onDismissed() {
                    GlobalStates.overviewOpen = false;
                }
            }
            implicitWidth: columnLayout.implicitWidth
            implicitHeight: columnLayout.implicitHeight

            function setSearchingText(text) {
                searchWidget.setSearchingText(text);
                searchWidget.focusFirstItem();
            }

            Item {
                id: fullscreenMask
                anchors.fill: parent
            }

            // Unscaled stand-in for columnLayout. Region ignores the open-animation scale,
            // so masking columnLayout directly leaves its outer edges unclickable.
            Item {
                id: columnMask
                x: columnLayout.x
                y: columnLayout.y
                width: columnLayout.width
                height: columnLayout.height
            }

            ParallelAnimation {
                id: openAnim
                NumberAnimation {
                    target: columnLayout
                    property: "opacity"
                    to: 1
                    duration: 220
                    easing.type: Easing.OutCubic
                }
                NumberAnimation {
                    target: columnLayout
                    property: "scale"
                    to: 1.0
                    duration: 280
                    easing.type: Easing.BezierSpline
                    easing.bezierCurve: Appearance.animationCurves.emphasizedDecel
                }
                NumberAnimation {
                    target: slideTranslate
                    property: "y"
                    to: 0
                    duration: 280
                    easing.type: Easing.BezierSpline
                    easing.bezierCurve: Appearance.animationCurves.emphasizedDecel
                }
            }

            ParallelAnimation {
                id: closeAnim
                NumberAnimation {
                    target: columnLayout
                    property: "opacity"
                    to: 0
                    duration: 175
                    easing.type: Easing.OutCubic
                }
                NumberAnimation {
                    target: columnLayout
                    property: "scale"
                    to: 0.95
                    duration: 190
                    easing.type: Easing.BezierSpline
                    easing.bezierCurve: Appearance.animationCurves.standard
                }
                NumberAnimation {
                    target: slideTranslate
                    property: "y"
                    to: -14
                    duration: 190
                    easing.type: Easing.BezierSpline
                    easing.bezierCurve: Appearance.animationCurves.standard
                }
                onFinished: {
                    if (!GlobalStates.overviewOpen) {
                        panelWindow.isClosing = false;
                        searchWidget.disableExpandAnimation();
                        searchWidget.cancelSearch();
                    }
                }
            }

            ParallelAnimation {
                id: overviewShowAnim
                NumberAnimation {
                    target: overviewLoader
                    property: "opacity"
                    to: 1
                    duration: 220
                    easing.type: Easing.OutCubic
                }
                NumberAnimation {
                    target: overviewLoader
                    property: "scale"
                    to: 1.0
                    duration: 380
                    easing.type: Easing.BezierSpline
                    easing.bezierCurve: Appearance.animationCurves.expressiveDefaultSpatial
                }
                NumberAnimation {
                    target: overviewSlide
                    property: "y"
                    to: 0
                    duration: 380
                    easing.type: Easing.BezierSpline
                    easing.bezierCurve: Appearance.animationCurves.expressiveDefaultSpatial
                }
            }

            ParallelAnimation {
                id: overviewHideAnim
                NumberAnimation {
                    target: overviewLoader
                    property: "opacity"
                    to: 0
                    duration: 160
                    easing.type: Easing.OutCubic
                }
                NumberAnimation {
                    target: overviewLoader
                    property: "scale"
                    to: 0.94
                    duration: 180
                    easing.type: Easing.BezierSpline
                    easing.bezierCurve: Appearance.animationCurves.standard
                }
                NumberAnimation {
                    target: overviewSlide
                    property: "y"
                    to: -10
                    duration: 180
                    easing.type: Easing.BezierSpline
                    easing.bezierCurve: Appearance.animationCurves.standard
                }
            }

            Item {
                id: columnLayout
                visible: opacity > 0.005
                opacity: 0
                scale: 0.94
                transformOrigin: Item.Top
                transform: Translate {
                    id: slideTranslate
                    y: -18
                }
                anchors {
                    horizontalCenter: parent.horizontalCenter
                    top: parent.top
                    topMargin: panelWindow.barOverlapActive
                        ? Appearance.sizes.barHeight - Config.options.bar.frameThickness
                        : 0
                }
                implicitWidth: Math.max(searchWidget.implicitWidth, overviewLoader.visible ? overviewLoader.implicitWidth : 0)
                implicitHeight: Math.max(searchWidget.implicitHeight, overviewLoader.visible ? (overviewLoader.y + overviewLoader.implicitHeight) : 0)
                width: implicitWidth
                height: implicitHeight

                Keys.onPressed: event => {
                    if (event.key === Qt.Key_Escape) {
                        GlobalStates.overviewOpen = false;
                    } else if (event.key === Qt.Key_Left) {
                        if (!panelWindow.searchingText)
                            Hyprland.dispatch("workspace r-1");
                    } else if (event.key === Qt.Key_Right) {
                        if (!panelWindow.searchingText)
                            Hyprland.dispatch("workspace r+1");
                    }
                }

                SearchWidget {
                    id: searchWidget
                    z: 2
                    anchors.top: parent.top
                    anchors.horizontalCenter: parent.horizontalCenter
                    Synchronizer on searchingText {
                        property alias source: panelWindow.searchingText
                    }
                }

                Loader {
                    id: overviewLoader
                    z: 1
                    anchors.horizontalCenter: parent.horizontalCenter
                    y: searchWidget.collapsedHeight - 8
                    active: (GlobalStates.overviewOpen || panelWindow.isClosing) && (Config?.options.overview.enable ?? true)
                    opacity: 1
                    scale: 1
                    visible: opacity > 0.005
                    transformOrigin: Item.Top
                    transform: Translate {
                        id: overviewSlide
                        y: 0
                    }
                    sourceComponent: (Config?.options.overview.style ?? "default") === "niri" ? niriComponent : defaultComponent

                    Component {
                        id: defaultComponent
                        OverviewWidget {
                            screen: panelWindow.screen
                            captureLive: GlobalStates.overviewOpen && panelWindow.searchingText === ""
                        }
                    }

                    Component {
                        id: niriComponent
                        NiriOverview {
                            screen: panelWindow.screen
                            panelWindow: panelWindow
                            captureLive: GlobalStates.overviewOpen && panelWindow.searchingText === ""
                        }
                    }
                }
            }
        }
    }

    function openWithSearch(prefix) {
        overviewScope.dontAutoCancelSearch = true;
        if (panelLoader.item) {
            panelLoader.item.setSearchingText(prefix);
        } else {
            overviewScope.pendingSearchText = prefix;
        }
        GlobalStates.overviewOpen = true;
    }

    function toggleClipboard() {
        if (GlobalStates.overviewOpen && overviewScope.dontAutoCancelSearch) {
            GlobalStates.overviewOpen = false;
            return;
        }
        overviewScope.openWithSearch(Config.options.search.prefix.clipboard);
    }

    function toggleEmojis() {
        if (GlobalStates.overviewOpen && overviewScope.dontAutoCancelSearch) {
            GlobalStates.overviewOpen = false;
            return;
        }
        overviewScope.openWithSearch(Config.options.search.prefix.emojis);
    }

    function toggleSymbols() {
        if (GlobalStates.overviewOpen && overviewScope.dontAutoCancelSearch) {
            GlobalStates.overviewOpen = false;
            return;
        }
        overviewScope.openWithSearch(Config.options.search.prefix.symbols);
    }

    IpcHandler {
        target: "search"

        function toggle() {
            GlobalStates.overviewOpen = !GlobalStates.overviewOpen;
        }
        function workspacesToggle() {
            GlobalStates.overviewOpen = !GlobalStates.overviewOpen;
        }
        function close() {
            GlobalStates.overviewOpen = false;
        }
        function open() {
            GlobalStates.overviewOpen = true;
        }
        function toggleReleaseInterrupt() {
            GlobalStates.superReleaseMightTrigger = false;
        }
        function clipboardToggle() {
            overviewScope.toggleClipboard();
        }
    }

    CompositorGlobalShortcut {
        name: "searchToggle"
        description: "Toggles search on press"

        onPressed: {
            GlobalStates.overviewOpen = !GlobalStates.overviewOpen;
        }
    }
    CompositorGlobalShortcut {
        name: "overviewWorkspacesClose"
        description: "Closes overview on press"

        onPressed: {
            GlobalStates.overviewOpen = false;
        }
    }
    CompositorGlobalShortcut {
        name: "overviewWorkspacesToggle"
        description: "Toggles overview on press"

        onPressed: {
            GlobalStates.overviewOpen = !GlobalStates.overviewOpen;
        }
    }
    CompositorGlobalShortcut {
        name: "searchToggleRelease"
        description: "Toggles search on release"

        onPressed: {
            GlobalStates.superReleaseMightTrigger = true;
        }

        onReleased: {
            if (!GlobalStates.superReleaseMightTrigger) {
                GlobalStates.superReleaseMightTrigger = true;
                return;
            }
            GlobalStates.overviewOpen = !GlobalStates.overviewOpen;
        }
    }
    CompositorGlobalShortcut {
        name: "searchToggleReleaseInterrupt"
        description: "Interrupts possibility of search being toggled on release. " + "This is necessary because GlobalShortcut.onReleased in quickshell triggers whether or not you press something else while holding the key. " + "To make sure this works consistently, use binditn = MODKEYS, catchall in an automatically triggered submap that includes everything."

        onPressed: {
            GlobalStates.superReleaseMightTrigger = false;
        }
    }
    CompositorGlobalShortcut {
        name: "overviewClipboardToggle"
        description: "Toggle clipboard query on overview widget"

        onPressed: {
            overviewScope.toggleClipboard();
        }
    }

    CompositorGlobalShortcut {
        name: "overviewEmojiToggle"
        description: "Toggle emoji query on overview widget"

        onPressed: {
            overviewScope.toggleEmojis();
        }
    }

    CompositorGlobalShortcut {
        name: "overviewSymbolsToggle"
        description: "Toggle material symbols search on overview widget"

        onPressed: {
            overviewScope.toggleSymbols();
        }
    }
}