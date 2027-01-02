import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Widgets
import qs
import qs.services
import qs.modules.common
import qs.modules.common.widgets
import qs.modules.ii.overlay.crosshair
import qs.modules.ii.overlay.volumeMixer
import qs.modules.ii.overlay.floatingImage
import qs.modules.ii.overlay.fpsLimiter
import qs.modules.ii.overlay.recorder
import qs.modules.ii.overlay.resources
import qs.modules.ii.overlay.notes

Item {
    id: root
    focus: true

    Keys.onPressed: (event) => { // Esc to close
        if (event.key === Qt.Key_Escape) {
            GlobalStates.overlayOpen = false;
            event.accepted = true;
        }
    }

    Rectangle {
        id: bg
        anchors.fill: parent
        color: Appearance.colors.colScrim
        visible: !GlobalStates.screenLocked && Config.options.overlay.darkenScreen && (OverlayContext.contentShown || opacity > 0.005)
        opacity: OverlayContext.animOpen ? 1 : 0
        Behavior on opacity {
            NumberAnimation { duration: OverlayContext.animDuration; easing.type: Easing.OutCubic }
        }
    }

    MouseArea {
        id: overlayCanvas
        readonly property bool isWidgetCanvas: true
        property var registeredWidgets: []

        function registerWidget(widget) {
            if (widget && overlayCanvas.registeredWidgets.indexOf(widget) === -1) {
                overlayCanvas.registeredWidgets = overlayCanvas.registeredWidgets.concat([widget]);
            }
        }

        function unregisterWidget(widget) {
            overlayCanvas.registeredWidgets = overlayCanvas.registeredWidgets.filter(w => w !== widget);
        }

        function bringToFront(widget) {
            if (!widget) return;
            let maxZ = 0;
            for (let i = 0; i < overlayCanvas.registeredWidgets.length; i++) {
                const w = overlayCanvas.registeredWidgets[i];
                if (w && w !== widget && w.z > maxZ) maxZ = w.z;
            }
            if (widget.z <= maxZ) {
                widget.z = maxZ + 1;
            }
        }

        anchors.fill: parent
        visible: !GlobalStates.screenLocked && (OverlayContext.contentShown || OverlayContext.hasPinnedWidgets || bg.opacity > 0.005)
        enabled: GlobalStates.overlayOpen || OverlayContext.hasPinnedWidgets
        onClicked: GlobalStates.overlayOpen = false

        OverlayTaskbar {
            z: 20000
            anchors {
                horizontalCenter: parent.horizontalCenter
                top: parent.top
                topMargin: 50
            }
        }

        Item {
            id: crosshairSlot
            anchors.fill: parent
            z: (crosshairLoader.item && crosshairLoader.item.open) ? crosshairLoader.item.z : 0
            Loader {
                id: crosshairLoader
                active: Persistent.states.overlay.open.includes("crosshair") || OverlayContext.closingWidgets.includes("crosshair")
                sourceComponent: Component { Crosshair { modelData: OverlayContext.widgetMeta("crosshair") } }
            }
        }
        Item {
            id: floatingImageSlot
            anchors.fill: parent
            z: (floatingImageLoader.item && floatingImageLoader.item.open) ? floatingImageLoader.item.z : 0
            Loader {
                id: floatingImageLoader
                active: Persistent.states.overlay.open.includes("floatingImage") || OverlayContext.closingWidgets.includes("floatingImage")
                sourceComponent: Component { FloatingImage { modelData: OverlayContext.widgetMeta("floatingImage") } }
            }
        }
        Item {
            id: fpsLimiterSlot
            anchors.fill: parent
            z: (fpsLimiterLoader.item && fpsLimiterLoader.item.open) ? fpsLimiterLoader.item.z : 0
            Loader {
                id: fpsLimiterLoader
                active: Persistent.states.overlay.open.includes("fpsLimiter") || OverlayContext.closingWidgets.includes("fpsLimiter")
                sourceComponent: Component { FpsLimiter { modelData: OverlayContext.widgetMeta("fpsLimiter") } }
            }
        }
        Item {
            id: recorderSlot
            anchors.fill: parent
            z: (recorderLoader.item && recorderLoader.item.open) ? recorderLoader.item.z : 0
            Loader {
                id: recorderLoader
                active: Persistent.states.overlay.open.includes("recorder") || OverlayContext.closingWidgets.includes("recorder")
                sourceComponent: Component { Recorder { modelData: OverlayContext.widgetMeta("recorder") } }
            }
        }
        Item {
            id: resourcesSlot
            anchors.fill: parent
            z: (resourcesLoader.item && resourcesLoader.item.open) ? resourcesLoader.item.z : 0
            Loader {
                id: resourcesLoader
                active: Persistent.states.overlay.open.includes("resources") || OverlayContext.closingWidgets.includes("resources")
                sourceComponent: Component { Resources { modelData: OverlayContext.widgetMeta("resources") } }
            }
        }
        Item {
            id: notesSlot
            anchors.fill: parent
            z: (notesLoader.item && notesLoader.item.open) ? notesLoader.item.z : 0
            Loader {
                id: notesLoader
                active: Persistent.states.overlay.open.includes("notes") || OverlayContext.closingWidgets.includes("notes")
                sourceComponent: Component { Notes { modelData: OverlayContext.widgetMeta("notes") } }
            }
        }
        Item {
            id: volumeMixerSlot
            anchors.fill: parent
            z: (volumeMixerLoader.item && volumeMixerLoader.item.open) ? volumeMixerLoader.item.z : 0
            Loader {
                id: volumeMixerLoader
                active: Persistent.states.overlay.open.includes("volumeMixer") || OverlayContext.closingWidgets.includes("volumeMixer")
                sourceComponent: Component { VolumeMixer { modelData: OverlayContext.widgetMeta("volumeMixer") } }
            }
        }
    }
}
