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

    // Bounded LRU cache: keep at most 2 pages materialized while active, 1 when hidden in warm standby.
    readonly property int maxCachedPages: root.panelActive ? 2 : 1
    property var lruPages: [currentPage]

    // Built-in lightweight search state (zero idle overhead when inactive).
    property bool searchOpen: false
    property string searchQuery: ""
    property var searchResults: root.searchQuery.trim().length > 0 ? SettingsSearchIndex.search(root.searchQuery, 12) : []

    function touchLru(pageIdx) {
        const next = [pageIdx];
        for (let i = 0; i < root.lruPages.length && next.length < root.maxCachedPages; i++) {
            if (root.lruPages[i] !== pageIdx) next.push(root.lruPages[i]);
        }
        root.lruPages = next;
    }

    function focusSearch() {
        root.searchOpen = true;
        Qt.callLater(() => searchField.forceActiveFocus());
    }

    function closeSearchIfOpen() {
        if (!root.searchOpen && root.searchQuery.length === 0) return false;
        root.searchQuery = "";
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
        if (loader.item) {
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
        root.touchLru(currentPage);
        if (root.pages[currentPage]?.id === "about") {
            if (SystemInfo.cpu === "") SystemInfo.refresh();
            Updates.refresh();
        }
    }

    onPanelActiveChanged: {
        if (!root.panelActive) {
            root._animationsReady = false;
            animReadyTimer.stop();
            root.closeSearchIfOpen();
            // Trim LRU cache to active page when hidden in warm standby.
            root.lruPages = [root.currentPage];
        } else {
            root.touchLru(root.currentPage);
            if (root.width > 0) animReadyTimer.restart();
        }
    }

    onShowingProfileChanged: {
        if (root.viewState) root.viewState.showingProfile = showingProfile;
    }

    property var pages: SettingsPages.pages

    Component.onCompleted: {
        root.touchLru(root.currentPage);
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
                implicitWidth: navRail.expanded ? 212 : (isMinimal ? fab.baseSize + 16 : 112)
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
                        Layout.fillWidth: navRail.expanded
                        Layout.alignment: navRail.expanded ? Qt.AlignLeft : Qt.AlignHCenter
                        Layout.topMargin: isMinimal ? 6 : 12
                        Layout.leftMargin: isMinimal ? 0 : (navRail.expanded ? 4 : 0)
                        Layout.rightMargin: isMinimal ? 0 : (navRail.expanded ? 2 : 0)
                        spacing: 6

                        Item {
                            id: profileRowContainer
                            visible: true
                            Layout.fillWidth: navRail.expanded
                            Layout.alignment: Qt.AlignVCenter
                            implicitHeight: 48
                            implicitWidth: (!isMinimal && navRail.expanded) ? profileRow.implicitWidth : 48

                            RowLayout {
                                id: profileRow
                                anchors.fill: parent
                                spacing: 10

                                UserAvatar {
                                    Layout.preferredWidth: 48
                                    Layout.preferredHeight: 48
                                }

                                ColumnLayout {
                                    spacing: 2
                                    Layout.fillWidth: true
                                    Layout.minimumWidth: 0
                                    visible: !isMinimal && navRail.expanded

                                    StyledText {
                                        text: Config.options.profile.displayName === "" ? SystemInfo.username : Config.options.profile.displayName
                                        font.pixelSize: Appearance.font.pixelSize.normal
                                        color: Appearance.colors.colOnLayer1
                                        font.weight: Font.Medium
                                        elide: Text.ElideRight
                                        Layout.fillWidth: true
                                        Layout.maximumWidth: 92
                                    }

                                    StyledText {
                                        id: distroText
                                        font.pixelSize: Appearance.font.pixelSize.smaller
                                        color: Appearance.colors.colSubtext
                                        elide: Text.ElideRight
                                        Layout.fillWidth: true
                                        Layout.maximumWidth: 92

                                        text: {
                                            const d = Config.options.profile.descriptionText;
                                            if (d === "::uptime::") return Translation.tr("Up • %1").arg(DateTime.uptime);
                                            return SystemInfo.distroName;
                                        }
                                    }
                                }
                            }

                            MouseArea {
                                anchors.fill: parent
                                cursorShape: Qt.PointingHandCursor
                                onClicked: root.showingProfile = !root.showingProfile
                            }
                        }

                        RippleButton {
                            id: searchTriggerBtnExpanded
                            visible: navRail.expanded
                            opacity: root.searchOpen ? 0.55 : 1
                            Layout.preferredWidth: 34
                            Layout.preferredHeight: 34
                            Layout.alignment: Qt.AlignVCenter
                            buttonRadius: 17
                            colBackground: Appearance.colors.colLayer2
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
                    }

                    Rectangle {
                        Layout.preferredWidth: navRail.expanded ? 180 : (isMinimal ? 44 : 72)
                        Layout.alignment: navRail.expanded ? Qt.AlignHCenter : Qt.AlignHCenter
                        Layout.topMargin: 0
                        Layout.bottomMargin: 0
                        height: 2
                        gradient: Gradient {
                            orientation: Gradient.Horizontal
                            GradientStop { position: 0.0; color: "transparent" }
                            GradientStop { position: 0.2; color: Appearance.colors.colOutline }
                            GradientStop { position: 0.8; color: Appearance.colors.colOutline }
                            GradientStop { position: 1.0; color: "transparent" }
                        }
                        opacity: 0.15
                    }

                    RippleButton {
                        id: searchTriggerBtnCompact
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

                    FloatingActionButton {
                        id: fab
                        visible: !isMinimal
                        Layout.alignment: navRail.expanded ? Qt.AlignLeft : Qt.AlignHCenter
                        Layout.bottomMargin: 0
                        property bool justCopied: false
                        iconText: justCopied ? "check" : "edit"
                        buttonText: justCopied ? Translation.tr("Path copied") : Translation.tr("Config file")
                        expanded: navRail.expanded
                        animateChanges: root._animationsReady
                        downAction: () => {
                            Qt.openUrlExternally(`${Directories.config}/illogical-impulse/config.json`);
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
                        StyledToolTip {
                            text: Translation.tr("Open the shell config file\nAlternatively right-click to copy path")
                        }
                    }

                    NavigationRailTabArray {
                        Layout.topMargin: isMinimal ? 2 : (navRail.expanded ? 8 : 4)
                        currentIndex: root.currentPage
                        expanded: navRail.expanded
                        animateChanges: root._animationsReady
                        colToggled: root.showingProfile ? "transparent" : Appearance.colors.colSecondaryContainer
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

                Item {
                    anchors.fill: parent

                    // Expandable Quick Search bar & lazy results dropdown
                    Rectangle {
                        id: searchBar
                        z: 25
                        anchors.top: parent.top
                        anchors.right: parent.right
                        anchors.topMargin: 8
                        anchors.rightMargin: 12
                        width: root.searchOpen ? Math.min(340, parent.width - 24) : 0
                        height: 36
                        radius: 18
                        visible: root.searchOpen
                        color: Appearance.colors.colLayer2
                        border.width: 1
                        border.color: searchField.activeFocus ? Appearance.colors.colPrimary : Appearance.colors.colOutlineVariant

                        RowLayout {
                            anchors.fill: parent
                            anchors.leftMargin: 12
                            anchors.rightMargin: 6
                            spacing: 6

                            MaterialSymbol {
                                text: "search"
                                iconSize: Appearance.font.pixelSize.larger
                                color: Appearance.colors.colSubtext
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
                                Keys.onReturnPressed: event => {
                                    if (root.searchResults.length > 0) {
                                        root.activateSearchResult(root.searchResults[0]);
                                    }
                                    event.accepted = true;
                                }
                            }

                            RippleButton {
                                implicitWidth: 26
                                implicitHeight: 26
                                buttonRadius: 13
                                colBackground: "transparent"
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

                    Loader {
                        id: searchResultsLoader
                        z: 24
                        active: root.searchOpen && root.searchResults.length > 0
                        anchors.top: searchBar.bottom
                        anchors.right: searchBar.right
                        anchors.topMargin: 6
                        width: searchBar.width
                        sourceComponent: Rectangle {
                            height: Math.min(340, resultsList.contentHeight + 12)
                            radius: Appearance.rounding.normal
                            color: Appearance.m3colors.m3surfaceContainerHigh
                            border.width: 1
                            border.color: Appearance.colors.colOutlineVariant
                            clip: true

                            ListView {
                                id: resultsList
                                anchors.fill: parent
                                anchors.margins: 6
                                clip: true
                                spacing: 2
                                model: root.searchResults
                                delegate: RippleButton {
                                    required property var modelData
                                    width: resultsList.width
                                    implicitHeight: 42
                                    buttonRadius: Appearance.rounding.small
                                    colBackground: "transparent"
                                    colBackgroundHover: Appearance.colors.colSecondaryContainerHover
                                    onClicked: root.activateSearchResult(modelData)
                                    contentItem: RowLayout {
                                        anchors.fill: parent
                                        anchors.leftMargin: 10
                                        anchors.rightMargin: 10
                                        spacing: 8

                                        MaterialSymbol {
                                            text: modelData.icon ?? "tune"
                                            iconSize: Appearance.font.pixelSize.larger
                                            color: Appearance.colors.colPrimary
                                        }
                                        ColumnLayout {
                                            Layout.fillWidth: true
                                            spacing: 0
                                            StyledText {
                                                Layout.fillWidth: true
                                                text: modelData.label ?? ""
                                                font.pixelSize: Appearance.font.pixelSize.small
                                                color: Appearance.colors.colOnLayer1
                                                elide: Text.ElideRight
                                            }
                                            StyledText {
                                                Layout.fillWidth: true
                                                visible: (modelData.section ?? "").length > 0
                                                text: modelData.pageName + " • " + modelData.section
                                                font.pixelSize: Appearance.font.pixelSize.smaller
                                                color: Appearance.colors.colSubtext
                                                elide: Text.ElideRight
                                            }
                                        }
                                    }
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
                            asynchronous: false

                            active: Config.ready && !root.showingProfile && root.lruPages.includes(index)

                            anchors.fill: parent

                            property bool isActive: root.currentPage === index && !root.showingProfile
                            property bool scrollReady: root.getSavedScroll(String(index)) <= 0
                            opacity: (isActive && scrollReady) ? 1 : 0
                            enabled: isActive
                            visible: isActive
                            anchors.topMargin: (isActive && scrollReady) ? 0 : 12

                            function syncPageVisible() {
                                if (item && item.pageVisible !== undefined) {
                                    item.pageVisible = isActive && root.panelActive;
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

                            Timer {
                                id: scrollFallbackTimer
                                interval: 100
                                onTriggered: pageLoader.tryRestoreScroll(true)
                            }

                            onLoaded: {
                                syncPageVisible();
                                if (!scrollReady) {
                                    tryRestoreScroll(false);
                                    if (!scrollReady) scrollFallbackTimer.restart();
                                }
                                if (isActive) {
                                    GlobalStates.currentPageInstance = item;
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
                            }

                            Component.onDestruction: root.savePageScroll(String(index), item, scrollReady)

                            Behavior on opacity {
                                NumberAnimation { duration: 150; easing.type: Easing.OutCubic }
                            }
                            Behavior on anchors.topMargin {
                                NumberAnimation { duration: 150; easing.type: Easing.OutCubic }
                            }
                        }
                    }

                    Loader {
                        id: profileLoader
                        asynchronous: false
                        active: Config.ready && root.showingProfile
                        anchors.fill: parent
                        source: Qt.resolvedUrl("pages/Profile.qml")

                        property bool isActive: root.showingProfile
                        property bool scrollReady: root.getSavedScroll("profile") <= 0
                        opacity: (isActive && scrollReady) ? 1 : 0
                        enabled: isActive
                        visible: isActive
                        anchors.topMargin: (isActive && scrollReady) ? 0 : 12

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

                        Timer {
                            id: profileScrollFallbackTimer
                            interval: 100
                            onTriggered: profileLoader.tryRestoreScroll(true)
                        }

                        onLoaded: {
                            if (!scrollReady) {
                                tryRestoreScroll(false);
                                if (!scrollReady) profileScrollFallbackTimer.restart();
                            }
                            if (isActive) {
                                GlobalStates.currentPageInstance = item;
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

                        Behavior on opacity {
                            NumberAnimation { duration: 150; easing.type: Easing.OutCubic }
                        }
                        Behavior on anchors.topMargin {
                            NumberAnimation { duration: 150; easing.type: Easing.OutCubic }
                        }
                    }
                }
            }
        }
    }
}
