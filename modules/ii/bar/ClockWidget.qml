import qs.modules.common
import qs.modules.common.widgets
import qs.services
import QtQuick
import QtQuick.Layouts

BarWidgetSwitcher {
    id: root
    property color contentColor: Appearance.colors.colOnLayer1
    property bool contentColorOverridden: false
    property bool borderless: Config.options.bar.borderless
    property bool compact: false
    property bool showDate: Config.options.time.showDate
    property var today: new Date()

    readonly property string clockStyle: Config.options.bar.clock.style ?? "default"
    readonly property bool showWeekday: Config.options.bar.clock.showWeekday ?? true
    readonly property bool showSeconds: Config.options.bar.clock.showSeconds ?? false
    readonly property bool animateChange: Config.options.bar.clock.animateChange ?? false
    readonly property string dateTimeString: showSeconds ? DateTime.timeWithSeconds : DateTime.time
    readonly property string dateText: showWeekday ? DateTime.longDate : DateTime.shortDate
    readonly property var timeParts: dateTimeString.split(/[: ]/)
    readonly property string ampm: timeParts.find(part => /^(am|pm)$/i.test(part)) ?? ""
    readonly property list<string> numericParts: timeParts.filter(part => !/^(am|pm)$/i.test(part)).map(p => p.padStart(2, "0"))
    readonly property string cleanTime: numericParts.join(":")
    readonly property bool hasAmPm: ampm !== ""

    readonly property string customColorKey: Config.options.bar.clock.color ?? ""
    readonly property bool hasCustomColor: customColorKey !== ""
    readonly property color accentColor: hasCustomColor ? Appearance.getColorFromName(customColorKey) : Appearance.colors.colPrimary
    readonly property color effectiveTextColor: hasCustomColor ? Appearance.getColorFromName(customColorKey) : root.contentColor
    readonly property color pillFgColor: {
        switch (root.customColorKey) {
        case "":
        case "primary": return Appearance.colors.colOnPrimary
        case "secondary": return Appearance.colors.colOnSecondary
        case "tertiary": return Appearance.colors.colOnTertiary
        case "primaryContainer": return Appearance.colors.colOnPrimaryContainer
        case "secondaryContainer": return Appearance.colors.colOnSecondaryContainer
        case "tertiaryContainer": return Appearance.colors.colOnTertiaryContainer
        default: return Appearance.colors.colOnLayer1
        }
    }

    readonly property string customFontFamily: Config.options.bar.clock.font.family ?? ""
    readonly property real customFontWeight: Config.options.bar.clock.font.weight ?? 450
    readonly property real customFontSize: Config.options.bar.clock.font.size ?? 15
    readonly property real customFontWidth: Config.options.bar.clock.font.width ?? 100
    readonly property real customFontRoundness: Config.options.bar.clock.font.roundness ?? 0
    readonly property bool hasCustomFont: customFontFamily !== ""

    readonly property string activeFontFamily: {
        if (hasCustomFont) return customFontFamily;
        if (clockStyle === "digital") return Appearance.font.family.expressive;
        if (clockStyle === "pixel") return "Google Sans Flex";
        return Appearance.font.family.main;
    }

    function makeVarAxes(weightVal) {
        return {
            "wght": weightVal,
            "wdth": root.customFontWidth,
            "ROND": root.customFontRoundness
        };
    }

    Connections {
        target: DateTime
        function onDateChanged() {
            root.today = new Date()
        }
    }

    component AnimatedClockText: Item {
        id: wrap
        property alias text: lbl.text
        property alias color: lbl.color
        property alias animateChange: lbl.animateChange
        property alias horizontalAlignment: lbl.horizontalAlignment
        property alias verticalAlignment: lbl.verticalAlignment
        property string fontFamily: Appearance.font.family.main
        property real fontSize: Appearance.font.pixelSize.small
        property real fontWeight: Font.Normal
        property real fontLetterSpacing: 0
        property var fontVariableAxes: ({})

        implicitWidth: lbl.implicitWidth
        implicitHeight: lbl.implicitHeight

        AnimatedStyledText {
            id: lbl
            x: 0
            y: 0
            width: wrap.width > 0 ? wrap.width : implicitWidth
            height: wrap.height > 0 ? wrap.height : implicitHeight
            animateChange: root.animateChange
            animationDistanceY: 5
            font.family: wrap.fontFamily
            font.pixelSize: wrap.fontSize
            font.weight: wrap.fontWeight
            font.letterSpacing: wrap.fontLetterSpacing
            font.features: { "tnum": 1 }
            font.variableAxes: wrap.fontVariableAxes
        }
    }

    colDefault: Component {
        ColumnLayout {
            anchors.centerIn: parent
            spacing: root.clockStyle === "pill" ? 4 : (root.hasAmPm ? 1 : 0)

            Column {
                visible: root.clockStyle === "default" || root.clockStyle === "digital" || root.clockStyle === "pixel"
                Layout.alignment: Qt.AlignHCenter
                spacing: -4

                Repeater {
                    model: root.timeParts
                    delegate: AnimatedClockText {
                        required property string modelData
                        required property int index
                        readonly property bool isAmPmPart: /^(am|pm)$/i.test(modelData)
                        readonly property bool isMinutePart: index === 1 && !isAmPmPart
                        Layout.alignment: Qt.AlignHCenter
                        horizontalAlignment: Text.AlignHCenter
                        fontFamily: root.activeFontFamily
                        fontLetterSpacing: root.clockStyle === "pixel" ? -0.4 : -0.9
                        fontWeight: root.clockStyle === "pixel" ? Math.max(700, root.customFontWeight)
                            : root.clockStyle === "digital" ? root.customFontWeight
                            : (root.hasCustomFont || root.customFontWeight !== 450 ? root.customFontWeight : Font.Normal)
                        fontVariableAxes: root.makeVarAxes(fontWeight)
                        fontSize: {
                            const base = root.clockStyle === "default" && root.customFontSize === 15
                                ? Appearance.font.pixelSize.large
                                : Math.max(Appearance.font.pixelSize.small, root.customFontSize + 2);
                            return isAmPmPart ? Math.max(10, base - 5) : base;
                        }
                        color: {
                            if (root.clockStyle === "pixel") {
                                if (isAmPmPart) return root.effectiveTextColor;
                                if (isMinutePart) return root.hasCustomColor ? root.effectiveTextColor : Appearance.colors.colTertiary;
                                return root.accentColor;
                            }
                            if (root.clockStyle === "digital" && !root.hasCustomColor) {
                                return Appearance.colors.colPrimary;
                            }
                            return root.effectiveTextColor;
                        }
                        text: modelData.padStart(2, "0")
                    }
                }
            }

            Rectangle {
                visible: root.clockStyle === "pill"
                Layout.alignment: Qt.AlignHCenter
                implicitWidth: Math.max(28, colPillCol.implicitWidth + 10)
                implicitHeight: colPillCol.implicitHeight + 8
                radius: Appearance.rounding.full
                color: root.accentColor

                Column {
                    id: colPillCol
                    anchors.centerIn: parent
                    spacing: -4

                    Repeater {
                        model: root.timeParts
                        delegate: AnimatedClockText {
                            required property string modelData
                            readonly property bool isAmPmPart: /^(am|pm)$/i.test(modelData)
                            anchors.horizontalCenter: parent.horizontalCenter
                            horizontalAlignment: Text.AlignHCenter
                            fontFamily: root.activeFontFamily
                            fontWeight: Math.max(Font.Medium, root.customFontWeight)
                            fontVariableAxes: root.makeVarAxes(fontWeight)
                            fontSize: isAmPmPart
                                ? Math.max(9, root.customFontSize - 5)
                                : Math.max(11, root.customFontSize - 1)
                            color: root.pillFgColor
                            text: modelData.padStart(2, "0")
                        }
                    }
                }
            }

            StyledText {
                visible: root.showDate
                Layout.alignment: Qt.AlignHCenter
                Layout.bottomMargin: 5
                font.family: root.activeFontFamily
                font.pixelSize: Appearance.font.pixelSize.smallest
                color: root.effectiveTextColor
                text: DateTime.shortDate
            }
        }
    }

    colMaterial: Component {
        ColumnLayout {
            spacing: 2
            Layout.alignment: Qt.AlignHCenter

            Column {
                Layout.alignment: Qt.AlignHCenter
                Layout.topMargin: 2
                spacing: -4

                Repeater {
                    model: root.timeParts
                    delegate: AnimatedClockText {
                        required property string modelData
                        required property int index
                        readonly property bool isAmPmPart: /^(am|pm)$/i.test(modelData)
                        readonly property bool isMinutePart: index === 1 && !isAmPmPart
                        Layout.alignment: Qt.AlignHCenter
                        horizontalAlignment: Text.AlignHCenter
                        fontFamily: root.activeFontFamily
                        fontLetterSpacing: -0.2
                        fontWeight: root.clockStyle === "pixel" ? Math.max(700, root.customFontWeight) : root.customFontWeight
                        fontVariableAxes: root.makeVarAxes(fontWeight)
                        fontSize: isAmPmPart
                            ? Appearance.font.pixelSize.smallest - 2
                            : Math.max(11, root.customFontSize - 1)
                        color: {
                            if (root.clockStyle === "pixel" && isMinutePart && !root.hasCustomColor) {
                                return Appearance.colors.colTertiary;
                            }
                            return root.accentColor;
                        }
                        text: modelData.padStart(2, "0")
                    }
                }
            }

            Rectangle {
                width: 25
                height: 25
                radius: Appearance.rounding.full
                color: root.accentColor
                Layout.alignment: Qt.AlignHCenter

                MaterialSymbol {
                    anchors.centerIn: parent
                    fill: 0
                    text: "calendar_clock"
                    iconSize: Appearance.font.pixelSize.normal
                    color: root.pillFgColor
                }
            }
        }
    }

    rowDefault: Component {
        RowLayout {
            spacing: root.clockStyle === "pill" ? 6 : 4

            StyledText {
                visible: root.showDate && !root.compact
                Layout.alignment: Qt.AlignVCenter
                font.family: root.activeFontFamily
                font.pixelSize: Math.max(10, root.customFontSize - (root.clockStyle === "digital" ? 2 : 0))
                font.weight: root.clockStyle === "digital" ? Font.Normal : root.customFontWeight
                opacity: root.clockStyle === "digital" ? 0.72 : 1.0
                color: root.clockStyle === "digital" && !root.hasCustomColor ? Appearance.colors.colPrimary : root.effectiveTextColor
                text: root.dateText
            }

            StyledText {
                visible: root.showDate && !root.compact && root.clockStyle !== "pill"
                Layout.alignment: Qt.AlignVCenter
                font.pixelSize: root.customFontSize
                opacity: root.clockStyle === "digital" ? 0.5 : 1.0
                color: root.clockStyle === "digital" && !root.hasCustomColor ? Appearance.colors.colPrimary : root.effectiveTextColor
                text: "•"
            }

            AnimatedClockText {
                visible: root.clockStyle === "default" || root.clockStyle === "digital"
                Layout.alignment: Qt.AlignVCenter
                fontFamily: root.activeFontFamily
                fontSize: root.customFontSize + (root.clockStyle === "digital" ? 1 : 0)
                fontWeight: (root.clockStyle === "digital" && root.customFontWeight === 450) ? Font.Medium : root.customFontWeight
                fontVariableAxes: root.makeVarAxes(fontWeight)
                fontLetterSpacing: root.clockStyle === "digital" ? 0.4 : -0.4
                color: (root.clockStyle === "digital" && !root.hasCustomColor) ? Appearance.colors.colPrimary : root.effectiveTextColor
                text: root.dateTimeString
            }

            RowLayout {
                visible: root.clockStyle === "pill"
                Layout.alignment: Qt.AlignVCenter
                spacing: 4

                Rectangle {
                    implicitWidth: defaultPillTime.implicitWidth + (root.compact ? 12 : 16)
                    implicitHeight: Math.max(24, defaultPillTime.implicitHeight + 6)
                    Layout.alignment: Qt.AlignVCenter
                    radius: Appearance.rounding.full
                    color: root.accentColor

                    AnimatedClockText {
                        id: defaultPillTime
                        anchors.centerIn: parent
                        horizontalAlignment: Text.AlignHCenter
                        verticalAlignment: Text.AlignVCenter
                        fontFamily: root.activeFontFamily
                        fontSize: Math.max(11, root.customFontSize - 1)
                        fontWeight: root.customFontWeight === 450 ? Font.Bold : root.customFontWeight
                        fontVariableAxes: root.makeVarAxes(fontWeight)
                        fontLetterSpacing: -0.4
                        color: root.pillFgColor
                        text: root.cleanTime
                    }
                }

                Rectangle {
                    visible: root.hasAmPm
                    implicitWidth: defaultPillAmPm.implicitWidth + 8
                    implicitHeight: Math.max(24, defaultPillAmPm.implicitHeight + 6)
                    radius: Appearance.rounding.full
                    color: Appearance.colors.colTertiaryContainer
                    Layout.alignment: Qt.AlignVCenter
                    Layout.leftMargin: -10
                    StyledText {
                        id: defaultPillAmPm
                        anchors.centerIn: parent
                        horizontalAlignment: Text.AlignHCenter
                        verticalAlignment: Text.AlignVCenter
                        font.family: root.activeFontFamily
                        font.pixelSize: Math.max(10, root.customFontSize - 3)
                        color: Appearance.colors.colOnTertiaryContainer
                        text: root.ampm
                    }
                }
            }

            Row {
                visible: root.clockStyle === "pixel"
                Layout.alignment: Qt.AlignVCenter
                spacing: 1

                AnimatedClockText {
                    anchors.verticalCenter: parent.verticalCenter
                    fontFamily: root.activeFontFamily
                    fontSize: root.customFontSize + 1
                    fontWeight: Math.max(700, root.customFontWeight)
                    fontVariableAxes: root.makeVarAxes(fontWeight)
                    fontLetterSpacing: -0.5
                    color: root.accentColor
                    text: root.numericParts[0] ?? "00"
                }

                StyledText {
                    anchors.verticalCenter: parent.verticalCenter
                    font.family: root.activeFontFamily
                    font.pixelSize: root.customFontSize + 1
                    font.weight: Math.max(700, root.customFontWeight)
                    color: root.effectiveTextColor
                    opacity: 0.5
                    text: ":"
                }

                AnimatedClockText {
                    anchors.verticalCenter: parent.verticalCenter
                    fontFamily: root.activeFontFamily
                    fontSize: root.customFontSize + 1
                    fontWeight: Math.max(700, root.customFontWeight)
                    fontVariableAxes: root.makeVarAxes(fontWeight)
                    fontLetterSpacing: -0.5
                    color: root.hasCustomColor ? root.effectiveTextColor : Appearance.colors.colTertiary
                    text: root.numericParts.slice(1).join(":")
                }

                StyledText {
                    visible: root.hasAmPm
                    anchors.verticalCenter: parent.verticalCenter
                    leftPadding: 3
                    font.family: root.activeFontFamily
                    font.pixelSize: Math.max(10, root.customFontSize - 3)
                    font.weight: Font.Bold
                    color: root.effectiveTextColor
                    opacity: 0.75
                    text: root.ampm
                }
            }
        }
    }

    rowMaterial: Component {
        RowLayout {
            spacing: 4

            StyledText {
                visible: root.showDate && !root.compact
                font.family: root.activeFontFamily
                font.pixelSize: Math.max(10, root.customFontSize - (root.clockStyle === "digital" ? 2 : 0))
                font.weight: root.clockStyle === "digital" ? Font.Normal : root.customFontWeight
                color: root.hasCustomColor ? root.effectiveTextColor : Appearance.colors.colOnLayer0
                opacity: root.clockStyle === "digital" ? 0.75 : 1.0
                text: root.dateText
                Layout.alignment: Qt.AlignVCenter
                Layout.preferredHeight: 24
                verticalAlignment: Text.AlignVCenter
                leftPadding: 5
                rightPadding: root.clockStyle !== "pill" ? 3 : 0
            }

            Rectangle {
                visible: root.clockStyle === "default" || root.clockStyle === "pill"
                implicitWidth: timeText.implicitWidth + (root.compact ? 12 : 16)
                implicitHeight: Math.max(24, timeText.implicitHeight + 6)
                Layout.alignment: Qt.AlignVCenter
                radius: Appearance.rounding.full
                color: root.accentColor

                AnimatedClockText {
                    id: timeText
                    anchors.centerIn: parent
                    horizontalAlignment: Text.AlignHCenter
                    verticalAlignment: Text.AlignVCenter
                    fontFamily: root.activeFontFamily
                    fontSize: root.clockStyle === "default" && root.customFontSize === 15
                        ? Appearance.font.pixelSize.smallie
                        : Math.max(11, root.customFontSize - 1)
                    fontWeight: root.customFontWeight === 450 ? Font.Bold : root.customFontWeight
                    fontVariableAxes: root.makeVarAxes(fontWeight)
                    fontLetterSpacing: -0.4
                    color: root.pillFgColor
                    text: root.cleanTime
                }
            }

            Rectangle {
                visible: (root.clockStyle === "default" || root.clockStyle === "pill") && root.hasAmPm
                z: 1
                implicitWidth: ampmText.implicitWidth + 8
                implicitHeight: Math.max(24, ampmText.implicitHeight + 6)
                radius: Appearance.rounding.full
                color: Appearance.colors.colTertiaryContainer
                Layout.alignment: Qt.AlignVCenter
                Layout.leftMargin: -10
                StyledText {
                    id: ampmText
                    anchors.centerIn: parent
                    horizontalAlignment: Text.AlignHCenter
                    verticalAlignment: Text.AlignVCenter
                    font.family: root.activeFontFamily
                    font.pixelSize: Appearance.font.pixelSize.smaller
                    color: Appearance.colors.colOnTertiaryContainer
                    text: root.ampm
                }
            }

            AnimatedClockText {
                visible: root.clockStyle === "digital"
                Layout.alignment: Qt.AlignVCenter
                fontFamily: root.activeFontFamily
                fontSize: root.customFontSize + 1
                fontWeight: root.customFontWeight === 450 ? Font.Medium : root.customFontWeight
                fontVariableAxes: root.makeVarAxes(fontWeight)
                fontLetterSpacing: 0.4
                color: root.accentColor
                text: root.dateTimeString
            }

            Row {
                visible: root.clockStyle === "pixel"
                Layout.alignment: Qt.AlignVCenter
                spacing: 1

                AnimatedClockText {
                    anchors.verticalCenter: parent.verticalCenter
                    fontFamily: root.activeFontFamily
                    fontSize: root.customFontSize + 1
                    fontWeight: Math.max(700, root.customFontWeight)
                    fontVariableAxes: root.makeVarAxes(fontWeight)
                    fontLetterSpacing: -0.5
                    color: root.accentColor
                    text: root.numericParts[0] ?? "00"
                }

                StyledText {
                    anchors.verticalCenter: parent.verticalCenter
                    font.family: root.activeFontFamily
                    font.pixelSize: root.customFontSize + 1
                    font.weight: Math.max(700, root.customFontWeight)
                    color: root.hasCustomColor ? root.effectiveTextColor : Appearance.colors.colOnLayer0
                    opacity: 0.5
                    text: ":"
                }

                AnimatedClockText {
                    anchors.verticalCenter: parent.verticalCenter
                    fontFamily: root.activeFontFamily
                    fontSize: root.customFontSize + 1
                    fontWeight: Math.max(700, root.customFontWeight)
                    fontVariableAxes: root.makeVarAxes(fontWeight)
                    fontLetterSpacing: -0.5
                    color: root.hasCustomColor ? root.effectiveTextColor : Appearance.colors.colTertiary
                    text: root.numericParts.slice(1).join(":")
                }

                StyledText {
                    visible: root.hasAmPm
                    anchors.verticalCenter: parent.verticalCenter
                    leftPadding: 3
                    font.family: root.activeFontFamily
                    font.pixelSize: Math.max(10, root.customFontSize - 3)
                    font.weight: Font.Bold
                    color: root.hasCustomColor ? root.effectiveTextColor : Appearance.colors.colOnLayer0
                    opacity: 0.75
                    text: root.ampm
                }
            }
        }
    }

    MouseArea {
        id: mouseArea
        anchors.fill: parent
        hoverEnabled: !Config.options.bar.tooltips.clickToShow
        ClockWidgetPopup {
            hoverTarget: mouseArea
            today: root.today
        }
    }
}