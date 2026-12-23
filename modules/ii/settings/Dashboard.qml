import QtQuick
import QtQuick.Layouts
import Quickshell
import qs
import qs.modules.common
import qs.modules.common.widgets

Scope {
    id: root

    readonly property bool active: GlobalStates.settingsOpen && Config.options.settings.style === "dashboard"

    Loader {
        active: root.active

        sourceComponent: FloatingWindow {
            id: window
            title: "illogical-impulse Settings"
            color: Appearance.colors.colUiBackground

            WindowGlass {
                anchors.fill: parent
                tint: Appearance.colors.colUiBackground
            }

            implicitWidth: Math.min(1100, (Quickshell.screens[0]?.width ?? 1100) - 40)
            implicitHeight: Math.min(680, (Quickshell.screens[0]?.height ?? 680) - 60)
            minimumSize: Qt.size(640, 500)

            property bool settled: false

            function trySettle() {
                if (!window.settled && window.width > 0 && window.height > 0) {
                    Qt.callLater(() => {
                        if (window && window.width > 0 && window.height > 0)
                            window.settled = true;
                    });
                }
            }

            visible: true
            onVisibleChanged: {
                if (!visible) GlobalStates.settingsOpen = false;
            }
            onWidthChanged: trySettle()
            onHeightChanged: trySettle()
            Component.onCompleted: trySettle()

            Loader {
                anchors.fill: parent
                asynchronous: true
                active: window.settled

                sourceComponent: DashboardContent {}
            }
        }
    }
}
