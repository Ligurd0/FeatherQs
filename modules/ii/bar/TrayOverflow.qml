pragma ComponentBehavior: Bound
import qs
import qs.services
import qs.modules.common
import qs.modules.common.widgets
import qs.modules.common.functions
import QtQuick
import Quickshell
import Quickshell.Services.SystemTray
import Quickshell.Wayland

Scope {
    id: root

    Connections {
        target: TrayService
        function onUnpinnedItemsChanged() {
            if (TrayService.unpinnedItems.length === 0 && GlobalStates.trayOverflowOpen) {
                GlobalStates.trayOverflowOpen = false
            }
        }
    }

    Connections {
        target: GlobalStates
        function onScreenLockedChanged() {
            if (GlobalStates.screenLocked && GlobalStates.trayOverflowOpen)
                GlobalStates.trayOverflowOpen = false
        }
        function onOverviewOpenChanged() {
            if (GlobalStates.overviewOpen && GlobalStates.trayOverflowOpen)
                GlobalStates.trayOverflowOpen = false
        }
        function onSidebarLeftOpenChanged() {
            if (GlobalStates.sidebarLeftOpen && GlobalStates.trayOverflowOpen)
                GlobalStates.trayOverflowOpen = false
        }
        function onSidebarRightOpenChanged() {
            if (GlobalStates.sidebarRightOpen && GlobalStates.trayOverflowOpen)
                GlobalStates.trayOverflowOpen = false
        }
        function onMediaControlsOpenChanged() {
            if (GlobalStates.mediaControlsOpen && GlobalStates.trayOverflowOpen)
                GlobalStates.trayOverflowOpen = false
        }
        function onSessionOpenChanged() {
            if (GlobalStates.sessionOpen && GlobalStates.trayOverflowOpen)
                GlobalStates.trayOverflowOpen = false
        }
        function onBarStyleEditorOpenChanged() {
            if (GlobalStates.barStyleEditorOpen && GlobalStates.trayOverflowOpen)
                GlobalStates.trayOverflowOpen = false
        }
    }

    Variants {
        model: {
            const screens = Quickshell.screens
            const list = Config.options.bar.screenList
            if (!list || list.length === 0)
                return screens
            return screens.filter(screen => list.includes(screen.name))
        }

        Scope {
            id: screenScope
            required property ShellScreen modelData
            property var activeMenu: null

            readonly property bool isTargetScreen: GlobalStates.trayOverflowScreen === ""
                || GlobalStates.trayOverflowScreen === screenScope.modelData.name
            readonly property bool isOpenForScreen: GlobalStates.trayOverflowOpen
                && screenScope.isTargetScreen
                && !GlobalStates.screenLocked

            function closeActiveMenu(immediate) {
                if (!screenScope.activeMenu) return
                const m = screenScope.activeMenu
                screenScope.activeMenu = null
                if (typeof m.close === "function")
                    m.close(Boolean(immediate))
            }

            function setActiveMenu(win) {
                if (screenScope.activeMenu && screenScope.activeMenu !== win) {
                    if (typeof screenScope.activeMenu.close === "function")
                        screenScope.activeMenu.close(true)
                    screenScope.activeMenu = null
                }
                screenScope.activeMenu = win
            }

            function clearActiveMenu(win) {
                if (!win || screenScope.activeMenu === win)
                    screenScope.activeMenu = null
            }

            function closeAll() {
                screenScope.closeActiveMenu(false)
                GlobalStates.trayOverflowOpen = false
            }

            // Full-screen click catcher behind the bar (same WlrLayer.Top order as MediaControls)
            PanelWindow {
                id: dismissBackdropWindow
                screen: screenScope.modelData
                visible: true
                exclusionMode: ExclusionMode.Ignore
                exclusiveZone: 0
                color: "transparent"
                WlrLayershell.namespace: "quickshell:trayOverflow"
                WlrLayershell.layer: WlrLayer.Top
                WlrLayershell.keyboardFocus: WlrKeyboardFocus.None

                anchors {
                    top: true
                    bottom: true
                    left: true
                    right: true
                }

                readonly property bool dismissActive: screenScope.isOpenForScreen

                mask: Region {
                    item: dismissBackdropWindow.dismissActive ? dismissBackdrop : null
                    Region {
                        intersection: Intersection.Subtract
                        x: panelWindow.cardX
                        y: panelWindow.cardY
                        width: panelWindow.cardW
                        height: panelWindow.cardH
                    }
                }

                MouseArea {
                    id: dismissBackdrop
                    anchors.fill: parent
                    acceptedButtons: Qt.AllButtons
                    enabled: dismissBackdropWindow.dismissActive
                    onPressed: screenScope.closeAll()
                }
            }

            // Behind-the-bar tray overflow surface (mounted BEFORE Bar on WlrLayer.Top)
            PanelWindow {
                id: panelWindow
                screen: screenScope.modelData
                visible: true
                exclusionMode: ExclusionMode.Ignore
                exclusiveZone: 0
                color: "transparent"
                WlrLayershell.namespace: "quickshell:trayOverflow"
                WlrLayershell.layer: WlrLayer.Top
                WlrLayershell.keyboardFocus: (screenScope.isOpenForScreen && !screenScope.activeMenu)
                    ? WlrKeyboardFocus.OnDemand
                    : WlrKeyboardFocus.None

                readonly property bool barVertical: Config.options.bar.vertical
                readonly property string barEdge: !barVertical
                    ? (Config.options.bar.bottom ? "bottom" : "top")
                    : (Config.options.bar.bottom ? "right" : "left")
                readonly property real barThickness: barVertical ? Appearance.sizes.verticalBarWidth : Appearance.sizes.barHeight
                readonly property real inset: Math.max(8, Config.options.hyprland.general.gapsOut ?? 8)
                readonly property var reserved: {
                    const monitor = HyprlandData.monitors.find(m => m.name === screenScope.modelData.name)
                    const base = monitor?.reserved ? [monitor.reserved[0], monitor.reserved[1], monitor.reserved[2], monitor.reserved[3]] : [0, 0, 0, 0]
                    const framePx = Config.options.bar.showFrame ? Config.options.bar.frameThickness : 0
                    const floatMargin = Config.options.bar.cornerStyle === 3 ? 5 : 0
                    const extraGap = Config.options.bar.cornerStyle === 1 ? Appearance.sizes.hyprlandGapsOut : 0
                    const barExtent = panelWindow.barThickness + floatMargin + framePx + extraGap
                    if (panelWindow.barEdge === "left") base[0] = barExtent
                    else if (panelWindow.barEdge === "top") base[1] = barExtent
                    else if (panelWindow.barEdge === "right") base[2] = barExtent
                    else base[3] = barExtent
                    return base
                }

                // Expressive floating toolbar layout (single sleek pill for 1–4 items, sculpted grid for 5+)
                readonly property int itemCount: TrayService.unpinnedItems.length
                readonly property int gridCols: {
                    const n = panelWindow.itemCount
                    if (panelWindow.barVertical) {
                        if (n <= 4) return 1
                        if (n <= 8) return 2
                        return Math.min(4, Math.ceil(Math.sqrt(n)))
                    }
                    if (n <= 4) return Math.max(1, n)
                    if (n <= 6) return 3
                    if (n <= 8) return 4
                    if (n === 9) return 3
                    return Math.min(5, Math.ceil(Math.sqrt(n)))
                }
                readonly property int gridRows: Math.max(1, Math.ceil(Math.max(1, panelWindow.itemCount) / panelWindow.gridCols))
                readonly property real cellSize: 40
                readonly property real gridSpacing: 6
                readonly property real cardPadding: 8
                readonly property real targetCardW: Math.max(cellSize + cardPadding * 2, gridCols * cellSize + (gridCols - 1) * gridSpacing + cardPadding * 2)
                readonly property real targetCardH: Math.max(cellSize + cardPadding * 2, gridRows * cellSize + (gridRows - 1) * gridSpacing + cardPadding * 2)
                property real cardW: targetCardW
                property real cardH: targetCardH
                Behavior on cardW {
                    enabled: panelWindow.isShown && !openAnim.running && !closeAnim.running
                    NumberAnimation {
                        duration: Math.round(240 / Appearance.animation.speedScale)
                        easing.type: Easing.BezierSpline
                        easing.bezierCurve: Appearance.animationCurves.expressiveDefaultSpatial
                    }
                }
                Behavior on cardH {
                    enabled: panelWindow.isShown && !openAnim.running && !closeAnim.running
                    NumberAnimation {
                        duration: Math.round(240 / Appearance.animation.speedScale)
                        easing.type: Easing.BezierSpline
                        easing.bezierCurve: Appearance.animationCurves.expressiveDefaultSpatial
                    }
                }

                readonly property real cardRadius: (panelWindow.gridRows === 1 || panelWindow.gridCols === 1)
                    ? Math.min(panelWindow.cardW, panelWindow.cardH) / 2
                    : 22
                readonly property real closedRadius: Math.max(panelWindow.cardRadius, Math.min(panelWindow.cardW, panelWindow.cardH) / 2)
                property real animRadius: closedRadius
                property bool isShown: false
                property real contentReveal: 0.0
                property real cardX: 0
                property real cardY: 0
                property real closedSlideX: 0
                property real closedSlideY: 0
                property real closedScaleX: 0.32
                property real closedScaleY: 0.32
                readonly property real revealDirX: panelWindow.barEdge === "left" ? -1 : (panelWindow.barEdge === "right" ? 1 : 0)
                readonly property real revealDirY: panelWindow.barEdge === "top" ? -1 : (panelWindow.barEdge === "bottom" ? 1 : 0)

                readonly property list<real> m3ContainerSpring: [0.26, 1.32, 0.20, 1.00, 1, 1]
                readonly property list<real> m3ContainerExit: [0.38, 0.00, 0.20, 1.00, 1, 1]
                readonly property list<real> m3RadiusEnter: [0.22, 1.00, 0.20, 1.00, 1, 1]
                readonly property list<real> m3RadiusExit: [0.22, 0.00, 0.15, 1.00, 1, 1]

                readonly property real screenW: panelWindow.screen?.width ?? 1920
                readonly property real screenH: panelWindow.screen?.height ?? 1080
                readonly property real padLeft: Math.max(28, Math.ceil(Math.max(0, -panelWindow.closedSlideX) + 20))
                readonly property real padRight: Math.max(28, Math.ceil(Math.max(0, panelWindow.closedSlideX) + 20))
                readonly property real padTop: Math.max(28, Math.ceil(Math.max(0, -panelWindow.closedSlideY) + 20))
                readonly property real padBottom: Math.max(28, Math.ceil(Math.max(0, panelWindow.closedSlideY) + 20))
                readonly property real winLeft: Math.max(0, Math.round(panelWindow.cardX - panelWindow.padLeft))
                readonly property real winTop: Math.max(0, Math.round(panelWindow.cardY - panelWindow.padTop))

                anchors {
                    top: true
                    left: true
                }
                margins {
                    left: panelWindow.winLeft
                    top: panelWindow.winTop
                }
                implicitWidth: Math.max(1, Math.min(panelWindow.screenW - panelWindow.winLeft, Math.ceil(panelWindow.cardW + (panelWindow.cardX - panelWindow.winLeft) + panelWindow.padRight)))
                implicitHeight: Math.max(1, Math.min(panelWindow.screenH - panelWindow.winTop, Math.ceil(panelWindow.cardH + (panelWindow.cardY - panelWindow.winTop) + panelWindow.padBottom)))

                mask: Region {
                    item: screenScope.isOpenForScreen ? popupInputArea : null
                }

                function updateAnchorGeometry() {
                    const screenW = panelWindow.screen?.width ?? 1920
                    const screenH = panelWindow.screen?.height ?? 1080
                    const W = panelWindow.targetCardW
                    const H = panelWindow.targetCardH
                    const r = panelWindow.reserved
                    const inset = panelWindow.inset
                    const minCardX = r[0] + inset
                    const maxCardX = Math.max(minCardX, screenW - r[2] - inset - W)
                    const minCardY = r[1] + inset
                    const maxCardY = Math.max(minCardY, screenH - r[3] - inset - H)

                    let cx = Math.max(minCardX, Math.min(maxCardX, screenW - r[2] - inset - W))
                    let cy = Math.max(minCardY, Math.min(maxCardY, r[1] + inset))
                    let sx = Math.max(0.22, Math.min(0.55, 24 / W))
                    let sy = Math.max(0.22, Math.min(0.55, 24 / H))
                    const fallbackGap = Math.max(36, (panelWindow.barEdge === "left" ? r[0] : (panelWindow.barEdge === "top" ? r[1] : (panelWindow.barEdge === "right" ? r[2] : r[3]))) + inset)
                    let dx = panelWindow.barEdge === "left" ? -fallbackGap : (panelWindow.barEdge === "right" ? fallbackGap : 0)
                    let dy = panelWindow.barEdge === "top" ? -fallbackGap : (panelWindow.barEdge === "bottom" ? fallbackGap : 0)

                    const anchor = GlobalStates.trayAnchorItems?.[screenScope.modelData.name] ?? null
                    const barWin = anchor ? (anchor.QsWindow?.window ?? null) : null
                    if (anchor && barWin && barWin.width > 0 && barWin.height > 0) {
                        const marginLeft = Math.max(0, barWin.margins.left ?? 0)
                        const marginRight = Math.max(0, barWin.margins.right ?? 0)
                        const marginTop = Math.max(0, barWin.margins.top ?? 0)
                        const marginBottom = Math.max(0, barWin.margins.bottom ?? 0)

                        let barScreenX = 0
                        let barScreenY = 0
                        if (!panelWindow.barVertical) {
                            barScreenX = barWin.anchors.left ? marginLeft : Math.max(0, (screenW - barWin.width) / 2)
                            barScreenY = panelWindow.barEdge === "bottom"
                                ? (screenH - barWin.height - marginBottom)
                                : marginTop
                        } else {
                            barScreenY = barWin.anchors.top ? marginTop : Math.max(0, (screenH - barWin.height) / 2)
                            barScreenX = panelWindow.barEdge === "right"
                                ? (screenW - barWin.width - marginRight)
                                : marginLeft
                        }

                        const pt = anchor.mapToItem(null, 0, 0)
                        const btnW = Math.max(20, anchor.width > 0 ? anchor.width : 24)
                        const btnH = Math.max(20, anchor.height > 0 ? anchor.height : 24)
                        const btnX = barScreenX + pt.x
                        const btnY = barScreenY + pt.y
                        const btnCX = btnX + btnW / 2
                        const btnCY = btnY + btnH / 2

                        if (!panelWindow.barVertical) {
                            cx = Math.max(minCardX, Math.min(maxCardX, btnCX - W / 2))
                            cy = panelWindow.barEdge === "bottom" ? maxCardY : minCardY
                        } else {
                            cx = panelWindow.barEdge === "right" ? maxCardX : minCardX
                            cy = Math.max(minCardY, Math.min(maxCardY, btnCY - H / 2))
                        }

                        sx = Math.max(0.22, Math.min(0.55, btnW / W))
                        sy = Math.max(0.22, Math.min(0.55, btnH / H))

                        const originX = panelWindow.barEdge === "left" ? 0 : (panelWindow.barEdge === "right" ? W : W / 2)
                        const originY = panelWindow.barEdge === "top" ? 0 : (panelWindow.barEdge === "bottom" ? H : H / 2)
                        dx = btnCX - (cx + originX)
                        dy = btnCY - (cy + originY)
                    } else {
                        if (panelWindow.barEdge === "top") cy = minCardY
                        else if (panelWindow.barEdge === "bottom") cy = maxCardY
                        else if (panelWindow.barEdge === "left") cx = minCardX
                        else cx = maxCardX
                    }

                    panelWindow.cardX = cx
                    panelWindow.cardY = cy
                    panelWindow.closedScaleX = sx
                    panelWindow.closedScaleY = sy
                    panelWindow.closedSlideX = dx
                    panelWindow.closedSlideY = dy
                }

                function snapHideForLock() {
                    if (!panelWindow.isShown && !openAnim.running && !closeAnim.running && !screenScope.isOpenForScreen) return
                    openAnim.stop()
                    closeAnim.stop()
                    screenScope.closeActiveMenu(true)
                    panelWindow.isShown = false
                    popupContent.opacity = 0
                    cardScale.xScale = panelWindow.closedScaleX
                    cardScale.yScale = panelWindow.closedScaleY
                    cardSlide.x = panelWindow.closedSlideX
                    cardSlide.y = panelWindow.closedSlideY
                    panelWindow.animRadius = panelWindow.closedRadius
                    panelWindow.contentReveal = 0.0
                }

                function playOpen() {
                    if (GlobalStates.screenLocked || TrayService.unpinnedItems.length === 0) return
                    if (GlobalFocusGrab.dismissable.length > 0)
                        GlobalFocusGrab.dismiss()
                    const wasHidden = !panelWindow.isShown || popupContent.opacity <= 0.005
                    panelWindow.updateAnchorGeometry()
                    closeAnim.stop()
                    panelWindow.isShown = true
                    if (wasHidden) {
                        popupContent.opacity = 0.01
                        cardScale.xScale = panelWindow.closedScaleX
                        cardScale.yScale = panelWindow.closedScaleY
                        cardSlide.x = panelWindow.closedSlideX
                        cardSlide.y = panelWindow.closedSlideY
                        panelWindow.animRadius = panelWindow.closedRadius
                        panelWindow.contentReveal = 0.0
                    }
                    openAnim.restart()
                    popupContent.forceActiveFocus()
                    Qt.callLater(() => {
                        if (screenScope.isOpenForScreen && !screenScope.activeMenu)
                            popupContent.forceActiveFocus()
                    })
                }

                function playClose() {
                    if (GlobalStates.screenLocked) {
                        panelWindow.snapHideForLock()
                        return
                    }
                    screenScope.closeActiveMenu(false)
                    panelWindow.updateAnchorGeometry()
                    openAnim.stop()
                    if (panelWindow.isShown) {
                        closeAnim.restart()
                    }
                }

                onTargetCardWChanged: {
                    if (panelWindow.isShown && !openAnim.running && !closeAnim.running)
                        Qt.callLater(panelWindow.updateAnchorGeometry)
                }
                onTargetCardHChanged: {
                    if (panelWindow.isShown && !openAnim.running && !closeAnim.running)
                        Qt.callLater(panelWindow.updateAnchorGeometry)
                }

                Component.onCompleted: {
                    panelWindow.updateAnchorGeometry()
                    if (screenScope.isOpenForScreen) {
                        Qt.callLater(() => {
                            if (screenScope.isOpenForScreen)
                                panelWindow.playOpen()
                        })
                    }
                }

                Connections {
                    target: screenScope
                    function onIsOpenForScreenChanged() {
                        if (screenScope.isOpenForScreen) panelWindow.playOpen()
                        else panelWindow.playClose()
                    }
                }

                Connections {
                    target: GlobalStates
                    function onScreenLockedChanged() {
                        if (GlobalStates.screenLocked)
                            panelWindow.snapHideForLock()
                    }
                }

                ParallelAnimation {
                    id: openAnim
                    NumberAnimation {
                        target: cardSlide
                        property: "x"
                        to: 0
                        duration: Math.round(368 / Appearance.animation.speedScale)
                        easing.type: Easing.BezierSpline
                        easing.bezierCurve: panelWindow.m3ContainerSpring
                    }
                    NumberAnimation {
                        target: cardSlide
                        property: "y"
                        to: 0
                        duration: Math.round(368 / Appearance.animation.speedScale)
                        easing.type: Easing.BezierSpline
                        easing.bezierCurve: panelWindow.m3ContainerSpring
                    }
                    NumberAnimation {
                        target: cardScale
                        property: panelWindow.barVertical ? "xScale" : "yScale"
                        to: 1.0
                        duration: Math.round(376 / Appearance.animation.speedScale)
                        easing.type: Easing.BezierSpline
                        easing.bezierCurve: panelWindow.m3ContainerSpring
                    }
                    NumberAnimation {
                        target: cardScale
                        property: panelWindow.barVertical ? "yScale" : "xScale"
                        to: 1.0
                        duration: Math.round(392 / Appearance.animation.speedScale)
                        easing.type: Easing.BezierSpline
                        easing.bezierCurve: Appearance.animationCurves.expressiveDefaultSpatial
                    }
                    NumberAnimation {
                        target: panelWindow
                        property: "animRadius"
                        to: panelWindow.cardRadius
                        duration: Math.round(352 / Appearance.animation.speedScale)
                        easing.type: Easing.BezierSpline
                        easing.bezierCurve: panelWindow.m3RadiusEnter
                    }
                    NumberAnimation {
                        target: popupContent
                        property: "opacity"
                        to: 1.0
                        duration: Math.round(72 / Appearance.animation.speedScale)
                        easing.type: Easing.BezierSpline
                        easing.bezierCurve: Appearance.animationCurves.expressiveEffects
                    }
                    SequentialAnimation {
                        PauseAnimation {
                            duration: Math.round(42 / Appearance.animation.speedScale)
                        }
                        NumberAnimation {
                            target: panelWindow
                            property: "contentReveal"
                            to: 1.0
                            duration: Math.round(340 / Appearance.animation.speedScale)
                            easing.type: Easing.BezierSpline
                            easing.bezierCurve: Appearance.animationCurves.expressiveDefaultSpatial
                        }
                    }
                }

                ParallelAnimation {
                    id: closeAnim
                    onFinished: {
                        if (!screenScope.isOpenForScreen) {
                            panelWindow.isShown = false
                            popupContent.opacity = 0
                        }
                    }
                    NumberAnimation {
                        target: cardSlide
                        property: "x"
                        to: panelWindow.closedSlideX
                        duration: Math.round(200 / Appearance.animation.speedScale)
                        easing.type: Easing.BezierSpline
                        easing.bezierCurve: panelWindow.m3ContainerExit
                    }
                    NumberAnimation {
                        target: cardSlide
                        property: "y"
                        to: panelWindow.closedSlideY
                        duration: Math.round(200 / Appearance.animation.speedScale)
                        easing.type: Easing.BezierSpline
                        easing.bezierCurve: panelWindow.m3ContainerExit
                    }
                    NumberAnimation {
                        target: cardScale
                        property: "xScale"
                        to: panelWindow.closedScaleX
                        duration: Math.round(200 / Appearance.animation.speedScale)
                        easing.type: Easing.BezierSpline
                        easing.bezierCurve: panelWindow.m3ContainerExit
                    }
                    NumberAnimation {
                        target: cardScale
                        property: "yScale"
                        to: panelWindow.closedScaleY
                        duration: Math.round(200 / Appearance.animation.speedScale)
                        easing.type: Easing.BezierSpline
                        easing.bezierCurve: panelWindow.m3ContainerExit
                    }
                    NumberAnimation {
                        target: panelWindow
                        property: "animRadius"
                        to: panelWindow.closedRadius
                        duration: Math.round(192 / Appearance.animation.speedScale)
                        easing.type: Easing.BezierSpline
                        easing.bezierCurve: panelWindow.m3RadiusExit
                    }
                    NumberAnimation {
                        target: panelWindow
                        property: "contentReveal"
                        to: 0.0
                        duration: Math.round(85 / Appearance.animation.speedScale)
                        easing.type: Easing.InCubic
                    }
                    SequentialAnimation {
                        PauseAnimation {
                            duration: Math.round(112 / Appearance.animation.speedScale)
                        }
                        NumberAnimation {
                            target: popupContent
                            property: "opacity"
                            to: 0.0
                            duration: Math.round(88 / Appearance.animation.speedScale)
                            easing.type: Easing.InCubic
                        }
                    }
                }

                // Untransformed input region matching the settled card bounds
                Item {
                    id: popupInputArea
                    x: panelWindow.cardX - panelWindow.winLeft
                    y: panelWindow.cardY - panelWindow.winTop
                    width: popupContent.width
                    height: popupContent.height
                }

                Item {
                    id: popupContent
                    z: 1
                    x: panelWindow.cardX - panelWindow.winLeft
                    y: panelWindow.cardY - panelWindow.winTop
                    width: panelWindow.cardW
                    height: panelWindow.cardH
                    visible: panelWindow.isShown || openAnim.running || closeAnim.running
                    opacity: 0
                    focus: screenScope.isOpenForScreen && !screenScope.activeMenu
                    Keys.onEscapePressed: screenScope.closeAll()

                    transform: [
                        Scale {
                            id: cardScale
                            origin.x: panelWindow.barEdge === "left" ? 0 : (panelWindow.barEdge === "right" ? popupContent.width : popupContent.width / 2)
                            origin.y: panelWindow.barEdge === "top" ? 0 : (panelWindow.barEdge === "bottom" ? popupContent.height : popupContent.height / 2)
                            xScale: panelWindow.closedScaleX
                            yScale: panelWindow.closedScaleY
                        },
                        Translate {
                            id: cardSlide
                            x: panelWindow.closedSlideX
                            y: panelWindow.closedSlideY
                        }
                    ]

                    StyledRectangularShadow {
                        target: trayCard
                    }

                    Rectangle {
                        id: trayCard
                        anchors.fill: parent
                        radius: Math.min(panelWindow.animRadius, Math.min(width, height) / 2)
                        color: Appearance.colors.colUiPopupBackground
                        border.width: 1
                        border.color: ColorUtils.transparentize(Appearance.colors.colOutlineVariant, 0.45)
                        antialiasing: true
                        clip: true

                        WindowGlass {
                            anchors.fill: parent
                            glassEnabled: (parent?.color.a ?? 0) > 0
                            cardRadius: parent?.radius ?? 0
                            tint: parent?.color ?? "transparent"
                        }

                        Grid {
                            id: trayOverflowLayout
                            anchors.centerIn: parent
                            columns: panelWindow.gridCols
                            columnSpacing: panelWindow.gridSpacing
                            rowSpacing: panelWindow.gridSpacing

                            Repeater {
                                model: TrayService.unpinnedItems
                                delegate: Item {
                                    id: iconCell
                                    required property SystemTrayItem modelData
                                    required property int index
                                    width: panelWindow.cellSize
                                    height: panelWindow.cellSize

                                    readonly property int rowIdx: Math.floor(iconCell.index / panelWindow.gridCols)
                                    readonly property int colIdx: iconCell.index % panelWindow.gridCols
                                    readonly property real centerCol: (panelWindow.gridCols - 1) / 2.0
                                    readonly property real centerRow: (panelWindow.gridRows - 1) / 2.0
                                    readonly property real waveStep: {
                                        if (panelWindow.barEdge === "top")
                                            return iconCell.rowIdx * 1.2 + Math.abs(iconCell.colIdx - iconCell.centerCol) * 0.7
                                        if (panelWindow.barEdge === "bottom")
                                            return (panelWindow.gridRows - 1 - iconCell.rowIdx) * 1.2 + Math.abs(iconCell.colIdx - iconCell.centerCol) * 0.7
                                        if (panelWindow.barEdge === "left")
                                            return iconCell.colIdx * 1.2 + Math.abs(iconCell.rowIdx - iconCell.centerRow) * 0.7
                                        return (panelWindow.gridCols - 1 - iconCell.colIdx) * 1.2 + Math.abs(iconCell.rowIdx - iconCell.centerRow) * 0.7
                                    }
                                    readonly property real itemDelay: Math.min(0.30, iconCell.waveStep * 0.075)
                                    readonly property real rawT: (panelWindow.contentReveal - iconCell.itemDelay) / Math.max(0.25, 1.0 - iconCell.itemDelay)

                                    opacity: Math.max(0.0, Math.min(1.0, iconCell.rawT * 1.45))
                                    scale: Math.max(0.55, 0.58 + 0.42 * iconCell.rawT)
                                    transform: Translate {
                                        x: (1.0 - Math.max(0.0, iconCell.rawT)) * 14 * panelWindow.revealDirX
                                        y: (1.0 - Math.max(0.0, iconCell.rawT)) * 14 * panelWindow.revealDirY
                                    }

                                    SysTrayItem {
                                        anchors.fill: parent
                                        item: iconCell.modelData
                                        inOverflow: true
                                        onMenuOpened: (win) => screenScope.setActiveMenu(win)
                                        onMenuClosed: (win) => screenScope.clearActiveMenu(win)
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}
