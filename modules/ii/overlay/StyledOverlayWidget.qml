pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import Quickshell
import qs
import qs.modules.common
import qs.modules.common.functions
import qs.modules.common.widgets

/*
 * To make an overlay widget:
 * 1. Create a modules/overlay/<yourWidget>/<YourWidget>.qml, using this as the base class and declare your widget content as contentItem
 * 2. Add an entry to OverlayContext.availableWidgets with identifier=<yourWidgetIdentifier>
 * 3. Add an entry in Persistent.states.overlay.<yourWidgetIdentifier> with x, y, width, height, pinned, clickthrough properties set to reasonable defaults
 * 4. Add an entry in OverlayWidgetDelegateChooser with roleValue=<yourWidgetIdentifier> and Declare your widget in there
 * Use existing entries as reference.
 */
Item {
    id: root

    // To be defined by subclasses
    required property Item contentItem
    property bool fancyBorders: true
    property bool showCenterButton: false
    property bool showClickabilityButton: true
    property bool preserveOpacityWhenPinned: false
    property bool avoidOverlapOnOpen: true

    // Defaults n stuff
    required property var modelData
    readonly property string identifier: modelData.identifier
    readonly property string materialSymbol: modelData.materialSymbol ?? "widgets"
    property string title: identifier.replace(/([A-Z])/g, " $1").replace(/^./, function(str){ return str.toUpperCase(); })
    property var persistentStateEntry: Persistent.states.overlay[identifier]
    readonly property Item canvasItem: root.findCanvas(root.parent)
    readonly property real maxX: Math.max(0, (root.canvasItem?.width ?? 0) - root.width)
    readonly property real maxY: Math.max(0, (root.canvasItem?.height ?? 0) - root.height)

    function findCanvas(item) {
        let p = item;
        while (p) {
            if (p.isWidgetCanvas === true) return p;
            p = p.parent;
        }
        return null;
    }

    function clampX(val) {
        return (root.canvasItem && root.canvasItem.width > 0)
            ? Math.round(Math.max(0, Math.min(val, root.maxX)))
            : Math.round(val);
    }

    function clampY(val) {
        return (root.canvasItem && root.canvasItem.height > 0)
            ? Math.round(Math.max(0, Math.min(val, root.maxY)))
            : Math.round(val);
    }

    property real radius: Appearance.rounding.windowRounding
    property real minimumWidth: contentItem.implicitWidth
    property real minimumHeight: contentItem.implicitHeight
    property real resizeMargin: 8
    property real padding: 6
    property real contentRadius: radius - padding

    // Resizing
    readonly property var _resizeHandles: [
        { rx: 0, ry: -1, cursor: Qt.SizeVerCursor },
        { rx: 0, ry: 1, cursor: Qt.SizeVerCursor },
        { rx: -1, ry: 0, cursor: Qt.SizeHorCursor },
        { rx: 1, ry: 0, cursor: Qt.SizeHorCursor },
        { rx: -1, ry: -1, cursor: Qt.SizeFDiagCursor },
        { rx: 1, ry: -1, cursor: Qt.SizeBDiagCursor },
        { rx: -1, ry: 1, cursor: Qt.SizeBDiagCursor },
        { rx: 1, ry: 1, cursor: Qt.SizeFDiagCursor }
    ]
    property bool resizable: true
    property bool resizing: false
    property int resizeXDirection: 0
    property int resizeYDirection: 0
    property bool draggable: GlobalStates.overlayOpen && root.open
    readonly property bool draggingOverlay: moveDragHandler.active
    property real _resizeStartMouseX: 0
    property real _resizeStartMouseY: 0
    property real _resizeStartX: 0
    property real _resizeStartY: 0
    property real _resizeStartW: 0
    property real _resizeStartH: 0
    z: 1

    function beginResize(handle, rx, ry, ex, ey) {
        if (!root.open || !GlobalStates.overlayOpen || !root.canvasItem || !root.resizable) return;
        centerAnim.stop();
        root.canvasItem.bringToFront(root);
        const pt = handle.mapToItem(root.canvasItem, ex, ey);
        root.resizing = true;
        root._resizeStartMouseX = pt.x;
        root._resizeStartMouseY = pt.y;
        root._resizeStartX = root.x;
        root._resizeStartY = root.y;
        root._resizeStartW = contentContainer.width > 0 ? contentContainer.width : contentContainer.implicitWidth;
        root._resizeStartH = contentContainer.height > 0 ? contentContainer.height : contentContainer.implicitHeight;
        root.resizeXDirection = rx;
        root.resizeYDirection = ry;
    }

    function updateResize(handle, ex, ey) {
        if (!root.resizing || !root.canvasItem) return;
        const pt = handle.mapToItem(root.canvasItem, ex, ey);
        const dx = pt.x - root._resizeStartMouseX;
        const dy = pt.y - root._resizeStartMouseY;
        const chromeW = Math.max(0, root.width - contentContainer.width);
        const chromeH = Math.max(0, root.height - contentContainer.height);

        if (root.resizeXDirection !== 0) {
            const maxAllowedW = root.resizeXDirection === -1
                ? Math.max(root.minimumWidth, root._resizeStartX + root._resizeStartW)
                : Math.max(root.minimumWidth, root.canvasItem.width - root._resizeStartX - chromeW);
            const newW = Math.round(Math.max(root.minimumWidth, Math.min(maxAllowedW, root._resizeStartW + dx * root.resizeXDirection)));
            contentContainer.implicitWidth = newW;
            if (root.resizeXDirection === -1) {
                const rightEdge = root._resizeStartX + root._resizeStartW;
                root.x = Math.round(Math.max(0, rightEdge - newW));
            }
        }
        if (root.resizeYDirection !== 0) {
            const maxAllowedH = root.resizeYDirection === -1
                ? Math.max(root.minimumHeight, root._resizeStartY + root._resizeStartH)
                : Math.max(root.minimumHeight, root.canvasItem.height - root._resizeStartY - chromeH);
            const newH = Math.round(Math.max(root.minimumHeight, Math.min(maxAllowedH, root._resizeStartH + dy * root.resizeYDirection)));
            contentContainer.implicitHeight = newH;
            if (root.resizeYDirection === -1) {
                const bottomEdge = root._resizeStartY + root._resizeStartH;
                root.y = Math.round(Math.max(0, bottomEdge - newH));
            }
        }
    }

    function endResize() {
        if (!root.resizing) return;
        root.resizing = false;
        root.x = root.clampX(root.x);
        root.y = root.clampY(root.y);
        root.savePosition();
    }

    ParallelAnimation {
        id: centerAnim
        NumberAnimation {
            id: centerAnimX
            target: root
            property: "x"
            duration: Math.round(240 / Appearance.animation.speedScale)
            easing.type: Easing.BezierSpline
            easing.bezierCurve: Appearance.animationCurves.expressiveSmoothSpatial
        }
        NumberAnimation {
            id: centerAnimY
            target: root
            property: "y"
            duration: Math.round(240 / Appearance.animation.speedScale)
            easing.type: Easing.BezierSpline
            easing.bezierCurve: Appearance.animationCurves.expressiveSmoothSpatial
        }
    }

    // Positioning & sizing
    x: 0
    y: 0
    property bool pinned: persistentStateEntry.pinned
    property bool clickthrough: persistentStateEntry.clickthrough
    onWidthChanged: {
        if (!root.draggingOverlay && !root.resizing && !centerAnim.running && root.canvasItem && root.canvasItem.width > 0) {
            root.x = root.clampX(root.x);
        }
    }
    onHeightChanged: {
        if (!root.draggingOverlay && !root.resizing && !centerAnim.running && root.canvasItem && root.canvasItem.height > 0) {
            root.y = root.clampY(root.y);
        }
    }
    opacity: {
        if (OverlayContext.animOpen) return 1.0;
        if (root.actuallyPinned) return (root.clickthrough && !root.preserveOpacityWhenPinned) ? Config.options.overlay.clickthroughOpacity : 1.0;
        return 0.0;
    }
    scale: (OverlayContext.animOpen || root.actuallyPinned) ? 1.0 : (Config.options.overlay.openingZoomAnimation ? 0.96 : 1.0)

    Behavior on opacity {
        NumberAnimation { duration: OverlayContext.animDuration; easing.type: Easing.OutCubic }
    }
    Behavior on scale {
        NumberAnimation { duration: OverlayContext.animDuration; easing.type: Easing.OutCubic }
    }

    // Guarded states & registration funcs
    property bool _completed: false
    property bool open: Persistent.states.overlay.open.includes(root.identifier)
    property bool actuallyPinned: pinned && open
    property bool actuallyClickable: !clickthrough && actuallyPinned && open
    onActuallyPinnedChanged: reportPinnedState();
    onActuallyClickableChanged: reportClickableState();
    function reportPinnedState() {
        OverlayContext.pin(identifier, actuallyPinned);
    }
    function reportClickableState() {
        OverlayContext.registerClickableWidget(contentItem, actuallyClickable);
    }

    function resetWidgetTransform() {
        widgetScale.xScale = 1.0;
        widgetScale.yScale = 1.0;
        widgetSlide.y = 0;
        border.opacity = 1.0;
    }

    ParallelAnimation {
        id: widgetEnterAnim
        NumberAnimation {
            target: widgetScale
            property: "yScale"
            to: 1.0
            duration: Math.round(145 / Appearance.animation.speedScale)
            easing.type: Easing.BezierSpline
            easing.bezierCurve: Appearance.animationCurves.expressiveSmoothSpatial
        }
        NumberAnimation {
            target: widgetScale
            property: "xScale"
            to: 1.0
            duration: Math.round(145 / Appearance.animation.speedScale)
            easing.type: Easing.BezierSpline
            easing.bezierCurve: Appearance.animationCurves.expressiveDropExpand
        }
        NumberAnimation {
            target: widgetSlide
            property: "y"
            to: 0
            duration: Math.round(145 / Appearance.animation.speedScale)
            easing.type: Easing.BezierSpline
            easing.bezierCurve: Appearance.animationCurves.expressiveSmoothSpatial
        }
        NumberAnimation {
            target: border
            property: "opacity"
            to: 1.0
            duration: Math.round(120 / Appearance.animation.speedScale)
            easing.type: Easing.OutCubic
        }
    }

    ParallelAnimation {
        id: widgetExitAnim
        NumberAnimation {
            target: widgetScale
            property: "yScale"
            to: 0.86
            duration: Math.round(145 / Appearance.animation.speedScale)
            easing.type: Easing.BezierSpline
            easing.bezierCurve: Appearance.animationCurves.expressiveSmoothExit
        }
        NumberAnimation {
            target: widgetScale
            property: "xScale"
            to: 0.90
            duration: Math.round(145 / Appearance.animation.speedScale)
            easing.type: Easing.BezierSpline
            easing.bezierCurve: Appearance.animationCurves.expressiveSmoothExit
        }
        NumberAnimation {
            target: widgetSlide
            property: "y"
            to: 14
            duration: Math.round(145 / Appearance.animation.speedScale)
            easing.type: Easing.BezierSpline
            easing.bezierCurve: Appearance.animationCurves.expressiveSmoothExit
        }
        NumberAnimation {
            target: border
            property: "opacity"
            to: 0.0
            duration: Math.round(120 / Appearance.animation.speedScale)
            easing.type: Easing.OutCubic
        }
        onFinished: {
            if (!root.open) {
                OverlayContext.finishClosingWidget(root.identifier);
            }
        }
    }

    function launchDeferredEnter() {
        enterFrameKick.running = false;
        enterFallbackTimer.stop();
        if (!root || !root.open) return;
        if (OverlayContext.animOpen) {
            widgetEnterAnim.start();
        } else {
            root.resetWidgetTransform();
        }
    }

    FrameAnimation {
        id: enterFrameKick
        running: false
        onTriggered: root.launchDeferredEnter()
    }

    Timer {
        id: enterFallbackTimer
        interval: 24
        repeat: false
        onTriggered: root.launchDeferredEnter()
    }

    // Self-registeration with OverlayContext
    Component.onCompleted: {
        const canvas = root.canvasItem;
        if (canvas) canvas.registerWidget(root);
        root.x = root.clampX(root.persistentStateEntry.x);
        root.y = root.clampY(root.persistentStateEntry.y);
        reportPinnedState();
        reportClickableState();
        if (OverlayContext.animOpen && root.open) {
            if (root.avoidOverlapOnOpen && !root.pinned && canvas && canvas.width > 0 && canvas.height > 0) {
                const otherRects = [];
                for (let i = 0; i < canvas.registeredWidgets.length; i++) {
                    const w = canvas.registeredWidgets[i];
                    if (w && w !== root && w.open && w.visible && w.width > 0 && w.height > 0) {
                        otherRects.push({ x: w.x, y: w.y, width: w.width, height: w.height });
                    }
                }
                const placed = OverlayContext.findFreePosition(
                    root.persistentStateEntry.x,
                    root.persistentStateEntry.y,
                    root.implicitWidth,
                    root.implicitHeight,
                    canvas.width,
                    canvas.height,
                    otherRects
                );
                if (placed.moved) {
                    root.x = placed.x;
                    root.y = placed.y;
                    root.persistentStateEntry.x = placed.x;
                    root.persistentStateEntry.y = placed.y;
                }
            }
            if (canvas) canvas.bringToFront(root);
            widgetEnterAnim.stop();
            widgetExitAnim.stop();
            widgetScale.xScale = 0.90;
            widgetScale.yScale = 0.86;
            widgetSlide.y = 14;
            border.opacity = 0.0;
            enterFrameKick.running = true;
            enterFallbackTimer.restart();
        }
        root._completed = true;
    }

    onOpenChanged: {
        if (!root._completed) return;
        if (root.open) {
            widgetExitAnim.stop();
            const canvas = root.canvasItem;
            if (canvas) canvas.bringToFront(root);
            if (OverlayContext.animOpen) {
                widgetEnterAnim.restart();
            } else {
                root.resetWidgetTransform();
            }
        } else {
            root.resizing = false;
            centerAnim.stop();
            enterFrameKick.running = false;
            enterFallbackTimer.stop();
            widgetEnterAnim.stop();
            if (OverlayContext.animOpen && OverlayContext.contentShown) {
                widgetExitAnim.restart();
            } else {
                OverlayContext.finishClosingWidget(root.identifier);
            }
        }
    }

    Component.onDestruction: {
        if (root.canvasItem) root.canvasItem.unregisterWidget(root);
        OverlayContext.pin(root.identifier, false);
        OverlayContext.registerClickableWidget(root.contentItem, false);
    }

    Connections {
        target: root.canvasItem
        function onWidthChanged() {
            if (!root.draggingOverlay && !root.resizing && !centerAnim.running) root.x = root.clampX(root.x);
        }
        function onHeightChanged() {
            if (!root.draggingOverlay && !root.resizing && !centerAnim.running) root.y = root.clampY(root.y);
        }
    }

    Connections {
        target: OverlayContext
        function onRequestCenter(identifier) {
            if (identifier === root.identifier) {
                root.center()
            }
        }
    }

    // Border-only resize handles (never overlap widget content or drag area)
    Repeater {
        model: (root.resizable && root.draggable) ? root._resizeHandles : []
        delegate: MouseArea {
            id: resizeHandle
            required property var modelData
            z: 10
            acceptedButtons: Qt.LeftButton
            preventStealing: true
            cursorShape: modelData.cursor
            x: modelData.rx === -1 ? 0 : (modelData.rx === 1 ? root.width - root.resizeMargin : root.resizeMargin)
            y: modelData.ry === -1 ? 0 : (modelData.ry === 1 ? root.height - root.resizeMargin : root.resizeMargin)
            width: modelData.rx !== 0 ? root.resizeMargin : Math.max(0, root.width - root.resizeMargin * 2)
            height: modelData.ry !== 0 ? root.resizeMargin : Math.max(0, root.height - root.resizeMargin * 2)
            onPressed: (event) => root.beginResize(resizeHandle, modelData.rx, modelData.ry, event.x, event.y)
            onPositionChanged: (event) => root.updateResize(resizeHandle, event.x, event.y)
            onReleased: root.endResize()
            onCanceled: root.endResize()
        }
    }

    function close() {
        OverlayContext.closeWidget(root.identifier);
    }

    function togglePinned() {
        persistentStateEntry.pinned = !persistentStateEntry.pinned;
    }

    function toggleClickthrough() {
        persistentStateEntry.clickthrough = !persistentStateEntry.clickthrough;
    }

    function savePosition(xPos = root.x, yPos = root.y, width = contentContainer.implicitWidth, height = contentContainer.implicitHeight) {
        const nextX = root.clampX(xPos);
        const nextY = root.clampY(yPos);
        const nextW = Math.round(width);
        const nextH = Math.round(height);
        if (persistentStateEntry.x !== nextX) persistentStateEntry.x = nextX;
        if (persistentStateEntry.y !== nextY) persistentStateEntry.y = nextY;
        if (persistentStateEntry.width !== nextW) persistentStateEntry.width = nextW;
        if (persistentStateEntry.height !== nextH) persistentStateEntry.height = nextH;
    }

    function center() {
        if (!root.canvasItem) return;
        root.canvasItem.bringToFront(root);
        const cw = contentContainer.width > 0 ? contentContainer.width : contentContainer.implicitWidth;
        const ch = contentContainer.height > 0 ? contentContainer.height : contentContainer.implicitHeight;
        const contentCenterX = root.resizeMargin + contentContainer.x + cw / 2;
        const contentCenterY = root.resizeMargin + contentContainer.y + ch / 2;
        const targetX = root.clampX(root.canvasItem.width / 2 - contentCenterX);
        const targetY = root.clampY(root.canvasItem.height / 2 - contentCenterY);
        centerAnim.stop();
        centerAnimX.to = targetX;
        centerAnimY.to = targetY;
        centerAnim.restart();
        root.savePosition(targetX, targetY);
    }

    visible: !GlobalStates.screenLocked && (root.actuallyPinned || OverlayContext.contentShown || opacity > 0.005)
    implicitWidth: contentColumn.implicitWidth + resizeMargin * 2
    implicitHeight: contentColumn.implicitHeight + resizeMargin * 2

    Rectangle {
        id: border
        anchors {
            fill: parent
            margins: root.resizeMargin
        }
        color: ColorUtils.transparentize(Appearance.colors.colLayer1Base, (root.fancyBorders && OverlayContext.animOpen) ? 0 : 1)
        radius: root.radius
        border.color: ColorUtils.transparentize(Appearance.colors.colOutlineVariant, OverlayContext.animOpen ? 0 : 1)
        border.width: 1

        transform: [
            Scale {
                id: widgetScale
                origin.x: border.width * 0.5
                origin.y: border.height * 0.35
                xScale: 1.0
                yScale: 1.0
            },
            Translate {
                id: widgetSlide
                y: 0
            }
        ]

        Behavior on color {
            ColorAnimation { duration: OverlayContext.animDuration; easing.type: Easing.OutCubic }
        }
        Behavior on border.color {
            ColorAnimation { duration: OverlayContext.animDuration; easing.type: Easing.OutCubic }
        }

        HoverHandler {
            id: moveHoverHandler
            enabled: root.draggable && !root.resizing
            cursorShape: (moveDragHandler.active || moveTapHandler.pressed) ? Qt.ClosedHandCursor : Qt.OpenHandCursor
        }

        TapHandler {
            id: moveTapHandler
            enabled: root.draggable && !root.resizing
            acceptedButtons: Qt.LeftButton
            grabPermissions: PointerHandler.TakeOverForbidden
            onPressedChanged: {
                if (pressed) {
                    centerAnim.stop();
                    if (root.canvasItem) root.canvasItem.bringToFront(root);
                }
            }
        }

        DragHandler {
            id: moveDragHandler
            enabled: root.draggable && !root.resizing
            acceptedButtons: Qt.LeftButton
            dragThreshold: 0
            grabPermissions: PointerHandler.CanTakeOverFromHandlersOfSameType | PointerHandler.CanTakeOverFromHandlersOfDifferentType
            target: root
            xAxis.minimum: 0
            xAxis.maximum: root.maxX
            yAxis.minimum: 0
            yAxis.maximum: root.maxY
            onActiveChanged: {
                if (active) {
                    centerAnim.stop();
                    if (root.canvasItem) root.canvasItem.bringToFront(root);
                } else {
                    root.x = root.clampX(root.x);
                    root.y = root.clampY(root.y);
                    root.savePosition();
                }
            }
        }

        ColumnLayout {
            id: contentColumn
            anchors.fill: parent
            spacing: 0

            // Title bar
            Rectangle {
                id: titleBar
                opacity: OverlayContext.animOpen ? 1 : 0
                enabled: OverlayContext.animOpen && root.open
                Layout.fillWidth: true
                Layout.leftMargin: root.fancyBorders ? 0 : border.border.width
                Layout.rightMargin: root.fancyBorders ? 0 : border.border.width
                Layout.topMargin: root.fancyBorders ? 0 : border.border.width
                implicitWidth: titleBarRow.implicitWidth + root.padding * 2
                implicitHeight: titleBarRow.implicitHeight + root.padding * 2
                color: root.fancyBorders ? "transparent" : Appearance.colors.colLayer1Base
                topLeftRadius: root.fancyBorders ? 0 : Math.max(0, root.radius - border.border.width)
                topRightRadius: root.fancyBorders ? 0 : Math.max(0, root.radius - border.border.width)

                Behavior on opacity {
                    NumberAnimation { duration: OverlayContext.animDuration; easing.type: Easing.OutCubic }
                }
                
                RowLayout {
                    id: titleBarRow
                    anchors {
                        fill: parent
                        margins: root.padding
                    }
                    spacing: 2

                    MaterialSymbol {
                        text: root.materialSymbol
                        Layout.leftMargin: 6
                        iconSize: 20
                        Layout.alignment: Qt.AlignVCenter
                        Layout.rightMargin: 4
                    }
                    
                    StyledText {
                        Layout.fillWidth: true
                        text: root.title
                        elide: Text.ElideRight
                    }

                    TitlebarButton {
                        visible: root.showCenterButton
                        materialSymbol: "recenter"
                        onClicked: root.center()
                        StyledToolTip {
                            text: "Center"
                        }
                    }

                    TitlebarButton {
                        readonly property bool shown: root.pinned && root.showClickabilityButton
                        visible: shown || opacity > 0.005
                        enabled: shown
                        opacity: shown ? 1 : 0
                        scale: shown ? 1 : 0.72
                        Layout.preferredWidth: shown ? implicitWidth : 0
                        materialSymbol: "mouse"
                        toggled: !root.clickthrough
                        onClicked: root.toggleClickthrough()
                        Behavior on opacity {
                            enabled: OverlayContext.animOpen
                            NumberAnimation { duration: Math.round(110 / Appearance.animation.speedScale); easing.type: Easing.BezierSpline; easing.bezierCurve: Appearance.animationCurves.expressiveEffects }
                        }
                        Behavior on scale {
                            enabled: OverlayContext.animOpen
                            NumberAnimation { duration: Math.round(140 / Appearance.animation.speedScale); easing.type: Easing.BezierSpline; easing.bezierCurve: Appearance.animationCurves.expressiveSmoothSpatial }
                        }
                        Behavior on Layout.preferredWidth {
                            enabled: OverlayContext.animOpen
                            NumberAnimation { duration: Math.round(140 / Appearance.animation.speedScale); easing.type: Easing.BezierSpline; easing.bezierCurve: Appearance.animationCurves.expressiveSmoothSpatial }
                        }
                        StyledToolTip {
                            text: "Clickable when pinned"
                        }
                    }

                    TitlebarButton {
                        materialSymbol: "keep"
                        toggled: root.pinned
                        onClicked: root.togglePinned()
                        StyledToolTip {
                            text: "Pin"
                        }
                    }

                    TitlebarButton {
                        materialSymbol: "close"
                        onClicked: root.close()
                        StyledToolTip {
                            text: "Close"
                        }
                    }
                }
            }

            // Content
            Item {
                id: contentContainer
                enabled: root.open
                Layout.fillWidth: true
                Layout.fillHeight: true
                Layout.margins: root.fancyBorders ? root.padding : 0
                Layout.topMargin: -border.border.width // Border of a rectangle is drawn inside its bounds, so we do this to make the gap not too big
                Layout.alignment: Qt.AlignHCenter | Qt.AlignVCenter
                implicitWidth: Math.max(root.persistentStateEntry.width, root.minimumWidth)
                implicitHeight: Math.max(root.persistentStateEntry.height, root.minimumHeight)
                children: [root.contentItem]
            }
        }
    }


    component TitlebarButton: RippleButton {
        id: titlebarButton
        required property string materialSymbol
        buttonRadius: height / 2
        implicitHeight: contentItem.implicitHeight
        implicitWidth: implicitHeight
        padding: 0

        colBackgroundToggled: Appearance.colors.colSecondaryContainer
        colBackgroundToggledHover: Appearance.colors.colSecondaryContainerHover
        colRippleToggled: Appearance.colors.colSecondaryContainerActive

        contentItem: Item {
            anchors.centerIn: parent
            implicitWidth: 30
            implicitHeight: 30

            MaterialSymbol {
                id: iconWidget
                anchors.centerIn: parent
                iconSize: 20
                text: titlebarButton.materialSymbol
                fill: titlebarButton.toggled
                color: titlebarButton.toggled ? Appearance.colors.colOnSecondaryContainer : Appearance.colors.colOnSurface
            }
        }
    }
}
