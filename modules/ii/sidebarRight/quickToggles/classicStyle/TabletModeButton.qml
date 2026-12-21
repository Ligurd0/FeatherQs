import qs.modules.common.widgets
import qs.services

QuickToggleButton {
    id: root
    visible: TabletMode.available
    toggled: TabletMode.enabled
    buttonIcon: "tablet"
    onClicked: {
        TabletMode.toggle()
    }
    altAction: () => {
        TabletMode.resetNormal()
    }
    StyledToolTip {
        text: Translation.tr("Tablet mode (auto-rotate, touch gestures & auto-OSK) | Right-click to reset")
    }
}
