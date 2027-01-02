import QtQuick
import QtQuick.Layouts
import Quickshell
import qs.modules.common
import qs.modules.ii.overlay

StyledOverlayWidget {
    id: root
    fancyBorders: false // Crosshair should be see-through
    showCenterButton: true
    preserveOpacityWhenPinned: true
    avoidOverlapOnOpen: false
    showClickabilityButton: false
    clickthrough: true
    resizable: false

    contentItem: CrosshairContent {
        anchors.centerIn: parent
    }
}
