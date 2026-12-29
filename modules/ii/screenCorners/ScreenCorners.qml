import qs
import qs.modules.common
import qs.modules.common.models.hyprland
import qs.modules.common.widgets
import qs.services
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import Quickshell
import Quickshell.Wayland
import Quickshell.Hyprland

Scope {
    id: screenCorners
    readonly property Toplevel activeWindow: ToplevelManager.activeToplevel

    HyprlandConfigOption {
        id: hyprTouchpadNaturalScroll
        key: "input:touchpad:natural_scroll"
    }

    readonly property bool touchpadNaturalScroll: {
        if (WM.compositor === "hyprland") {
            if (hyprTouchpadNaturalScroll.value !== undefined)
                return Boolean(hyprTouchpadNaturalScroll.value);
            return Boolean(Config.options?.hyprland?.input?.touchpad?.naturalScroll ?? false);
        }
        if (WM.compositor === "niri") {
            return Boolean(NiriConfig.options?.input?.touchpad?.naturalScroll ?? true);
        }
        return false;
    }

    property var actionForCorner: ({
        [RoundCorner.CornerEnum.TopLeft]: () => GlobalStates.sidebarLeftOpen = !GlobalStates.sidebarLeftOpen,
        [RoundCorner.CornerEnum.BottomLeft]: () => GlobalStates.toggleState(Config.options.sidebar.cornerOpen.bottomLeftAction),
        [RoundCorner.CornerEnum.TopRight]: () => GlobalStates.sidebarRightOpen = !GlobalStates.sidebarRightOpen,
        [RoundCorner.CornerEnum.BottomRight]: () => GlobalStates.toggleState(Config.options.sidebar.cornerOpen.bottomRightAction)
    })

    component CornerPanelWindow: PanelWindow {
        id: cornerPanelWindow
        property bool fullscreen
        readonly property bool showFakeRounding: Config.options.bar.cornerStyle !== 5
            && (Config.options.appearance.fakeScreenRounding === 1 || (Config.options.appearance.fakeScreenRounding === 2 && !fullscreen))
        readonly property real frameInset: Config.options.bar.frameThickness
        readonly property bool showFrameCorner: Config.options.bar.showFrame && !fullscreen
        visible: showFakeRounding || Config.options.sidebar.cornerOpen.enable || showFrameCorner
        property var corner

        exclusionMode: ExclusionMode.Ignore
        mask: Region {
            item: sidebarCornerOpenInteractionLoader.active ? sidebarCornerOpenInteractionLoader : null
        }
        WlrLayershell.namespace: "quickshell:screenCorners"
        WlrLayershell.layer: WlrLayer.Overlay
        WlrLayershell.keyboardFocus: WlrKeyboardFocus.None
        color: "transparent"

        readonly property bool _interactiveCorner: cornerPanelWindow.visible && (sidebarCornerOpenInteractionLoader?.active ?? false)
        on_InteractiveCornerChanged: {
            if (_interactiveCorner) GlobalFocusGrab.addPersistent(cornerPanelWindow)
            else GlobalFocusGrab.removePersistent(cornerPanelWindow)
        }
        Component.onCompleted: {
            if (_interactiveCorner) GlobalFocusGrab.addPersistent(cornerPanelWindow)
        }
        Component.onDestruction: {
            GlobalFocusGrab.removePersistent(cornerPanelWindow)
        }

        anchors {
            top: cornerWidget.isTopLeft || cornerWidget.isTopRight
            left: cornerWidget.isBottomLeft || cornerWidget.isTopLeft
            bottom: cornerWidget.isBottomLeft || cornerWidget.isBottomRight
            right: cornerWidget.isTopRight || cornerWidget.isBottomRight
        }
        margins {
            right: (Config.options.interactions.deadPixelWorkaround.enable && cornerPanelWindow.anchors.right) * -1
            bottom: (Config.options.interactions.deadPixelWorkaround.enable && cornerPanelWindow.anchors.bottom) * -1
        }

        implicitWidth: Math.max(cornerWidget.implicitWidth, showFrameCorner ? Math.max(frameInset, Appearance.rounding.screenRounding) : 0)
        implicitHeight: Math.max(cornerWidget.implicitHeight, showFrameCorner ? Math.max(frameInset, Appearance.rounding.screenRounding) : 0)

        RoundCorner {
            id: cornerWidget
            anchors.fill: parent
            corner: cornerPanelWindow.corner
            color: cornerPanelWindow.showFakeRounding ? "#000000" : "transparent"
            rightVisualMargin: (Config.options.interactions.deadPixelWorkaround.enable && cornerPanelWindow.anchors.right) * 1
            bottomVisualMargin: (Config.options.interactions.deadPixelWorkaround.enable && cornerPanelWindow.anchors.bottom) * 1

            implicitSize: Appearance.rounding.screenRounding
            implicitHeight: Math.max(implicitSize, sidebarCornerOpenInteractionLoader.implicitHeight)
            implicitWidth: Math.max(implicitSize, sidebarCornerOpenInteractionLoader.implicitWidth)

            Loader {
                id: sidebarCornerOpenInteractionLoader
                active: {
                    if (!Config.options.sidebar.cornerOpen.enable) return false;
                    if (cornerPanelWindow.fullscreen) return false;
                    return true;
                }
                anchors {
                    top: (cornerWidget.isTopLeft || cornerWidget.isTopRight) ? parent.top : undefined
                    bottom: (cornerWidget.isBottomLeft || cornerWidget.isBottomRight) ? parent.bottom : undefined
                    left: (cornerWidget.isLeft) ? parent.left : undefined
                    right: (cornerWidget.isTopRight || cornerWidget.isBottomRight) ? parent.right : undefined
                }

                sourceComponent: FocusedScrollMouseArea {
                    id: mouseArea
                    readonly property bool isPortrait: (cornerPanelWindow.screen?.height ?? 0) > (cornerPanelWindow.screen?.width ?? 0)
                    implicitWidth: isPortrait ? Math.min(Config.options.sidebar.cornerOpen.cornerRegionWidth, 90) : Config.options.sidebar.cornerOpen.cornerRegionWidth
                    implicitHeight: Config.options.sidebar.cornerOpen.cornerRegionHeight
                    hoverEnabled: true
                    touchpadNaturalScroll: screenCorners.touchpadNaturalScroll
                    onPositionChanged: {
                        if (cornerWidget.isBottom) return;
                        if (!Config.options.sidebar.cornerOpen.clicklessCornerEnd || !Config.options.sidebar.cornerOpen.clickless) return;
                        const verticalOffset = Config.options.sidebar.cornerOpen.clicklessCornerVerticalOffset;
                        const correctX = (cornerWidget.isRight && mouseArea.mouseX >= mouseArea.width - 2) || (cornerWidget.isLeft && mouseArea.mouseX <= 2);
                        const correctY = (cornerWidget.isTop && mouseArea.mouseY > verticalOffset || cornerWidget.isBottom && mouseArea.mouseY < mouseArea.height - verticalOffset);
                        if (correctX && correctY)
                            screenCorners.actionForCorner[cornerPanelWindow.corner]();
                    }
                    onEntered: {
                        if (cornerWidget.isBottom) return;
                        if (Config.options.sidebar.cornerOpen.clickless)
                            screenCorners.actionForCorner[cornerPanelWindow.corner]();
                    }
                    onPressed: {
                        if (TabletMode.enabled && Config.options.osk.edgeGestures && TouchOsk.wasRecentTouch(700))
                            return;
                        screenCorners.actionForCorner[cornerPanelWindow.corner]();
                    }
                    onScrollDown: (delta, isTouchpad, steps) => {
                        if (!Config.options.sidebar.cornerOpen.valueScroll)
                            return;
                        if (cornerWidget.isLeft) {
                            if (isTouchpad)
                                Brightness.adjustBrightness(-0.02 * steps);
                            else
                                Brightness.decreaseBrightness();
                        } else {
                            if (isTouchpad)
                                Audio.adjustVolume(-steps);
                            else
                                Audio.decrementVolume();
                        }
                    }
                    onScrollUp: (delta, isTouchpad, steps) => {
                        if (!Config.options.sidebar.cornerOpen.valueScroll)
                            return;
                        if (cornerWidget.isLeft) {
                            if (isTouchpad)
                                Brightness.adjustBrightness(0.02 * steps);
                            else
                                Brightness.increaseBrightness();
                        } else {
                            if (isTouchpad)
                                Audio.adjustVolume(steps);
                            else
                                Audio.incrementVolume();
                        }
                    }
                    onMovedAway: {
                        if (!Config.options.sidebar.cornerOpen.valueScroll)
                            return;
                        if (cornerWidget.isLeft)
                            GlobalStates.osdBrightnessOpen = false;
                        else
                            GlobalStates.osdVolumeOpen = false;
                    }

                    Loader {
                        active: Config.options.sidebar.cornerOpen.visualize
                        anchors.fill: parent
                        sourceComponent: Rectangle {
                            color: Appearance.colors.colPrimary
                        }
                    }
                }
            }
        }

        RoundCorner {
            visible: cornerPanelWindow.showFrameCorner
            corner: cornerPanelWindow.corner
            implicitSize: Math.max(0, Appearance.rounding.screenRounding - cornerPanelWindow.frameInset)
            color: Appearance.getColorFromName(Config.options.bar.frameColor)
            anchors {
                top: cornerWidget.isTop ? parent.top : undefined
                bottom: cornerWidget.isBottom ? parent.bottom : undefined
                left: cornerWidget.isLeft ? parent.left : undefined
                right: cornerWidget.isRight ? parent.right : undefined
                topMargin: cornerWidget.isTop ? cornerPanelWindow.frameInset : 0
                bottomMargin: cornerWidget.isBottom ? cornerPanelWindow.frameInset : 0
                leftMargin: cornerWidget.isLeft ? cornerPanelWindow.frameInset : 0
                rightMargin: cornerWidget.isRight ? cornerPanelWindow.frameInset : 0
            }
        }
    }

    Variants {
        model: Quickshell.screens

        Scope {
            id: monitorScope
            required property var modelData
            property HyprlandMonitor monitor: Hyprland.monitorFor(modelData)

            // Hide when fullscreen
            property list<HyprlandWorkspace> workspacesForMonitor: Hyprland.workspaces.values.filter(workspace => workspace.monitor && workspace.monitor.name == monitor.name)
            property var activeWorkspaceWithFullscreen: workspacesForMonitor.filter(workspace => ((workspace.toplevels.values.filter(window => window.wayland?.fullscreen)[0] != undefined) && workspace.active))[0]
            property bool fullscreen: activeWorkspaceWithFullscreen != undefined
            // A special workspace open on top of the fullscreen window should bring corners back,
            // same reasoning as the bar's layer fix: fullscreen only buries them when nothing else is above it.
            property var thisMonitorData: HyprlandData.monitors.find(m => m.name === monitor.name)
            property bool specialOpen: (thisMonitorData?.specialWorkspace?.name ?? "") !== ""

            CornerPanelWindow {
                screen: modelData
                corner: RoundCorner.CornerEnum.TopLeft
                fullscreen: monitorScope.fullscreen && !monitorScope.specialOpen
            }
            CornerPanelWindow {
                screen: modelData
                corner: RoundCorner.CornerEnum.TopRight
                fullscreen: monitorScope.fullscreen && !monitorScope.specialOpen
            }
            CornerPanelWindow {
                screen: modelData
                corner: RoundCorner.CornerEnum.BottomLeft
                fullscreen: monitorScope.fullscreen && !monitorScope.specialOpen
            }
            CornerPanelWindow {
                screen: modelData
                corner: RoundCorner.CornerEnum.BottomRight
                fullscreen: monitorScope.fullscreen && !monitorScope.specialOpen
            }
        }
    }
}