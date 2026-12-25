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
            if (root.showingProfile) {
                root.savePageScroll("profile", profileLoader.item, profileLoader.scrollReady);
            } else {
                const activeLoader = pagesRepeater.itemAt(root.currentPage);
                if (activeLoader) root.savePageScroll(String(root.currentPage), activeLoader.item, activeLoader.scrollReady);
            }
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
                                        Layout.minimumWidth: 0
                                    }

                                    StyledText {
                                        id: distroText
                                        font.pixelSize: Appearance.font.pixelSize.smaller
                                        color: Appearance.colors.colSubtext
                                        elide: Text.ElideRight
                                        Layout.fillWidth: true
                                        Layout.minimumWidth: 0

                                        text: {
                                            const d = Config.options.profile.descriptionText;
                                            if (d === "::uptime::") return Translation.tr("Up • %1").arg(DateTime.uptime);
                                            return SystemInfo.distroName;
                                        }
                                    }
                                }
                            }

                            MouseArea {
                                id: profileHoverArea
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: root.showingProfile = !root.showingProfile
                            }

                            StyledToolTip {
                                extraVisibleCondition: false
                                alternativeVisibleCondition: profileHoverArea.containsMouse
                                text: (Config.options.profile.displayName === "" ? SystemInfo.username : Config.options.profile.displayName) + "\n" + distroText.text
                            }
                        }
                    }

                    Rectangle {
                        Layout.preferredWidth: navRail.expanded ? 192 : (isMinimal ? 44 : 72)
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

                    RowLayout {
                        visible: !isMinimal
                        Layout.fillWidth: false
                        Layout.alignment: navRail.expanded ? Qt.AlignLeft : Qt.AlignHCenter
                        spacing: 6

                        ColumnLayout {
                            id: actionButtonsCol
                            Layout.fillWidth: false
                            Layout.alignment: Qt.AlignVCenter
                            spacing: 6

                            RippleButton {
                                id: fab
                                readonly property real baseSize: 56
                                readonly property real rowHeight: 42
                                property bool justCopied: false
                                Layout.fillWidth: false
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
                                Layout.fillWidth: false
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
                        Layout.topMargin: isMinimal ? 2 : (navRail.expanded ? 8 : 4)
                        currentIndex: root.currentPage
                        expanded: navRail.expanded
                        showText: !root.isMinimal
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
                                asynchronous: false

                                active: Config.ready && !root.showingProfile && root.lruPages.includes(index)

                                anchors.fill: parent

                                property bool isActive: root.currentPage === index && !root.showingProfile
                                property bool scrollReady: root.getSavedScroll(String(index)) <= 0
                                opacity: (isActive && scrollReady) ? 1 : 0
                                enabled: isActive && !root.searchHasQuery
                                visible: isActive && !root.searchHasQuery
                                anchors.topMargin: (isActive && scrollReady) ? 0 : 12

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

                                Timer {
                                    id: scrollFallbackTimer
                                    interval: 100
                                    onTriggered: pageLoader.tryRestoreScroll(true)
                                }

                                onLoaded: {
                                    scrollReady = root.getSavedScroll(String(index)) <= 0;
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
                                    function onSearchHasQueryChanged() { pageLoader.syncPageVisible(); }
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
                            enabled: isActive && !root.searchHasQuery
                            visible: isActive && !root.searchHasQuery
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
                                scrollReady = root.getSavedScroll("profile") <= 0;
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
}
