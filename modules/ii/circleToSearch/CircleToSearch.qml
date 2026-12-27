pragma ComponentBehavior: Bound
import qs
import qs.modules.common
import qs.modules.common.utils
import qs.services
import qs.modules.ii.regionSelector
import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Hyprland

Scope {
    id: root

    function dismiss() {
        GlobalStates.circleToSearchOpen = false;
    }

    function open() {
        GlobalStates.regionSelectorOpen = false;
        GlobalStates.screenTranslatorOpen = false;
        GlobalStates.circleToSearchOpen = true;
    }

    function toggle() {
        if (GlobalStates.circleToSearchOpen) root.dismiss();
        else root.open();
    }

    readonly property string ctsOcrLang: `auto_screen,${ScreenshotAction.ocrLanguage}`

    readonly property var currentScreen: Quickshell.screens.find(
        s => s.name === (WM.focusedMonitor?.name ?? Hyprland.focusedMonitor?.name)
    ) ?? Quickshell.screens[0] ?? null

    SnipTaskIndicator {
        id: snipTaskIndicator
        prewarm: GlobalStates.circleToSearchOpen
    }

    Loader {
        id: ctsLoader
        property var lockedScreen: null
        active: false

        Connections {
            target: GlobalStates
            function onCircleToSearchOpenChanged() {
                if (!GlobalStates.circleToSearchOpen) {
                    if (ctsLoader.active && ctsLoader.item) {
                        ctsLoader.item.requestDismiss();
                    } else {
                        ctsLoader.active = false;
                    }
                } else {
                    ScreenshotAction.prewarmOcr(root.ctsOcrLang);
                    if (ctsLoader.active && ctsLoader.item) {
                        if (ctsLoader.item.closing && ctsLoader.item.visible && ctsLoader.item.frameCaptured && !ctsLoader.item.handoffScreenshotToTask) {
                            ctsLoader.item.cancelDismiss();
                            return;
                        } else if (!ctsLoader.item.closing) {
                            return;
                        } else {
                            ctsLoader.active = false;
                        }
                    }
                    ctsLoader.lockedScreen = root.currentScreen;
                    ctsLoader.active = true;
                }
            }
        }

        sourceComponent: CircleToSearchPanel {
            screen: ctsLoader.lockedScreen
            onDismiss: root.dismiss()
            onExitFinished: {
                if (!GlobalStates.circleToSearchOpen) {
                    ctsLoader.active = false;
                }
            }
            onRunTrackedTask: (snipAction, command, targetScreen) => {
                snipTaskIndicator.startTask(snipAction, command, targetScreen);
            }
        }
    }

    IpcHandler {
        target: "circleToSearch"

        function open(): void {
            root.open();
        }

        function dismiss(): void {
            root.dismiss();
        }

        function toggle(): void {
            root.toggle();
        }
    }
}
