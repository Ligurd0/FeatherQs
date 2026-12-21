import QtQuick
import Quickshell
import qs
import qs.services
import qs.modules.common
import qs.modules.common.functions
import qs.modules.common.widgets

QuickToggleModel {
    name: Translation.tr("Tablet mode")

    available: TabletMode.available
    toggled: TabletMode.enabled
    icon: "tablet"
    mainAction: () => {
        TabletMode.toggle()
    }
    altAction: () => {
        TabletMode.resetNormal()
    }
    tooltipText: Translation.tr("Tablet mode (auto-rotate, touch gestures & auto-OSK) | Right-click to reset")
}
