import QtQuick
import QtQuick.Layouts
import qs
import qs.services
import qs.modules.common
import qs.modules.common.widgets
import qs.modules.common.functions
import qs.modules.common.widgets.widgetCanvas
import qs.modules.ii.background.widgets

AbstractBackgroundWidget {
    id: root
    configEntryName: "worldClock"
    hoverEnabled: true

    property string sizeMode: root.configEntry.sizeMode ?? "2x2"

    readonly property int clockCount: Math.min(Math.max(root.configEntry.clockCount ?? 4, 1), 4)
    readonly property real fourByOneWidth: root.clockCount * 132 + (root.clockCount - 1) * 12

    property bool isVertical: root.configEntry.vertical ?? false
    readonly property real stackedHeight: root.clockCount * 120 + (root.clockCount - 1) * 12

    property real widgetWidth:  sizeMode === "2x2" ? 276 : (root.isVertical ? 132 : root.fourByOneWidth)
    property real widgetHeight: sizeMode === "2x2" ? 252 : (root.isVertical ? root.stackedHeight : 120)

    function modeForWidth(width) {
        return Math.abs(width - root.fourByOneWidth) < Math.abs(width - 276) ? "4x1" : "2x2"
    }

    Behavior on widgetWidth  { animation: Appearance.animation.elementResize.numberAnimation.createObject(this) }
    Behavior on widgetHeight { animation: Appearance.animation.elementResize.numberAnimation.createObject(this) }

    implicitWidth:  widgetWidth
    implicitHeight: widgetHeight

    property string localCityName: Weather.data?.city ?? "..."
    property string localTime: DateTime.time
    property string localDate: Qt.locale().toString(new Date(), "dddd, MMMM dd yyyy")
    property var worldCities: WorldClock.entries
    property bool showingSettings: false

    onShowingSettingsChanged: GlobalStates.desktopWidgetKeyboardFocus = showingSettings

    function toggleFlip() { cardWrapper.flip() }

    FlipCard {
        id: cardWrapper
        anchors.fill: parent
        onFlipped: root.showingSettings = !root.showingSettings

        WidgetCard {
            id: contentRect
            anchors.fill: parent
            widget: root
            surfaceColor: sizeMode === "4x1" ? "transparent" : Appearance.colors.colPrimaryContainer
            shadowed: sizeMode !== "4x1" && Config.options.background.widgets.shadow
            blurred: Config.options.background.widgets.blurWidgets && sizeMode === "2x2"
            glass: sizeMode !== "4x1"

            // 2x2
            ColumnLayout {
                id: mainColumn
                anchors { fill: parent; margins: 12 }
                spacing: 10
                visible: sizeMode === "2x2" && !root.showingSettings

                RowLayout {
                    Layout.fillWidth: true
                    spacing: 4

                    MaterialSymbol {
                        iconSize: Appearance.font.pixelSize.hugeass
                        text: "location_on"
                        color: contentRect.colAccent
                    }
                    ColumnLayout {
                        Layout.fillWidth: true
                        spacing: -2
                        StyledText {
                            id: localCityText
                            visible: Weather.loaded
                            Layout.fillWidth: true
                            font.pixelSize: Appearance.font.pixelSize.normal
                            font.weight: Font.Medium
                            color: contentRect.colText
                            text: root.localCityName
                            elide: Text.ElideRight
                        }
                        TextPlaceholder {
                            target: localCityText
                            visible: !Weather.loaded
                            animated: Weather.loadingActive
                            placeholderWidth: 96
                            color: contentRect.colSkeleton
                        }
                    }
                    Item { Layout.fillWidth: true }
                    Rectangle {
                        radius: Appearance.rounding.full
                        color: contentRect.colSubSurface
                        implicitWidth: 28; implicitHeight: 28
                        MaterialSymbol {
                            anchors.centerIn: parent
                            iconSize: Appearance.font.pixelSize.normal
                            text: "settings"
                            color: contentRect.colOnSubSurface
                        }
                        MouseArea {
                            anchors.fill: parent
                            cursorShape: Qt.PointingHandCursor
                            onClicked: root.toggleFlip()
                        }
                    }
                }

                ColumnLayout {
                    Layout.fillWidth: true
                    Layout.alignment: Qt.AlignRight
                    spacing: -4
                    StyledText {
                        Layout.alignment: Qt.AlignRight
                        font.pixelSize: 42; font.weight: Font.Bold
                        font.features: { "tnum": 1 }
                        color: contentRect.colText
                        text: root.localTime
                    }
                    StyledText {
                        Layout.alignment: Qt.AlignRight
                        font.pixelSize: Appearance.font.pixelSize.small
                        color: contentRect.colTextMuted
                        text: root.localDate
                    }
                }

                GridLayout {
                    Layout.fillWidth: true
                    Layout.alignment: Qt.AlignHCenter
                    columns: 2; rowSpacing: 6; columnSpacing: 6

                    Repeater {
                        model: root.worldCities
                        delegate: Rectangle {
                            id: cityCard
                            required property var modelData
                            required property int index
                            Layout.preferredWidth: 120; Layout.preferredHeight: 54
                            radius: Appearance.rounding.normal
                            color: modelData.isDay
                                ? contentRect.colBadgeBg
                                : contentRect.colSubSurface
                            property color fg: modelData.isDay
                                ? contentRect.colBadgeFg
                                : contentRect.colOnSubSurface
                            Behavior on color { ColorAnimation { duration: 400 } }

                            ColumnLayout {
                                anchors { fill: parent; margins: 8 }
                                spacing: 2
                                RowLayout {
                                    Layout.fillWidth: true
                                    StyledText {
                                        Layout.fillWidth: true
                                        font.pixelSize: Appearance.font.pixelSize.smaller
                                        font.weight: Font.Medium
                                        color: cityCard.fg
                                        text: cityCard.modelData.name
                                        elide: Text.ElideRight
                                    }
                                    StyledText {
                                        id: offsetText
                                        visible: cityCard.modelData.loaded
                                        font.pixelSize: Appearance.font.pixelSize.smallest
                                        color: cityCard.fg; opacity: 0.72
                                        text: cityCard.modelData.offset
                                    }
                                    TextPlaceholder {
                                        target: offsetText
                                        visible: !cityCard.modelData.loaded
                                        placeholderWidth: 32
                                        color: ColorUtils.applyAlpha(cityCard.fg, 0.28)
                                    }
                                }
                                RowLayout {
                                    Layout.fillWidth: true; spacing: 4
                                    StyledText {
                                        id: timeText
                                        visible: cityCard.modelData.loaded
                                        font.pixelSize: Appearance.font.pixelSize.normal
                                        font.weight: Font.Bold
                                        font.features: { "tnum": 1 }
                                        color: cityCard.fg
                                        text: cityCard.modelData.time
                                    }
                                    TextPlaceholder {
                                        target: timeText
                                        visible: !cityCard.modelData.loaded
                                        placeholderWidth: 50
                                        color: ColorUtils.applyAlpha(cityCard.fg, 0.28)
                                    }
                                    Item { Layout.fillWidth: true }
                                    MaterialSymbol {
                                        iconSize: Appearance.font.pixelSize.smaller
                                        text: cityCard.modelData.isDay ? "wb_sunny" : "bedtime"
                                        color: cityCard.fg
                                    }
                                }
                            }
                        }
                    }
                }
            }

            Item {
                anchors.fill: parent
                visible: sizeMode === "2x2" && root.showingSettings

                ColumnLayout {
                    anchors { fill: parent; margins: 12 }
                    spacing: 10

                    RowLayout {
                        Layout.fillWidth: true; spacing: 8
                        Rectangle {
                            radius: Appearance.rounding.full
                            color: "transparent"
                            implicitWidth: 28; implicitHeight: 28
                            MaterialSymbol {
                                anchors.centerIn: parent
                                iconSize: Appearance.font.pixelSize.normal
                                text: "arrow_back"
                                color: contentRect.colText
                            }
                            MouseArea {
                                anchors.fill: parent
                                cursorShape: Qt.PointingHandCursor
                                onClicked: root.toggleFlip()
                            }
                        }
                        Item { Layout.fillWidth: true }
                    }

                    Flickable {
                        id: settingsFlick
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        clip: true
                        contentWidth: width
                        contentHeight: settingsColumn.implicitHeight
                        boundsBehavior: Flickable.StopAtBounds

                        TouchpadScrollArea { flickable: settingsFlick }

                        ColumnLayout {
                            id: settingsColumn
                            width: settingsFlick.width
                            spacing: 10

                            ConfigSpinBox {
                                icon: "numbers"
                                text: Translation.tr("Clocks")
                                value: Config.options.background.widgets.worldClock.clockCount
                                from: 1
                                to: 4
                                stepSize: 1
                                onValueChanged: {
                                    Config.options.background.widgets.worldClock.clockCount = value;
                                }
                            }

                            StyledComboBoxSearch {
                                model: WorldClock.comboModel
                                colBackground: ColorUtils.transparentize(Appearance.colors.colLayer0, 0.8)
                                textRole: "label"
                                currentIndex: WorldClock.comboModel.findIndex(m => m.tz === WorldClock.timezones[0])
                                onActivated: (idx) => WorldClock.setTimezone(0, WorldClock.comboModel[idx].tz)
                            }
                            StyledComboBoxSearch {
                                model: WorldClock.comboModel; textRole: "label"
                                colBackground: ColorUtils.transparentize(Appearance.colors.colLayer0, 0.8)
                                currentIndex: WorldClock.comboModel.findIndex(m => m.tz === WorldClock.timezones[1])
                                onActivated: (idx) => WorldClock.setTimezone(1, WorldClock.comboModel[idx].tz)
                            }
                            StyledComboBoxSearch {
                                model: WorldClock.comboModel; textRole: "label"
                                colBackground: ColorUtils.transparentize(Appearance.colors.colLayer0, 0.8)
                                currentIndex: WorldClock.comboModel.findIndex(m => m.tz === WorldClock.timezones[2])
                                onActivated: (idx) => WorldClock.setTimezone(2, WorldClock.comboModel[idx].tz)
                            }
                            StyledComboBoxSearch {
                                model: WorldClock.comboModel; textRole: "label"
                                colBackground: ColorUtils.transparentize(Appearance.colors.colLayer0, 0.8)
                                currentIndex: WorldClock.comboModel.findIndex(m => m.tz === WorldClock.timezones[3])
                                onActivated: (idx) => WorldClock.setTimezone(3, WorldClock.comboModel[idx].tz)
                            }
                        }
                    }
                }
            }

            // 4x1
            GridLayout {
                anchors { fill: parent; margins: 0 }
                rowSpacing: 12
                columnSpacing: 12
                columns: root.isVertical ? 1 : Math.max(1, root.clockCount)
                visible: sizeMode === "4x1"

                Repeater {
                    model: Math.min(root.worldCities.length, root.clockCount)
                    delegate: Item {
                        id: clockWrapper
                        required property int index
                        property var cityData: root.worldCities[index] ?? null
                        readonly property bool glassOn: Config.options.background.widgets.glass.enable
                        readonly property bool blurOn: Config.options.background.widgets.blurWidgets && !clockWrapper.glassOn
                        readonly property bool nativeBlur: clockWrapper.blurOn && Boolean(root.wallpaperItem?.isNativeLiveBlur)
                        readonly property color tintColor: (clockWrapper.cityData?.isDay ?? true)
                            ? Appearance.colors.colPrimary
                            : Appearance.colors.colLayer1
                        readonly property color effectiveBg: {
                            if (!clockWrapper.blurOn && !clockWrapper.glassOn) {
                                return (clockWrapper.cityData?.isDay ?? true)
                                    ? Appearance.colors.colPrimary
                                    : Appearance.colors.colPrimaryContainer
                            }
                            let bg = root.sampleBackgroundColor(
                                root.x + clockWrapper.x,
                                root.y + clockWrapper.y,
                                clockWrapper.width > 0 ? clockWrapper.width : 132,
                                clockWrapper.height > 0 ? clockWrapper.height : 120
                            )
                            if (GlobalStates.screenLocked && Config.options.lock.blur.enable) {
                                bg = ColorUtils.compositeOver(Appearance.colors.colLayer0, bg, 0.3)
                            }
                            if (clockWrapper.blurOn) {
                                bg = ColorUtils.compositeOver(clockWrapper.tintColor, bg, 0.55)
                            } else if (clockWrapper.glassOn) {
                                const tintChoice = Config.options.background.widgets.glass.tint ?? "transparent"
                                if (tintChoice !== "transparent") {
                                    bg = ColorUtils.compositeOver(Appearance.getColorFromName(tintChoice), bg, Config.options.background.widgets.glass.tintStrength)
                                }
                            }
                            return bg
                        }
                        readonly property bool isDark: ColorUtils.relativeLuminance(clockWrapper.effectiveBg) < 0.24
                        readonly property color fgColor: (clockWrapper.blurOn || clockWrapper.glassOn)
                            ? ColorUtils.ensureContrast(
                                ColorUtils.colorWithHsl(Appearance.colors.colPrimary, 0.22, clockWrapper.isDark ? 0.93 : 0.11, 1.0),
                                clockWrapper.effectiveBg,
                                5.5,
                                clockWrapper.isDark
                            )
                            : ((clockWrapper.cityData?.isDay ?? true)
                                ? Appearance.colors.colOnPrimary
                                : Appearance.colors.colOnPrimaryContainer)

                        Layout.preferredWidth: 132
                        Layout.preferredHeight: 120

                        Loader {
                            anchors.fill: parent
                            z: -2
                            active: Config.options.background.widgets.shadow
                            sourceComponent: clockWrapper.nativeBlur ? worldOuterShadowComp : worldRectShadowComp
                        }

                        Component {
                            id: worldRectShadowComp
                            StyledRectangularShadow {
                                target: androidClock
                                anchors.fill: parent
                            }
                        }

                        Component {
                            id: worldOuterShadowComp
                            StyledOuterShadow {
                                target: androidClock
                            }
                        }

                        FrostedGlass {
                            anchors.fill: parent
                            blurSource: root.wallpaperItem
                            cardRadius: Appearance.rounding?.verylarge ?? 30
                            tint: clockWrapper.tintColor
                            trackX: root.x + clockWrapper.x
                            trackY: root.y + clockWrapper.y
                            visible: clockWrapper.glassOn
                        }

                        FastBlurred {
                            anchors.fill: parent
                            visible: clockWrapper.blurOn
                            blurSource: root.wallpaperItem
                            cardRadius: Appearance.rounding?.verylarge ?? 30
                            tint: clockWrapper.tintColor
                            tintOpacity: 0.55
                            trackX: root.x + clockWrapper.x
                            trackY: root.y + clockWrapper.y
                            trackScale: root.scale
                        }

                        AndroidClock {
                            id: androidClock
                            anchors.fill: parent
                            radius: Appearance.rounding?.verylarge ?? 30

                            backgroundColor: clockWrapper.blurOn || clockWrapper.glassOn
                                ? "transparent"
                                : clockWrapper.effectiveBg
                            handColor: clockWrapper.fgColor
                            centerDotColor: clockWrapper.fgColor
                            label:       clockWrapper.cityData?.name ?? ""
                            labelColor:  ColorUtils.applyAlpha(clockWrapper.fgColor, 0.78)
                            labelSpacing: 6
                            autoTime:    false
                            hourAngle: {
                                if (!clockWrapper.cityData?.time) return 0
                                const p = clockWrapper.cityData.time.split(":")
                                return (parseInt(p[0]) % 12) * 30 + parseInt(p[1]) * 0.5
                            }
                            minuteAngle: {
                                if (!clockWrapper.cityData?.time) return 0
                                const p = clockWrapper.cityData.time.split(":")
                                return parseInt(p[1]) * 6
                            }
                        }
                    }
                }
            }

            WidgetFlipHandle {
                anchorItem: contentRect
                corner: "topRight"
                hoverActive: root.containsMouse
                locked: Config.options.background.widgetsLocked || root.showingSettings || root.sizeMode !== "4x1" || root.clockCount < 2
                onClicked: {
                    root.isVertical = !root.isVertical
                    root.configEntry.vertical = root.isVertical
                }
            }

            ResizeHandler {
                anchorItem: contentRect
                hoverActive: root.containsMouse
                locked: Config.options.background.widgetsLocked || root.showingSettings
                currentWidth: root.widgetWidth
                onResizedXY: (dx, dy, startWidth) => { root.sizeMode = root.modeForWidth(startWidth + dx) }
                onResizeFinished: { root.configEntry.sizeMode = root.sizeMode }
            }
        }
    }
}
