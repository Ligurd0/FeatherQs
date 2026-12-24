pragma ComponentBehavior: Bound

import Qt.labs.synchronizer
import Qt5Compat.GraphicalEffects
import QtQuick
import QtQuick.Layouts
import Quickshell

import qs
import qs.services
import qs.modules.common
import qs.modules.common.widgets
import qs.modules.common.functions

Item { // Wrapper
    id: root

    readonly property string xdgConfigHome: Directories.config
    readonly property int typingDebounceInterval: 200
    readonly property int typingResultLimit: 15 // Should be enough to cover the whole view

    property string searchingText: LauncherSearch.query
    property bool showResults: searchingText != ""
    property bool animateHeight: true
    readonly property string cleanQuery: StringUtils.cleanOnePrefix(root.searchingText, [Config.options.search.prefix.action, Config.options.search.prefix.app, Config.options.search.prefix.clipboard, Config.options.search.prefix.emojis, Config.options.search.prefix.symbols, Config.options.search.prefix.math, Config.options.search.prefix.shellCommand, Config.options.search.prefix.webSearch])
    readonly property real collapsedHeight: searchBar.implicitHeight + searchBar.verticalPadding * 4 + Appearance.sizes.elevationMargin * 2
    implicitWidth: searchWidgetContent.implicitWidth + Appearance.sizes.elevationMargin * 2
    implicitHeight: searchWidgetContent.implicitHeight + searchBar.verticalPadding * 2 + Appearance.sizes.elevationMargin * 2

    property Item previewItem: null
    property alias clipboardPopover: clipboardPopover
    property real previewAnchorY: 0
    property real previewMinY: 8
    property real previewMaxBottom: 100000
    readonly property bool previewOnRight: {
        const winWidth = root.Window.width
        const rightEdge = searchWidgetContent.x + searchWidgetContent.width
        const sceneRight = root.mapToItem(null, rightEdge, 0).x
        return sceneRight + clipboardPopover.arrowSize + clipboardPopover.maxContentWidth + 60 < winWidth
    }

    function updatePreviewAnchor() {
        if (!root.previewItem) return
        root.previewAnchorY = root.previewItem.mapToItem(root, 0, root.previewItem.height / 2).y
        const rootTop = root.mapToItem(null, 0, 0).y
        root.previewMinY = 10 - rootTop
        root.previewMaxBottom = root.Window.height - 10 - rootTop
    }

    Timer {
        id: previewDelay
        interval: 120
        onTriggered: {
            root.updatePreviewAnchor()
            clipboardPopover.entry = root.previewItem?.entry ?? null
        }
    }

    function setPreviewItem(item, selected) {
        const wantsPreview = GlobalStates.overviewOpen && selected && Config.options.search.clipboardPreviewPopup && (item.entry?.clipboard ?? false)
        if (wantsPreview) {
            root.previewItem = item
            previewDelay.interval = clipboardPopover.active ? 60 : 220
            previewDelay.restart()
        } else if (root.previewItem === item) {
            previewDelay.stop()
            previewCloseDelay.restart()
        }
        if (wantsPreview) previewCloseDelay.stop()
    }

    function resetPreview() {
        previewDelay.stop()
        previewCloseDelay.stop()
        root.previewItem = null
        clipboardPopover.reset()
    }

    Connections {
        target: GlobalStates
        function onOverviewOpenChanged() {
            if (!GlobalStates.overviewOpen) root.resetPreview()
        }
    }

    Timer {
        id: previewCloseDelay
        interval: 220
        onTriggered: {
            if (clipboardPopover.hovered) return
            root.previewItem = null
            clipboardPopover.entry = null
        }
    }

    Connections {
        target: clipboardPopover
        function onHoveredChanged() {
            if (!clipboardPopover.hovered && root.previewItem) previewCloseDelay.restart()
        }
    }

    function focusFirstItem() {
        appResults.currentIndex = 0;
    }

    function focusSearchInput() {
        searchBar.forceFocus();
    }

    function disableExpandAnimation() {
        searchBar.animateWidth = false;
        root.animateHeight = false;
    }

    function enableExpandAnimation() {
        searchBar.animateWidth = true;
        root.animateHeight = true;
    }

    function cancelSearch() {
        searchBar.searchInput.text = "";
        LauncherSearch.query = "";
    }

    function setSearchingText(text) {
        if (searchBar.searchInput.text !== text)
            searchBar.searchInput.text = text;
        if (LauncherSearch.query !== text)
            LauncherSearch.query = text;
    }

    Keys.onPressed: event => {
        // Prevent Esc and Backspace from registering
        if (event.key === Qt.Key_Escape)
            return;

        // Handle Backspace: focus and delete character if not focused
        if (event.key === Qt.Key_Backspace) {
            if (!searchBar.searchInput.activeFocus) {
                root.focusSearchInput();
                if (event.modifiers & Qt.ControlModifier) {
                    // Delete word before cursor
                    let text = searchBar.searchInput.text;
                    let pos = searchBar.searchInput.cursorPosition;
                    if (pos > 0) {
                        // Find the start of the previous word
                        let left = text.slice(0, pos);
                        let match = left.match(/(\s*\S+)\s*$/);
                        let deleteLen = match ? match[0].length : 1;
                        searchBar.searchInput.text = text.slice(0, pos - deleteLen) + text.slice(pos);
                        searchBar.searchInput.cursorPosition = pos - deleteLen;
                    }
                } else {
                    // Delete character before cursor if any
                    if (searchBar.searchInput.cursorPosition > 0) {
                        searchBar.searchInput.text = searchBar.searchInput.text.slice(0, searchBar.searchInput.cursorPosition - 1) + searchBar.searchInput.text.slice(searchBar.searchInput.cursorPosition);
                        searchBar.searchInput.cursorPosition -= 1;
                    }
                }
                // Always move cursor to end after programmatic edit
                searchBar.searchInput.cursorPosition = searchBar.searchInput.text.length;
                event.accepted = true;
            }
            // If already focused, let TextField handle it
            return;
        }

        // Only handle visible printable characters (ignore control chars, arrows, etc.)
        if (event.text && event.text.length === 1 && event.key !== Qt.Key_Enter && event.key !== Qt.Key_Return && event.key !== Qt.Key_Delete && event.text.charCodeAt(0) >= 0x20) // ignore control chars like Backspace, Tab, etc.
        {
            if (!searchBar.searchInput.activeFocus) {
                root.focusSearchInput();
                // Insert the character at the cursor position
                searchBar.searchInput.text = searchBar.searchInput.text.slice(0, searchBar.searchInput.cursorPosition) + event.text + searchBar.searchInput.text.slice(searchBar.searchInput.cursorPosition);
                searchBar.searchInput.cursorPosition += 1;
                event.accepted = true;
                root.focusFirstItem();
            }
        }
    }

    StyledRectangularShadow {
        target: searchWidgetContent
    }

    ClipboardPopover {
        id: clipboardPopover
        z: 50
        pointLeft: root.previewOnRight
        anchorX: root.previewOnRight ? searchWidgetContent.x + searchWidgetContent.width + 2 : searchWidgetContent.x - 2
        anchorY: root.previewAnchorY
        minY: root.previewMinY
        maxBottom: root.previewMaxBottom
    }
    Rectangle { // Background
        id: searchWidgetContent
        WindowGlass {
            anchors.fill: parent
            glassEnabled: (parent?.color.a ?? 0) > 0
            cardRadius: parent?.radius ?? 0
            tint: parent?.color ?? 'transparent'
        }
        anchors {
            top: parent.top
            horizontalCenter: parent.horizontalCenter
            topMargin: Appearance.sizes.elevationMargin
        }
        clip: true
        implicitWidth: columnLayout.implicitWidth
        implicitHeight: root.showResults ? columnLayout.implicitHeight : (searchBar.implicitHeight + searchBar.verticalPadding * 2)
        radius: searchBar.height / 2 + searchBar.verticalPadding
        color: Appearance.colors.colUiSurfaceContainer

        Behavior on implicitHeight {
            id: searchHeightBehavior
            enabled: GlobalStates.overviewOpen && root.animateHeight
            NumberAnimation {
                duration: Math.round((root.showResults ? 260 : 190) / Appearance.animation.speedScale)
                easing.type: Easing.BezierSpline
                easing.bezierCurve: root.showResults ? Appearance.animationCurves.expressiveDropExpand : Appearance.animationCurves.expressiveSmoothExit
            }
        }

        ColumnLayout {
            id: columnLayout
            anchors {
                top: parent.top
                horizontalCenter: parent.horizontalCenter
            }
            spacing: 0

            // clip: true
            layer.enabled: appResults.visible && searchWidgetContent.height > searchBar.height + searchBar.verticalPadding * 2 + 4
            layer.effect: OpacityMask {
                maskSource: Rectangle {
                    width: searchWidgetContent.width
                    height: searchWidgetContent.height
                    radius: searchWidgetContent.radius
                }
            }

            SearchBar {
                id: searchBar
                property real verticalPadding: 4
                Layout.fillWidth: true
                Layout.leftMargin: 10
                Layout.rightMargin: 4
                Layout.topMargin: verticalPadding
                Layout.bottomMargin: verticalPadding
                Synchronizer on searchingText {
                    property alias source: root.searchingText
                }
            }

            Rectangle {
                // Separator
                opacity: root.showResults ? 1 : 0
                visible: opacity > 0
                Layout.fillWidth: true
                height: 1
                color: Appearance.colors.colOutlineVariant

                Behavior on opacity {
                    NumberAnimation { duration: Math.round(110 / Appearance.animation.speedScale); easing.type: Easing.OutCubic }
                }
            }

            ListView { // App results
                id: appResults
                opacity: root.showResults ? 1 : 0
                visible: root.showResults || opacity > 0.005
                Layout.fillWidth: true
                implicitHeight: Math.min(600, appResults.contentHeight + topMargin + bottomMargin)
                clip: true
                cacheBuffer: 40
                topMargin: 10
                bottomMargin: 10
                spacing: 2
                KeyNavigation.up: searchBar
                highlightMoveDuration: 100

                Behavior on opacity {
                    NumberAnimation { duration: Math.round(110 / Appearance.animation.speedScale); easing.type: Easing.OutCubic }
                }

                onFocusChanged: {
                    if (focus)
                        appResults.currentIndex = 1;
                }
                onContentYChanged: root.updatePreviewAnchor()

                TouchpadScrollArea { flickable: appResults }

                Connections {
                    target: root
                    function onSearchingTextChanged() {
                        if (appResults.count > 0)
                            appResults.currentIndex = 0;
                    }
                }

                Connections {
                    target: LauncherSearch
                    function onResultsChanged() {
                        const res = LauncherSearch.results ?? [];
                        resultModel.values = res;
                        if (res.length > 0)
                            root.focusFirstItem();
                    }
                }

                model: ScriptModel {
                    id: resultModel
                    objectProp: "key"
                }

                delegate: SearchItem {
                    id: searchItem
                    // The selectable item for each search result
                    required property var modelData
                    anchors.left: parent?.left
                    anchors.right: parent?.right
                    entry: modelData
                    onSelectedChanged: root.setPreviewItem(searchItem, selected)
                    Component.onDestruction: root.setPreviewItem(searchItem, false)
                    query: root.cleanQuery

                    Keys.onPressed: event => {
                        if (event.key === Qt.Key_Tab) {
                            if (LauncherSearch.results.length === 0)
                                return;
                            const tabbedText = searchItem.modelData.isMath ? LauncherSearch.mathResult : searchItem.modelData.name;
                            LauncherSearch.query = tabbedText;
                            searchBar.searchInput.text = tabbedText;
                            event.accepted = true;
                            root.focusSearchInput();
                        }
                    }
                }
            }
        }
    }
}
