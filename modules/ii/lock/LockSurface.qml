import QtQuick
import QtQuick.Layouts
import Qt5Compat.GraphicalEffects
import Quickshell.Services.UPower
import Quickshell.Services.Mpris
import qs
import qs.services
import qs.modules.common
import qs.modules.common.widgets
import qs.modules.common.functions
import qs.modules.common.panels.lock
import qs.modules.ii.bar as Bar
import qs.modules.ii.onScreenKeyboard
import Quickshell
import Quickshell.Widgets
import Quickshell.Services.SystemTray

MouseArea {
    id: root
    required property LockContext context
    property bool active: false
    property bool showInputField: active || context.currentText.length > 0
    property bool lockOskOpen: false
    readonly property string currentLayoutCode: ((WM.compositor === "niri" ? NiriXkb.currentLayoutCode : HyprlandXkb.currentLayoutCode) || "").toUpperCase()
    readonly property bool requirePasswordToPower: Config.options.lock.security.requirePasswordToPower
    readonly property MprisPlayer activePlayer: {
        const preferred = Config.options.bar.media.preferredPlayer.trim().toLowerCase()
        if (preferred.length === 0) return MprisController.activePlayer
        const _ = MprisController.players.count
        for (const p of MprisController.players) {
            if ((p.identity ?? "").toLowerCase().includes(preferred) ||
                (p.desktopEntry ?? "").toLowerCase().includes(preferred))
                return p
        }
        return MprisController.activePlayer
    }

    property var    artUrl:      activePlayer?.trackArtUrl ?? ""
    readonly property color toolbarColor: Config.options.appearance.uiBackground === "oled" ? "#000000" : Appearance.m3colors.m3surfaceContainer

    // Force focus on entry
    function forceFieldFocus() {
        const win = root.QsWindow ? root.QsWindow.window : null;
        if (win && typeof win.requestActivate === "function")
            win.requestActivate();
        passwordBox.forceActiveFocus();
    }
    Connections {
        target: context
        function onShouldReFocus() {
            forceFieldFocus();
        }
    }
    Connections {
        target: root.QsWindow ? root.QsWindow.window : null
        ignoreUnknownSignals: true
        function onActiveChanged() {
            if (target && target.active) root.forceFieldFocus();
        }
    }
    hoverEnabled: true
    acceptedButtons: Qt.LeftButton
    onPressed: mouse => {
        if (SleepTransition.isDimmed && !SleepTransition.fadingOut) {
            SleepTransition.wakeNow();
        }
        if (root.lockOskOpen) {
            root.lockOskOpen = false;
        }
        forceFieldFocus();
    }
    Connections {
        target: GlobalStates
        function onScreenLockedChanged() {
            if (!GlobalStates.screenLocked) root.lockOskOpen = false;
        }
    }
    Connections {
        target: SleepTransition
        function onAboutToSleep() {
            root.lockOskOpen = false;
        }
    }
    onPositionChanged: mouse => {
        if (!passwordBox.activeFocus) {
            forceFieldFocus();
        }
    }

    // Toolbar appearing animation
    property bool revealed: false
    readonly property bool toolbarsVisible: root.revealed && !SleepTransition.sleepUiHidden
    property real toolbarScale: root.toolbarsVisible ? 1 : 0.93
    property real toolbarOpacity: root.toolbarsVisible ? 1 : 0
    Behavior on toolbarScale {
        NumberAnimation {
            duration: root.toolbarsVisible ? 320 : 200
            easing.type: Easing.BezierSpline
            easing.bezierCurve: root.toolbarsVisible
                ? Appearance.animationCurves.expressiveDefaultSpatial
                : Appearance.animationCurves.emphasizedAccel
        }
    }
    Behavior on toolbarOpacity {
        NumberAnimation {
            duration: root.toolbarsVisible ? 190 : 170
            easing.type: Easing.BezierSpline
            easing.bezierCurve: root.toolbarsVisible
                ? Appearance.animationCurves.emphasizedDecel
                : Appearance.animationCurves.emphasizedAccel
        }
    }

    // Init & pooled reuse lifecycle
    function prepareForShow() {
        root.lockOskOpen = false;
        root.ctrlHeld = false;
        root.revealed = false;
        root.forceFieldFocus();
        Qt.callLater(() => {
            if (root && GlobalStates.screenLocked) {
                root.revealed = true;
                root.forceFieldFocus();
            }
        });
    }

    function prepareForHide() {
        root.lockOskOpen = false;
        root.ctrlHeld = false;
        root.revealed = false;
    }

    Component.onCompleted: {
        if (GlobalStates.screenLocked && root.visible) {
            root.prepareForShow();
        }
    }

    // Key presses
    property bool ctrlHeld: false
    Keys.onPressed: event => {
        if (SleepTransition.isDimmed && !SleepTransition.fadingOut) {
            SleepTransition.wakeNow();
        }
        root.context.resetClearTimer();
        if (event.key === Qt.Key_Control) {
            root.ctrlHeld = true;
        }
        if (event.key === Qt.Key_Escape) { // Esc to clear
            root.context.currentText = "";
        }
        if (!passwordBox.activeFocus) {
            forceFieldFocus();
            if (!root.context.unlockInProgress) {
                if (event.key === Qt.Key_Backspace && passwordBox.text.length > 0) {
                    passwordBox.remove(passwordBox.text.length - 1, passwordBox.text.length);
                    event.accepted = true;
                } else if ((event.key === Qt.Key_Return || event.key === Qt.Key_Enter) && root.context.currentText.length > 0) {
                    root.context.tryUnlock(root.ctrlHeld);
                    event.accepted = true;
                } else if (event.text.length > 0 && event.text.charCodeAt(0) >= 32
                        && !(event.modifiers & (Qt.ControlModifier | Qt.AltModifier | Qt.MetaModifier))) {
                    passwordBox.insert(passwordBox.cursorPosition, event.text);
                    event.accepted = true;
                }
            }
        }
    }
    Keys.onReleased: event => {
        if (event.key === Qt.Key_Control) {
            root.ctrlHeld = false;
        }
        if (!passwordBox.activeFocus) {
            forceFieldFocus();
        }
    }

    // RippleButton {
    //     anchors {
    //         top: parent.top
    //         left: parent.left
    //         leftMargin: 10
    //         topMargin: 10
    //     }
    //     implicitHeight: 40
    //     colBackground: Appearance.colors.colLayer2
    //     onClicked: {
    //         context.unlocked(LockContext.ActionEnum.Unlock);
    //         GlobalStates.screenLocked = false;
    //     }
    //     contentItem: StyledText {
    //         text: "[[ DEBUG BYPASS ]]"
    //     }
    // }

    Loader {
        anchors.fill: parent
        z: -1
        active: WM.compositor === "niri"

        sourceComponent: Item {
            anchors.fill: parent

            Image {
                id: lockBgSource
                anchors.fill: parent
                source: Images.displayPathForWallpaper(Config.options.background.wallpaperPath, Config.options.background.thumbnailPath)
                fillMode: Image.PreserveAspectCrop
                asynchronous: true
                cache: true
                visible: false
            }
            FastBlur {
                anchors.fill: parent
                source: lockBgSource
                radius: 0 // fixme
            }
        }
    }

    // Clicking the centered wallpaper (a square around the screen center
    // matching its locked size) plays the heartbeat thump on the background.
    // Keeps the password field focused like any other lock-screen press.
    MouseArea {
        id: centeredWallpaperThumpArea
        z: 0
        width: Math.max(1, Config.options.background.centeredWallpaperSize)
        height: width
        anchors.centerIn: parent
        visible: Config.options.background.centeredWallpaper
        onClicked: {
            root.forceFieldFocus()
            GlobalStates.centeredWallpaperThumpRequested()
        }
        // Scroll cycles the centered wallpaper shape (up = next, down = previous),
        // same cooldown as the desktop so fast scrolling can't skip shapes.
        onWheel: (wheel) => {
            if (!Config.options.background.centeredWallpaperShapeCycle) return
            if (shapeCycleCooldown.running) return
            root.forceFieldFocus()
            GlobalStates.cycleCenteredWallpaperShape(wheel.angleDelta.y > 0 ? 1 : -1)
            shapeCycleCooldown.restart()
            wheel.accepted = true
        }
        Timer {
            id: shapeCycleCooldown
            interval: 400
        }
    }

    // Main toolbar: password box
    Toolbar {
        id: mainIsland
        z: 5
        colBackground: root.toolbarColor
        glass: true
        glassFullscreen: true
        anchors {
            horizontalCenter: parent.horizontalCenter
            bottom: parent.bottom
            bottomMargin: root.toolbarsVisible
                ? (root.lockOskOpen ? ((lockOskLoader.item?.implicitHeight ?? 300) + 28) : 20)
                : 8
        }
        Behavior on anchors.bottomMargin {
            NumberAnimation {
                duration: root.toolbarsVisible ? 320 : 200
                easing.type: Easing.BezierSpline
                easing.bezierCurve: root.toolbarsVisible
                    ? Appearance.animationCurves.expressiveDefaultSpatial
                    : Appearance.animationCurves.emphasizedAccel
            }
        }

        scale: root.toolbarScale
        opacity: root.toolbarOpacity

        // Fingerprint
        Loader {
            Layout.leftMargin: 10
            Layout.rightMargin: 6
            Layout.alignment: Qt.AlignVCenter
            active: root.context.fingerprintsConfigured
            visible: active

            sourceComponent: MaterialSymbol {
                id: fingerprintIcon
                fill: 1
                text: "fingerprint"
                iconSize: Appearance.font.pixelSize.hugeass
                color: Appearance.colors.colOnSurfaceVariant
            }
        }

        ToolbarTextField {
            id: passwordBox
            Layout.rightMargin: -Layout.leftMargin
            placeholderText: GlobalStates.screenUnlockFailed ? Translation.tr("Incorrect password") : Translation.tr("Enter password")

            // Style
            clip: true
            font.pixelSize: Appearance.font.pixelSize.small
            selectedTextColor: materialShapeChars ? "transparent" : Appearance.colors.colOnSecondaryContainer
            selectionColor: materialShapeChars ? "transparent" : Appearance.colors.colSecondaryContainer

            // Password
            autoOsk: false
            readOnly: root.context.unlockInProgress
            opacity: root.context.unlockInProgress ? 0.72 : 1.0
            Behavior on opacity {
                NumberAnimation { duration: 150 }
            }
            echoMode: TextInput.Password
            inputMethodHints: Qt.ImhSensitiveData

            MouseArea {
                anchors.fill: parent
                z: 10
                acceptedButtons: Qt.LeftButton
                onPressed: mouse => {
                    mouse.accepted = false;
                    if (TouchOsk.wasRecentTouch(700)) {
                        root.forceFieldFocus();
                        root.lockOskOpen = true;
                    }
                }
            }

            MultiPointTouchArea {
                anchors.fill: parent
                z: 20
                mouseEnabled: false
                onPressed: touchPoints => {
                    if (SleepTransition.isDimmed && !SleepTransition.fadingOut) {
                        SleepTransition.wakeNow();
                    }
                    root.forceFieldFocus();
                    root.lockOskOpen = true;
                }
            }

            Item {
                anchors.fill: parent
                z: 21
                TapHandler {
                    acceptedDevices: PointerDevice.Stylus
                    gesturePolicy: TapHandler.ReleaseWithinBounds
                    onPressedChanged: {
                        if (pressed) {
                            if (SleepTransition.isDimmed && !SleepTransition.fadingOut) {
                                SleepTransition.wakeNow();
                            }
                            root.forceFieldFocus();
                            root.lockOskOpen = true;
                        }
                    }
                }
            }

            // Synchronizing (across monitors) and unlocking
            onTextChanged: root.context.currentText = this.text
            onAccepted: {
                root.context.tryUnlock(ctrlHeld);
            }
            Connections {
                target: root.context
                function onCurrentTextChanged() {
                    if (passwordBox.text !== root.context.currentText) {
                        passwordBox.text = root.context.currentText;
                    }
                }
            }

            Keys.onPressed: event => {
                root.context.resetClearTimer();
            }
            
            layer.enabled: root.context.currentText.length > 0
            layer.effect: OpacityMask {
                maskSource: Rectangle {
                    width: passwordBox.width - 8
                    height: passwordBox.height
                    radius: height / 2
                }
            }

            // Shake when wrong password
            ErrorShakeAnimation {
                id: wrongPasswordShakeAnim
                target: passwordBox
            }
            Connections {
                target: GlobalStates
                function onScreenUnlockFailedChanged() {
                    if (GlobalStates.screenUnlockFailed) wrongPasswordShakeAnim.restart();
                }
            }

            // We're drawing dots manually
            property bool materialShapeChars: Config.options.lock.materialShapeChars
            color: ColorUtils.transparentize(Appearance.colors.colOnLayer1, materialShapeChars ? 1 : 0)
            Loader {
                active: passwordBox.materialShapeChars
                anchors {
                    fill: parent
                    leftMargin: passwordBox.padding
                    rightMargin: passwordBox.padding
                }
                sourceComponent: PasswordChars {
                    length: root.context.currentText.length
                    selectionStart: passwordBox.selectionStart
                    selectionEnd: passwordBox.selectionEnd
                    cursorPosition: passwordBox.cursorPosition
                }
            }
        }

        ToolbarButton {
            id: confirmButton
            implicitWidth: height
            toggled: true
            enabled: !root.context.unlockInProgress && root.context.currentText.length > 0
            colBackgroundToggled: Appearance.colors.colPrimary

            onClicked: root.context.tryUnlock()

            contentItem: MaterialSymbol {
                anchors.centerIn: parent
                horizontalAlignment: Text.AlignHCenter
                verticalAlignment: Text.AlignVCenter
                iconSize: 24
                text: {
                    if (root.context.targetAction === LockContext.ActionEnum.Unlock) {
                        return root.ctrlHeld ? "coffee" : "arrow_right_alt";
                    } else if (root.context.targetAction === LockContext.ActionEnum.Poweroff) {
                        return "power_settings_new";
                    } else if (root.context.targetAction === LockContext.ActionEnum.Reboot) {
                        return "restart_alt";
                    }
                }
                color: confirmButton.enabled ? Appearance.colors.colOnPrimary : Appearance.colors.colSubtext
            }
        }
    }

    // Left toolbar
    Toolbar {
        id: leftIsland
        z: 5
        colBackground: root.toolbarColor
        glass: true
        glassFullscreen: true
        visible: Config.options.lock.showToolbars
        anchors {
            right: mainIsland.left
            top: mainIsland.top
            bottom: mainIsland.bottom
            rightMargin: 10
        }
        scale: root.toolbarScale
        opacity: root.toolbarOpacity
        // User avatar & username
        RowLayout {
            Layout.leftMargin: 0
            Layout.rightMargin: 10
            Layout.alignment: Qt.AlignVCenter
            spacing: 8
            visible: !Config.options.lock.showMedia || MprisController.activePlayer === null

            UserAvatar {
                implicitWidth: 40
                implicitHeight: 40
                Layout.preferredWidth: 40
                Layout.preferredHeight: 40
                Layout.alignment: Qt.AlignVCenter
                iconSize: Appearance.font.pixelSize.huge
                iconColor: Appearance.colors.colOnPrimaryContainer
            }

            StyledText {
                Layout.alignment: Qt.AlignVCenter
                text: Config.options.profile.displayName === "" ? SystemInfo.username : Config.options.profile.displayName
                color: Appearance.colors.colOnSurfaceVariant
            }
        }

        // Media player info 
        Loader {
            Layout.leftMargin: 2
            Layout.rightMargin: 2
            Layout.alignment: Qt.AlignVCenter
            active: MprisController.activePlayer !== null
            visible: active && Config.options.lock.showMedia
            
            sourceComponent: Item {
                implicitWidth: mediaRow.implicitWidth
                implicitHeight: mediaRow.implicitHeight
                
                readonly property MprisPlayer activePlayer: MprisController.activePlayer
                readonly property string cleanedTitle: StringUtils.cleanMusicTitle(activePlayer?.trackTitle) || ""
                
                Timer {
                    running: Config.options.lock.showMedia
                        && !SleepTransition.isDimmed
                        && (activePlayer?.playbackState === MprisPlaybackState.Playing)
                        && ((activePlayer?.length ?? 0) > 0)
                    interval: Config.options.resources.updateInterval
                    repeat: true
                    onTriggered: if (activePlayer) activePlayer.positionChanged()
                }
                
                RowLayout {
                    id: mediaRow
                    spacing: 8
                    anchors.centerIn: parent
                    
                    ClippingRectangle {
                        id: artRect
                        implicitWidth: 40
                        implicitHeight: 40
                        radius: Appearance.rounding.full
                        color: Appearance.colors.colPrimaryContainer
                        Layout.alignment: Qt.AlignVCenter

                        StyledImage {
                            anchors.centerIn: parent
                            width: artRect.width
                            height: artRect.height
                            source: {
                                if (!root.artUrl || root.artUrl.length === 0) return ""
                                if (root.artUrl.startsWith("/")) return "file://" + root.artUrl
                                return root.artUrl
                            }
                            fillMode: Image.PreserveAspectCrop
                            cache: true
                            asynchronous: true
                            antialiasing: true
                            sourceSize.width: artRect.width * 2
                            sourceSize.height: artRect.height * 2
                            visible: root.artUrl !== ""
                        }

                        MaterialSymbol {
                            anchors.centerIn: parent
                            fill: 1
                            text: "music_note"
                            iconSize: Appearance.font.pixelSize.normal
                            color: Appearance.colors.colOnSecondaryContainer
                            visible: root.artUrl === ""
                        }
                    }
                    
                    Column {
                        Layout.alignment: Qt.AlignVCenter
                        spacing: -2
                        
                        StyledText {
                            horizontalAlignment: Text.AlignLeft
                            elide: Text.ElideRight
                            maximumLineCount: 1
                            width: Math.min(implicitWidth, root.width <= 1050 ? 115 : 180) 
                            color: Appearance.colors.colOnSurfaceVariant
                            text: {
                                var artist = activePlayer?.trackArtist || " ";
                                return artist.length > 25 ? artist.substring(0, 25) + "..." : artist;
                            }
                            font.pixelSize: Appearance.font.pixelSize.smaller
                        }
                        
                        StyledText {
                            horizontalAlignment: Text.AlignLeft
                            elide: Text.ElideRight
                            maximumLineCount: 1
                            width: Math.min(implicitWidth, root.width <= 1050 ? 115 : 180) 
                            color: Appearance.colors.colOnSurfaceVariant
                            text: {
                                var title = cleanedTitle;
                                return title.length > 30 ? title.substring(0, 30) + "..." : title;
                            }
                            font.weight: Font.Medium
                            font.pixelSize: Appearance.font.pixelSize.small
                        }
                    }
                    
                    ClippedFilledCircularProgress {
                        id: mediaCircProg
                        Layout.alignment: Qt.AlignVCenter
                        lineWidth: Appearance.rounding.unsharpen
                        value: (activePlayer && activePlayer.length > 0) ? (activePlayer.position / activePlayer.length) : 0
                        implicitSize: 24
                        colPrimary: Appearance.colors.colOnSurfaceVariant
                        enableAnimation: false
                        
                        Item {
                            anchors.centerIn: parent
                            width: mediaCircProg.implicitSize
                            height: mediaCircProg.implicitSize
                            
                            MaterialSymbol {
                                anchors.centerIn: parent
                                fill: 1
                                text: "music_note"
                                iconSize: Appearance.font.pixelSize.normal
                                color: Appearance.colors.colOnSurfaceVariant
                            }
                        }
                    }
                }
            }
        }

        // Keyboard layout (Fcitx)
        Loader {
            Layout.rightMargin: active ? 10 : 0
            Layout.alignment: Qt.AlignVCenter
            active: SystemTray.items.values.some(i => i.id === "Fcitx")
            visible: active
            sourceComponent: Bar.SysTray {
                showSeparator: false
                showOverflowMenu: false
                pinnedItems: SystemTray.items.values.filter(i => i.id == "Fcitx")
            }
        }
    }

    // Right toolbar
    Toolbar {
        id: rightIsland
        z: 5
        colBackground: root.toolbarColor
        glass: true
        glassFullscreen: true
        visible: Config.options.lock.showToolbars
        anchors {
            left: mainIsland.right
            top: mainIsland.top
            bottom: mainIsland.bottom
            leftMargin: 10
        }

        scale: root.toolbarScale
        opacity: root.toolbarOpacity

        ToolbarButton {
            id: layoutButton
            visible: WM.compositor === "niri" || HyprlandXkb.layoutCodes.length > 1
            implicitWidth: Math.max(height, layoutLabel.implicitWidth + 14)
            colBackground: "transparent"
            colBackgroundHover: Appearance.colors.colLayer1Hover
            colRipple: Appearance.colors.colLayer1Active

            onClicked: {
                if (WM.compositor === "niri") NiriXkb.switchNextLayout();
                else HyprlandXkb.switchNextLayout();
                root.forceFieldFocus();
            }

            contentItem: AnimatedStyledText {
                id: layoutLabel
                anchors.centerIn: parent
                horizontalAlignment: Text.AlignHCenter
                verticalAlignment: Text.AlignVCenter
                text: root.currentLayoutCode
                font.pixelSize: Appearance.font.pixelSize.small
                font.weight: Font.DemiBold
                color: Appearance.colors.colOnSurfaceVariant
                animateChange: true
            }
        }

        IconAndTextPair {
            visible: Battery.available
            icon: Battery.isCharging ? "bolt" : "battery_android_full"
            text: Math.round(Battery.percentage * 100)
            color: (Battery.isLow && !Battery.isCharging) ? Appearance.colors.colError : Appearance.colors.colOnSurfaceVariant
        }

        IconToolbarButton {
            id: sleepButton
            enabled: !SleepTransition.fadingOut
            onClicked: Session.suspend()
            text: "dark_mode"
        }

        PasswordGuardedIconToolbarButton {
            id: powerButton
            text: "power_settings_new"
            targetAction: LockContext.ActionEnum.Poweroff
        }

        PasswordGuardedIconToolbarButton {
            id: rebootButton
            text: "restart_alt"
            targetAction: LockContext.ActionEnum.Reboot
        }
    }

    component PasswordGuardedIconToolbarButton: IconToolbarButton {
        id: guardedBtn
        required property var targetAction

        toggled: root.context.targetAction === guardedBtn.targetAction

        onClicked: {
            if (!root.requirePasswordToPower) {
                root.context.unlocked(guardedBtn.targetAction);
                return;
            }
            if (root.context.targetAction === guardedBtn.targetAction) {
                root.context.resetTargetAction();
            } else {
                root.context.targetAction = guardedBtn.targetAction;
                root.context.shouldReFocus();
            }
        }
    }

    component IconAndTextPair: Row {
        id: pair
        required property string icon
        required property string text
        property color color: Appearance.colors.colOnSurfaceVariant

        spacing: 4
        Layout.fillHeight: true
        Layout.leftMargin: 10
        Layout.rightMargin: 10
        

        MaterialSymbol {
            anchors.verticalCenter: parent.verticalCenter
            fill: 1
            text: pair.icon
            iconSize: Appearance.font.pixelSize.huge
            animateChange: true
            color: pair.color
        }
        StyledText {
            anchors.verticalCenter: parent.verticalCenter
            text: pair.text
            color: pair.color
        }
    }

    // Embedded touch OSK (direct input into passwordBox, no ydotool needed)
    Loader {
        id: lockOskLoader
        z: 20
        anchors.horizontalCenter: parent.horizontalCenter
        anchors.bottom: parent.bottom
        anchors.bottomMargin: 12
        active: root.lockOskOpen && GlobalStates.screenLocked && root.toolbarsVisible

        sourceComponent: Rectangle {
            id: lockOskCard
            readonly property bool isPortrait: root.height > root.width
            readonly property real cardMaxWidth: isPortrait
                ? Math.max(360, root.width - 16)
                : Math.min(root.width - 32, 1280)
            readonly property real padding: 10
            readonly property real controlStripWidth: 50

            width: Math.min(root.width - 8, lockOskCard.cardMaxWidth)
            implicitWidth: width
            implicitHeight: lockOskCol.implicitHeight + padding * 2
            height: implicitHeight
            radius: Appearance.rounding.windowRounding
            color: root.toolbarColor
            border.width: 1
            border.color: ColorUtils.transparentize(Appearance.colors.colLayer0Border, 0.4)

            WindowGlass {
                anchors.fill: parent
                fullscreenSurface: true
                glassEnabled: (parent?.color.a ?? 0) > 0
                cardRadius: parent?.radius ?? 0
                tint: parent?.color ?? "transparent"
            }

            StyledRectangularShadow {
                target: lockOskCard
            }

            // Swallow taps inside the OSK card so root MouseArea doesn't dismiss it
            MouseArea {
                anchors.fill: parent
                acceptedButtons: Qt.LeftButton
                z: -1
            }

            property real slideOffset: 24
            opacity: 0
            transform: Translate { y: lockOskCard.slideOffset }
            Component.onCompleted: lockOskEnterAnim.restart()

            ParallelAnimation {
                id: lockOskEnterAnim
                NumberAnimation {
                    target: lockOskCard
                    property: "slideOffset"
                    from: 24
                    to: 0
                    duration: 200
                    easing.type: Easing.BezierSpline
                    easing.bezierCurve: Appearance.animationCurves.emphasizedDecel
                }
                NumberAnimation {
                    target: lockOskCard
                    property: "opacity"
                    from: 0
                    to: 1
                    duration: 150
                    easing.type: Easing.OutCubic
                }
            }

            ColumnLayout {
                id: lockOskCol
                anchors.fill: parent
                anchors.margins: lockOskCard.padding
                spacing: 4

                // Swipe-down drag handle
                Item {
                    Layout.fillWidth: true
                    implicitHeight: 40

                    Rectangle {
                        anchors.centerIn: parent
                        anchors.verticalCenterOffset: -3
                        width: 64
                        height: 5
                        radius: 3
                        color: Appearance.colors.colOnSurfaceVariant
                        opacity: lockDragArea.dragging ? 0.85 : 0.45
                        Behavior on opacity {
                            NumberAnimation { duration: 120 }
                        }
                    }

                    NumberAnimation {
                        id: lockSlideBackAnim
                        target: lockOskCard
                        property: "slideOffset"
                        to: 0
                        duration: 160
                        easing.type: Easing.OutCubic
                    }

                    MouseArea {
                        id: lockDragArea
                        anchors {
                            left: parent.left
                            right: parent.right
                            top: parent.top
                            bottom: parent.bottom
                            leftMargin: -lockOskCard.padding
                            rightMargin: -lockOskCard.padding
                            topMargin: -(lockOskCard.padding + 12)
                            bottomMargin: -4
                        }
                        property real startWinY: 0
                        property bool dragging: false
                        onPressed: mouse => {
                            startWinY = lockDragArea.mapToItem(root, mouse.x, mouse.y).y;
                            dragging = true;
                            lockSlideBackAnim.stop();
                        }
                        onPositionChanged: mouse => {
                            if (!dragging) return;
                            const dy = lockDragArea.mapToItem(root, mouse.x, mouse.y).y - startWinY;
                            lockOskCard.slideOffset = Math.max(0, dy);
                        }
                        onReleased: mouse => {
                            if (!dragging) return;
                            dragging = false;
                            const dy = lockDragArea.mapToItem(root, mouse.x, mouse.y).y - startWinY;
                            if (dy >= 34) {
                                root.lockOskOpen = false;
                            } else {
                                lockSlideBackAnim.restart();
                            }
                        }
                        onCanceled: {
                            dragging = false;
                            lockSlideBackAnim.restart();
                        }
                    }
                }

                RowLayout {
                    id: lockOskRow
                    Layout.fillWidth: true
                    spacing: 8

                VerticalButtonGroup {
                    Layout.alignment: Qt.AlignVCenter
                    GroupButton {
                        visible: WM.compositor === "niri" || HyprlandXkb.layoutCodes.length > 1
                        baseWidth: 46
                        baseHeight: 46
                        clickedWidth: baseWidth
                        clickedHeight: baseHeight + 6
                        buttonRadius: Appearance.rounding.normal
                        onClicked: {
                            if (WM.compositor === "niri") NiriXkb.switchNextLayout();
                            else HyprlandXkb.switchNextLayout();
                            root.forceFieldFocus();
                        }
                        contentItem: AnimatedStyledText {
                            horizontalAlignment: Text.AlignHCenter
                            verticalAlignment: Text.AlignVCenter
                            text: root.currentLayoutCode
                            font.pixelSize: Appearance.font.pixelSize.small
                            font.weight: Font.DemiBold
                            color: Appearance.colors.colOnLayer0
                            animateChange: true
                        }
                    }
                    GroupButton {
                        baseWidth: 46
                        baseHeight: 46
                        clickedWidth: baseWidth
                        clickedHeight: baseHeight + 6
                        buttonRadius: Appearance.rounding.normal
                        onClicked: root.lockOskOpen = false
                        contentItem: MaterialSymbol {
                            horizontalAlignment: Text.AlignHCenter
                            verticalAlignment: Text.AlignVCenter
                            text: "keyboard_hide"
                            iconSize: Appearance.font.pixelSize.larger
                        }
                    }
                }

                Rectangle {
                    Layout.topMargin: 10
                    Layout.bottomMargin: 10
                    Layout.fillHeight: true
                    implicitWidth: 1
                    color: Appearance.colors.colOutlineVariant
                }

                OskContent {
                    id: lockOskContent
                    Layout.fillWidth: true
                    directInputMode: true
                    showFnRow: false
                    portrait: lockOskCard.isPortrait
                    availableWidth: Math.max(280, lockOskCard.cardMaxWidth - lockOskCard.controlStripWidth - lockOskCard.padding * 2 - 20)

                    onDirectText: txt => {
                        if (!root.context.unlockInProgress) {
                            root.context.resetClearTimer();
                            passwordBox.insert(passwordBox.cursorPosition, txt);
                        }
                    }
                    onDirectBackspace: {
                        if (!root.context.unlockInProgress && passwordBox.cursorPosition > 0) {
                            root.context.resetClearTimer();
                            passwordBox.remove(passwordBox.cursorPosition - 1, passwordBox.cursorPosition);
                        }
                    }
                    onDirectEnter: {
                        if (!root.context.unlockInProgress && root.context.currentText.length > 0) {
                            root.context.tryUnlock(root.ctrlHeld);
                        }
                    }
                    onDirectEscape: {
                        root.lockOskOpen = false;
                    }
                    onDirectArrow: delta => {
                        passwordBox.cursorPosition = Math.max(0, Math.min(passwordBox.text.length, passwordBox.cursorPosition + delta));
                    }
                }
                }
            }
        }
    }

    Rectangle {
        id: oledSleepCurtain
        anchors.fill: parent
        z: 999
        color: "#000000"
        opacity: SleepTransition.curtainOpacity
        visible: opacity > 0
    }
}
