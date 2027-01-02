import QtQuick
import QtQuick.Layouts
import qs.services
import qs.modules.common
import qs.modules.common.utils
import qs.modules.common.widgets
import qs.modules.common.functions

Item {
    id: root
    Layout.fillWidth: true
    implicitHeight: groupedList.implicitHeight

    property string text: Translation.tr("Recognition languages")
    property string activeCategory: "popular"
    property bool _ready: false
    property bool _alive: true
    property bool _traySpoilerOpen: false
    property string _nudgedLangId: ""
    property int _nudgeSeq: 0

    readonly property bool autoDetect: ScreenshotAction.ocrAutoDetect
    readonly property bool useInterfaceLanguage: ScreenshotAction.ocrUseInterfaceLanguage
    readonly property bool isManualMode: !root.autoDetect && !root.useInterfaceLanguage
    readonly property var uiDefaultLanguages: ScreenshotAction.ocrLanguagesForUiLanguage(Translation.languageCode)
    readonly property string uiDefaultLabel: {
        const names = [];
        for (let i = 0; i < root.uiDefaultLanguages.length; i++) {
            const info = ScreenshotAction.ocrLanguageById(root.uiDefaultLanguages[i]);
            if (info) names.push(info.name);
        }
        return names.join(" + ");
    }
    readonly property var selectedIds: ScreenshotAction.ocrSelectedLanguages
    readonly property var analysis: {
        void ScreenshotAction.ocrModelsRevision;
        return ScreenshotAction.analyzeOcrSelection(root.autoDetect, root.selectedIds);
    }

    readonly property var categoryTabs: [
        { id: "popular", label: Translation.tr("Popular"), icon: "star" },
        { id: "all",     label: Translation.tr("All"),     icon: "apps" }
    ]

    readonly property var visibleLanguages: {
        const catalog = ScreenshotAction.ocrLanguageCatalog;
        if (root.activeCategory === "all") return catalog;
        return catalog.filter(entry => entry.popular);
    }

    readonly property string subtitleText: {
        if (root.autoDetect) {
            return Translation.tr("Automatic language detection");
        }
        if (root.useInterfaceLanguage) {
            return Translation.tr("Interface language (%1)").arg(root.uiDefaultLabel);
        }
        const names = [];
        for (let i = 0; i < root.selectedIds.length; i++) {
            const info = ScreenshotAction.ocrLanguageById(root.selectedIds[i]);
            if (info) names.push(info.name);
        }
        if (names.length <= 4) return names.join(" · ");
        return names.slice(0, 4).join(" · ") + " +" + (names.length - 4);
    }

    readonly property string engineStatusText: {
        if (root.autoDetect) return Translation.tr("Universal auto mode · local");
        let base = root.analysis.modelCount === 1
            ? Translation.tr("1 local model · fast")
            : Translation.tr("%1 local models · multi-script").arg(root.analysis.modelCount);
        if (root.analysis.needsDownload) {
            base += " · " + Translation.tr("auto-downloads pack on first use");
        }
        return base;
    }

    function isSelected(langId) {
        return root.selectedIds.indexOf(langId) !== -1;
    }

    function _notifyEnclosingSection() {
        let p = root.parent;
        while (p) {
            if (typeof p.notifySettingChanged === "function") {
                p.notifySettingChanged();
                return;
            }
            p = p.parent;
        }
    }

    function triggerNudge(langId) {
        root._nudgedLangId = langId;
        root._nudgeSeq++;
    }

    function setMode(nextAuto, nextUseUi) {
        const ocr = Config.options.regionSelector.ocr;
        const auto = Boolean(nextAuto);
        const useUi = Boolean(nextUseUi && !auto);
        ocr.autoDetect = auto;
        ocr.useInterfaceLanguage = useUi;
        if (auto) {
            ocr.language = "auto";
        } else if (useUi) {
            ocr.language = ScreenshotAction.serializeOcrSpec(false, root.uiDefaultLanguages);
        } else {
            ocr.language = ScreenshotAction.serializeOcrSpec(false, ocr.languages);
        }
        root._notifyEnclosingSection();
        syncTimer.restart();
    }

    function applyManualLanguages(nextLangs) {
        const sanitized = ScreenshotAction.sanitizeOcrLanguages(nextLangs);
        const ocr = Config.options.regionSelector.ocr;
        ocr.autoDetect = false;
        ocr.useInterfaceLanguage = false;
        ocr.languages = sanitized;
        ocr.language = ScreenshotAction.serializeOcrSpec(false, sanitized);
        root._notifyEnclosingSection();
        syncTimer.restart();
    }

    function toggleInterfaceDefault() {
        if (root.useInterfaceLanguage) {
            root.setMode(false, false);
        } else {
            root.setMode(false, true);
        }
    }

    function toggleLanguage(langId) {
        const current = ScreenshotAction.sanitizeOcrLanguages(Config.options.regionSelector.ocr.languages).slice();
        const idx = current.indexOf(langId);
        if (!root.isManualMode) {
            if (idx === -1) current.push(langId);
            root.applyManualLanguages(current);
            return;
        }
        if (idx !== -1) {
            if (current.length <= 1) {
                root.triggerNudge(langId);
                return;
            }
            current.splice(idx, 1);
        } else {
            current.push(langId);
        }
        root.applyManualLanguages(current);
    }

    function removeLanguage(langId) {
        if (!root.isManualMode) return;
        const current = root.selectedIds.slice();
        const idx = current.indexOf(langId);
        if (idx === -1) return;
        if (current.length <= 1) {
            root.triggerNudge(langId);
            return;
        }
        current.splice(idx, 1);
        root.applyManualLanguages(current);
    }

    function toggleAutoDetect() {
        if (root.autoDetect) {
            root.setMode(false, false);
        } else {
            root.setMode(true, false);
        }
    }

    function _updateCategoryCorners() {
        if (!root._alive) return;
        const count = categoryRepeater.count;
        if (count === 0) return;
        for (let i = 0; i < count; i++) {
            const cur = categoryRepeater.itemAt(i);
            if (!cur) continue;
            cur.leftmost = (i === 0);
            cur.rightmost = (i === count - 1);
        }
        for (let i = 1; i < count; i++) {
            const prev = categoryRepeater.itemAt(i - 1);
            const cur = categoryRepeater.itemAt(i);
            if (!prev || !cur) continue;
            if (Math.abs(cur.y - prev.y) > 2) {
                cur.leftmost = true;
                prev.rightmost = true;
            }
        }
    }

    function _safeUpdateCategoryCorners() {
        if (root && root._alive && typeof root._updateCategoryCorners === "function") {
            root._updateCategoryCorners();
        }
    }

    Component.onCompleted: {
        Qt.callLater(() => {
            if (root && root._alive) {
                root._ready = true;
                root._updateCategoryCorners();
            }
        });
    }
    Component.onDestruction: root._alive = false

    Timer {
        id: ocrRefreshTimer
        interval: 290
        running: true
        repeat: false
        onTriggered: ScreenshotAction.refreshInstalledOcrModels()
    }

    Timer {
        id: syncTimer
        interval: 450
        repeat: false
        onTriggered: ScreenshotAction.syncOcrIfRunning()
    }

    Timer {
        id: spoilerOpenTimer
        interval: 120
        repeat: false
        onTriggered: {
            if (root.visible && !root.autoDetect && trayHover.hovered) {
                root._traySpoilerOpen = true;
            }
        }
    }

    onVisibleChanged: {
        if (!root.visible) {
            spoilerOpenTimer.stop();
            root._traySpoilerOpen = false;
        } else {
            ScreenshotAction.refreshInstalledOcrModels();
        }
    }

    onAutoDetectChanged: {
        if (root.autoDetect) {
            spoilerOpenTimer.stop();
            root._traySpoilerOpen = false;
        }
    }

    onIsManualModeChanged: {
        if (root.isManualMode) {
            Qt.callLater(root._safeUpdateCategoryCorners);
        }
    }

    GroupedList {
        id: groupedList
        width: root.width
        itemVerticalPadding: 20

        // Card 1: Active pack header, morphing emblem, Auto toggle, assembled tray & status footer
        Item {
            id: headerCard
            implicitHeight: headerCardCol.implicitHeight

            Column {
                id: headerCardCol
                width: headerCard.width
                spacing: 0

                Item {
                    id: headerRow
                    width: headerCardCol.width
                    readonly property bool stackPills: width < 430
                    readonly property real iconWidth: headerIcon.implicitWidth + 10
                    implicitHeight: stackPills
                        ? (Math.max(headerIcon.implicitHeight, headerTextCol.implicitHeight) + 10 + modePillsRow.height)
                        : Math.max(headerIcon.implicitHeight, headerTextCol.implicitHeight, modePillsRow.height)

                    MaterialSymbol {
                        id: headerIcon
                        x: 0
                        y: headerRow.stackPills
                            ? Math.round((Math.max(headerIcon.implicitHeight, headerTextCol.implicitHeight) - height) / 2)
                            : Math.round((headerRow.height - height) / 2)
                        text: root.autoDetect ? "auto_awesome" : "document_scanner"
                        iconSize: Appearance.font.pixelSize.larger
                        color: Appearance.colors.colOnSecondaryContainer
                    }

                    Column {
                        id: headerTextCol
                        x: headerRow.iconWidth
                        y: headerRow.stackPills
                            ? Math.round((Math.max(headerIcon.implicitHeight, headerTextCol.implicitHeight) - height) / 2)
                            : Math.round((headerRow.height - height) / 2)
                        width: headerRow.stackPills
                            ? Math.max(0, headerRow.width - headerRow.iconWidth)
                            : Math.max(0, headerRow.width - headerRow.iconWidth - modePillsRow.width - 12)
                        spacing: 2

                        StyledText {
                            width: headerTextCol.width
                            text: root.text
                            font.pixelSize: Appearance.font.pixelSize.small
                            font.weight: Font.Medium
                            color: Appearance.colors.colOnSecondaryContainer
                            wrapMode: Text.Wrap
                        }

                        StyledText {
                            width: headerTextCol.width
                            text: root.subtitleText
                            font.pixelSize: Appearance.font.pixelSize.smaller
                            color: Appearance.colors.colSubtext
                            wrapMode: Text.Wrap
                        }
                    }

                    Row {
                        id: modePillsRow
                        x: headerRow.stackPills ? headerRow.iconWidth : Math.max(0, headerRow.width - width)
                        y: headerRow.stackPills
                            ? (Math.max(headerIcon.implicitHeight, headerTextCol.implicitHeight) + 10)
                            : Math.round((headerRow.height - height) / 2)
                        spacing: 6

                        Rectangle {
                            id: defaultPill
                            height: 34
                            width: defaultRow.implicitWidth + 22
                            radius: root.useInterfaceLanguage ? (height / 2) : Appearance.rounding.small
                            scale: defaultMouse.pressed ? 0.94 : 1.0
                            color: root.useInterfaceLanguage
                                ? (defaultMouse.containsMouse ? Appearance.colors.colPrimaryHover : Appearance.colors.colPrimary)
                                : (defaultMouse.containsMouse ? Appearance.colors.colSecondaryContainerHover : Appearance.colors.colSecondaryContainer)

                            Behavior on radius {
                                enabled: root._ready && root.visible
                                NumberAnimation {
                                    duration: Appearance.animation.elementMoveSmall.duration
                                    easing.type: Appearance.animation.elementMoveSmall.type
                                    easing.bezierCurve: Appearance.animation.elementMoveSmall.bezierCurve
                                }
                            }
                            Behavior on color {
                                enabled: root._ready && root.visible
                                ColorAnimation {
                                    duration: Appearance.animation.elementMoveFast.duration
                                    easing.type: Appearance.animation.elementMoveFast.type
                                    easing.bezierCurve: Appearance.animation.elementMoveFast.bezierCurve
                                }
                            }
                            Behavior on scale {
                                enabled: root._ready && root.visible
                                NumberAnimation {
                                    duration: Appearance.animation.clickBounce.duration
                                    easing.type: Appearance.animation.clickBounce.type
                                    easing.bezierCurve: Appearance.animation.clickBounce.bezierCurve
                                }
                            }

                            Row {
                                id: defaultRow
                                anchors.centerIn: parent
                                spacing: 6

                                MaterialSymbol {
                                    anchors.verticalCenter: parent.verticalCenter
                                    text: "translate"
                                    iconSize: 16
                                    color: root.useInterfaceLanguage
                                        ? Appearance.colors.colOnPrimary
                                        : Appearance.colors.colOnSecondaryContainer

                                    Behavior on color {
                                        enabled: root._ready && root.visible
                                        ColorAnimation {
                                            duration: Appearance.animation.elementMoveFast.duration
                                        }
                                    }
                                }

                                StyledText {
                                    anchors.verticalCenter: parent.verticalCenter
                                    text: Translation.tr("Default")
                                    font.pixelSize: Appearance.font.pixelSize.smaller
                                    font.weight: root.useInterfaceLanguage ? Font.DemiBold : Font.Medium
                                    color: root.useInterfaceLanguage
                                        ? Appearance.colors.colOnPrimary
                                        : Appearance.colors.colOnSecondaryContainer

                                    Behavior on color {
                                        enabled: root._ready && root.visible
                                        ColorAnimation {
                                            duration: Appearance.animation.elementMoveFast.duration
                                        }
                                    }
                                }
                            }

                            MouseArea {
                                id: defaultMouse
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: root.toggleInterfaceDefault()
                            }

                            StyledToolTip {
                                extraVisibleCondition: false
                                alternativeVisibleCondition: defaultMouse.containsMouse
                                text: Translation.tr("Uses the interface language for recognition (%1)").arg(root.uiDefaultLabel)
                            }
                        }

                        Rectangle {
                            id: autoPill
                            height: 34
                            width: autoRow.implicitWidth + 22
                            radius: root.autoDetect ? (height / 2) : Appearance.rounding.small
                            scale: autoMouse.pressed ? 0.94 : 1.0
                            color: root.autoDetect
                                ? (autoMouse.containsMouse ? Appearance.colors.colPrimaryHover : Appearance.colors.colPrimary)
                                : (autoMouse.containsMouse ? Appearance.colors.colSecondaryContainerHover : Appearance.colors.colSecondaryContainer)

                            Behavior on radius {
                                enabled: root._ready && root.visible
                                NumberAnimation {
                                    duration: Appearance.animation.elementMoveSmall.duration
                                    easing.type: Appearance.animation.elementMoveSmall.type
                                    easing.bezierCurve: Appearance.animation.elementMoveSmall.bezierCurve
                                }
                            }
                            Behavior on color {
                                enabled: root._ready && root.visible
                                ColorAnimation {
                                    duration: Appearance.animation.elementMoveFast.duration
                                    easing.type: Appearance.animation.elementMoveFast.type
                                    easing.bezierCurve: Appearance.animation.elementMoveFast.bezierCurve
                                }
                            }
                            Behavior on scale {
                                enabled: root._ready && root.visible
                                NumberAnimation {
                                    duration: Appearance.animation.clickBounce.duration
                                    easing.type: Appearance.animation.clickBounce.type
                                    easing.bezierCurve: Appearance.animation.clickBounce.bezierCurve
                                }
                            }

                            Row {
                                id: autoRow
                                anchors.centerIn: parent
                                spacing: 6

                                MaterialSymbol {
                                    anchors.verticalCenter: parent.verticalCenter
                                    text: "auto_awesome"
                                    iconSize: 16
                                    fill: root.autoDetect ? 1 : 0
                                    rotation: root.autoDetect ? 180 : 0
                                    color: root.autoDetect
                                        ? Appearance.colors.colOnPrimary
                                        : Appearance.colors.colOnSecondaryContainer

                                    Behavior on rotation {
                                        enabled: root._ready && root.visible
                                        NumberAnimation {
                                            duration: Appearance.animation.elementMoveSmall.duration
                                            easing.type: Appearance.animation.elementMoveSmall.type
                                            easing.bezierCurve: Appearance.animation.elementMoveSmall.bezierCurve
                                        }
                                    }
                                    Behavior on color {
                                        enabled: root._ready && root.visible
                                        ColorAnimation {
                                            duration: Appearance.animation.elementMoveFast.duration
                                        }
                                    }
                                }

                                StyledText {
                                    anchors.verticalCenter: parent.verticalCenter
                                    text: Translation.tr("Auto")
                                    font.pixelSize: Appearance.font.pixelSize.smaller
                                    font.weight: root.autoDetect ? Font.DemiBold : Font.Medium
                                    color: root.autoDetect
                                        ? Appearance.colors.colOnPrimary
                                        : Appearance.colors.colOnSecondaryContainer

                                    Behavior on color {
                                        enabled: root._ready && root.visible
                                        ColorAnimation {
                                            duration: Appearance.animation.elementMoveFast.duration
                                        }
                                    }
                                }
                            }

                            MouseArea {
                                id: autoMouse
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: root.toggleAutoDetect()
                            }

                            StyledToolTip {
                                extraVisibleCondition: false
                                alternativeVisibleCondition: autoMouse.containsMouse
                                text: Translation.tr("Automatically detect Cyrillic, European, Chinese & Japanese")
                            }
                        }
                    }
                }

                // Assembled language pack tray (drops from header seam on Auto exit)
                Item {
                    id: trayClip
                    width: headerCardCol.width
                    property real revealProgress: root.autoDetect ? 0.0 : 1.0
                    implicitHeight: trayInner.implicitHeight * revealProgress
                    clip: revealProgress < 1.0
                    visible: revealProgress > 0.001

                    Behavior on revealProgress {
                        enabled: root._ready && root.visible
                        NumberAnimation {
                            duration: root.autoDetect ? 210 : 300
                            easing.type: Easing.BezierSpline
                            easing.bezierCurve: root.autoDetect
                                ? Appearance.animationCurves.expressiveSmoothExit
                                : Appearance.animationCurves.expressiveDropExpand
                        }
                    }

                    Item {
                        id: trayInner
                        width: trayClip.width
                        implicitHeight: trayBox.implicitHeight + 10
                        y: -8 * (1 - trayClip.revealProgress)
                        opacity: trayClip.revealProgress

                        Rectangle {
                            id: trayBox
                            y: 10
                            width: parent.width
                            implicitHeight: Math.max(46, trayInnerCol.implicitHeight + 16)
                            radius: Appearance.rounding.normal - 2
                            color: Appearance.colors.colLayer2
                            border.width: 1
                            border.color: ColorUtils.transparentize(Appearance.colors.colOutlineVariant, 0.55)

                            HoverHandler {
                                id: trayHover
                                enabled: root.visible && !root.autoDetect
                                onHoveredChanged: {
                                    if (hovered) {
                                        spoilerOpenTimer.restart();
                                    } else {
                                        spoilerOpenTimer.stop();
                                        root._traySpoilerOpen = false;
                                    }
                                }
                            }

                            Column {
                                id: trayInnerCol
                                x: 8
                                y: 8
                                width: Math.max(0, trayBox.width - 16)
                                spacing: 0

                            Flow {
                                id: trayFlow
                                width: trayInnerCol.width
                                spacing: 6

                                move: Transition {
                                    enabled: root._ready && root.visible
                                    NumberAnimation {
                                        properties: "x,y"
                                        duration: 240
                                        easing.type: Easing.BezierSpline
                                        easing.bezierCurve: Appearance.animationCurves.expressiveFastSpatial
                                    }
                                }

                                Repeater {
                                    model: (!root.autoDetect || trayClip.visible) ? root.selectedIds : []
                                    delegate: Rectangle {
                                        id: trayChip
                                        required property string modelData
                                        readonly property var langInfo: ScreenshotAction.ocrLanguageById(modelData)
                                        readonly property bool locked: root.useInterfaceLanguage
                                        readonly property bool canRemove: root.isManualMode && root.selectedIds.length > 1

                                        height: 30
                                        width: chipRow.implicitWidth + 14
                                        radius: height / 2
                                        visible: langInfo !== null
                                        scale: (root.isManualMode && chipMouse.pressed) ? 0.93 : 1.0
                                        color: locked
                                            ? Appearance.colors.colLayer3
                                            : (chipMouse.containsMouse && canRemove
                                                ? Appearance.colors.colSecondaryContainerHover
                                                : Appearance.colors.colSecondaryContainer)
                                        border.width: locked ? 1 : 0
                                        border.color: ColorUtils.transparentize(Appearance.colors.colOutlineVariant, 0.4)

                                        Behavior on color {
                                            enabled: root._ready && root.visible
                                            ColorAnimation {
                                                duration: Appearance.animation.elementMoveFast.duration
                                            }
                                        }
                                        Behavior on scale {
                                            enabled: root._ready && root.visible
                                            NumberAnimation {
                                                duration: Appearance.animation.clickBounce.duration
                                                easing.type: Appearance.animation.clickBounce.type
                                                easing.bezierCurve: Appearance.animation.clickBounce.bezierCurve
                                            }
                                        }

                                        transform: Translate { id: chipNudge; x: 0 }
                                        SequentialAnimation {
                                            id: chipNudgeAnim
                                            NumberAnimation { target: chipNudge; property: "x"; to: -4; duration: 50 }
                                            NumberAnimation { target: chipNudge; property: "x"; to: 4; duration: 60 }
                                            NumberAnimation { target: chipNudge; property: "x"; to: -2; duration: 55 }
                                            NumberAnimation { target: chipNudge; property: "x"; to: 0; duration: 55 }
                                        }
                                        Connections {
                                            target: root
                                            function on_NudgeSeqChanged() {
                                                if (root._nudgedLangId === trayChip.modelData && root.visible) {
                                                    chipNudgeAnim.restart();
                                                }
                                            }
                                        }

                                        Row {
                                            id: chipRow
                                            anchors.centerIn: parent
                                            spacing: 6

                                            MaterialShape {
                                                anchors.verticalCenter: parent.verticalCenter
                                                implicitSize: 20
                                                width: 20
                                                height: 20
                                                shape: trayChip.langInfo ? trayChip.langInfo.shape : MaterialShape.Shape.Circle
                                                color: trayChip.locked
                                                    ? Appearance.colors.colOutline
                                                    : Appearance.colors.colPrimary

                                                StyledText {
                                                    anchors.centerIn: parent
                                                    text: trayChip.langInfo ? trayChip.langInfo.glyph : ""
                                                    font.pixelSize: 9
                                                    font.weight: Font.Bold
                                                    color: trayChip.locked
                                                        ? Appearance.colors.colLayer1
                                                        : Appearance.colors.colOnPrimary
                                                }
                                            }

                                            StyledText {
                                                anchors.verticalCenter: parent.verticalCenter
                                                text: trayChip.langInfo ? trayChip.langInfo.name : trayChip.modelData
                                                font.pixelSize: Appearance.font.pixelSize.smaller
                                                font.weight: Font.Medium
                                                color: trayChip.locked
                                                    ? Appearance.colors.colSubtext
                                                    : Appearance.colors.colOnSecondaryContainer
                                            }

                                            MaterialSymbol {
                                                anchors.verticalCenter: parent.verticalCenter
                                                visible: trayChip.locked
                                                text: "lock"
                                                iconSize: 13
                                                color: Appearance.colors.colSubtext
                                                opacity: 0.7
                                            }

                                            MaterialSymbol {
                                                anchors.verticalCenter: parent.verticalCenter
                                                visible: trayChip.canRemove
                                                text: "close"
                                                iconSize: 14
                                                color: Appearance.colors.colOnSecondaryContainer
                                                opacity: chipMouse.containsMouse ? 1.0 : 0.65
                                            }
                                        }

                                        MouseArea {
                                            id: chipMouse
                                            anchors.fill: parent
                                            enabled: root.isManualMode
                                            hoverEnabled: root.isManualMode
                                            cursorShape: root.isManualMode ? Qt.PointingHandCursor : Qt.ArrowCursor
                                            onClicked: root.removeLanguage(trayChip.modelData)
                                        }
                                    }
                                }
                            }

                            // Hover spoiler showing local engine status inside the tray
                            Item {
                                id: statusSpoilerClip
                                width: trayInnerCol.width
                                readonly property bool wantOpen: root._traySpoilerOpen && !root.autoDetect
                                property real revealProgress: wantOpen ? 1.0 : 0.0
                                implicitHeight: statusSpoilerInner.implicitHeight * revealProgress
                                clip: true
                                visible: revealProgress > 0.001

                                Behavior on revealProgress {
                                    enabled: root._ready && root.visible
                                    NumberAnimation {
                                        duration: statusSpoilerClip.wantOpen ? 240 : 170
                                        easing.type: Easing.BezierSpline
                                        easing.bezierCurve: statusSpoilerClip.wantOpen
                                            ? Appearance.animationCurves.expressiveDropExpand
                                            : Appearance.animationCurves.expressiveSmoothExit
                                    }
                                }

                                Item {
                                    id: statusSpoilerInner
                                    width: statusSpoilerClip.width
                                    implicitHeight: 12 + statusSpoilerContent.implicitHeight
                                    y: -4 * (1 - statusSpoilerClip.revealProgress)
                                    opacity: statusSpoilerClip.revealProgress

                                    Rectangle {
                                        y: 6
                                        width: parent.width
                                        height: 1
                                        color: ColorUtils.transparentize(Appearance.colors.colOutlineVariant, 0.55)
                                    }

                                    Item {
                                        id: statusSpoilerContent
                                        y: 12
                                        width: parent.width
                                        implicitHeight: Math.max(18, statusLabel.implicitHeight)

                                        MaterialSymbol {
                                            id: statusIcon
                                            x: 2
                                            y: Math.round((statusSpoilerContent.height - height) / 2)
                                            text: root.analysis.needsDownload
                                                ? "cloud_download"
                                                : (root.analysis.modelCount === 1 ? "bolt" : "layers")
                                            iconSize: 14
                                            color: Appearance.colors.colPrimary
                                        }

                                        StyledText {
                                            id: statusLabel
                                            x: statusIcon.x + statusIcon.implicitWidth + 6
                                            width: Math.max(0, statusSpoilerContent.width - x - 2)
                                            y: Math.round((statusSpoilerContent.height - height) / 2)
                                            text: root.engineStatusText
                                            font.pixelSize: Appearance.font.pixelSize.smallest + 1
                                            color: Appearance.colors.colSubtext
                                            wrapMode: Text.Wrap
                                        }
                                    }
                                }
                            }
                            }
                        }
                    }
                }
            }
        }

        // Card 2: Top-anchored M3 Expressive container transform (mode explanation <-> language builder)
        Item {
            id: adaptiveCard
            clip: true
            readonly property real targetHeight: root.isManualMode ? manualView.implicitHeight : infoView.implicitHeight
            property bool _growing: true
            onTargetHeightChanged: _growing = (targetHeight >= implicitHeight)
            implicitHeight: targetHeight

            Behavior on implicitHeight {
                enabled: root._ready && root.visible
                NumberAnimation {
                    duration: adaptiveCard._growing ? 340 : 240
                    easing.type: Easing.BezierSpline
                    easing.bezierCurve: adaptiveCard._growing
                        ? Appearance.animationCurves.expressiveDropExpand
                        : Appearance.animationCurves.expressiveSmoothExit
                }
            }

            // Explanation layer for Auto and Default modes
            Item {
                id: infoView
                width: adaptiveCard.width
                implicitHeight: Math.max(modeInfoIcon.implicitHeight, modeInfoText.implicitHeight)
                y: !root.isManualMode ? 0 : -6
                opacity: !root.isManualMode ? 1.0 : 0.0
                visible: opacity > 0.01
                enabled: !root.isManualMode

                Behavior on y {
                    enabled: root._ready && root.visible
                    NumberAnimation {
                        duration: !root.isManualMode ? 260 : 180
                        easing.type: Easing.BezierSpline
                        easing.bezierCurve: !root.isManualMode
                            ? Appearance.animationCurves.expressiveDropExpand
                            : Appearance.animationCurves.expressiveSmoothExit
                    }
                }
                Behavior on opacity {
                    enabled: root._ready && root.visible
                    NumberAnimation {
                        duration: !root.isManualMode ? 200 : 110
                        easing.type: !root.isManualMode ? Easing.BezierSpline : Easing.OutCubic
                        easing.bezierCurve: !root.isManualMode
                            ? Appearance.animationCurves.expressiveEffects
                            : []
                    }
                }

                MaterialSymbol {
                    id: modeInfoIcon
                    x: 2
                    y: Math.round((infoView.implicitHeight - height) / 2)
                    text: root.autoDetect ? "auto_awesome" : "info"
                    iconSize: 18
                    fill: root.autoDetect ? 1 : 0
                    color: root.autoDetect ? Appearance.colors.colTertiary : Appearance.colors.colSubtext
                }

                StyledText {
                    id: modeInfoText
                    x: modeInfoIcon.x + modeInfoIcon.implicitWidth + 10
                    width: Math.max(0, infoView.width - x - 2)
                    y: Math.round((infoView.implicitHeight - height) / 2)
                    text: root.autoDetect
                        ? Translation.tr("Automatic mode detects Cyrillic, European languages, Chinese, and Japanese directly from the image. Click Auto again to return to manual selection.")
                        : Translation.tr("Default mode uses only the interface language (%1). Click Default again to restore your manual language selection.").arg(root.uiDefaultLabel)
                    font.pixelSize: Appearance.font.pixelSize.smaller
                    color: Appearance.colors.colSubtext
                    wrapMode: Text.Wrap
                }
            }

            // Manual builder layer (drops from top seam, collapses upward cleanly)
            Column {
                id: manualView
                width: adaptiveCard.width
                spacing: 12
                y: root.isManualMode ? 0 : -10
                opacity: root.isManualMode ? 1.0 : 0.0
                visible: opacity > 0.01
                enabled: root.isManualMode

                Behavior on y {
                    enabled: root._ready && root.visible
                    NumberAnimation {
                        duration: root.isManualMode ? 300 : 200
                        easing.type: Easing.BezierSpline
                        easing.bezierCurve: root.isManualMode
                            ? Appearance.animationCurves.expressiveDropExpand
                            : Appearance.animationCurves.expressiveSmoothExit
                    }
                }
                Behavior on opacity {
                    enabled: root._ready && root.visible
                    NumberAnimation {
                        duration: root.isManualMode ? 220 : 120
                        easing.type: root.isManualMode ? Easing.BezierSpline : Easing.OutCubic
                        easing.bezierCurve: root.isManualMode
                            ? Appearance.animationCurves.expressiveEffects
                            : []
                    }
                }

                // Connected category tabs
                Flow {
                    id: categoryFlow
                    width: manualView.width
                    spacing: 2
                    onWidthChanged: Qt.callLater(root._safeUpdateCategoryCorners)

                    Repeater {
                        id: categoryRepeater
                        model: root.categoryTabs
                        delegate: SelectionGroupButton {
                            id: catBtn
                            required property var modelData
                            required property int index

                            leftmost: index === 0
                            rightmost: index === root.categoryTabs.length - 1
                            buttonIcon: modelData.icon
                            buttonText: modelData.label
                            toggled: root.activeCategory === modelData.id
                            onYChanged: Qt.callLater(root._safeUpdateCategoryCorners)
                            onClicked: root.activeCategory = modelData.id
                        }
                    }
                }

                // Expressive composable language tiles grid
                Item {
                    id: tilesContainer
                    width: manualView.width
                    implicitHeight: tilesFlow.implicitHeight
                    clip: false

                    Flow {
                        id: tilesFlow
                        width: tilesContainer.width
                        spacing: 8

                        Repeater {
                            model: (root.isManualMode || manualView.visible) ? root.visibleLanguages : []
                            delegate: Rectangle {
                                id: langTile
                                required property var modelData
                                readonly property bool selected: root.isManualMode && root.isSelected(modelData.id)
                                readonly property bool needsDownload: {
                                    void ScreenshotAction.ocrModelsRevision;
                                    return !ScreenshotAction.isOcrLanguageDownloaded(modelData);
                                }

                                height: 44
                                width: Math.max(114, tileRow.implicitWidth + 20)
                                radius: selected ? (height / 2) : Appearance.rounding.small
                                scale: tileMouse.pressed ? 0.94 : 1.0
                                color: selected
                                    ? (tileMouse.containsMouse ? Appearance.colors.colPrimaryHover : Appearance.colors.colPrimary)
                                    : (tileMouse.containsMouse ? Appearance.colors.colLayer2Hover : Appearance.colors.colLayer2)
                                border.width: selected ? 0 : 1
                                border.color: ColorUtils.transparentize(Appearance.colors.colOutlineVariant, 0.55)

                                Behavior on radius {
                                    enabled: root._ready && root.visible
                                    NumberAnimation {
                                        duration: Appearance.animation.elementMoveSmall.duration
                                        easing.type: Appearance.animation.elementMoveSmall.type
                                        easing.bezierCurve: Appearance.animation.elementMoveSmall.bezierCurve
                                    }
                                }
                                Behavior on color {
                                    enabled: root._ready && root.visible
                                    ColorAnimation {
                                        duration: Appearance.animation.elementMoveFast.duration
                                        easing.type: Appearance.animation.elementMoveFast.type
                                        easing.bezierCurve: Appearance.animation.elementMoveFast.bezierCurve
                                    }
                                }
                                Behavior on scale {
                                    enabled: root._ready && root.visible
                                    NumberAnimation {
                                        duration: Appearance.animation.clickBounce.duration
                                        easing.type: Appearance.animation.clickBounce.type
                                        easing.bezierCurve: Appearance.animation.clickBounce.bezierCurve
                                    }
                                }

                                transform: Translate { id: tileNudge; x: 0 }
                                SequentialAnimation {
                                    id: tileNudgeAnim
                                    NumberAnimation { target: tileNudge; property: "x"; to: -4; duration: 50 }
                                    NumberAnimation { target: tileNudge; property: "x"; to: 4; duration: 60 }
                                    NumberAnimation { target: tileNudge; property: "x"; to: -2; duration: 55 }
                                    NumberAnimation { target: tileNudge; property: "x"; to: 0; duration: 55 }
                                }
                                Connections {
                                    target: root
                                    function on_NudgeSeqChanged() {
                                        if (root._nudgedLangId === langTile.modelData.id && root.visible) {
                                            tileNudgeAnim.restart();
                                        }
                                    }
                                }

                                Row {
                                    id: tileRow
                                    anchors.centerIn: parent
                                    spacing: 8

                                    MaterialShape {
                                        anchors.verticalCenter: parent.verticalCenter
                                        implicitSize: 28
                                        width: 28
                                        height: 28
                                        shape: langTile.selected
                                            ? langTile.modelData.shape
                                            : MaterialShape.Shape.Circle
                                        color: langTile.selected
                                            ? Appearance.colors.colOnPrimary
                                            : Appearance.colors.colSecondaryContainer

                                        Behavior on color {
                                            enabled: root._ready && root.visible
                                            ColorAnimation {
                                                duration: Appearance.animation.elementMoveFast.duration
                                            }
                                        }

                                        StyledText {
                                            anchors.centerIn: parent
                                            text: langTile.modelData.glyph
                                            font.pixelSize: langTile.modelData.glyph.length > 1 ? 10 : 12
                                            font.weight: Font.Bold
                                            color: langTile.selected
                                                ? Appearance.colors.colPrimary
                                                : Appearance.colors.colOnSecondaryContainer

                                            Behavior on color {
                                                enabled: root._ready && root.visible
                                                ColorAnimation {
                                                    duration: Appearance.animation.elementMoveFast.duration
                                                }
                                            }
                                        }
                                    }

                                    StyledText {
                                        anchors.verticalCenter: parent.verticalCenter
                                        text: langTile.modelData.name
                                        font.pixelSize: Appearance.font.pixelSize.smallie
                                        font.weight: langTile.selected ? Font.Medium : Font.Normal
                                        color: langTile.selected
                                            ? Appearance.colors.colOnPrimary
                                            : Appearance.colors.colOnLayer2

                                        Behavior on color {
                                            enabled: root._ready && root.visible
                                            ColorAnimation {
                                                duration: Appearance.animation.elementMoveFast.duration
                                            }
                                        }
                                    }

                                    Item {
                                        anchors.verticalCenter: parent.verticalCenter
                                        width: Math.max(checkIcon.implicitWidth, unselectedHint.implicitWidth)
                                        height: 16

                                        MaterialSymbol {
                                            id: checkIcon
                                            anchors.centerIn: parent
                                            text: "check"
                                            iconSize: 16
                                            fill: 1
                                            color: Appearance.colors.colOnPrimary
                                            opacity: langTile.selected ? 1.0 : 0.0
                                            scale: langTile.selected ? 1.0 : 0.5

                                            Behavior on opacity {
                                                enabled: root._ready && root.visible
                                                NumberAnimation { duration: 150 }
                                            }
                                            Behavior on scale {
                                                enabled: root._ready && root.visible
                                                NumberAnimation {
                                                    duration: Appearance.animation.elementMoveSmall.duration
                                                    easing.type: Appearance.animation.elementMoveSmall.type
                                                    easing.bezierCurve: Appearance.animation.elementMoveSmall.bezierCurve
                                                }
                                            }
                                        }

                                        Item {
                                            id: unselectedHint
                                            anchors.centerIn: parent
                                            implicitWidth: langTile.needsDownload ? dlIcon.implicitWidth : codeLabel.implicitWidth
                                            implicitHeight: 16
                                            opacity: langTile.selected ? 0.0 : 0.72

                                            Behavior on opacity {
                                                enabled: root._ready && root.visible
                                                NumberAnimation { duration: 120 }
                                            }

                                            MaterialSymbol {
                                                id: dlIcon
                                                anchors.centerIn: parent
                                                visible: langTile.needsDownload
                                                text: "cloud_download"
                                                iconSize: 14
                                                color: Appearance.colors.colSubtext
                                            }

                                            StyledText {
                                                id: codeLabel
                                                anchors.centerIn: parent
                                                visible: !langTile.needsDownload
                                                text: langTile.modelData.code
                                                font.pixelSize: 10
                                                font.weight: Font.DemiBold
                                                color: Appearance.colors.colSubtext
                                            }
                                        }
                                    }
                                }

                                MouseArea {
                                    id: tileMouse
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: root.toggleLanguage(langTile.modelData.id)
                                }

                                StyledToolTip {
                                    extraVisibleCondition: false
                                    alternativeVisibleCondition: tileMouse.containsMouse
                                    text: langTile.needsDownload
                                        ? Translation.tr("Downloads lightweight pack automatically on first use")
                                        : Translation.tr("Ready offline · local model")
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}
