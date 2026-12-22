import qs.modules.common
import qs.modules.common.widgets
import qs.services

/*
 * Play and pause the live wallpaper. Only shows up when one is running, so the
 * panel does not carry a dead button on a still wallpaper.
 */
QuickToggleButton {
    id: root
    visible: LiveWallpaper.hasVideoWallpaper
    buttonIcon: LiveWallpaper.stoppedForPowerSaver
        ? "energy_savings_leaf"
        : LiveWallpaper.paused
            ? "play_arrow"
            : "pause"
    toggled: !LiveWallpaper.paused && !LiveWallpaper.stoppedForPowerSaver
    enabled: !LiveWallpaper.stoppedForPowerSaver

    onClicked: LiveWallpaper.toggle()

    StyledToolTip {
        text: LiveWallpaper.stoppedForPowerSaver
            ? Translation.tr("Live wallpaper stopped (Power Saver)")
            : LiveWallpaper.paused
                ? Translation.tr("Live wallpaper paused")
                : Translation.tr("Live wallpaper playing")
    }
}
