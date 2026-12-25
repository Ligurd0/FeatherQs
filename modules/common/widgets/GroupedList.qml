import qs.modules.common
import QtQuick
import QtQuick.Layouts

Item {
    id: root
    default property list<Item> items
    property real bigRadius: Appearance.rounding.normal
    property real smallRadius: Appearance.rounding.unsharpenmore
    property color bgcolor: Appearance.colors.colLayer1
    property real itemVerticalPadding: 24
    property bool glass: false

    Layout.fillWidth: true
    // Plain Column + Item rows: zero nested QtQuick.Layouts, zero polish() loops.
    implicitHeight: col.implicitHeight

    function syncAllVisibility() {
        for (let i = 0; i < listRepeater.count; i++) {
            const slot = listRepeater.itemAt(i)
            if (slot && slot.childItem) {
                slot.itemVisible = slot.childItem.visible
            }
        }
        col.updateVisibleBounds()
    }

    onVisibleChanged: {
        if (root.visible) root.syncAllVisibility()
    }

    Column {
        id: col
        width: root.width
        spacing: 0

        property int firstVisibleIndex: -1
        property int lastVisibleIndex: -1

        function updateVisibleBounds() {
            let first = -1
            let last = -1
            for (let i = 0; i < listRepeater.count; i++) {
                const slot = listRepeater.itemAt(i)
                if (slot && slot.itemVisible) {
                    if (first === -1) first = i
                    last = i
                }
            }
            col.firstVisibleIndex = first
            col.lastVisibleIndex = last
        }

        Repeater {
            id: listRepeater
            model: root.items.length
            delegate: Item {
                id: rowSlot
                required property int index
                readonly property Item childItem: index < root.items.length ? root.items[index] : null
                // Never toggle rowSlot.visible or itemRect.visible: reparented children inherit
                // effective visibility and would be permanently trapped hidden.
                property bool itemVisible: true
                readonly property bool isFirst: index === col.firstVisibleIndex
                readonly property bool isLast: index === col.lastVisibleIndex
                readonly property real cardHeight: childItem ? (childItem.implicitHeight + root.itemVerticalPadding) : 0

                width: col.width
                height: itemVisible ? (cardHeight + (isFirst ? 0 : 2)) : 0
                opacity: itemVisible ? 1 : 0
                enabled: itemVisible
                clip: !itemVisible

                onItemVisibleChanged: col.updateVisibleBounds()

                Connections {
                    target: rowSlot.childItem
                    function onVisibleChanged() {
                        if (!root.visible) return
                        rowSlot.itemVisible = rowSlot.childItem ? rowSlot.childItem.visible : false
                    }
                }

                Rectangle {
                    id: itemRect
                    anchors {
                        left: parent.left
                        right: parent.right
                        bottom: parent.bottom
                    }
                    height: rowSlot.cardHeight
                    color: root.bgcolor
                    topLeftRadius:     rowSlot.isFirst ? root.bigRadius : root.smallRadius
                    topRightRadius:    rowSlot.isFirst ? root.bigRadius : root.smallRadius
                    bottomLeftRadius:  rowSlot.isLast  ? root.bigRadius : root.smallRadius
                    bottomRightRadius: rowSlot.isLast  ? root.bigRadius : root.smallRadius

                    Loader {
                        anchors.fill: parent
                        active: rowSlot.itemVisible && root.glass && (Config.options?.background?.widgets?.glass?.enable ?? false)
                        sourceComponent: WindowGlass {
                            glassEnabled: true
                            topLeftRadius: itemRect.topLeftRadius
                            topRightRadius: itemRect.topRightRadius
                            bottomLeftRadius: itemRect.bottomLeftRadius
                            bottomRightRadius: itemRect.bottomRightRadius
                            tint: root.bgcolor ?? "transparent"
                        }
                    }

                    Item {
                        id: contentHolder
                        anchors {
                            left: parent.left
                            right: parent.right
                            verticalCenter: parent.verticalCenter
                            leftMargin: 12
                            rightMargin: 12
                        }
                        height: rowSlot.childItem ? rowSlot.childItem.implicitHeight : 0
                    }
                }

                Component.onCompleted: {
                    const child = rowSlot.childItem
                    if (child) {
                        child.parent = contentHolder
                        child.anchors.left = contentHolder.left
                        child.anchors.right = contentHolder.right
                        child.anchors.verticalCenter = contentHolder.verticalCenter
                        if (root.visible) rowSlot.itemVisible = child.visible
                    }
                    col.updateVisibleBounds()
                }
            }
        }
    }
}
