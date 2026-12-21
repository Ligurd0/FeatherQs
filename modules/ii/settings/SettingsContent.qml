import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import Quickshell
import Quickshell.Io
import Qt5Compat.GraphicalEffects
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
    property bool isMinimal: Config.options.settings.style === "minimal"
    property bool _hasPendingTarget: GlobalStates.settingsTarget !== null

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
        const run = () => loader.item?.goTo(target.label, target.section, target.subsection);
        if (loader.item) {
            run();
        } else {
            const onceLoaded = () => {
                loader.loaded.disconnect(onceLoaded);
                run();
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
        if (root.pages[currentPage]?.id === "about") {
            if (SystemInfo.cpu === "") SystemInfo.refresh()
            Updates.refresh()
        }
    }

    onShowingProfileChanged: {
        if (root.viewState) root.viewState.showingProfile = showingProfile;
    }
    
    property var pages: SettingsPages.pages

    Component.onCompleted: {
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
                implicitWidth: navRail.expanded ? 195 : fab.baseSize
                color: isMinimal ? "transparent" : Appearance.colors.colLayer1
                radius: Appearance.rounding.normal

                Behavior on implicitWidth {
                    NumberAnimation {
                        duration: Appearance.animation.elementMoveFast.duration
                        easing.type: Appearance.animation.elementMoveFast.type
                        easing.bezierCurve: Appearance.animation.elementMoveFast.bezierCurve
                    }
                }

                NavigationRail {
                    id: navRail
                    anchors { left: parent.left; top: parent.top; bottom: parent.bottom; leftMargin: 20 }
                    spacing: 10
                    expanded: root.width > 900

                    Item {
                        id: profileRowContainer
                        visible: true
                        Layout.fillWidth: false
                        Layout.margins: isMinimal ? 0 : 5
                        Layout.topMargin: 15
                        Layout.bottomMargin: isMinimal ? -30 : 0
                        implicitHeight: profileRow.implicitHeight
                        implicitWidth: profileRow.implicitWidth

                        RowLayout {
                            id: profileRow
                            anchors.fill: parent
                            spacing: 10

                            UserAvatar {
                                width: 48
                                height: 48
                            }

                            ColumnLayout {
                                spacing: 2
                                Layout.fillWidth: true
                                visible: !isMinimal

                                StyledText {
                                    text: Config.options.profile.displayName === "" ? SystemInfo.username : Config.options.profile.displayName
                                    font.pixelSize: Appearance.font.pixelSize.normal
                                    color: Appearance.colors.colOnLayer1
                                    font.weight: Font.Medium
                                    elide: Text.ElideRight
                                    Layout.maximumWidth: 100
                                }

                                StyledText {
                                    id: distroText
                                    font.pixelSize: Appearance.font.pixelSize.smaller
                                    color: Appearance.colors.colSubtext
                                    elide: Text.ElideRight
                                    Layout.maximumWidth: 100

                                    text: {
                                        const d = Config.options.profile.descriptionText
                                        if (d === "::uptime::") return Translation.tr("Up • %1").arg(DateTime.uptime)
                                        return SystemInfo.distroName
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

                    Rectangle {
                        Layout.preferredWidth: isMinimal ? 50 : 160
                        Layout.topMargin: isMinimal ? 30 : -5
                        Layout.bottomMargin: isMinimal ? -30 : 0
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

                    FloatingActionButton {
                        id: fab
                        visible: !isMinimal
                        Layout.bottomMargin: -25
                        property bool justCopied: false
                        iconText: justCopied ? "check" : "edit"
                        buttonText: justCopied ? Translation.tr("Path copied") : Translation.tr("Config file")
                        expanded: navRail.expanded
                        downAction: () => {
                            Qt.openUrlExternally(`${Directories.config}/illogical-impulse/config.json`);
                        }
                        altAction: () => {
                            Quickshell.clipboardText = CF.FileUtils.trimFileProtocol(`${Directories.config}/illogical-impulse/config.json`);
                            fab.justCopied = true;
                            revertTextTimer.restart()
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
                        currentIndex: root.currentPage
                        expanded: navRail.expanded
                        colToggled: root.showingProfile ? "transparent" : Appearance.colors.colSecondaryContainer
                        Repeater {
                            model: root.pages
                            NavigationRailButton {
                                required property var index
                                required property var modelData
                                toggled: root.currentPage === index && !root.showingProfile
                                onPressed: {
                                    root.currentPage = index
                                    root.showingProfile = false
                                }
                                expanded: navRail.expanded
                                buttonIcon: modelData.icon
                                buttonIconRotation: modelData.iconRotation || 0
                                buttonText: modelData.name
                                showToggledHighlight: false
                            }
                        }
                    }
                }
            }

            Rectangle {
                Layout.fillWidth: true
                Layout.fillHeight: true
                color: "transparent"
                radius: Appearance.rounding.screenRounding - Appearance.sizes.hyprlandGapsOut

                Item {
                    anchors.fill: parent

                    Repeater {
                        id: pagesRepeater
                        model: root.pages
                        Loader {
                            id: pageLoader
                            required property var modelData
                            required property var index
                            source: modelData.component
                            asynchronous: true

                            active: Config.ready && ((!root.showingProfile && root.currentPage === index) || item !== null)

                            anchors.fill: parent

                            property bool isActive: root.currentPage === index && !root.showingProfile
                            property bool scrollReady: root.getSavedScroll(String(index)) <= 0
                            opacity: (isActive && scrollReady) ? 1 : 0
                            enabled: isActive
                            visible: isActive
                            anchors.topMargin: (isActive && scrollReady) ? 0 : 12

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
                                if (!scrollReady) {
                                    tryRestoreScroll(false);
                                    if (!scrollReady) scrollFallbackTimer.restart();
                                }
                                if (isActive) {
                                    GlobalStates.currentPageInstance = item;
                                }
                            }

                            onIsActiveChanged: {
                                if (!isActive && item) {
                                    root.savePageScroll(String(index), item, scrollReady);
                                }
                                if (isActive && item) {
                                    GlobalStates.currentPageInstance = item;
                                } else if (!isActive && GlobalStates.currentPageInstance === item) {
                                    GlobalStates.currentPageInstance = null;
                                }
                            }

                            Component.onDestruction: root.savePageScroll(String(index), item, scrollReady)

                            Behavior on opacity {
                                NumberAnimation { duration: 200; easing.type: Easing.OutCubic }
                            }
                            Behavior on anchors.topMargin {
                                NumberAnimation { duration: 200; easing.type: Easing.OutCubic }
                            }
                        }
                    }

                    Loader {
                        id: profileLoader
                        asynchronous: true
                        active: Config.ready && (root.showingProfile || item !== null)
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
                            NumberAnimation { duration: 200; easing.type: Easing.OutCubic }
                        }
                        Behavior on anchors.topMargin {
                            NumberAnimation { duration: 200; easing.type: Easing.OutCubic }
                        }
                    }
                }
            }
        }
    }
}