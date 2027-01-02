import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import Quickshell
import Quickshell.Io
import qs
import qs.services
import qs.modules.common
import qs.modules.ii.settings.pages
import qs.modules.common.widgets
import qs.modules.common.functions as CF

Item {
    id: root
    property QtObject viewState: null
    property real contentPadding: 8
    property int currentPage: viewState ? viewState.currentPage : 0
    property bool showingProfile: viewState ? viewState.showingProfile : false
    property bool panelActive: true
    property bool isMinimal: Config.options.settings.style === "minimal"
    property bool _hasPendingTarget: GlobalStates.settingsTarget !== null
    property bool _animationsReady: false

    Timer {
        id: animReadyTimer
        interval: 250
        running: root.panelActive && root.width > 0 && !root._animationsReady
        onTriggered: root._animationsReady = true
    }

    // Pins the Quick tab wallpaper in QQuickPixmapCache while Settings is alive
    // so opening Settings or returning to Quick after LRU eviction hits in 0ms.
    Image {
        id: quickWallpaperPin
        visible: false
        asynchronous: true
        retainWhileLoading: true
        cache: !Images.isValidLiveByName(Config.options.background.wallpaperPath)
        fillMode: Image.PreserveAspectCrop
        sourceSize.width: 960
        sourceSize.height: 600
        source: Config.ready
            ? Images.displayPathForWallpaper(Config.options.background.wallpaperPath, Config.options.background.thumbnailPath)
            : ""
    }

    // Bounded LRU cache: keep at most 2 pages materialized while active, 1 when hidden in warm standby.
    readonly property int maxCachedPages: root.panelActive ? 2 : 1
    property var lruPages: [showingProfile ? -1 : currentPage]

    // Unified vertical slide transition state (Profile uses virtual slot -1).
    readonly property int activeSlot: root.showingProfile ? -1 : root.currentPage
    property int _lastActiveSlot: -999
    property bool _slotInitialized: false
    property int _holdingSlot: -999
    property int _exitingSlot: -999
    property int _pendingSlot: -999
    property int _enteringSlot: -999
    property int _deferredUnloadSlot: -999
    property int _pendingDirection: 1
    property int _transitionSeq: 0
    readonly property bool isTransitioning: root._pendingSlot !== -999 || root._enteringSlot !== -999 || root._exitingSlot !== -999
    property double _lastSwitchMs: 0
    property int _coalescedSlot: -999
    property var _compiledUrls: ({})
    property int _precompileCursor: 0
    property bool _precompileDone: false
    property var _precompileActiveComp: null

    function _markCompiled(url) {
        const key = String(url);
        if (!key || root._compiledUrls[key]) return;
        const next = Object.assign({}, root._compiledUrls);
        next[key] = true;
        root._compiledUrls = next;
    }

    function _isUrlCompiled(url) {
        return !!root._compiledUrls[String(url)];
    }

    function _precompileUrls() {
        return root.pages.map(p => p.component).concat([Qt.resolvedUrl("pages/Profile.qml")]);
    }

    Timer {
        id: precompileTimer
        interval: 16
        repeat: false
        running: Config.ready
            && root.panelActive
            && !root._precompileDone
            && root._precompileActiveComp === null
            && !root.isTransitioning
            && root._coalescedSlot === -999
        onTriggered: {
            if (!root.panelActive || root._precompileDone || root.isTransitioning || root._coalescedSlot !== -999) {
                return;
            }
            const urls = root._precompileUrls();
            while (root._precompileCursor < urls.length) {
                const cursor = root._precompileCursor;
                const isActiveSlot = (cursor === root.currentPage && !root.showingProfile)
                    || (cursor === root.pages.length && root.showingProfile);
                if (!isActiveSlot) break;
                root._precompileCursor++;
            }
            if (root._precompileCursor >= urls.length) {
                root._precompileDone = true;
                return;
            }
            const url = urls[root._precompileCursor++];
            const comp = Qt.createComponent(url, Component.Asynchronous);
            if (comp.status === Component.Ready || comp.status === Component.Error) {
                if (comp.status === Component.Ready) root._markCompiled(url);
                if (root._precompileCursor >= urls.length) {
                    root._precompileDone = true;
                } else {
                    precompileTimer.restart();
                }
                return;
            }
            root._precompileActiveComp = comp;
            const onStatus = () => {
                if (comp.status === Component.Ready || comp.status === Component.Error) {
                    if (comp.status === Component.Ready) root._markCompiled(url);
                    comp.statusChanged.disconnect(onStatus);
                    if (root._precompileActiveComp === comp) {
                        root._precompileActiveComp = null;
                    }
                    if (root._precompileCursor >= urls.length) {
                        root._precompileDone = true;
                    }
                }
            };
            comp.statusChanged.connect(onStatus);
        }
    }

    readonly property real _slideSpeedScale: Appearance.animation.speedScale
    readonly property real _slideEnterDistance: Math.round(Math.min(120, Math.max(72, contentHost.height * 0.175)))
    readonly property real _slideExitDistance: Math.round(Math.min(86, Math.max(52, contentHost.height * 0.125)))
    readonly property int _slideEnterDuration: Math.max(1, Math.round(270 / _slideSpeedScale))
    readonly property int _slideEnterOpacityDuration: Math.max(1, Math.round(95 / _slideSpeedScale))
    readonly property int _slideExitDuration: Math.max(1, Math.round(185 / _slideSpeedScale))
    readonly property int _slideExitOpacityDuration: Math.max(1, Math.round(145 / _slideSpeedScale))

    Timer {
        id: aboutRefreshTimer
        interval: 290
        repeat: false
        onTriggered: {
            if (!root.panelActive || root.showingProfile || root.pages[root.currentPage]?.id !== "about") return;
            if (SystemInfo.cpu === "") SystemInfo.refresh();
            Updates.refresh();
        }
    }

    Timer {
        id: spamCoalesceTimer
        interval: 28
        repeat: false
        onTriggered: {
            const target = root._coalescedSlot;
            root._coalescedSlot = -999;
            if (target === -999 || target !== root.activeSlot) return;
            root._commitSlotTransition(target, true);
        }
    }

    Timer {
        id: pendingFallbackTimer
        interval: 350
        repeat: false
        property int seq: 0
        onTriggered: {
            if (seq !== root._transitionSeq || root._pendingSlot === -999) return;
            const inLoader = root.loaderForSlot(root._pendingSlot);
            if (inLoader && inLoader.status === Loader.Ready && inLoader.item !== null) {
                inLoader.scrollReady = true;
                inLoader.contentSettled = true;
                root._launchPendingTransition(seq);
            } else {
                root.finishTransitionsImmediately();
            }
        }
    }

    function loaderForSlot(slot) {
        if (slot === -1) return profileLoader;
        if (slot >= 0 && slot < pagesRepeater.count) return pagesRepeater.itemAt(slot);
        return null;
    }

    function finishTransitionsImmediately() {
        spamCoalesceTimer.stop();
        root._coalescedSlot = -999;
        pendingFallbackTimer.stop();
        root._transitionSeq++;
        const staleSlots = [root._exitingSlot, root._holdingSlot, root._pendingSlot, root._enteringSlot];
        root._exitingSlot = -999;
        root._holdingSlot = -999;
        root._pendingSlot = -999;
        root._enteringSlot = -999;
        root._deferredUnloadSlot = -999;
        for (let i = 0; i < staleSlots.length; i++) {
            const slot = staleSlots[i];
            if (slot !== -999 && slot !== root.activeSlot) {
                const ldr = root.loaderForSlot(slot);
                if (ldr) ldr.animator.snapHidden();
            }
        }
        const activeLoader = root.loaderForSlot(root.activeSlot);
        if (activeLoader) {
            if (activeLoader.status === Loader.Ready && activeLoader.item !== null && activeLoader.scrollReady) {
                activeLoader.animator.snapRest();
            } else if (activeLoader.item === null) {
                activeLoader.animator.snapHidden();
            }
        }
    }

    function _scheduleReadyCheck(seq) {
        if (seq !== root._transitionSeq || root._pendingSlot === -999) return;
        const inLoader = root.loaderForSlot(root._pendingSlot);
        if (!inLoader) return;
        if (inLoader.status === Loader.Error) {
            root.finishTransitionsImmediately();
            return;
        }
        if (inLoader.status === Loader.Ready && inLoader.item !== null && inLoader.scrollReady) {
            Qt.callLater(() => {
                if (seq !== root._transitionSeq || root._pendingSlot === -999) return;
                const ldr = root.loaderForSlot(root._pendingSlot);
                if (ldr && ldr.status === Loader.Ready && ldr.item !== null && ldr.scrollReady) {
                    ldr.contentSettled = true;
                    root._launchPendingTransition(seq);
                }
            });
        }
    }

    function _launchPendingTransition(seq) {
        if (seq !== root._transitionSeq || root._pendingSlot === -999) return;
        pendingFallbackTimer.stop();
        const outSlot = root._holdingSlot;
        const inSlot = root._pendingSlot;
        const direction = root._pendingDirection;
        const outLoader = root.loaderForSlot(outSlot);
        const inLoader = root.loaderForSlot(inSlot);
        const willExit = outLoader !== null && outLoader.item !== null && outLoader.opacity >= 0.01;
        // Set _exitingSlot before clearing _holdingSlot so outgoing Loader.active never drops transiently.
        root._exitingSlot = willExit ? outSlot : -999;
        root._holdingSlot = -999;
        root._pendingSlot = -999;
        root._enteringSlot = inSlot;
        root._deferredUnloadSlot = -999;
        if (willExit) outLoader.animator.startExit(direction);
        if (inLoader) inLoader.animator.startEnter(direction);
    }

    function _onSlotExitFinished(slotIndex) {
        if (root._exitingSlot === slotIndex) {
            if (root._enteringSlot !== -999 && slotIndex !== root.activeSlot) {
                root._deferredUnloadSlot = slotIndex;
            }
            root._exitingSlot = -999;
            const ldr = root.loaderForSlot(slotIndex);
            if (ldr && !ldr.isActive) ldr.animator.snapHidden();
        }
    }

    function _onSlotEnterFinished(slotIndex) {
        if (root._enteringSlot === slotIndex) {
            root._enteringSlot = -999;
            root._deferredUnloadSlot = -999;
        }
    }

    // Built-in lightweight search state (zero idle overhead when inactive).
    property bool searchOpen: false
    property string searchQuery: ""
    property int searchSelectedIndex: 0
    readonly property bool searchHasQuery: root.searchOpen && root.searchQuery.trim().length > 0
    property var searchResults: {
        void SettingsSearchIndex.revision;
        return root.searchQuery.trim().length > 0 ? SettingsSearchIndex.search(root.searchQuery, 20) : [];
    }

    onSearchQueryChanged: root.searchSelectedIndex = 0

    function moveSearchSelection(delta) {
        const count = root.searchResults.length;
        if (count <= 0) {
            root.searchSelectedIndex = 0;
            return;
        }
        root.searchSelectedIndex = (root.searchSelectedIndex + delta + count) % count;
    }

    function touchLru(pageIdx) {
        const next = [pageIdx];
        for (let i = 0; i < root.lruPages.length && next.length < root.maxCachedPages; i++) {
            if (root.lruPages[i] !== pageIdx) next.push(root.lruPages[i]);
        }
        root.lruPages = next;
    }

    function openFileInEditor(filePath) {
        const term = Config.options.apps.terminal || "kitty";
        const cmd = 'f="$1"; term="$2"; ' +
            'if [ -n "$VISUAL" ]; then read -r -a vcmd <<< "$VISUAL"; if command -v "${vcmd[0]}" >/dev/null 2>&1; then exec "${vcmd[@]}" "$f"; fi; fi; ' +
            'def=$(xdg-mime query default text/plain 2>/dev/null); ' +
            'if [ -n "$def" ] && command -v gtk-launch >/dev/null 2>&1; then exec gtk-launch "$def" "$f"; fi; ' +
            'for e in zeditor zed code codium kate kwrite gnome-text-editor gedit mousepad subl; do ' +
            'if command -v "$e" >/dev/null 2>&1; then exec "$e" "$f"; fi; done; ' +
            'read -r -a tcmd <<< "$term"; ' +
            'for ted in "$EDITOR" nvim micro vim nano; do ' +
            'if [ -n "$ted" ] && command -v "$ted" >/dev/null 2>&1 && command -v "${tcmd[0]}" >/dev/null 2>&1; then exec "${tcmd[@]}" -e "$ted" "$f"; fi; done; ' +
            'exec xdg-open "$f"';
        Quickshell.execDetached(["bash", "-c", cmd, "--", filePath, term]);
    }

    function focusSearch() {
        root.searchOpen = true;
        Qt.callLater(() => searchField.forceActiveFocus());
    }

    function closeSearchIfOpen() {
        if (!root.searchOpen && root.searchQuery.length === 0) return false;
        root.searchQuery = "";
        root.searchSelectedIndex = 0;
        searchField.text = "";
        root.searchOpen = false;
        return true;
    }

    function activateSearchResult(entry) {
        if (!entry) return;
        root.closeSearchIfOpen();
        if (entry.kind === "page") {
            const idx = root.pages.findIndex(p => p.id === entry.pageId);
            if (idx >= 0) {
                root.currentPage = idx;
                root.showingProfile = false;
            }
            return;
        }
        root.goToTarget({
            page: entry.pageId,
            label: entry.label ?? "",
            section: entry.section ?? "",
            subsection: entry.subsection ?? ""
        });
    }

    function getSavedScroll(key) {
        if (!root.viewState || root._hasPendingTarget) return 0;
        const y = root.viewState.scrollY[key];
        return (y > 0) ? y : 0;
    }

    function savePageScroll(key, item, isReady) {
        if (!isReady) return;
        if (root.viewState && item && item.contentY !== undefined) {
            root.viewState.scrollY[key] = item.contentY;
        }
    }

    function goToTarget(target) {
        const idx = root.pages.findIndex(p => p.id === target.page);
        if (idx < 0) return;
        root._lastSwitchMs = 0;
        root.currentPage = idx;
        root.showingProfile = false;
        if (!target.label) return;

        const loader = pagesRepeater.itemAt(idx);
        if (!loader) return;
        const run = () => {
            if (loader.item && typeof loader.item.goTo === "function") {
                loader.item.goTo(target.label, target.section, target.subsection);
            }
        };
        if (loader.status === Loader.Ready && loader.item) {
            Qt.callLater(run);
        } else {
            const onceLoaded = () => {
                loader.loaded.disconnect(onceLoaded);
                Qt.callLater(run);
            };
            loader.loaded.connect(onceLoaded);
        }
    }

    Connections {
        target: GlobalStates
        function onSettingsTargetChanged() {
            const target = GlobalStates.settingsTarget;
            if (!target) return;
            root.goToTarget(target);
            GlobalStates.settingsTarget = null;
        }
    }

    onCurrentPageChanged: {
        if (root.viewState) root.viewState.currentPage = currentPage;
        if (root.pages[currentPage]?.id === "about" && root.panelActive && !root.showingProfile) {
            aboutRefreshTimer.restart();
        } else {
            aboutRefreshTimer.stop();
        }
    }

    onSearchHasQueryChanged: {
        if (root.searchHasQuery) root.finishTransitionsImmediately();
    }

    onActiveSlotChanged: {
        const newSlot = root.activeSlot;
        const oldSlot = root._lastActiveSlot;
        if (!root._slotInitialized || oldSlot === -999 || oldSlot === newSlot) {
            root._lastActiveSlot = newSlot;
            return;
        }
        root._commitSlotTransition(newSlot, false);
    }

    function _commitSlotTransition(newSlot, fromCoalesce) {
        const oldSlot = root._lastActiveSlot;
        let visualOldSlot = oldSlot;
        const oldLoader = root.loaderForSlot(oldSlot);
        if (root._holdingSlot !== -999 && (!oldLoader || oldLoader.opacity < 0.05)) {
            visualOldSlot = root._holdingSlot;
        }

        if (visualOldSlot === newSlot) {
            spamCoalesceTimer.stop();
            root._coalescedSlot = -999;
            root._lastActiveSlot = newSlot;
            root.lruPages = [newSlot];
            root.finishTransitionsImmediately();
            return;
        }

        if (!root.panelActive || root.searchHasQuery) {
            spamCoalesceTimer.stop();
            root._coalescedSlot = -999;
            root._lastActiveSlot = newSlot;
            root.lruPages = (root.panelActive && visualOldSlot !== -999 && root.maxCachedPages >= 2)
                ? [newSlot, visualOldSlot]
                : [newSlot];
            root.finishTransitionsImmediately();
            return;
        }

        const now = Date.now();
        const isRapidSpam = !fromCoalesce && (now - root._lastSwitchMs) < 55;
        root._lastSwitchMs = now;
        const probeLoader = root.loaderForSlot(newSlot);
        const alreadyLoaded = probeLoader !== null && probeLoader.status === Loader.Ready && probeLoader.item !== null;
        if (isRapidSpam && !alreadyLoaded) {
            // Keep current visible page cleanly held while user spams past intermediate uncached tabs.
            const holdLoader = root.loaderForSlot(visualOldSlot);
            const holdVisible = holdLoader !== null && holdLoader.item !== null && holdLoader.opacity >= 0.01;
            if (holdVisible) {
                holdLoader.animator.stopAll();
                if (holdLoader.opacity < 0.9) holdLoader.opacity = 1;
                root._holdingSlot = visualOldSlot;
                root._exitingSlot = -999;
                root._enteringSlot = -999;
                root._pendingSlot = -999;
                root._deferredUnloadSlot = -999;
            }
            pendingFallbackTimer.stop();
            root._transitionSeq++;
            root._coalescedSlot = newSlot;
            spamCoalesceTimer.restart();
            return;
        }
        spamCoalesceTimer.stop();
        root._coalescedSlot = -999;

        const direction = newSlot > visualOldSlot ? 1 : -1;
        pendingFallbackTimer.stop();

        const prevSlots = [root._exitingSlot, root._holdingSlot, root._pendingSlot, root._enteringSlot];
        const outLoader = root.loaderForSlot(visualOldSlot);
        if (outLoader) {
            outLoader.animator.stopAll();
            if (outLoader.opacity < 0.01) outLoader.animator.snapHidden();
        }
        const hasVisibleOutgoing = outLoader !== null && outLoader.item !== null && outLoader.opacity >= 0.01;

        // Assign _holdingSlot before clearing stale transition slots so visualOldSlot stays active.
        root._holdingSlot = hasVisibleOutgoing ? visualOldSlot : -999;
        root._deferredUnloadSlot = -999;
        root._exitingSlot = -999;
        root._enteringSlot = -999;
        root._pendingSlot = newSlot;
        root._pendingDirection = direction;
        root._transitionSeq++;
        root._lastActiveSlot = newSlot;

        for (let i = 0; i < prevSlots.length; i++) {
            const s = prevSlots[i];
            if (s !== -999 && s !== visualOldSlot && s !== newSlot) {
                const staleLoader = root.loaderForSlot(s);
                if (staleLoader) staleLoader.animator.snapHidden();
            }
        }

        root.lruPages = (visualOldSlot !== -999 && root.maxCachedPages >= 2)
            ? [newSlot, visualOldSlot]
            : [newSlot];

        const inLoader = root.loaderForSlot(newSlot);
        if (!inLoader) {
            root.finishTransitionsImmediately();
            return;
        }
        inLoader.animator.prepareEnter(direction);
        if (inLoader.status === Loader.Ready && inLoader.item !== null && inLoader.scrollReady && inLoader.contentSettled) {
            root._launchPendingTransition(root._transitionSeq);
        } else {
            pendingFallbackTimer.seq = root._transitionSeq;
            pendingFallbackTimer.restart();
            root._scheduleReadyCheck(root._transitionSeq);
        }
    }

    onPanelActiveChanged: {
        if (!root.panelActive) {
            if (root.showingProfile) {
                root.savePageScroll("profile", profileLoader.item, profileLoader.scrollReady);
            } else {
                const activeLoader = pagesRepeater.itemAt(root.currentPage);
                if (activeLoader) root.savePageScroll(String(root.currentPage), activeLoader.item, activeLoader.scrollReady);
            }
            root.finishTransitionsImmediately();
            aboutRefreshTimer.stop();
            spamCoalesceTimer.stop();
            root._coalescedSlot = -999;
            precompileTimer.stop();
            root._precompileActiveComp = null;
            root._animationsReady = false;
            animReadyTimer.stop();
            root.closeSearchIfOpen();
            // Trim LRU cache to active slot when hidden in warm standby.
            root.lruPages = [root.activeSlot];
        } else {
            root.touchLru(root.activeSlot);
            const cur = root.loaderForSlot(root.activeSlot);
            if (cur && root._pendingSlot === -999 && cur.scrollReady) cur.animator.snapRest();
            if (root.width > 0) animReadyTimer.restart();
        }
    }

    onShowingProfileChanged: {
        if (root.viewState) root.viewState.showingProfile = showingProfile;
        if (showingProfile) aboutRefreshTimer.stop();
    }

    property var pages: SettingsPages.pages

    Component.onCompleted: {
        root._lastActiveSlot = root.activeSlot;
        root._slotInitialized = true;
        root.lruPages = [root.activeSlot];
        if (GlobalStates.settingsTarget) {
            const target = GlobalStates.settingsTarget;
            GlobalStates.settingsTarget = null;
            Qt.callLater(() => {
                root.goToTarget(target);
                root._hasPendingTarget = false;
            });
        }
    }

    Component.onDestruction: {
        if (root.showingProfile) {
            root.savePageScroll("profile", profileLoader.item, profileLoader.scrollReady);
        } else {
            const activeLoader = pagesRepeater.itemAt(root.currentPage);
            if (activeLoader) root.savePageScroll(String(root.currentPage), activeLoader.item, activeLoader.scrollReady);
        }
        GlobalStates.currentPageInstance = null;
    }

    ColumnLayout {
        anchors {
            fill: parent
            margins: contentPadding
        }

        RowLayout {
            Layout.fillWidth: true
            Layout.fillHeight: true
            spacing: contentPadding

            Rectangle {
                id: navRailWrapper
                Layout.fillHeight: true
                Layout.margins: 0
                clip: true
                implicitWidth: navRail.expanded ? 224 : (isMinimal ? fab.baseSize + 16 : 112)
                color: isMinimal ? "transparent" : Appearance.colors.colLayer1
                radius: Appearance.rounding.normal

                Behavior on implicitWidth {
                    enabled: root._animationsReady
                    NumberAnimation {
                        duration: Appearance.animation.elementMoveFast.duration
                        easing.type: Appearance.animation.elementMoveFast.type
                        easing.bezierCurve: Appearance.animation.elementMoveFast.bezierCurve
                    }
                }

                NavigationRail {
                    id: navRail
                    anchors {
                        left: parent.left
                        right: parent.right
                        top: parent.top
                        bottom: parent.bottom
                        leftMargin: navRail.expanded ? 12 : (isMinimal ? 4 : 6)
                        rightMargin: navRail.expanded ? 12 : (isMinimal ? 4 : 6)
                    }
                    spacing: isMinimal ? 4 : 8
                    expanded: !root.isMinimal && (root.width > 0 ? root.width > 900 : true)

                    RowLayout {
                        z: 2
                        Layout.fillWidth: navRail.expanded
                        Layout.alignment: navRail.expanded ? Qt.AlignLeft : Qt.AlignHCenter
                        Layout.topMargin: isMinimal ? 6 : 12
                        Layout.leftMargin: 0
                        Layout.rightMargin: 0
                        spacing: 6

                        Item {
                            id: profileRowContainer
                            visible: true
                            Layout.fillWidth: navRail.expanded
                            Layout.alignment: Qt.AlignVCenter
                            implicitHeight: isMinimal ? 52 : (navRail.expanded ? 56 : 54)
                            implicitWidth: (!isMinimal && navRail.expanded) ? profileRow.implicitWidth : (isMinimal ? 52 : 54)
                            scale: profileHoverArea.pressed ? 0.96 : 1.0

                            Behavior on scale {
                                enabled: root._animationsReady
                                NumberAnimation {
                                    duration: Math.max(1, Math.round(160 / Appearance.animation.speedScale))
                                    easing.type: Easing.BezierSpline
                                    easing.bezierCurve: Appearance.animationCurves.expressiveSmoothSpatial
                                }
                            }

                            Rectangle {
                                id: profileCardBg
                                anchors.fill: parent
                                radius: root.showingProfile ? 16 : height / 2
                                color: root.showingProfile
                                    ? (profileHoverArea.containsMouse ? Appearance.colors.colPrimaryContainerHover : Appearance.colors.colPrimaryContainer)
                                    : (profileHoverArea.pressed
                                        ? Appearance.colors.colLayer1Active
                                        : (profileHoverArea.containsMouse ? Appearance.colors.colLayer1Hover : "transparent"))

                                Behavior on color {
                                    enabled: root._animationsReady
                                    ColorAnimation {
                                        duration: Math.max(1, Math.round(190 / Appearance.animation.speedScale))
                                        easing.type: Easing.OutCubic
                                    }
                                }
                                Behavior on radius {
                                    enabled: root._animationsReady
                                    NumberAnimation {
                                        duration: Math.max(1, Math.round(260 / Appearance.animation.speedScale))
                                        easing.type: Easing.BezierSpline
                                        easing.bezierCurve: Appearance.animationCurves.expressiveSmoothSpatial
                                    }
                                }
                            }

                            RowLayout {
                                id: profileRow
                                anchors {
                                    fill: parent
                                    leftMargin: (!isMinimal && navRail.expanded) ? 6 : 4
                                    rightMargin: (!isMinimal && navRail.expanded) ? 10 : 4
                                    topMargin: (!isMinimal && navRail.expanded) ? 6 : 4
                                    bottomMargin: (!isMinimal && navRail.expanded) ? 6 : 4
                                }
                                spacing: 10

                                UserAvatar {
                                    Layout.preferredWidth: (!isMinimal && navRail.expanded) ? 44 : (isMinimal ? 44 : 46)
                                    Layout.preferredHeight: (!isMinimal && navRail.expanded) ? 44 : (isMinimal ? 44 : 46)
                                    Layout.alignment: Qt.AlignVCenter
                                }

                                ColumnLayout {
                                    spacing: 2
                                    Layout.fillWidth: true
                                    Layout.minimumWidth: 0
                                    visible: !isMinimal && navRail.expanded

                                    StyledText {
                                        text: Config.options.profile.displayName === "" ? SystemInfo.username : Config.options.profile.displayName
                                        font.pixelSize: Appearance.font.pixelSize.normal
                                        color: root.showingProfile ? Appearance.colors.colOnPrimaryContainer : Appearance.colors.colOnLayer1
                                        font.weight: Font.Medium
                                        elide: Text.ElideRight
                                        Layout.fillWidth: true
                                        Layout.minimumWidth: 0

                                        Behavior on color {
                                            enabled: root._animationsReady
                                            ColorAnimation {
                                                duration: Math.max(1, Math.round(160 / Appearance.animation.speedScale))
                                                easing.type: Easing.OutCubic
                                            }
                                        }
                                    }

                                    StyledText {
                                        id: distroText
                                        font.pixelSize: Appearance.font.pixelSize.smaller
                                        color: root.showingProfile
                                            ? CF.ColorUtils.transparentize(Appearance.colors.colOnPrimaryContainer, 0.24)
                                            : Appearance.colors.colSubtext
                                        elide: Text.ElideRight
                                        Layout.fillWidth: true
                                        Layout.minimumWidth: 0

                                        text: {
                                            const d = Config.options.profile.descriptionText;
                                            if (d === "::uptime::") return Translation.tr("Up • %1").arg(DateTime.uptime);
                                            return SystemInfo.distroName;
                                        }

                                        Behavior on color {
                                            enabled: root._animationsReady
                                            ColorAnimation {
                                                duration: Math.max(1, Math.round(160 / Appearance.animation.speedScale))
                                                easing.type: Easing.OutCubic
                                            }
                                        }
                                    }
                                }
                            }

                            MouseArea {
                                id: profileHoverArea
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onPressed: root.showingProfile = !root.showingProfile
                            }

                            StyledToolTip {
                                extraVisibleCondition: false
                                alternativeVisibleCondition: profileHoverArea.containsMouse
                                text: (Config.options.profile.displayName === "" ? SystemInfo.username : Config.options.profile.displayName) + "\n" + distroText.text
                            }
                        }
                    }

                    Rectangle {
                        z: 2
                        Layout.fillWidth: navRail.expanded
                        Layout.preferredWidth: navRail.expanded ? 0 : (isMinimal ? 32 : 52)
                        Layout.preferredHeight: 2
                        implicitHeight: 2
                        Layout.alignment: Qt.AlignHCenter
                        Layout.leftMargin: navRail.expanded ? 8 : 0
                        Layout.rightMargin: navRail.expanded ? 8 : 0
                        Layout.topMargin: 2
                        Layout.bottomMargin: 2
                        radius: height / 2
                        color: Appearance.colors.colOutlineVariant
                        opacity: 0.45
                    }

                    RippleButton {
                        id: searchTriggerBtnCompact
                        z: 2
                        visible: !navRail.expanded
                        opacity: root.searchOpen ? 0.55 : 1
                        Layout.preferredWidth: isMinimal ? 32 : 34
                        Layout.preferredHeight: isMinimal ? 32 : 34
                        Layout.alignment: Qt.AlignHCenter
                        buttonRadius: 17
                        colBackground: isMinimal ? CF.ColorUtils.transparentize(Appearance.colors.colLayer1, 0.2) : Appearance.colors.colLayer2
                        colBackgroundHover: Appearance.colors.colSecondaryContainerHover
                        onClicked: root.searchOpen ? root.closeSearchIfOpen() : root.focusSearch()
                        contentItem: MaterialSymbol {
                            anchors.centerIn: parent
                            horizontalAlignment: Text.AlignHCenter
                            text: root.searchOpen ? "close" : "search"
                            iconSize: Appearance.font.pixelSize.larger
                            color: Appearance.colors.colOnLayer1
                        }
                        StyledToolTip {
                            text: Translation.tr("Search settings") + " (Ctrl+F)"
                        }
                    }

                    RowLayout {
                        z: 2
                        visible: !isMinimal
                        Layout.fillWidth: navRail.expanded
                        Layout.alignment: navRail.expanded ? Qt.AlignLeft : Qt.AlignHCenter
                        spacing: 6

                        ColumnLayout {
                            id: actionButtonsCol
                            Layout.fillWidth: navRail.expanded
                            Layout.alignment: Qt.AlignVCenter
                            spacing: 6

                            RippleButton {
                                id: fab
                                readonly property real baseSize: 56
                                readonly property real rowHeight: 42
                                property bool justCopied: false
                                Layout.fillWidth: navRail.expanded
                                Layout.preferredWidth: navRail.expanded ? 140 : baseSize
                                Layout.minimumWidth: baseSize
                                Layout.preferredHeight: navRail.expanded ? rowHeight : baseSize
                                Layout.minimumHeight: navRail.expanded ? rowHeight : baseSize
                                Layout.maximumHeight: navRail.expanded ? rowHeight : baseSize
                                Layout.bottomMargin: 0
                                padding: 0
                                buttonRadius: navRail.expanded ? 12 : 16
                                colBackground: Appearance.colors.colPrimaryContainer
                                colBackgroundHover: Appearance.colors.colPrimaryContainerHover
                                colRipple: Appearance.colors.colPrimaryContainerActive
                                downAction: () => {
                                    root.openFileInEditor(CF.FileUtils.trimFileProtocol(`${Directories.config}/illogical-impulse/config.json`));
                                }
                                altAction: () => {
                                    Quickshell.clipboardText = CF.FileUtils.trimFileProtocol(`${Directories.config}/illogical-impulse/config.json`);
                                    fab.justCopied = true;
                                    revertTextTimer.restart();
                                }
                                Timer {
                                    id: revertTextTimer
                                    interval: 1500
                                    onTriggered: fab.justCopied = false
                                }
                                contentItem: Item {
                                    Item {
                                        id: fabIconBox
                                        width: fab.baseSize
                                        height: parent.height
                                        anchors.left: parent.left
                                        MaterialSymbol {
                                            anchors.centerIn: parent
                                            horizontalAlignment: Text.AlignHCenter
                                            text: fab.justCopied ? "check" : "edit"
                                            iconSize: navRail.expanded ? 22 : 26
                                            color: Appearance.colors.colOnPrimaryContainer
                                        }
                                    }
                                    StyledText {
                                        visible: navRail.expanded
                                        anchors {
                                            left: fabIconBox.right
                                            right: parent.right
                                            rightMargin: 10
                                            verticalCenter: parent.verticalCenter
                                        }
                                        horizontalAlignment: Text.AlignLeft
                                        elide: Text.ElideRight
                                        text: fab.justCopied ? Translation.tr("Copied!") : Translation.tr("Config file")
                                        font.pixelSize: Appearance.font.pixelSize.small
                                        color: Appearance.colors.colOnPrimaryContainer
                                    }
                                }
                                StyledToolTip {
                                    text: Translation.tr("Open the shell config file\nAlternatively right-click to copy path")
                                }
                            }

                            RippleButton {
                                id: keybindsBtnExpanded
                                visible: navRail.expanded
                                Layout.fillWidth: navRail.expanded
                                Layout.preferredWidth: 140
                                Layout.preferredHeight: fab.rowHeight
                                Layout.minimumHeight: fab.rowHeight
                                Layout.maximumHeight: fab.rowHeight
                                padding: 0
                                buttonRadius: 12
                                colBackground: Appearance.colors.colSecondaryContainer
                                colBackgroundHover: Appearance.colors.colSecondaryContainerHover
                                colRipple: Appearance.colors.colSecondaryContainerActive
                                property bool justCopied: false
                                readonly property string filePath: WM.compositor === "niri"
                                    ? CF.FileUtils.trimFileProtocol(`${Directories.config}/niri/config.kdl`)
                                    : HyprlandKeybinds.defaultKeybindConfigPath
                                downAction: () => root.openFileInEditor(keybindsBtnExpanded.filePath)
                                altAction: () => {
                                    Quickshell.clipboardText = keybindsBtnExpanded.filePath;
                                    keybindsBtnExpanded.justCopied = true;
                                    keybindsRevertTimer.restart();
                                }
                                Timer {
                                    id: keybindsRevertTimer
                                    interval: 1500
                                    onTriggered: keybindsBtnExpanded.justCopied = false
                                }
                                contentItem: Item {
                                    Item {
                                        id: keybindsIconBox
                                        width: fab.baseSize
                                        height: parent.height
                                        anchors.left: parent.left
                                        MaterialSymbol {
                                            anchors.centerIn: parent
                                            horizontalAlignment: Text.AlignHCenter
                                            text: keybindsBtnExpanded.justCopied ? "check" : "keyboard"
                                            iconSize: 22
                                            color: Appearance.colors.colOnSecondaryContainer
                                        }
                                    }
                                    StyledText {
                                        anchors {
                                            left: keybindsIconBox.right
                                            right: parent.right
                                            rightMargin: 10
                                            verticalCenter: parent.verticalCenter
                                        }
                                        horizontalAlignment: Text.AlignLeft
                                        elide: Text.ElideRight
                                        text: keybindsBtnExpanded.justCopied ? Translation.tr("Copied!") : Translation.tr("Binds")
                                        font.pixelSize: Appearance.font.pixelSize.small
                                        color: Appearance.colors.colOnSecondaryContainer
                                    }
                                }
                                StyledToolTip {
                                    text: Translation.tr("Keybinds")
                                }
                            }
                        }

                        RippleButton {
                            id: searchTriggerBtnExpanded
                            visible: navRail.expanded
                            Layout.preferredWidth: 42
                            Layout.preferredHeight: fab.rowHeight * 2 + actionButtonsCol.spacing
                            Layout.minimumHeight: fab.rowHeight * 2 + actionButtonsCol.spacing
                            Layout.maximumHeight: fab.rowHeight * 2 + actionButtonsCol.spacing
                            Layout.alignment: Qt.AlignVCenter
                            padding: 0
                            buttonRadius: 14
                            colBackground: root.searchOpen ? Appearance.colors.colPrimaryContainer : Appearance.colors.colSecondaryContainer
                            colBackgroundHover: root.searchOpen ? Appearance.colors.colPrimaryContainerHover : Appearance.colors.colSecondaryContainerHover
                            onClicked: root.searchOpen ? root.closeSearchIfOpen() : root.focusSearch()
                            contentItem: MaterialSymbol {
                                anchors.centerIn: parent
                                horizontalAlignment: Text.AlignHCenter
                                text: root.searchOpen ? "close" : "search"
                                iconSize: 24
                                color: root.searchOpen ? Appearance.colors.colOnPrimaryContainer : Appearance.colors.colOnSecondaryContainer
                            }
                            StyledToolTip {
                                text: Translation.tr("Search settings") + " (Ctrl+F)"
                            }
                        }
                    }

                    NavigationRailTabArray {
                        z: 1
                        Layout.topMargin: isMinimal ? 2 : (navRail.expanded ? 8 : 4)
                        currentIndex: root.currentPage
                        expanded: navRail.expanded
                        showText: !root.isMinimal
                        animateChanges: root._animationsReady
                        indicatorActive: !root.showingProfile
                        colToggled: Appearance.colors.colSecondaryContainer
                        Repeater {
                            model: root.pages
                            NavigationRailButton {
                                required property var index
                                required property var modelData
                                toggled: root.currentPage === index && !root.showingProfile
                                onPressed: {
                                    root.currentPage = index;
                                    root.showingProfile = false;
                                }
                                expanded: navRail.expanded
                                showText: !root.isMinimal
                                animateChanges: root._animationsReady
                                buttonIcon: modelData.icon
                                buttonIconRotation: modelData.iconRotation || 0
                                buttonText: modelData.name
                                showToggledHighlight: false
                            }
                        }
                    }

                    Item { Layout.fillHeight: true }
                }
            }

            Rectangle {
                Layout.fillWidth: true
                Layout.fillHeight: true
                color: "transparent"
                radius: Appearance.rounding.screenRounding - Appearance.sizes.hyprlandGapsOut

                ColumnLayout {
                    anchors.fill: parent
                    spacing: 0

                    // Dedicated non-overlapping Search Header
                    Item {
                        id: searchHeader
                        Layout.fillWidth: true
                        Layout.preferredHeight: root.searchOpen ? 54 : 0
                        visible: root.searchOpen || height > 1
                        clip: true

                        Behavior on Layout.preferredHeight {
                            enabled: root._animationsReady
                            NumberAnimation { duration: 150; easing.type: Easing.OutCubic }
                        }

                        Rectangle {
                            id: searchBar
                            anchors.horizontalCenter: parent.horizontalCenter
                            y: 6
                            width: Math.min(Math.max(200, parent.width - 36), 660)
                            height: 40
                            radius: 20
                            color: Appearance.m3colors.m3surfaceContainerHigh
                            border.width: searchField.activeFocus ? 2 : 1
                            border.color: searchField.activeFocus ? Appearance.colors.colPrimary : Appearance.colors.colOutlineVariant

                            RowLayout {
                                anchors.fill: parent
                                anchors.leftMargin: 14
                                anchors.rightMargin: 6
                                spacing: 8

                                MaterialSymbol {
                                    text: "search"
                                    iconSize: Appearance.font.pixelSize.larger
                                    color: searchField.activeFocus ? Appearance.colors.colPrimary : Appearance.colors.colSubtext
                                }

                                TextField {
                                    id: searchField
                                    Layout.fillWidth: true
                                    placeholderText: Translation.tr("Search settings") + "..."
                                    placeholderTextColor: Appearance.colors.colSubtext
                                    color: Appearance.colors.colOnLayer1
                                    background: null
                                    font.family: Appearance.font.family.main
                                    font.pixelSize: Appearance.font.pixelSize.small
                                    padding: 0
                                    onTextChanged: root.searchQuery = text
                                    Keys.onEscapePressed: event => {
                                        root.closeSearchIfOpen();
                                        event.accepted = true;
                                    }
                                    Keys.onDownPressed: event => {
                                        root.moveSearchSelection(1);
                                        event.accepted = true;
                                    }
                                    Keys.onUpPressed: event => {
                                        root.moveSearchSelection(-1);
                                        event.accepted = true;
                                    }
                                    Keys.onReturnPressed: event => {
                                        if (root.searchResults.length > 0) {
                                            root.activateSearchResult(root.searchResults[root.searchSelectedIndex] ?? root.searchResults[0]);
                                        }
                                        event.accepted = true;
                                    }
                                }

                                Rectangle {
                                    visible: root.searchHasQuery
                                    implicitWidth: countText.implicitWidth + 14
                                    implicitHeight: 22
                                    radius: 11
                                    color: Appearance.colors.colSecondaryContainer

                                    StyledText {
                                        id: countText
                                        anchors.centerIn: parent
                                        text: String(root.searchResults.length)
                                        font.pixelSize: Appearance.font.pixelSize.smaller
                                        color: Appearance.colors.colOnSecondaryContainer
                                    }
                                }

                                RippleButton {
                                    implicitWidth: 28
                                    implicitHeight: 28
                                    buttonRadius: 14
                                    colBackground: "transparent"
                                    colBackgroundHover: Appearance.colors.colSecondaryContainerHover
                                    onClicked: root.closeSearchIfOpen()
                                    contentItem: MaterialSymbol {
                                        anchors.centerIn: parent
                                        horizontalAlignment: Text.AlignHCenter
                                        text: "close"
                                        iconSize: Appearance.font.pixelSize.normal
                                        color: Appearance.colors.colSubtext
                                    }
                                }
                            }
                        }

                        Rectangle {
                            anchors.bottom: parent.bottom
                            anchors.horizontalCenter: parent.horizontalCenter
                            width: searchBar.width
                            height: 1
                            color: Appearance.colors.colOutlineVariant
                            opacity: 0.35
                        }
                    }

                    Item {
                        id: contentHost
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        clip: true

                        // Opaque dedicated Search Results view (hides active page when query is active)
                        Loader {
                            id: searchResultsLoader
                            z: 5
                            active: root.searchHasQuery
                            visible: active
                            anchors.fill: parent
                            sourceComponent: Item {
                                anchors.fill: parent

                                readonly property real innerWidth: Math.min(Math.max(200, width - 36), 660)

                                Connections {
                                    target: root
                                    function onSearchSelectedIndexChanged() {
                                        if (resultsList.visible && root.searchSelectedIndex >= 0 && root.searchSelectedIndex < resultsList.count) {
                                            resultsList.positionViewAtIndex(root.searchSelectedIndex, ListView.Contain);
                                        }
                                    }
                                }

                                ListView {
                                    id: resultsList
                                    visible: root.searchResults.length > 0
                                    anchors.top: parent.top
                                    anchors.bottom: parent.bottom
                                    anchors.topMargin: 12
                                    anchors.bottomMargin: 12
                                    anchors.horizontalCenter: parent.horizontalCenter
                                    width: parent.innerWidth
                                    clip: true
                                    spacing: 4
                                    currentIndex: root.searchSelectedIndex
                                    model: root.searchResults
                                    ScrollBar.vertical: StyledScrollBar {}
                                    delegate: RippleButton {
                                        required property var modelData
                                        required property int index
                                        readonly property bool isCurrent: index === root.searchSelectedIndex
                                        width: resultsList.width
                                        implicitHeight: 52
                                        buttonRadius: Appearance.rounding.normal
                                        colBackground: isCurrent ? Appearance.colors.colSecondaryContainer : Appearance.colors.colLayer1
                                        colBackgroundHover: isCurrent ? Appearance.colors.colSecondaryContainerHover : Appearance.colors.colLayer2Hover
                                        onClicked: root.activateSearchResult(modelData)
                                        contentItem: RowLayout {
                                            anchors.fill: parent
                                            anchors.leftMargin: 14
                                            anchors.rightMargin: 14
                                            spacing: 12

                                            MaterialSymbol {
                                                text: modelData.icon ?? "tune"
                                                iconSize: Appearance.font.pixelSize.larger
                                                color: isCurrent ? Appearance.colors.colOnSecondaryContainer : Appearance.colors.colPrimary
                                            }
                                            ColumnLayout {
                                                Layout.fillWidth: true
                                                Layout.minimumWidth: 0
                                                spacing: 1
                                                StyledText {
                                                    Layout.fillWidth: true
                                                    text: modelData.label ?? ""
                                                    font.pixelSize: Appearance.font.pixelSize.small
                                                    font.weight: Font.Medium
                                                    color: isCurrent ? Appearance.colors.colOnSecondaryContainer : Appearance.colors.colOnLayer1
                                                    elide: Text.ElideRight
                                                }
                                                StyledText {
                                                    Layout.fillWidth: true
                                                    visible: (modelData.section ?? "").length > 0
                                                    text: modelData.pageName + " • " + modelData.section
                                                    font.pixelSize: Appearance.font.pixelSize.smaller
                                                    color: isCurrent ? Appearance.colors.colOnSecondaryContainer : Appearance.colors.colSubtext
                                                    opacity: isCurrent ? 0.8 : 1
                                                    elide: Text.ElideRight
                                                }
                                            }
                                            MaterialSymbol {
                                                text: "chevron_right"
                                                iconSize: Appearance.font.pixelSize.normal
                                                color: isCurrent ? Appearance.colors.colOnSecondaryContainer : Appearance.colors.colSubtext
                                            }
                                        }
                                    }
                                }

                                ColumnLayout {
                                    visible: root.searchResults.length === 0
                                    anchors.centerIn: parent
                                    spacing: 8

                                    MaterialSymbol {
                                        Layout.alignment: Qt.AlignHCenter
                                        text: "search_off"
                                        iconSize: 36
                                        color: Appearance.colors.colSubtext
                                    }
                                    StyledText {
                                        Layout.alignment: Qt.AlignHCenter
                                        text: Translation.tr("No results found")
                                        font.pixelSize: Appearance.font.pixelSize.normal
                                        color: Appearance.colors.colSubtext
                                    }
                                }
                            }
                        }

                        Repeater {
                            id: pagesRepeater
                            model: root.pages
                            Loader {
                                id: pageLoader
                                required property var modelData
                                required property var index
                                source: modelData.component
                                asynchronous: !root._isUrlCompiled(modelData.component)

                                readonly property int slotIndex: index
                                readonly property bool isActive: root.currentPage === index && !root.showingProfile
                                readonly property bool isHolding: root._holdingSlot === index
                                readonly property bool isExiting: root._exitingSlot === index
                                readonly property bool isOutgoing: isHolding || isExiting
                                readonly property bool isDeferredUnload: root._deferredUnloadSlot === slotIndex
                                readonly property bool isRetainedForTransition: root._slotInitialized && root.panelActive && !root.searchHasQuery && root._lastActiveSlot === index
                                property bool scrollReady: root.getSavedScroll(String(index)) <= 0
                                property bool contentSettled: false
                                property real slideOffset: 0
                                property alias animator: pageAnimator

                                active: Config.ready && (root.lruPages.includes(index) || isOutgoing || isDeferredUnload || isRetainedForTransition)

                                anchors.fill: parent

                                opacity: 0
                                scale: 1
                                transformOrigin: Item.Center
                                transform: Translate { y: pageLoader.slideOffset }
                                enabled: isActive && !root.searchHasQuery
                                visible: (isActive || isOutgoing) && !root.searchHasQuery
                                z: isActive ? 2 : (isOutgoing ? 1 : 0)

                                QtObject {
                                    id: pageAnimator
                                    property bool _stopping: false
                                    property real _enterFromY: 0
                                    property real _enterFromOpacity: 0
                                    property real _exitFromY: 0
                                    property real _exitToY: 0
                                    property real _exitFromOpacity: 1

                                    function stopAll() {
                                        pageAnimator._stopping = true;
                                        pageEnterAnim.stop();
                                        pageExitAnim.stop();
                                        pageAnimator._stopping = false;
                                    }

                                    function snapRest() {
                                        pageAnimator.stopAll();
                                        pageLoader.slideOffset = 0;
                                        pageLoader.opacity = 1;
                                    }

                                    function snapHidden() {
                                        pageAnimator.stopAll();
                                        pageLoader.slideOffset = 0;
                                        pageLoader.opacity = 0;
                                    }

                                    function prepareEnter(direction) {
                                        pageAnimator.stopAll();
                                        const onMatchingSide = (direction > 0 && pageLoader.slideOffset > 2)
                                            || (direction < 0 && pageLoader.slideOffset < -2);
                                        if (!(pageLoader.opacity > 0.05 && onMatchingSide)) {
                                            pageLoader.slideOffset = direction * root._slideEnterDistance;
                                            pageLoader.opacity = 0;
                                        }
                                    }

                                    function startEnter(direction) {
                                        pageAnimator.stopAll();
                                        const onMatchingSide = (direction > 0 && pageLoader.slideOffset > 2)
                                            || (direction < 0 && pageLoader.slideOffset < -2);
                                        if (pageLoader.opacity > 0.05 && onMatchingSide) {
                                            pageAnimator._enterFromY = pageLoader.slideOffset;
                                            pageAnimator._enterFromOpacity = pageLoader.opacity;
                                        } else {
                                            pageAnimator._enterFromY = direction * root._slideEnterDistance;
                                            pageAnimator._enterFromOpacity = 0;
                                            pageLoader.slideOffset = pageAnimator._enterFromY;
                                            pageLoader.opacity = pageAnimator._enterFromOpacity;
                                        }
                                        pageEnterAnim.start();
                                    }

                                    function startExit(direction) {
                                        pageAnimator.stopAll();
                                        pageAnimator._exitFromY = pageLoader.slideOffset;
                                        pageAnimator._exitToY = -direction * root._slideExitDistance;
                                        pageAnimator._exitFromOpacity = pageLoader.opacity;
                                        pageExitAnim.start();
                                    }
                                }

                                ParallelAnimation {
                                    id: pageEnterAnim
                                    NumberAnimation {
                                        target: pageLoader
                                        property: "slideOffset"
                                        from: pageAnimator._enterFromY
                                        to: 0
                                        duration: root._slideEnterDuration
                                        easing.type: Easing.BezierSpline
                                        easing.bezierCurve: Appearance.animationCurves.expressiveSmoothSpatial
                                    }
                                    NumberAnimation {
                                        target: pageLoader
                                        property: "opacity"
                                        from: pageAnimator._enterFromOpacity
                                        to: 1
                                        duration: root._slideEnterOpacityDuration
                                        easing.type: Easing.BezierSpline
                                        easing.bezierCurve: Appearance.animationCurves.expressiveEffects
                                    }
                                    onFinished: if (!pageAnimator._stopping) root._onSlotEnterFinished(pageLoader.slotIndex)
                                }

                                ParallelAnimation {
                                    id: pageExitAnim
                                    NumberAnimation {
                                        target: pageLoader
                                        property: "slideOffset"
                                        from: pageAnimator._exitFromY
                                        to: pageAnimator._exitToY
                                        duration: root._slideExitDuration
                                        easing.type: Easing.BezierSpline
                                        easing.bezierCurve: Appearance.animationCurves.expressiveSmoothExit
                                    }
                                    NumberAnimation {
                                        target: pageLoader
                                        property: "opacity"
                                        from: pageAnimator._exitFromOpacity
                                        to: 0
                                        duration: root._slideExitOpacityDuration
                                        easing.type: Easing.BezierSpline
                                        easing.bezierCurve: Appearance.animationCurves.expressiveSmoothExit
                                    }
                                    onFinished: if (!pageAnimator._stopping) root._onSlotExitFinished(pageLoader.slotIndex)
                                }

                                function syncPageVisible() {
                                    if (item && item.pageVisible !== undefined) {
                                        item.pageVisible = isActive && root.panelActive && !root.searchHasQuery;
                                    }
                                }

                                function tryRestoreScroll(force) {
                                    if (scrollReady) return;
                                    const savedY = root.getSavedScroll(String(index));
                                    if (savedY <= 0 || !item || item.contentY === undefined) {
                                        scrollFallbackTimer.stop();
                                        scrollReady = true;
                                        return;
                                    }
                                    const ch = item.contentHeight ?? 0;
                                    const h = item.height ?? 0;
                                    const maxY = Math.max(0, ch - h);
                                    if (force || (h > 0 && maxY >= savedY)) {
                                        item.contentY = Math.max(0, Math.min(maxY, savedY));
                                        scrollFallbackTimer.stop();
                                        scrollReady = true;
                                    }
                                }

                                Connections {
                                    target: pageLoader.item
                                    enabled: !pageLoader.scrollReady
                                    ignoreUnknownSignals: true
                                    function onContentHeightChanged() { pageLoader.tryRestoreScroll(false); }
                                    function onHeightChanged() { pageLoader.tryRestoreScroll(false); }
                                }

                                Binding {
                                    target: pageLoader.item
                                    property: "deferLazySections"
                                    value: root.isTransitioning
                                    when: pageLoader.item !== null && pageLoader.item.deferLazySections !== undefined
                                }

                                Timer {
                                    id: scrollFallbackTimer
                                    interval: 32
                                    onTriggered: pageLoader.tryRestoreScroll(true)
                                }

                                Component.onCompleted: {
                                    if (isActive && root._pendingSlot !== slotIndex) {
                                        if (scrollReady) pageAnimator.snapRest();
                                        else pageAnimator.snapHidden();
                                    } else {
                                        pageAnimator.snapHidden();
                                    }
                                }

                                onActiveChanged: {
                                    if (!active) {
                                        contentSettled = false;
                                        scrollFallbackTimer.stop();
                                        pageAnimator.snapHidden();
                                    }
                                }

                                onLoaded: {
                                    root._markCompiled(source);
                                    contentSettled = false;
                                    scrollReady = root.getSavedScroll(String(index)) <= 0;
                                    syncPageVisible();
                                    if (!scrollReady) {
                                        tryRestoreScroll(false);
                                        if (!scrollReady) scrollFallbackTimer.restart();
                                    }
                                    if (isActive) {
                                        GlobalStates.currentPageInstance = item;
                                    }
                                    const isInitialMount = !root._slotInitialized || !root.panelActive
                                        || (root._lastActiveSlot === slotIndex && root._pendingSlot !== slotIndex && root._enteringSlot !== slotIndex);
                                    if (isActive && isInitialMount) {
                                        if (scrollReady) pageAnimator.snapRest();
                                        Qt.callLater(() => {
                                            if (pageLoader && pageLoader.item) pageLoader.contentSettled = true;
                                        });
                                    } else if (root._pendingSlot === slotIndex) {
                                        root._scheduleReadyCheck(root._transitionSeq);
                                    }
                                }

                                onScrollReadyChanged: {
                                    if (!scrollReady) return;
                                    if (root._pendingSlot === slotIndex) {
                                        root._scheduleReadyCheck(root._transitionSeq);
                                    } else if (isActive && root._enteringSlot !== slotIndex && root._pendingSlot !== slotIndex) {
                                        pageAnimator.snapRest();
                                    }
                                }

                                onIsActiveChanged: {
                                    syncPageVisible();
                                    if (!isActive && item) {
                                        root.savePageScroll(String(index), item, scrollReady);
                                    }
                                    if (isActive && item) {
                                        GlobalStates.currentPageInstance = item;
                                    } else if (!isActive && GlobalStates.currentPageInstance === item) {
                                        GlobalStates.currentPageInstance = null;
                                    }
                                }

                                Connections {
                                    target: root
                                    function onPanelActiveChanged() { pageLoader.syncPageVisible(); }
                                    function onSearchHasQueryChanged() { pageLoader.syncPageVisible(); }
                                }

                                Component.onDestruction: root.savePageScroll(String(index), item, scrollReady)
                            }
                        }

                        Loader {
                            id: profileLoader
                            asynchronous: !root._isUrlCompiled(source)
                            anchors.fill: parent
                            source: Qt.resolvedUrl("pages/Profile.qml")

                            readonly property int slotIndex: -1
                            readonly property bool isActive: root.showingProfile
                            readonly property bool isHolding: root._holdingSlot === -1
                            readonly property bool isExiting: root._exitingSlot === -1
                            readonly property bool isOutgoing: isHolding || isExiting
                            readonly property bool isDeferredUnload: root._deferredUnloadSlot === slotIndex
                            readonly property bool isRetainedForTransition: root._slotInitialized && root.panelActive && !root.searchHasQuery && root._lastActiveSlot === -1
                            property bool scrollReady: root.getSavedScroll("profile") <= 0
                            property bool contentSettled: false
                            property real slideOffset: 0
                            property alias animator: profileAnimator

                            active: Config.ready && (root.showingProfile || root.lruPages.includes(-1) || isOutgoing || isDeferredUnload || isRetainedForTransition)

                            opacity: 0
                            scale: 1
                            transformOrigin: Item.Center
                            transform: Translate { y: profileLoader.slideOffset }
                            enabled: isActive && !root.searchHasQuery
                            visible: (isActive || isOutgoing) && !root.searchHasQuery
                            z: isActive ? 2 : (isOutgoing ? 1 : 0)

                            QtObject {
                                id: profileAnimator
                                property bool _stopping: false
                                property real _enterFromY: 0
                                property real _enterFromOpacity: 0
                                property real _exitFromY: 0
                                property real _exitToY: 0
                                property real _exitFromOpacity: 1

                                function stopAll() {
                                    profileAnimator._stopping = true;
                                    profileEnterAnim.stop();
                                    profileExitAnim.stop();
                                    profileAnimator._stopping = false;
                                }

                                function snapRest() {
                                    profileAnimator.stopAll();
                                    profileLoader.slideOffset = 0;
                                    profileLoader.opacity = 1;
                                }

                                function snapHidden() {
                                    profileAnimator.stopAll();
                                    profileLoader.slideOffset = 0;
                                    profileLoader.opacity = 0;
                                }

                                function prepareEnter(direction) {
                                    profileAnimator.stopAll();
                                    const onMatchingSide = (direction > 0 && profileLoader.slideOffset > 2)
                                        || (direction < 0 && profileLoader.slideOffset < -2);
                                    if (!(profileLoader.opacity > 0.05 && onMatchingSide)) {
                                        profileLoader.slideOffset = direction * root._slideEnterDistance;
                                        profileLoader.opacity = 0;
                                    }
                                }

                                function startEnter(direction) {
                                    profileAnimator.stopAll();
                                    const onMatchingSide = (direction > 0 && profileLoader.slideOffset > 2)
                                        || (direction < 0 && profileLoader.slideOffset < -2);
                                    if (profileLoader.opacity > 0.05 && onMatchingSide) {
                                        profileAnimator._enterFromY = profileLoader.slideOffset;
                                        profileAnimator._enterFromOpacity = profileLoader.opacity;
                                    } else {
                                        profileAnimator._enterFromY = direction * root._slideEnterDistance;
                                        profileAnimator._enterFromOpacity = 0;
                                        profileLoader.slideOffset = profileAnimator._enterFromY;
                                        profileLoader.opacity = profileAnimator._enterFromOpacity;
                                    }
                                    profileEnterAnim.start();
                                }

                                function startExit(direction) {
                                    profileAnimator.stopAll();
                                    profileAnimator._exitFromY = profileLoader.slideOffset;
                                    profileAnimator._exitToY = -direction * root._slideExitDistance;
                                    profileAnimator._exitFromOpacity = profileLoader.opacity;
                                    profileExitAnim.start();
                                }
                            }

                            ParallelAnimation {
                                id: profileEnterAnim
                                NumberAnimation {
                                    target: profileLoader
                                    property: "slideOffset"
                                    from: profileAnimator._enterFromY
                                    to: 0
                                    duration: root._slideEnterDuration
                                    easing.type: Easing.BezierSpline
                                    easing.bezierCurve: Appearance.animationCurves.expressiveSmoothSpatial
                                }
                                NumberAnimation {
                                    target: profileLoader
                                    property: "opacity"
                                    from: profileAnimator._enterFromOpacity
                                    to: 1
                                    duration: root._slideEnterOpacityDuration
                                    easing.type: Easing.BezierSpline
                                    easing.bezierCurve: Appearance.animationCurves.expressiveEffects
                                }
                                onFinished: if (!profileAnimator._stopping) root._onSlotEnterFinished(-1)
                            }

                            ParallelAnimation {
                                id: profileExitAnim
                                NumberAnimation {
                                    target: profileLoader
                                    property: "slideOffset"
                                    from: profileAnimator._exitFromY
                                    to: profileAnimator._exitToY
                                    duration: root._slideExitDuration
                                    easing.type: Easing.BezierSpline
                                    easing.bezierCurve: Appearance.animationCurves.expressiveSmoothExit
                                }
                                NumberAnimation {
                                    target: profileLoader
                                    property: "opacity"
                                    from: profileAnimator._exitFromOpacity
                                    to: 0
                                    duration: root._slideExitOpacityDuration
                                    easing.type: Easing.BezierSpline
                                    easing.bezierCurve: Appearance.animationCurves.expressiveSmoothExit
                                }
                                onFinished: if (!profileAnimator._stopping) root._onSlotExitFinished(-1)
                            }

                            function tryRestoreScroll(force) {
                                if (scrollReady) return;
                                const savedY = root.getSavedScroll("profile");
                                if (savedY <= 0 || !item || item.contentY === undefined) {
                                    profileScrollFallbackTimer.stop();
                                    scrollReady = true;
                                    return;
                                }
                                const ch = item.contentHeight ?? 0;
                                const h = item.height ?? 0;
                                const maxY = Math.max(0, ch - h);
                                if (force || (h > 0 && maxY >= savedY)) {
                                    item.contentY = Math.max(0, Math.min(maxY, savedY));
                                    profileScrollFallbackTimer.stop();
                                    scrollReady = true;
                                }
                            }

                            Connections {
                                target: profileLoader.item
                                enabled: !profileLoader.scrollReady
                                ignoreUnknownSignals: true
                                function onContentHeightChanged() { profileLoader.tryRestoreScroll(false); }
                                function onHeightChanged() { profileLoader.tryRestoreScroll(false); }
                            }

                            Binding {
                                target: profileLoader.item
                                property: "deferLazySections"
                                value: root.isTransitioning
                                when: profileLoader.item !== null && profileLoader.item.deferLazySections !== undefined
                            }

                            Timer {
                                id: profileScrollFallbackTimer
                                interval: 32
                                onTriggered: profileLoader.tryRestoreScroll(true)
                            }

                            Component.onCompleted: {
                                if (isActive && root._pendingSlot !== slotIndex) {
                                    if (scrollReady) profileAnimator.snapRest();
                                    else profileAnimator.snapHidden();
                                } else {
                                    profileAnimator.snapHidden();
                                }
                            }

                            onActiveChanged: {
                                if (!active) {
                                    contentSettled = false;
                                    profileScrollFallbackTimer.stop();
                                    profileAnimator.snapHidden();
                                }
                            }

                            onLoaded: {
                                root._markCompiled(source);
                                contentSettled = false;
                                scrollReady = root.getSavedScroll("profile") <= 0;
                                if (!scrollReady) {
                                    tryRestoreScroll(false);
                                    if (!scrollReady) profileScrollFallbackTimer.restart();
                                }
                                if (isActive) {
                                    GlobalStates.currentPageInstance = item;
                                }
                                const isInitialMount = !root._slotInitialized || !root.panelActive
                                    || (root._lastActiveSlot === slotIndex && root._pendingSlot !== slotIndex && root._enteringSlot !== slotIndex);
                                if (isActive && isInitialMount) {
                                    if (scrollReady) profileAnimator.snapRest();
                                    Qt.callLater(() => {
                                        if (profileLoader && profileLoader.item) profileLoader.contentSettled = true;
                                    });
                                } else if (root._pendingSlot === slotIndex) {
                                    root._scheduleReadyCheck(root._transitionSeq);
                                }
                            }

                            onScrollReadyChanged: {
                                if (!scrollReady) return;
                                if (root._pendingSlot === slotIndex) {
                                    root._scheduleReadyCheck(root._transitionSeq);
                                } else if (isActive && root._enteringSlot !== slotIndex && root._pendingSlot !== slotIndex) {
                                    profileAnimator.snapRest();
                                }
                            }

                            onIsActiveChanged: {
                                if (!isActive && item) {
                                    root.savePageScroll("profile", item, scrollReady);
                                }
                                if (isActive && item) {
                                    GlobalStates.currentPageInstance = item;
                                } else if (!isActive && GlobalStates.currentPageInstance === item) {
                                    GlobalStates.currentPageInstance = null;
                                }
                            }

                            Component.onDestruction: root.savePageScroll("profile", item, scrollReady)
                        }
                    }
                }
            }
        }
    }
}
