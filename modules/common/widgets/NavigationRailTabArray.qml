import qs.modules.common
import qs.modules.common.widgets
import QtQuick
import QtQuick.Layouts

Item {
    id: root
    property int currentIndex: 0
    property bool expanded: false
    property bool showText: true
    property bool animateChanges: true
    property bool indicatorActive: true
    property color colToggled: Appearance.colors.colSecondaryContainer
    default property alias data: tabBarColumn.data
    Layout.fillWidth: true
    Layout.topMargin: 25
    implicitHeight: tabBarColumn.implicitHeight
    implicitWidth: tabBarColumn.implicitWidth

    Rectangle {
        id: activeIndicator
        readonly property real _speedScale: Appearance.animation.speedScale
        readonly property real itemHeight: tabBarColumn.children[0]?.baseSize ?? 56
        readonly property real baseHighlightHeight: tabBarColumn.children[0]?.baseHighlightHeight ?? 32
        readonly property Item activeChild: (root.currentIndex >= 0 && root.currentIndex < tabBarColumn.children.length)
            ? tabBarColumn.children[root.currentIndex]
            : null
        readonly property bool pillVisible: root.indicatorActive && root.colToggled.a > 0.001
        readonly property real parkedY: root.expanded ? -18 : -10
        readonly property real parkedWidth: tabBarColumn.children[0]?.baseSize ?? 56
        readonly property real restHeight: root.expanded ? itemHeight : baseHighlightHeight

        x: root.expanded ? 0 : Math.round((tabBarColumn.width - width) / 2)
        y: pillVisible
            ? (itemHeight * root.currentIndex + (root.expanded ? 0 : ((itemHeight - baseHighlightHeight) / 2 - (root.showText ? 7 : 0))))
            : parkedY
        width: pillVisible
            ? Math.min(tabBarColumn.width > 0 ? tabBarColumn.width : 999, activeChild?.visualWidth ?? 100)
            : Math.min(tabBarColumn.width > 0 ? tabBarColumn.width : 999, parkedWidth)
        height: pillVisible ? restHeight : Math.round(restHeight * 0.55)
        radius: Config.options.settings.style === "minimal" ? Appearance.rounding.small : Appearance.rounding.full
        color: root.colToggled
        opacity: pillVisible ? 1 : 0
        scale: pillVisible ? 1.0 : 0.88
        transformOrigin: root.expanded ? Item.TopLeft : Item.Top

        Behavior on y {
            enabled: root.animateChanges
            NumberAnimation {
                duration: Math.max(1, Math.round(220 / activeIndicator._speedScale))
                easing.type: Easing.BezierSpline
                easing.bezierCurve: Appearance.animationCurves.expressiveSmoothSpatial
            }
        }
        Behavior on width {
            enabled: root.animateChanges
            NumberAnimation {
                duration: Math.max(1, Math.round(230 / activeIndicator._speedScale))
                easing.type: Easing.BezierSpline
                easing.bezierCurve: Appearance.animationCurves.expressiveDropExpand
            }
        }
        Behavior on height {
            enabled: root.animateChanges
            NumberAnimation {
                duration: Math.max(1, Math.round(195 / activeIndicator._speedScale))
                easing.type: Easing.BezierSpline
                easing.bezierCurve: Appearance.animationCurves.expressiveDropExpand
            }
        }
        Behavior on x {
            enabled: root.animateChanges
            NumberAnimation {
                duration: Math.max(1, Math.round(195 / activeIndicator._speedScale))
                easing.type: Easing.BezierSpline
                easing.bezierCurve: Appearance.animationCurves.expressiveDropExpand
            }
        }
        Behavior on opacity {
            enabled: root.animateChanges
            NumberAnimation {
                duration: Math.max(1, Math.round((activeIndicator.pillVisible ? 120 : 135) / activeIndicator._speedScale))
                easing.type: Easing.BezierSpline
                easing.bezierCurve: activeIndicator.pillVisible
                    ? Appearance.animationCurves.expressiveEffects
                    : Appearance.animationCurves.expressiveSmoothExit
            }
        }
        Behavior on color {
            enabled: root.animateChanges
            ColorAnimation {
                duration: Math.max(1, Math.round(155 / activeIndicator._speedScale))
                easing.type: Easing.OutCubic
            }
        }
        Behavior on scale {
            enabled: root.animateChanges
            NumberAnimation {
                duration: Math.max(1, Math.round(180 / activeIndicator._speedScale))
                easing.type: Easing.BezierSpline
                easing.bezierCurve: Appearance.animationCurves.expressiveDropExpand
            }
        }
    }

    ColumnLayout {
        id: tabBarColumn
        anchors.fill: parent
        spacing: 0
    }
}
