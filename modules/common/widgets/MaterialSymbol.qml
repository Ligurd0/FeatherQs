import qs.modules.common
import qs.services
import QtQuick

Text {
    id: root

    property real iconSize: Appearance?.font.pixelSize.small ?? 16
    property real fill: 0
    readonly property real resolvedFill: fill >= 0.5 ? 1.0 : 0.0

    // StyledText drop-in compatibility properties (avoids 11 unused animation QObjects per icon)
    property bool animateChange: false
    property real animationDistanceX: 0
    property real animationDistanceY: 6

    renderType: Text.NativeRendering
    verticalAlignment: Text.AlignVCenter
    color: Appearance?.m3colors.m3onBackground ?? "black"
    linkColor: Appearance?.m3colors.m3primary

    font {
        hintingPreference: Font.PreferNoHinting
        family: Fonts?.iconMaterialFamily ?? "Material Symbols Lite"
        pixelSize: iconSize
        weight: resolvedFill > 0.5 ? Font.DemiBold : Font.Normal
        variableAxes: {
            "FILL": resolvedFill,
            "opsz": iconSize,
        }
    }
}
