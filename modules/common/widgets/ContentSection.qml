import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import qs
import qs.modules.common
import qs.modules.common.widgets

ColumnLayout {
    id: root
    property var shape: MaterialShape.Shape.Clover4Leaf
    property string title
    property string icon: ""
    property var bgColor: Appearance.colors.colSecondaryContainer
    property bool collapsible: true
    property string hint: ""
    property string hintIcon: "info"
    default property alias data: sectionContent.data

    // Opt-in viewport-driven lazy loading for heavy settings sections.
    property Component contentComponent: null
    property real estimatedHeight: 320
    property Item contentPage: null

    readonly property bool _useLazy: contentComponent !== null
    property Item _resolvedPage: contentPage
    property bool forceLoaded: false
    property real _measuredHeight: -1
    property bool _isMaterialized: false
    property bool _expandSync: false
    property bool _loadSync: false
    readonly property bool _isLayoutPending: root._useLazy
        ? (root._isMaterialized && !(sectionLoader.item && sectionLoader.item.implicitHeight > 0))
        : (!root.collapsed && sectionContent.children.length > 0 && sectionContent.implicitHeight <= 0)

    readonly property string sectionId: root.title
    readonly property bool collapsed: root.collapsible && Config.options.settings.collapsedSections.includes(root.sectionId)

    property real flashScan: 0
    property real flashPop: 0
    property real flashTint: 0

    readonly property var _morphShapes: [
        MaterialShape.Shape.Cookie4Sided,
        MaterialShape.Shape.Clover4Leaf,
        MaterialShape.Shape.PuffyDiamond,
        MaterialShape.Shape.Cookie6Sided,
        MaterialShape.Shape.Pentagon,
        MaterialShape.Shape.Gem,
        MaterialShape.Shape.SoftBurst,
        MaterialShape.Shape.Flower
    ]
    readonly property var _collapsedShape: root.shape === MaterialShape.Shape.Circle
        ? MaterialShape.Shape.Cookie4Sided
        : MaterialShape.Shape.Circle
    property var _activeShape: root.shape
    property bool _hasChangedShape: false
    property int _morphIndex: 0
    property real _badgePopScale: 1.0
    property real _headerPressScale: headerMouseArea.pressed ? 0.92 : 1.0
    property double _lastMorphMs: 0

    Behavior on _headerPressScale {
        enabled: root._initialized && root.visible
        NumberAnimation {
            duration: Appearance.animation.clickBounce.duration
            easing.type: Appearance.animation.clickBounce.type
            easing.bezierCurve: Appearance.animation.clickBounce.bezierCurve
        }
    }

    onShapeChanged: {
        if (!root._hasChangedShape) {
            root._activeShape = root.shape
        }
    }

    function notifySettingChanged() {
        if (!root._initialized || !root.visible || root._visualCollapsed) return
        const now = Date.now()
        if (now - root._lastMorphMs < 360) return
        root._lastMorphMs = now
        const ring = root._morphShapes
        let nextShape = root._activeShape
        for (let step = 0; step < ring.length; step++) {
            const candidate = ring[(root._morphIndex + step) % ring.length]
            if (candidate !== root._activeShape && candidate !== root._collapsedShape) {
                nextShape = candidate
                root._morphIndex = (root._morphIndex + step + 1) % ring.length
                break
            }
        }
        root._hasChangedShape = true
        root._activeShape = nextShape
        badgeExpandPop.restart()
    }

    function _findContentPage() {
        if (root.contentPage) return root.contentPage
        let p = root.parent
        while (p) {
            if (p.flickableItem !== undefined && p.viewportTop !== undefined) return p
            p = p.parent
        }
        return null
    }

    function ensureLoaded() {
        if (!root._useLazy) return
        root.forceLoaded = true
        root._isMaterialized = true
    }

    function _updateMaterialized(ignoreInit) {
        if (!root._useLazy) return
        if (!root.visible) return
        if (root.collapsed) {
            if (sectionLoader.item && sectionLoader.item.implicitHeight > 0) {
                root._measuredHeight = sectionLoader.item.implicitHeight
            }
            return
        }
        if (root.forceLoaded) {
            root._isMaterialized = true
            return
        }
        const page = root._resolvedPage
        if (!page || !page.flickableItem) {
            root._isMaterialized = true
            return
        }
        if (!root._initialized && !ignoreInit) return
        if (page.activeCollapseCount > 0) return
        // Guard against pre-layout y === 0 eager materialization when ColumnLayout
        // has not yet positioned this section below its previous visible sibling.
        const siblings = root.parent?.children
        if (siblings) {
            let prevVisible = null
            for (let i = 0; i < siblings.length; i++) {
                const s = siblings[i]
                if (s === root) break
                if (s && s.visible && s.height > 0) prevVisible = s
                if (s && s.visible && !s.collapsed && s.sectionId !== undefined) {
                    if (s._isLayoutPending) return
                    if (s.implicitHeight > 0 && Math.abs(s.height - s.implicitHeight) > 4) return
                }
            }
            if (prevVisible && Math.abs(root.y - prevVisible.y) < 1) return
        }
        const topY = root.mapToItem(page.flickableItem.contentItem, 0, 0).y
        const h = sectionLoader.item
            ? sectionLoader.item.implicitHeight
            : (root._measuredHeight > 0 ? root._measuredHeight : root.estimatedHeight)
        const botY = topY + h
        const effTop = page.deferLazySections ? page.flickableItem.contentY : page.viewportTop
        const effBottom = page.deferLazySections
            ? (page.flickableItem.contentY + Math.max(page.flickableItem.height, 600))
            : page.viewportBottom
        const inLoadWindow = botY >= effTop && topY <= effBottom
        if (inLoadWindow) {
            if (page.deferLazySections) root._loadSync = true
            root._isMaterialized = true
        }
        // Keep sections materialized once viewed while this page stays open (unloaded when
        // collapsed, evicted by SettingsContent LRU, or on Settings idle unload). This avoids
        // mid-scroll jumps and layout glitches.
    }

    onContentPageChanged: {
        root._resolvedPage = root._findContentPage()
        if (root._initialized) root._updateMaterialized()
    }
    property bool _initialized: false
    property bool _alive: true
    property bool _collapseAnimating: false
    property bool _visualCollapsed: collapsed
    property real _animHeight: 0
    property bool _restartingAnim: false
    property int _toggleSeq: 0

    function _setCollapseAnimating(active) {
        if (root._collapseAnimating === active) return
        root._collapseAnimating = active
        const page = root._resolvedPage
        if (page && page.activeCollapseCount !== undefined) {
            page.activeCollapseCount = Math.max(0, page.activeCollapseCount + (active ? 1 : -1))
        }
    }

    function _runHeightAnim(fromH, toH) {
        if (Math.abs(toH - fromH) < 0.5) {
            root._restartingAnim = true
            collapseHeightAnim.stop()
            root._restartingAnim = false
            root._animHeight = toH
            root._setCollapseAnimating(false)
            return
        }
        const fullH = Math.max(1, bodyWrapper._contentTargetHeight)
        const ratio = Math.min(1, Math.abs(toH - fromH) / fullH)
        const expanding = toH > fromH
        const baseDur = expanding
            ? Math.min(360, Math.max(240, 210 + fullH * 0.16))
            : Math.min(280, Math.max(200, 180 + fullH * 0.10))
        root._restartingAnim = true
        collapseHeightAnim.stop()
        collapseHeightAnim.duration = Math.max(100, Math.round(baseDur * Math.sqrt(ratio)))
        collapseHeightAnim.from = fromH
        collapseHeightAnim.to = toH
        root._restartingAnim = false
        collapseHeightAnim.start()
    }

    NumberAnimation {
        id: collapseHeightAnim
        target: root
        property: "_animHeight"
        duration: 280
        easing.type: Easing.BezierSpline
        easing.bezierCurve: Appearance.animationCurves.standard
        onStopped: if (!root._restartingAnim) root._setCollapseAnimating(false)
    }

    onCollapsedChanged: {
        const seq = ++root._toggleSeq
        if (!root._initialized) {
            root._visualCollapsed = root.collapsed
            root._updateMaterialized()
            return
        }
        if (root.collapsed) {
            const fromH = root._collapseAnimating ? root._animHeight : bodyWrapper._contentTargetHeight
            if (fromH > 0) root._measuredHeight = Math.max(0, fromH - 6)
            root._animHeight = fromH
            root._setCollapseAnimating(true)
            root._visualCollapsed = true
            if (root.visible) badgeCollapsePop.restart()
            root._runHeightAnim(fromH, 0)
        } else {
            const wasUnloaded = root._useLazy && !sectionLoader.item
            const fromH = root._collapseAnimating ? root._animHeight : 0
            root._animHeight = fromH
            root._setCollapseAnimating(true)
            root._visualCollapsed = false
            if (root.visible) badgeExpandPop.restart()
            if (wasUnloaded) {
                root._expandSync = true
                root._isMaterialized = true
                Qt.callLater(() => {
                    if (!root || !root._alive || root.collapsed || seq !== root._toggleSeq) return
                    root._runHeightAnim(root._animHeight, bodyWrapper._contentTargetHeight)
                })
            } else {
                root._runHeightAnim(fromH, bodyWrapper._contentTargetHeight)
            }
        }
    }
    onYChanged: if (root._useLazy && root._initialized && (!root._resolvedPage || root._resolvedPage.activeCollapseCount === 0)) root._updateMaterialized()
    onWidthChanged: if (root._useLazy && root._initialized) root._updateMaterialized()
    onVisibleChanged: if (root._useLazy && root._initialized && root.visible) root._updateMaterialized(false)
    onForceLoadedChanged: if (root.forceLoaded) root._isMaterialized = true

    Component.onDestruction: {
        root._alive = false
        root._setCollapseAnimating(false)
    }

    Component.onCompleted: {
        root._resolvedPage = root._findContentPage()
        Qt.callLater(() => {
            if (!root || !root._alive) return
            if (root._useLazy && typeof root._updateMaterialized === "function") root._updateMaterialized(true)
            root._initialized = true
        })
    }

    Connections {
        target: Config
        enabled: root._initialized && root.visible && !root._visualCollapsed
        function onOptionsUpdated() {
            const page = root._resolvedPage
            if (page && page.lastInteractedSection === root && (Date.now() - page.lastCollapseMs) >= 200) {
                root.notifySettingChanged()
            }
        }
    }

    SequentialAnimation {
        id: badgeExpandPop
        NumberAnimation {
            target: root
            property: "_badgePopScale"
            to: 1.13
            duration: 115
            easing.type: Easing.BezierSpline
            easing.bezierCurve: Appearance.animationCurves.expressiveFastSpatial
        }
        NumberAnimation {
            target: root
            property: "_badgePopScale"
            to: 1.0
            duration: 190
            easing.type: Easing.BezierSpline
            easing.bezierCurve: Appearance.animationCurves.expressiveDefaultSpatial
        }
    }

    SequentialAnimation {
        id: badgeCollapsePop
        NumberAnimation {
            target: root
            property: "_badgePopScale"
            to: 0.90
            duration: 100
            easing.type: Easing.BezierSpline
            easing.bezierCurve: Appearance.animationCurves.expressiveEffects
        }
        NumberAnimation {
            target: root
            property: "_badgePopScale"
            to: 1.0
            duration: 170
            easing.type: Easing.BezierSpline
            easing.bezierCurve: Appearance.animationCurves.expressiveDefaultSpatial
        }
    }

    Connections {
        target: root._resolvedPage
        enabled: root._useLazy && root._resolvedPage !== null && !root.collapsed
        ignoreUnknownSignals: true
        function onViewportTopChanged() { root._updateMaterialized() }
        function onViewportBottomChanged() { root._updateMaterialized() }
        function onActiveCollapseCountChanged() {
            if (root._resolvedPage && root._resolvedPage.activeCollapseCount === 0) {
                root._updateMaterialized()
            }
        }
        function onDeferLazySectionsChanged() {
            if (root._resolvedPage && !root._resolvedPage.deferLazySections) {
                root._updateMaterialized(false)
            }
        }
    }

    function flashTitle() {
        titleFlash.restart()
    }

    ParallelAnimation {
        id: titleFlash

        SequentialAnimation {
            NumberAnimation { target: root; property: "flashTint"; to: 1; duration: 150 }
            PauseAnimation { duration: 1800 }
            NumberAnimation { target: root; property: "flashTint"; to: 0; duration: 500 }
        }

        SequentialAnimation {
            PropertyAction { target: root; property: "flashScan"; value: 0 }
            SequentialAnimation {
                loops: 2
                NumberAnimation { target: root; property: "flashScan"; to: 1; duration: 450; easing.type: Easing.InOutSine }
                NumberAnimation { target: root; property: "flashScan"; to: 0; duration: 450; easing.type: Easing.InOutSine }
            }
        }

        SequentialAnimation {
            loops: 3
            NumberAnimation { target: root; property: "flashPop"; to: 1; duration: 200; easing.type: Easing.OutBack }
            NumberAnimation { target: root; property: "flashPop"; to: 0; duration: 400; easing.type: Easing.OutCubic }
        }
    }

    function toggleCollapsed() {
        if (!root.collapsible) return
        if (root._resolvedPage) root._resolvedPage.lastCollapseMs = Date.now()
        let list = Config.options.settings.collapsedSections.slice()
        const idx = list.indexOf(root.sectionId)
        if (idx === -1) list.push(root.sectionId)
        else list.splice(idx, 1)
        Config.options.settings.collapsedSections = list
    }

    Layout.fillWidth: true
    Layout.fillHeight: false
    spacing: 0

    Item {
        id: header
        Layout.fillWidth: true
        implicitHeight: headerRow.implicitHeight

        RowLayout {
            id: headerRow
            anchors.left: parent.left
            anchors.right: parent.right
            spacing: 6

            MaterialShapeWrappedMaterialSymbol {
                id: sectionBadge
                text: root.icon
                iconSize: Appearance.font.pixelSize.large + 1
                wrappedShape: root._visualCollapsed ? root._collapsedShape : root._activeShape
                color: bgColor
                scale: (1 + 0.3 * root.flashPop) * root._badgePopScale * root._headerPressScale
            }
            StyledText {
                text: root.title
                font.pixelSize: Appearance.font.pixelSize.larger
                font.weight: Font.Medium
                color: root.flashTint > 0
                    ? Qt.tint(Appearance.colors.colOnSecondaryContainer, Qt.rgba(Appearance.colors.colPrimary.r, Appearance.colors.colPrimary.g, Appearance.colors.colPrimary.b, root.flashTint))
                    : Appearance.colors.colOnSecondaryContainer

                TitleScanLine {
                    anchors.left: parent.left
                    anchors.bottom: parent.bottom
                    anchors.bottomMargin: -3
                    width: parent.width
                    position: root.flashScan
                    opacity: root.flashTint
                    visible: root.flashTint > 0
                }
            }

            MaterialSymbol {
                id: hintSymbol
                visible: root.hint.length > 0
                Layout.leftMargin: 2
                text: root.hintIcon
                iconSize: Appearance.font.pixelSize.larger
                color: Appearance.colors.colSubtext
                opacity: hintArea.containsMouse ? 1 : 0.55

                Behavior on opacity {
                    NumberAnimation { duration: 150 }
                }

                MouseArea {
                    id: hintArea
                    anchors.fill: parent
                    anchors.margins: -4
                    enabled: root.hint.length > 0
                    hoverEnabled: root.hint.length > 0
                    cursorShape: Qt.WhatsThisCursor
                }

                StyledToolTip {
                    extraVisibleCondition: root.hint.length > 0 && hintArea.containsMouse
                    text: root.hint
                }
            }

            Item { Layout.fillWidth: true }

            MaterialSymbol {
                visible: root.collapsible && opacity > 0.01
                text: "expand_more"
                iconSize: Appearance.font.pixelSize.larger
                color: Appearance.colors.colOnSecondaryContainer
                opacity: root._visualCollapsed ? 0.7 : 0
                rotation: root._visualCollapsed ? 0 : 180
                Behavior on opacity {
                    enabled: root._initialized
                    NumberAnimation { duration: 140; easing.type: Easing.OutCubic }
                }
                Behavior on rotation {
                    enabled: root._initialized && root.visible
                    NumberAnimation {
                        duration: Appearance.animation.elementMoveSmall.duration
                        easing.type: Appearance.animation.elementMoveSmall.type
                        easing.bezierCurve: Appearance.animation.elementMoveSmall.bezierCurve
                    }
                }
            }
        }

        MouseArea {
            id: headerMouseArea
            anchors.fill: parent
            enabled: root.collapsible
            cursorShape: root.collapsible ? Qt.PointingHandCursor : Qt.ArrowCursor
            onClicked: root.toggleCollapsed()
        }
    }

    Item {
        id: bodyWrapper
        Layout.fillWidth: true
        clip: root._visualCollapsed || root._collapseAnimating

        HoverHandler {
            onHoveredChanged: {
                if (hovered && root._resolvedPage) {
                    root._resolvedPage.lastInteractedSection = root
                }
            }
        }
        readonly property real _rawContentHeight: root._useLazy
            ? ((sectionLoader.item && sectionLoader.item.implicitHeight > 0)
                ? sectionLoader.item.implicitHeight
                : (root._measuredHeight > 0 ? root._measuredHeight : root.estimatedHeight))
            : sectionContent.implicitHeight
        readonly property real _contentTargetHeight: _rawContentHeight > 0 ? _rawContentHeight + 6 : 0
        implicitHeight: root._collapseAnimating ? root._animHeight : (root._visualCollapsed ? 0 : _contentTargetHeight)
        visible: !root._visualCollapsed || root._collapseAnimating
        opacity: root._visualCollapsed ? 0 : 1

        Behavior on opacity {
            enabled: root._initialized
            NumberAnimation {
                duration: root._visualCollapsed ? 150 : 220
                easing.type: Easing.OutCubic
            }
        }

        ColumnLayout {
            id: sectionContent
            y: 6
            width: parent.width
            spacing: 4
            visible: !root._useLazy
        }

        Loader {
            id: sectionLoader
            y: 6
            width: parent.width
            height: item ? item.implicitHeight : 0
            active: root._useLazy && root._isMaterialized
            asynchronous: !root.forceLoaded && !root._expandSync && !root._loadSync
            sourceComponent: root.contentComponent
            onActiveChanged: if (!active) { root._expandSync = false; root._loadSync = false }
            onLoaded: {
                root._expandSync = false
                root._loadSync = false
                if (item && item.implicitHeight > 0) {
                    root._measuredHeight = item.implicitHeight
                }
            }
        }
    }
}
