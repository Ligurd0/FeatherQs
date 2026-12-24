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
            property bool isShown: false
            property bool overviewMounted: false
            property bool _didPrewarm: false
            property bool _didClipWarm: false
            onSearchingTextChanged: {
                if (GlobalStates.overviewOpen && !panelWindow.isClosing) {
                    if (panelWindow.searchingText === "" && (Config?.options.overview.enable ?? true)) {
                        panelWindow.overviewMounted = true;
                    }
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
            visible: true

            WlrLayershell.namespace: "quickshell:overview"
            WlrLayershell.layer: WlrLayer.Top
            WlrLayershell.keyboardFocus: (GlobalStates.overviewOpen && !GlobalStates.screenLocked) ? WlrKeyboardFocus.OnDemand : WlrKeyboardFocus.None
            color: "transparent"

            // While a window preview is being dragged, take input over the whole screen.
            // Otherwise the pointer leaves the mask, Hyprland ends the focus grab and the overview closes.
            readonly property bool windowDragging: (overviewLoader.item?.draggingFromWorkspace ?? -1) !== -1
            mask: Region {
                item: (GlobalStates.overviewOpen && !GlobalStates.screenLocked) ? (panelWindow.windowDragging ? fullscreenMask : columnMask) : null
                Region {
                    item: (GlobalStates.overviewOpen && !GlobalStates.screenLocked) && searchWidget.clipboardPopover.visible ? searchWidget.clipboardPopover : null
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
                        overviewLoader.scale = 0.94;
                        overviewSlide.y = -12;
                    }
                    overviewShowAnim.start();
                } else {
                    overviewHideAnim.start();
                }
            }

            Timer {
                id: overviewPrewarmTimer
                interval: 350
                repeat: false
                running: !panelWindow._didPrewarm && (Config?.options.overview.enable ?? true) && !panelWindow.overviewMounted
                onTriggered: {
                    panelWindow._didPrewarm = true;
                    panelWindow.overviewMounted = true;
                }
            }

            Timer {
                id: idleUnloadTimer
                interval: 300000
                repeat: false
                onTriggered: {
                    if (!GlobalStates.overviewOpen && !panelWindow.isShown) {
                        panelWindow.overviewMounted = false;
                    }
                }
            }

            Timer {
                id: clipboardWarmTimer
                interval: 450
                repeat: false
                running: !panelWindow._didClipWarm && !GlobalStates.overviewOpen && !panelWindow.isShown && Cliphist.entries.length > 0
                onTriggered: {
                    if (GlobalStates.overviewOpen || panelWindow.isShown || panelWindow.isClosing) return;
                    const clipPrefix = Config.options.search.prefix.clipboard;
                    if (!clipPrefix) return;
                    panelWindow._didClipWarm = true;
                    if (panelWindow.searchingText !== clipPrefix) {
                        searchWidget.disableExpandAnimation();
                        panelWindow.setSearchingText(clipPrefix);
                    }
                }
            }

            function snapHideForLock() {
                if (!panelWindow.isShown && !panelWindow.isClosing && !openAnim.running && !closeAnim.running && !GlobalStates.overviewOpen) return;
                openAnim.stop();
                closeAnim.stop();
                overviewShowAnim.stop();
                overviewHideAnim.stop();
                clipboardWarmTimer.stop();
                GlobalFocusGrab.removeDismissable(panelWindow);
                overviewScope.dontAutoCancelSearch = false;
                panelWindow.isClosing = false;
                panelWindow.isShown = false;
                columnLayout.opacity = 0;
                columnLayout.scale = 0.95;
                slideTranslate.y = -18;
            }

            function playOpen() {
                if (GlobalStates.screenLocked) return;
                const wasHidden = !panelWindow.isShown || columnLayout.opacity <= 0.005;
                clipboardWarmTimer.stop();
                idleUnloadTimer.stop();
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
                } else {
                    Qt.callLater(() => searchWidget.enableExpandAnimation());
                }
                if ((Config?.options.overview.enable ?? true) && panelWindow.searchingText === "") {
                    panelWindow.overviewMounted = true;
                }
                panelWindow.isShown = true;
                panelWindow.syncOverviewVisibility(false);
                GlobalFocusGrab.addDismissable(panelWindow);
                searchWidget.focusSearchInput();
                if (wasHidden) {
                    columnLayout.opacity = 0.01;
                    columnLayout.scale = 0.95;
                    slideTranslate.y = -18;
                    openAnim.restart();
                    Qt.callLater(() => {
                        if (GlobalStates.overviewOpen) {
                            searchWidget.focusSearchInput();
                        }
                    });
                } else {
                    openAnim.restart();
                }
            }

            function playClose() {
                if (GlobalStates.screenLocked) {
                    panelWindow.snapHideForLock();
                    return;
                }
                openAnim.stop();
                overviewShowAnim.stop();
                overviewHideAnim.stop();
                overviewScope.dontAutoCancelSearch = false;
                GlobalFocusGrab.removeDismissable(panelWindow);
                panelWindow.isClosing = true;
                closeAnim.restart();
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
                function onScreenLockedChanged() {
                    if (GlobalStates.screenLocked) {
                        panelWindow.snapHideForLock();
                        if (GlobalStates.overviewOpen) {
                            GlobalStates.overviewOpen = false;
                        }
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

            function prepareWithSearch(text) {
                searchWidget.disableExpandAnimation();
                panelWindow.setSearchingText(text);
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
                    duration: Appearance.animation.overlayFadeEnter.duration
                    easing.type: Appearance.animation.overlayFadeEnter.type
                }
                NumberAnimation {
                    target: columnLayout
                    property: "scale"
                    to: 1.0
                    duration: Appearance.animation.overlayEnter.duration
                    easing.type: Appearance.animation.overlayEnter.type
                    easing.bezierCurve: Appearance.animation.overlayEnter.bezierCurve
                }
                NumberAnimation {
                    target: slideTranslate
                    property: "y"
                    to: 0
                    duration: Appearance.animation.overlayEnter.duration
                    easing.type: Appearance.animation.overlayEnter.type
                    easing.bezierCurve: Appearance.animation.overlayEnter.bezierCurve
                }
            }

            ParallelAnimation {
                id: closeAnim
                NumberAnimation {
                    target: columnLayout
                    property: "opacity"
                    to: 0
                    duration: Appearance.animation.overlayFadeExit.duration
                    easing.type: Appearance.animation.overlayFadeExit.type
                    easing.bezierCurve: Appearance.animation.overlayFadeExit.bezierCurve
                }
                NumberAnimation {
                    target: columnLayout
                    property: "scale"
                    to: 0.95
                    duration: Appearance.animation.overlayExit.duration
                    easing.type: Appearance.animation.overlayExit.type
                    easing.bezierCurve: Appearance.animation.overlayExit.bezierCurve
                }
                NumberAnimation {
                    target: slideTranslate
                    property: "y"
                    to: -14
                    duration: Appearance.animation.overlayExit.duration
                    easing.type: Appearance.animation.overlayExit.type
                    easing.bezierCurve: Appearance.animation.overlayExit.bezierCurve
                }
                onFinished: {
                    if (!GlobalStates.overviewOpen) {
                        panelWindow.isClosing = false;
                        panelWindow.isShown = false;
                        idleUnloadTimer.restart();
                        const clipPrefix = Config.options.search.prefix.clipboard;
                        if (panelWindow.searchingText !== clipPrefix) {
                            searchWidget.disableExpandAnimation();
                            searchWidget.cancelSearch();
                            clipboardWarmTimer.interval = 250;
                            clipboardWarmTimer.restart();
                        }
                    }
                }
            }

            SequentialAnimation {
                id: overviewShowAnim
                PauseAnimation {
                    duration: Math.round(25 / Appearance.animation.speedScale)
                }
                ParallelAnimation {
                    NumberAnimation {
                        target: overviewLoader
                        property: "opacity"
                        to: 1
                        duration: Math.round(140 / Appearance.animation.speedScale)
                        easing.type: Easing.OutCubic
                    }
                    NumberAnimation {
                        target: overviewLoader
                        property: "scale"
                        to: 1.0
                        duration: Math.round(260 / Appearance.animation.speedScale)
                        easing.type: Easing.BezierSpline
                        easing.bezierCurve: Appearance.animationCurves.expressiveSmoothSpatial
                    }
                    NumberAnimation {
                        target: overviewSlide
                        property: "y"
                        to: 0
                        duration: Math.round(260 / Appearance.animation.speedScale)
                        easing.type: Easing.BezierSpline
                        easing.bezierCurve: Appearance.animationCurves.expressiveSmoothSpatial
                    }
                }
            }

            ParallelAnimation {
                id: overviewHideAnim
                NumberAnimation {
                    target: overviewLoader
                    property: "opacity"
                    to: 0
                    duration: Math.round(130 / Appearance.animation.speedScale)
                    easing.type: Easing.BezierSpline
                    easing.bezierCurve: Appearance.animationCurves.expressiveSmoothExit
                }
                NumberAnimation {
                    target: overviewLoader
                    property: "scale"
                    to: 0.95
                    duration: Math.round(170 / Appearance.animation.speedScale)
                    easing.type: Easing.BezierSpline
                    easing.bezierCurve: Appearance.animationCurves.expressiveSmoothExit
                }
                NumberAnimation {
                    target: overviewSlide
                    property: "y"
                    to: -10
                    duration: Math.round(170 / Appearance.animation.speedScale)
                    easing.type: Easing.BezierSpline
                    easing.bezierCurve: Appearance.animationCurves.expressiveSmoothExit
                }
            }

            Item {
                id: columnLayout
                visible: !GlobalStates.screenLocked && (panelWindow.isShown || opacity > 0.005)
                opacity: 0
                scale: 0.95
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
                    asynchronous: !panelWindow.isShown
                    active: panelWindow.overviewMounted && (Config?.options.overview.enable ?? true)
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
                            captureLive: GlobalStates.overviewOpen && !openAnim.running && panelWindow.searchingText === "" && !panelWindow.isClosing
                        }
                    }

                    Component {
                        id: niriComponent
                        NiriOverview {
                            screen: panelWindow.screen
                            panelWindow: panelWindow
                            captureLive: GlobalStates.overviewOpen && !openAnim.running && panelWindow.searchingText === "" && !panelWindow.isClosing
                        }
                    }
                }
            }
        }
    }

    function openWithSearch(prefix) {
        overviewScope.dontAutoCancelSearch = true;
        if (panelLoader.item) {
            panelLoader.item.prepareWithSearch(prefix);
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