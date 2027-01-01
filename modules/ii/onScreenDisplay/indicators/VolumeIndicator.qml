import qs.services
import QtQuick
import qs.modules.ii.onScreenDisplay

OsdValueIndicator {
    id: osdValues
    value: Audio.sink?.audio.volume ?? 0
    icon: Audio.sink?.audio.muted ? "volume_off" : "volume_up"
    name: Translation.tr("Volume")
    iconClickable: true
    onMoved: newValue => {
        if (!Audio.sink?.audio) return;
        if (Audio.sink.audio.muted && newValue > 0)
            Audio.sink.audio.muted = false;
        Audio.sink.audio.volume = newValue;
    }
    onIconClicked: Audio.toggleMute()
    onScrolled: steps => Audio.adjustVolume(steps)
}
