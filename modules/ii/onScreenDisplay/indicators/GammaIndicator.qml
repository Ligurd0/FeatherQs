import qs.services
import QtQuick
import Quickshell
import qs.modules.ii.onScreenDisplay

OsdValueIndicator {
    id: root

    icon: "wb_twilight"
    name: Translation.tr("Gamma")
    from: Hyprsunset.gammaLowerLimit / 100
    value: Hyprsunset.gamma / 100 ?? 0.5
    onMoved: newValue => {
        const target = Math.round(newValue * 100);
        if (target !== Hyprsunset.gamma)
            Hyprsunset.setGamma(target);
    }
    onScrolled: steps => Hyprsunset.setGamma(Hyprsunset.gamma + steps * 5)
}
