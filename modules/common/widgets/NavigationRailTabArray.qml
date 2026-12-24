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
    property color colToggled: Appearance.colors.colSecondaryContainer
    default property alias data: tabBarColumn.data
    Layout.fillWidth: true
    Layout.topMargin: 25
    implicitHeight: tabBarColumn.implicitHeight
    implicitWidth: tabBarColumn.implicitWidth

    Rectangle {
        property real itemHeight: tabBarColumn.children[0]?.baseSize ?? 56
        property real baseHighlightHeight: tabBarColumn.children[0]?.baseHighlightHeight ?? 56
        x: root.expanded ? 0 : (tabBarColumn.width - width) / 2
        anchors {
            top: tabBarColumn.top
            topMargin: itemHeight * root.currentIndex + (root.expanded ? 0 : ((itemHeight - baseHighlightHeight) / 2 - (root.showText ? 7 : 0)))
        }
        radius: Config.options.settings.style === "minimal" ? Appearance.rounding.small : Appearance.rounding.full
        color: root.colToggled
        implicitHeight: root.expanded ? itemHeight : baseHighlightHeight
        implicitWidth: Math.min(tabBarColumn.width > 0 ? tabBarColumn.width : 999, tabBarColumn?.children[root.currentIndex]?.visualWidth ?? 100)

        Behavior on anchors.topMargin {
            enabled: root.animateChanges
            NumberAnimation {
                duration: Appearance.animationCurves.expressiveFastSpatialDuration
                easing.type: Appearance.animation.elementMove.type
                easing.bezierCurve: Appearance.animationCurves.expressiveFastSpatial
            }
        }
    }

    ColumnLayout {
        id: tabBarColumn
        anchors.fill: parent
        spacing: 0
    }
}
