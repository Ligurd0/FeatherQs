import QtQuick
import QtQuick.Layouts
import qs
import qs.services
import qs.modules.common
import qs.modules.common.functions
import qs.modules.common.widgets
import qs.modules.common.widgets.widgetCanvas
import qs.modules.ii.background.widgets

AbstractBackgroundWidget {
    id: root
    configEntryName: "weather"
    hoverEnabled: true

    readonly property real cardSpacing: 12
    readonly property real singleWidth: 132
    readonly property real cardHeight: 120
    readonly property real doubleHeight: root.cardHeight * 2 + root.cardSpacing

    readonly property real snapWidth1: root.singleWidth
    readonly property real snapWidth2: root.singleWidth * 2 + root.cardSpacing
    readonly property real snapWidth3: root.singleWidth * 3 + root.cardSpacing * 2

    property string sizeMode: root.configEntry.sizeMode ?? "1x3"

    property real widgetWidth: {
        switch (root.sizeMode) {
            case "1x1": return root.snapWidth1
            case "1x2": return root.snapWidth2
            case "2x2": return root.snapWidth2
            case "2x3": return root.snapWidth3
            default:    return root.snapWidth3 // "1x3"
        }
    }
    property real widgetHeight: (root.sizeMode === "2x2" || root.sizeMode === "2x3") ? root.doubleHeight : root.cardHeight
    readonly property bool isCompact: root.sizeMode !== "1x3" && root.sizeMode !== "2x3"

    function modeForWidth(value) {
        var mid1 = (root.snapWidth1 + root.snapWidth2) / 2
        var mid2 = (root.snapWidth2 + root.snapWidth3) / 2
        if (value < mid1) return "1x1"
        if (value < mid2) return "1x2"
        return "1x3"
    }

    readonly property real heightEnterFraction: 0.2
    readonly property real heightEnterDelta: (root.doubleHeight - root.cardHeight) * root.heightEnterFraction

    function modeForDrag(dx, dy, startWidth) {
        if (dy > root.heightEnterDelta) {
            if (root.sizeMode === "1x2" || root.sizeMode === "2x2") return "2x2"
            if (root.sizeMode === "1x3" || root.sizeMode === "2x3") return "2x3"
        }
        return root.modeForWidth(startWidth + dx)
    }

    implicitHeight: card.implicitHeight
    implicitWidth: card.implicitWidth

    Behavior on widgetWidth {
        animation: Appearance.animation.elementResize.numberAnimation.createObject(this)
    }

    Behavior on widgetHeight {
        animation: Appearance.animation.elementResize.numberAnimation.createObject(this)
    }

    WidgetCard {
        id: card
        implicitWidth: root.widgetWidth
        implicitHeight: root.widgetHeight
        widget: root

        Loader {
            anchors.fill: parent
            sourceComponent: {
                if (root.sizeMode === "1x1") return oneByOneContent
                if (root.sizeMode === "1x2") return oneByTwoContent
                if (root.sizeMode === "2x2") return twoByTwoContent
                if (root.sizeMode === "2x3") return twoByThreeContent
                return oneByThreeContent
            }
        }

        // 1x1 
        Component {
            id: oneByOneContent
            ColumnLayout {
                anchors {
                    fill: parent
                    margins: 14
                }
                spacing: -4

                MaterialShapeWrappedMaterialSymbol {
                    Layout.alignment: Qt.AlignRight
                    shape: MaterialShape.Shape.Cookie12Sided
                    color: card.colBadgeBg
                    colSymbol: card.colBadgeFg
                    text: Icons.getWeatherIcon(Weather.data.wCode) ?? "cloud"
                    iconSize: 18
                    fill: 1
                    padding: 6
                    implicitWidth: 34
                    implicitHeight: 34
                }

                Item { Layout.fillHeight: true }

                StyledText {
                    id: temp1x1
                    visible: Weather.loaded
                    text: Weather.data?.temp ?? "--°"
                    font.pixelSize: Appearance.font.pixelSize.hugeass
                    font.weight: Font.Bold
                    color: card.colText
                }
                TextPlaceholder {
                    target: temp1x1
                    visible: !Weather.loaded
                    animated: Weather.loadingActive
                    placeholderWidth: 64
                    color: card.colSkeleton
                }
                StyledText {
                    id: city1x1
                    visible: Weather.loaded
                    Layout.fillWidth: true
                    text: Weather.data?.city ?? "--"
                    font.pixelSize: Appearance.font.pixelSize.small
                    color: card.colTextMuted
                    elide: Text.ElideRight
                }
                TextPlaceholder {
                    target: city1x1
                    visible: !Weather.loaded
                    animated: Weather.loadingActive
                    placeholderWidth: 78
                    color: card.colSkeleton
                }
            }
        }

        // 1x2
        Component {
            id: oneByTwoContent
            RowLayout {
                anchors.fill: parent
                spacing: 12

                Rectangle {
                    Layout.preferredWidth: 100
                    Layout.fillHeight: true
                    Layout.topMargin: 10
                    Layout.bottomMargin: 10
                    Layout.leftMargin: 10
                    radius: (Appearance.rounding?.verylarge ?? 30) - 6
                    color: card.colSubSurface

                    ColumnLayout {
                        anchors.centerIn: parent
                        spacing: 0

                        MaterialShapeWrappedMaterialSymbol {
                            Layout.topMargin: 6
                            Layout.alignment: Qt.AlignHCenter
                            shape: MaterialShape.Shape.Cookie12Sided
                            color: card.colBadgeBg
                            colSymbol: card.colBadgeFg
                            text: Icons.getWeatherIcon(Weather.data.wCode) ?? "cloud"
                            iconSize: 26
                            fill: 1
                            padding: 10
                            implicitWidth: 50
                            implicitHeight: 50
                        }

                        StyledText {
                            id: temp1x2
                            visible: Weather.loaded
                            Layout.alignment: Qt.AlignHCenter
                            text: Weather.data?.temp ?? "--°"
                            font.pixelSize: 24
                            font.weight: Font.Bold
                            color: card.colOnSubSurface
                        }
                        TextPlaceholder {
                            target: temp1x2
                            visible: !Weather.loaded
                            animated: Weather.loadingActive
                            Layout.alignment: Qt.AlignHCenter
                            placeholderWidth: 54
                            color: card.colSkeleton
                        }
                    }
                }

                ColumnLayout {
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    Layout.topMargin: 12
                    Layout.bottomMargin: 12
                    Layout.rightMargin: 14
                    spacing: 0

                    StyledText {
                        id: city1x2
                        visible: Weather.loaded
                        Layout.fillWidth: true
                        text: Weather.data?.city ?? "--"
                        font.pixelSize: Appearance.font.pixelSize.normal
                        font.weight: Font.Bold
                        color: card.colText
                        elide: Text.ElideRight
                    }
                    TextPlaceholder {
                        target: city1x2
                        visible: !Weather.loaded
                        animated: Weather.loadingActive
                        placeholderWidth: 92
                        color: card.colSkeleton
                    }

                    StyledText {
                        id: desc1x2
                        visible: Weather.loaded
                        Layout.fillWidth: true
                        text: Weather.data?.description ?? "--"
                        font.pixelSize: Appearance.font.pixelSize.smaller
                        color: card.colTextMuted
                        elide: Text.ElideRight
                    }
                    TextPlaceholder {
                        target: desc1x2
                        visible: !Weather.loaded
                        animated: Weather.loadingActive
                        placeholderWidth: 68
                        color: card.colSkeleton
                    }

                    Item { Layout.fillHeight: true }

                    GridLayout {
                        Layout.fillWidth: true
                        Layout.bottomMargin: -2
                        columns: 2
                        rowSpacing: 6
                        columnSpacing: 6

                        Rectangle {
                            Layout.fillWidth: true
                            Layout.preferredHeight: 34
                            radius: Appearance.rounding?.large ?? 14
                            color: card.colSubSurface

                            RowLayout {
                                anchors.centerIn: parent
                                spacing: 6
                                MaterialSymbol {
                                    iconSize: 16
                                    text: "humidity_mid"
                                    color: card.colSubSurfaceAccent
                                }
                                StyledText {
                                    id: hum1x2
                                    visible: Weather.loaded
                                    text: Weather.data?.humidity ?? "--"
                                    font.pixelSize: Appearance.font.pixelSize.smaller
                                    font.weight: Font.Bold
                                    color: card.colOnSubSurface
                                }
                                TextPlaceholder {
                                    target: hum1x2
                                    visible: !Weather.loaded
                                    animated: Weather.loadingActive
                                    placeholderWidth: 28
                                    color: card.colSkeleton
                                }
                            }
                        }

                        Rectangle {
                            Layout.fillWidth: true
                            Layout.preferredHeight: 34
                            radius: Appearance.rounding?.large ?? 14
                            color: card.colSubSurface

                            RowLayout {
                                anchors.centerIn: parent
                                spacing: 6
                                MaterialSymbol {
                                    iconSize: 16
                                    text: "rainy"
                                    color: card.colSubSurfaceAccent
                                }
                                StyledText {
                                    id: cr1x2
                                    visible: Weather.loaded
                                    text: Weather.data?.cr ?? "--"
                                    font.pixelSize: Appearance.font.pixelSize.smaller
                                    font.weight: Font.Bold
                                    color: card.colOnSubSurface
                                }
                                TextPlaceholder {
                                    target: cr1x2
                                    visible: !Weather.loaded
                                    animated: Weather.loadingActive
                                    placeholderWidth: 28
                                    color: card.colSkeleton
                                }
                            }
                        }
                    }
                }
            }
        }

        // 2x2
        Component {
            id: twoByTwoContent
            ColumnLayout {
                anchors {
                    fill: parent
                    margins: 14
                }
                spacing: 10

                // Header
                RowLayout {
                    Layout.fillWidth: true
                    spacing: 10

                    MaterialShapeWrappedMaterialSymbol {
                        Layout.alignment: Qt.AlignVCenter
                        shape: MaterialShape.Shape.Cookie12Sided
                        color: card.colBadgeBg
                        colSymbol: card.colBadgeFg
                        text: Icons.getWeatherIcon(Weather.data.wCode) ?? "cloud"
                        iconSize: 24
                        fill: 1
                        padding: 10
                        implicitWidth: 48
                        implicitHeight: 48
                    }

                    ColumnLayout {
                        Layout.fillWidth: true
                        Layout.alignment: Qt.AlignVCenter
                        spacing: -2

                        StyledText {
                            id: temp2x2
                            visible: Weather.loaded
                            text: Weather.data?.temp ?? "--°"
                            font.pixelSize: 30
                            font.weight: Font.Bold
                            color: card.colAccent
                        }
                        TextPlaceholder {
                            target: temp2x2
                            visible: !Weather.loaded
                            animated: Weather.loadingActive
                            placeholderWidth: 74
                            color: card.colSkeleton
                        }
                        StyledText {
                            id: desc2x2
                            visible: Weather.loaded
                            Layout.fillWidth: true
                            text: Weather.data?.description ?? "--"
                            font.pixelSize: Appearance.font.pixelSize.smaller
                            font.weight: Font.Medium
                            color: card.colTextMuted
                            elide: Text.ElideRight
                        }
                        TextPlaceholder {
                            target: desc2x2
                            visible: !Weather.loaded
                            animated: Weather.loadingActive
                            placeholderWidth: 100
                            color: card.colSkeleton
                        }
                        
                    }
                }

                RowLayout {
                    Layout.fillWidth: true
                    spacing: 4

                    MaterialSymbol {
                        iconSize: Appearance.font.pixelSize.normal
                        text: "location_on"
                        color: card.colAccent
                    }
                    StyledText {
                        id: city2x2
                        visible: Weather.loaded
                        text: Weather.data?.city ?? "--"
                        font.pixelSize: Appearance.font.pixelSize.small
                        font.weight: Font.Medium
                        color: card.colTextMuted
                        elide: Text.ElideRight
                    }
                    TextPlaceholder {
                        target: city2x2
                        visible: !Weather.loaded
                        animated: Weather.loadingActive
                        placeholderWidth: 96
                        color: card.colSkeleton
                    }
                }

                // Metrics Grid
                GridLayout {
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    columns: 2
                    rowSpacing: 6
                    columnSpacing: 6

                    Rectangle {
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        radius: Appearance.rounding?.large ?? 14
                        color: card.colSubSurface

                        RowLayout {
                            anchors.fill: parent
                            anchors.margins: 8
                            spacing: 6

                            MaterialSymbol {
                                iconSize: 16
                                text: "humidity_mid"
                                color: card.colSubSurfaceAccent
                            }
                            ColumnLayout {
                                Layout.fillWidth: true
                                spacing: 0
                                StyledText {
                                    text: "Humidity"
                                    font.pixelSize: Appearance.font.pixelSize.smaller
                                    color: card.colOnSubSurfaceMuted
                                }
                                StyledText {
                                    id: hum2x2
                                    visible: Weather.loaded
                                    text: Weather.data?.humidity ?? "--"
                                    font.pixelSize: Appearance.font.pixelSize.small
                                    font.weight: Font.Bold
                                    color: card.colOnSubSurface
                                }
                                TextPlaceholder {
                                    target: hum2x2
                                    visible: !Weather.loaded
                                    animated: Weather.loadingActive
                                    placeholderWidth: 42
                                    color: card.colSkeleton
                                }
                            }
                        }
                    }

                    Rectangle {
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        radius: Appearance.rounding?.large ?? 14
                        color: card.colSubSurface

                        RowLayout {
                            anchors.fill: parent
                            anchors.margins: 8
                            spacing: 6

                            MaterialSymbol {
                                iconSize: 16
                                text: "rainy"
                                color: card.colSubSurfaceAccent
                            }
                            ColumnLayout {
                                Layout.fillWidth: true
                                spacing: 0
                                StyledText {
                                    text: "Rain"
                                    font.pixelSize: Appearance.font.pixelSize.smaller
                                    color: card.colOnSubSurfaceMuted
                                }
                                StyledText {
                                    id: cr2x2
                                    visible: Weather.loaded
                                    text: Weather.data?.cr ?? "--"
                                    font.pixelSize: Appearance.font.pixelSize.small
                                    font.weight: Font.Bold
                                    color: card.colOnSubSurface
                                }
                                TextPlaceholder {
                                    target: cr2x2
                                    visible: !Weather.loaded
                                    animated: Weather.loadingActive
                                    placeholderWidth: 42
                                    color: card.colSkeleton
                                }
                            }
                        }
                        
                    }

                    Rectangle {
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        radius: Appearance.rounding?.large ?? 14
                        color: card.colSubSurface

                        RowLayout {
                            anchors.fill: parent
                            anchors.margins: 8
                            spacing: 6

                            MaterialSymbol {
                                iconSize: 16
                                text: "air"
                                color: card.colSubSurfaceAccent
                            }
                            ColumnLayout {
                                Layout.fillWidth: true
                                spacing: 0
                                StyledText {
                                    text: "Wind"
                                    font.pixelSize: Appearance.font.pixelSize.smaller
                                    color: card.colOnSubSurfaceMuted
                                }
                                StyledText {
                                    id: wind2x2
                                    visible: Weather.loaded
                                    text: Weather.data?.wind ?? "--"
                                    font.pixelSize: Appearance.font.pixelSize.small
                                    font.weight: Font.Bold
                                    color: card.colOnSubSurface
                                }
                                TextPlaceholder {
                                    target: wind2x2
                                    visible: !Weather.loaded
                                    animated: Weather.loadingActive
                                    placeholderWidth: 42
                                    color: card.colSkeleton
                                }
                            }
                        }
                    }

                    Rectangle {
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        radius: Appearance.rounding?.large ?? 14
                        color: card.colSubSurface

                        RowLayout {
                            anchors.fill: parent
                            anchors.margins: 8
                            spacing: 6

                            MaterialSymbol {
                                iconSize: 16
                                text: "visibility"
                                color: card.colSubSurfaceAccent
                            }
                            ColumnLayout {
                                Layout.fillWidth: true
                                spacing: 0
                                StyledText {
                                    text: "Visibility"
                                    font.pixelSize: Appearance.font.pixelSize.smaller
                                    color: card.colOnSubSurfaceMuted
                                }
                                StyledText {
                                    id: visib2x2
                                    visible: Weather.loaded
                                    text: Weather.data?.visib ?? "--"
                                    font.pixelSize: Appearance.font.pixelSize.small
                                    font.weight: Font.Bold
                                    color: card.colOnSubSurface
                                }
                                TextPlaceholder {
                                    target: visib2x2
                                    visible: !Weather.loaded
                                    animated: Weather.loadingActive
                                    placeholderWidth: 42
                                    color: card.colSkeleton
                                }
                            }
                        }
                    }
                }
            }
        }

        // 1x3
        Component {
            id: oneByThreeContent
            ColumnLayout {
                anchors {
                    fill: parent
                    margins: 14
                }
                spacing: 8

                RowLayout {
                    Layout.fillWidth: true
                    spacing: 12

                    StyledText {
                        id: temp1x3
                        visible: Weather.loaded
                        Layout.alignment: Qt.AlignTop
                        text: Weather.data?.temp ?? "--°"
                        font {
                            pixelSize: 40
                            weight: Font.Bold
                        }
                        color: card.colAccent
                    }
                    TextPlaceholder {
                        target: temp1x3
                        visible: !Weather.loaded
                        animated: Weather.loadingActive
                        Layout.alignment: Qt.AlignTop
                        placeholderWidth: 86
                        color: card.colSkeleton
                    }

                    ColumnLayout {
                        Layout.alignment: Qt.AlignVCenter
                        spacing: -2

                        StyledText {
                            id: desc1x3
                            visible: Weather.loaded
                            text: Weather.data?.description ?? ""
                            font.pixelSize: Appearance.font.pixelSize.normal
                            font.weight: Font.DemiBold
                            color: card.colText
                            elide: Text.ElideRight
                        }
                        TextPlaceholder {
                            target: desc1x3
                            visible: !Weather.loaded
                            animated: Weather.loadingActive
                            placeholderWidth: 110
                            color: card.colSkeleton
                        }
                        StyledText {
                            id: city1x3
                            visible: Weather.loaded
                            text: Weather.data?.city ?? "--"
                            font.pixelSize: Appearance.font.pixelSize.small
                            color: card.colTextMuted
                            elide: Text.ElideRight
                        }
                        TextPlaceholder {
                            target: city1x3
                            visible: !Weather.loaded
                            animated: Weather.loadingActive
                            placeholderWidth: 80
                            color: card.colSkeleton
                        }
                    }

                    Item { Layout.fillWidth: true }

                    MaterialShapeWrappedMaterialSymbol {
                        Layout.topMargin: -5
                        Layout.alignment: Qt.AlignVCenter
                        shape: MaterialShape.Shape.Cookie12Sided
                        color: card.colBadgeBg
                        colSymbol: card.colBadgeFg
                        text: Icons.getWeatherIcon(Weather.data.wCode) ?? "cloud"
                        iconSize: 24
                        fill: 1
                        padding: 10
                        implicitWidth: 50
                        implicitHeight: 50
                    }
                }

                Item { Layout.fillHeight: true }

                GridLayout {
                    Layout.topMargin: -6
                    Layout.fillWidth: true
                    columns: 4
                    rowSpacing: 6
                    columnSpacing: 6

                    Rectangle {
                        Layout.fillWidth: true
                        Layout.preferredHeight: 38
                        radius: Appearance.rounding?.large ?? 14
                        color: card.colSubSurface

                        RowLayout {
                            anchors.centerIn: parent
                            spacing: 6
                            MaterialSymbol {
                                iconSize: 16
                                text: "humidity_mid"
                                color: card.colSubSurfaceAccent
                            }
                            StyledText {
                                id: hum1x3
                                visible: Weather.loaded
                                text: Weather.data?.humidity ?? "--"
                                font.pixelSize: Appearance.font.pixelSize.smaller
                                font.weight: Font.Bold
                                color: card.colOnSubSurface
                            }
                            TextPlaceholder {
                                target: hum1x3
                                visible: !Weather.loaded
                                animated: Weather.loadingActive
                                placeholderWidth: 34
                                color: card.colSkeleton
                            }
                        }
                    }

                    Rectangle {
                        Layout.fillWidth: true
                        Layout.preferredHeight: 38
                        radius: Appearance.rounding?.large ?? 14
                        color: card.colSubSurface

                        RowLayout {
                            anchors.centerIn: parent
                            spacing: 6
                            MaterialSymbol {
                                iconSize: 16
                                text: "rainy"
                                color: card.colSubSurfaceAccent
                            }
                            StyledText {
                                id: cr1x3
                                visible: Weather.loaded
                                text: Weather.data?.cr ?? "--"
                                font.pixelSize: Appearance.font.pixelSize.smaller
                                font.weight: Font.Bold
                                color: card.colOnSubSurface
                            }
                            TextPlaceholder {
                                target: cr1x3
                                visible: !Weather.loaded
                                animated: Weather.loadingActive
                                placeholderWidth: 34
                                color: card.colSkeleton
                            }
                        }
                    }

                    Rectangle {
                        Layout.fillWidth: true
                        Layout.preferredHeight: 38
                        radius: Appearance.rounding?.large ?? 14
                        color: card.colSubSurface

                        RowLayout {
                            anchors.centerIn: parent
                            spacing: 6
                            MaterialSymbol {
                                iconSize: 16
                                text: "air"
                                color: card.colSubSurfaceAccent
                            }
                            StyledText {
                                id: wind1x3
                                visible: Weather.loaded
                                text: Weather.data?.wind ?? "--"
                                font.pixelSize: Appearance.font.pixelSize.smaller
                                font.weight: Font.Bold
                                color: card.colOnSubSurface
                            }
                            TextPlaceholder {
                                target: wind1x3
                                visible: !Weather.loaded
                                animated: Weather.loadingActive
                                placeholderWidth: 34
                                color: card.colSkeleton
                            }
                        }
                    }

                    Rectangle {
                        Layout.fillWidth: true
                        Layout.preferredHeight: 38
                        radius: Appearance.rounding?.large ?? 14
                        color: card.colSubSurface

                        RowLayout {
                            anchors.centerIn: parent
                            spacing: 6
                            MaterialSymbol {
                                iconSize: 16
                                text: "visibility"
                                color: card.colSubSurfaceAccent
                            }
                            StyledText {
                                id: visib1x3
                                visible: Weather.loaded
                                text: Weather.data?.visib ?? "--"
                                font.pixelSize: Appearance.font.pixelSize.smaller
                                font.weight: Font.Bold
                                color: card.colOnSubSurface
                            }
                            TextPlaceholder {
                                target: visib1x3
                                visible: !Weather.loaded
                                animated: Weather.loadingActive
                                placeholderWidth: 34
                                color: card.colSkeleton
                            }
                        }
                    }
                }
            }
        }

        // 2x3
        Component {
            id: twoByThreeContent
            ColumnLayout {
                anchors {
                    fill: parent
                    margins: 14
                }
                spacing: 12

                // Header
                RowLayout {
                    Layout.fillWidth: true
                    spacing: 12

                    ColumnLayout {
                        Layout.alignment: Qt.AlignVCenter
                        spacing: 0

                        StyledText {
                            id: temp2x3
                            visible: Weather.loaded
                            text: Weather.data?.temp ?? "--°"
                            font {
                                pixelSize: 42
                                weight: Font.Bold
                            }
                            color: card.colAccent
                        }
                        TextPlaceholder {
                            target: temp2x3
                            visible: !Weather.loaded
                            animated: Weather.loadingActive
                            placeholderWidth: 90
                            color: card.colSkeleton
                        }


                        RowLayout {
                            Layout.fillWidth: true
                            spacing: 4

                            MaterialSymbol {
                                iconSize: Appearance.font.pixelSize.smaller
                                text: "location_on"
                                color: card.colAccent
                            }
                            StyledText {
                                id: city2x3
                                visible: Weather.loaded
                                text: Weather.data?.city ?? "--"
                                font.pixelSize: Appearance.font.pixelSize.small
                                font.weight: Font.Medium
                                color: card.colTextMuted
                                elide: Text.ElideRight
                            }
                            TextPlaceholder {
                                target: city2x3
                                visible: !Weather.loaded
                                animated: Weather.loadingActive
                                placeholderWidth: 74
                                color: card.colSkeleton
                            }
                        }
                    }

                    ColumnLayout {
                        Layout.alignment: Qt.AlignVCenter
                        Layout.topMargin: -16
                        spacing: 2

                        StyledText {
                            id: desc2x3
                            visible: Weather.loaded
                            text: Weather.data?.description ?? ""
                            font.pixelSize: Appearance.font.pixelSize.normal
                            font.weight: Font.DemiBold
                            color: card.colText
                            elide: Text.ElideRight
                        }
                        TextPlaceholder {
                            target: desc2x3
                            visible: !Weather.loaded
                            animated: Weather.loadingActive
                            placeholderWidth: 112
                            color: card.colSkeleton
                        }
                        
                        StyledText {
                            id: feels2x3
                            visible: Weather.loaded
                            text: "Feels like " + (Weather.data?.tempFeelsLike ?? "--")
                            font.pixelSize: Appearance.font.pixelSize.smaller
                            color: card.colTextMuted
                        }
                        TextPlaceholder {
                            target: feels2x3
                            visible: !Weather.loaded
                            animated: Weather.loadingActive
                            placeholderWidth: 84
                            color: card.colSkeleton
                        }
                    }

                    Item { Layout.fillWidth: true }

                    MaterialShapeWrappedMaterialSymbol {
                        Layout.alignment: Qt.AlignVCenter
                        Layout.topMargin: -10
                        shape: MaterialShape.Shape.Cookie12Sided
                        color: card.colBadgeBg
                        colSymbol: card.colBadgeFg
                        text: Icons.getWeatherIcon(Weather.data.wCode) ?? "cloud"
                        iconSize: 26
                        fill: 1
                        padding: 11
                        implicitWidth: 52
                        implicitHeight: 52
                    }
                }

                // Metrics Grid 
                GridLayout {
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    columns: 3
                    rowSpacing: 8
                    columnSpacing: 8

                    Rectangle {
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        radius: Appearance.rounding?.large ?? 18
                        color: card.colSubSurface

                        RowLayout {
                            anchors.fill: parent
                            anchors.margins: 10
                            spacing: 8

                            MaterialSymbol {
                                iconSize: 20
                                text: "humidity_mid"
                                color: card.colSubSurfaceAccent
                            }

                            ColumnLayout {
                                spacing: 0
                                Layout.fillWidth: true
                                StyledText {
                                    text: "Humidity"
                                    font.pixelSize: Appearance.font.pixelSize.smaller
                                    color: card.colOnSubSurfaceMuted
                                }
                                StyledText {
                                    id: hum2x3
                                    visible: Weather.loaded
                                    text: Weather.data?.humidity ?? "--"
                                    font.pixelSize: Appearance.font.pixelSize.small
                                    font.weight: Font.Bold
                                    color: card.colOnSubSurface
                                }
                                TextPlaceholder {
                                    target: hum2x3
                                    visible: !Weather.loaded
                                    animated: Weather.loadingActive
                                    placeholderWidth: 48
                                    color: card.colSkeleton
                                }
                            }
                        }
                    }

                    Rectangle {
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        radius: Appearance.rounding?.large ?? 18
                        color: card.colSubSurface

                        RowLayout {
                            anchors.fill: parent
                            anchors.margins: 10
                            spacing: 8

                            MaterialSymbol {
                                iconSize: 20
                                text: "air"
                                color: card.colSubSurfaceAccent
                            }

                            ColumnLayout {
                                spacing: 0
                                Layout.fillWidth: true
                                StyledText {
                                    text: "Wind"
                                    font.pixelSize: Appearance.font.pixelSize.smaller
                                    color: card.colOnSubSurfaceMuted
                                }
                                StyledText {
                                    id: wind2x3
                                    visible: Weather.loaded
                                    text: Weather.data?.wind ?? "--"
                                    font.pixelSize: Appearance.font.pixelSize.small
                                    font.weight: Font.Bold
                                    color: card.colOnSubSurface
                                }
                                TextPlaceholder {
                                    target: wind2x3
                                    visible: !Weather.loaded
                                    animated: Weather.loadingActive
                                    placeholderWidth: 48
                                    color: card.colSkeleton
                                }
                            }
                        }
                    }

                    Rectangle {
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        radius: Appearance.rounding?.large ?? 18
                        color: card.colSubSurface

                        RowLayout {
                            anchors.fill: parent
                            anchors.margins: 10
                            spacing: 8

                            MaterialSymbol {
                                iconSize: 20
                                text: "rainy"
                                color: card.colSubSurfaceAccent
                            }

                            ColumnLayout {
                                spacing: 0
                                Layout.fillWidth: true
                                StyledText {
                                    text: "Rain Chance"
                                    font.pixelSize: Appearance.font.pixelSize.smaller
                                    color: card.colOnSubSurfaceMuted
                                }
                                StyledText {
                                    id: cr2x3
                                    visible: Weather.loaded
                                    text: Weather.data?.cr ?? "--"
                                    font.pixelSize: Appearance.font.pixelSize.small
                                    font.weight: Font.Bold
                                    color: card.colOnSubSurface
                                }
                                TextPlaceholder {
                                    target: cr2x3
                                    visible: !Weather.loaded
                                    animated: Weather.loadingActive
                                    placeholderWidth: 48
                                    color: card.colSkeleton
                                }
                            }
                        }
                    }

                    Rectangle {
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        radius: Appearance.rounding?.large ?? 18
                        color: card.colSubSurface

                        RowLayout {
                            anchors.fill: parent
                            anchors.margins: 10
                            spacing: 8

                            MaterialSymbol {
                                iconSize: 20
                                text: "visibility"
                                color: card.colSubSurfaceAccent
                            }

                            ColumnLayout {
                                spacing: 0
                                Layout.fillWidth: true
                                StyledText {
                                    text: "Visibility"
                                    font.pixelSize: Appearance.font.pixelSize.smaller
                                    color: card.colOnSubSurfaceMuted
                                }
                                StyledText {
                                    id: visib2x3
                                    visible: Weather.loaded
                                    text: Weather.data?.visib ?? "--"
                                    font.pixelSize: Appearance.font.pixelSize.small
                                    font.weight: Font.Bold
                                    color: card.colOnSubSurface
                                }
                                TextPlaceholder {
                                    target: visib2x3
                                    visible: !Weather.loaded
                                    animated: Weather.loadingActive
                                    placeholderWidth: 48
                                    color: card.colSkeleton
                                }
                            }
                        }
                    }

                    Rectangle {
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        radius: Appearance.rounding?.large ?? 18
                        color: card.colSubSurface

                        RowLayout {
                            anchors.fill: parent
                            anchors.margins: 10
                            spacing: 8

                            MaterialSymbol {
                                iconSize: 20
                                text: "wb_twilight"
                                color: card.colSubSurfaceAccent
                            }

                            ColumnLayout {
                                spacing: 0
                                Layout.fillWidth: true
                                StyledText {
                                    text: "Sunrise"
                                    font.pixelSize: Appearance.font.pixelSize.smaller
                                    color: card.colOnSubSurfaceMuted
                                }
                                StyledText {
                                    id: sunrise2x3
                                    visible: Weather.loaded
                                    text: Weather.data?.sunrise ?? "--"
                                    font.pixelSize: Appearance.font.pixelSize.small
                                    font.weight: Font.Bold
                                    color: card.colOnSubSurface
                                }
                                TextPlaceholder {
                                    target: sunrise2x3
                                    visible: !Weather.loaded
                                    animated: Weather.loadingActive
                                    placeholderWidth: 48
                                    color: card.colSkeleton
                                }
                            }
                        }
                    }

                    Rectangle {
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        radius: Appearance.rounding?.large ?? 18
                        color: card.colSubSurface

                        RowLayout {
                            anchors.fill: parent
                            anchors.margins: 10
                            spacing: 8

                            MaterialSymbol {
                                iconSize: 20
                                text: "nights_stay"
                                color: card.colSubSurfaceAccent
                            }

                            ColumnLayout {
                                spacing: 0
                                Layout.fillWidth: true
                                StyledText {
                                    text: "Sunset"
                                    font.pixelSize: Appearance.font.pixelSize.smaller
                                    color: card.colOnSubSurfaceMuted
                                }
                                StyledText {
                                    id: sunset2x3
                                    visible: Weather.loaded
                                    text: Weather.data?.sunset ?? "--"
                                    font.pixelSize: Appearance.font.pixelSize.small
                                    font.weight: Font.Bold
                                    color: card.colOnSubSurface
                                }
                                TextPlaceholder {
                                    target: sunset2x3
                                    visible: !Weather.loaded
                                    animated: Weather.loadingActive
                                    placeholderWidth: 48
                                    color: card.colSkeleton
                                }
                            }
                        }
                    }
                }
            }
        }

        ResizeHandler {
            anchorItem: card
            hoverActive: root.containsMouse
            locked: Config.options.background.widgetsLocked
            currentWidth: root.widgetWidth
            resizeMode: "diagonal"
            onResizedXY: (dx, dy, startWidth) => { root.sizeMode = root.modeForDrag(dx, dy, startWidth) }
            onResizeFinished: { root.configEntry.sizeMode = root.sizeMode }
        }
    }
}
