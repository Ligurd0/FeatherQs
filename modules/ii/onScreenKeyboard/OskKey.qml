import qs.services
import qs.modules.common
import qs.modules.common.widgets
import qs.modules.common.functions
import QtQuick
import QtQuick.Layouts

RippleButton {
    id: root
    property var keyData
    property string key: keyData.label ?? ""
    property string type: keyData.keytype ?? "normal"
    property var keycode: keyData.keycode
    property string shape: keyData.shape ?? "normal"
    property bool directInputMode: false
    property int directShiftMode: 0
    property bool keyHeld: false

    property bool isShift: Ydotool.shiftKeys.includes(keycode)
    property bool isBackspace: key.toLowerCase() === "backspace"
    property bool isEnter: key.toLowerCase() === "enter" || key.toLowerCase() === "return"
    property bool isEscape: key.toLowerCase() === "esc"
    property bool isSpace: shape === "space" || key.toLowerCase() === "space"
    property bool isArrowLeft: keycode === 105
    property bool isArrowRight: keycode === 106
    property bool isDelete: keycode === 111
    property bool isRepeatable: isBackspace || isDelete || isArrowLeft || isArrowRight
    property bool isIconKey: isBackspace || isEnter || isArrowLeft || isArrowRight

    signal directText(string text)
    signal directBackspace()
    signal directEnter()
    signal directEscape()
    signal directArrow(int delta)
    signal directShiftToggle(int mode)

    property real baseWidth: 56
    property real baseHeight: 54
    property var widthMultiplier: ({
        "normal": 1,
        "fn": 1,
        "tab": 1.6,
        "caps": 1.9,
        "shift": 2.3,
        "control": 1.3,
        "space": 5.5,
        "expand": 1.8
    })
    property var heightMultiplier: ({
        "normal": 1,
        "fn": 0.68,
        "tab": 1,
        "caps": 1,
        "shift": 1,
        "control": 1,
        "space": 1,
        "expand": 1
    })

    readonly property int effectiveShiftMode: root.directInputMode ? root.directShiftMode : Ydotool.shiftMode
    readonly property string displayedChar: {
        if (root.effectiveShiftMode === 2) return root.keyData.labelCaps || root.keyData.labelShift || root.keyData.label;
        if (root.effectiveShiftMode === 1) return root.keyData.labelShift || root.keyData.label;
        return root.keyData.label;
    }

    toggled: isShift ? (root.effectiveShiftMode > 0) : false

    enabled: shape !== "empty" && (!root.directInputMode || !(root.type === "modkey" && !root.isShift) && root.key.toLowerCase() !== "tab" && !root.isDelete)
    colBackground: shape === "empty" ? ColorUtils.transparentize(Appearance.colors.colLayer1) : Appearance.colors.colLayer1
    buttonRadius: Appearance.rounding.small
    implicitWidth: (baseWidth * (widthMultiplier[shape] ?? 1)) || baseWidth
    implicitHeight: (baseHeight * (heightMultiplier[shape] ?? 1)) || baseHeight
    Layout.fillWidth: shape === "space" || shape === "expand"
    rippleDuration: 280

    Connections {
        target: Ydotool
        enabled: isShift && !root.directInputMode
        function onShiftModeChanged() {
            if (Ydotool.shiftMode === 0) {
                capsLockTimer.hasStarted = false;
            }
        }
    }

    onDirectShiftModeChanged: {
        if (root.directInputMode && isShift && root.directShiftMode === 0) {
            capsLockTimer.hasStarted = false;
        }
    }

    Timer {
        id: capsLockTimer
        property bool hasStarted: false
        property bool canCaps: false
        interval: 300
        function startWaiting() {
            hasStarted = true;
            canCaps = true;
            start();
        }
        onTriggered: {
            canCaps = false;
        }
    }

    Timer {
        id: repeatTimer
        interval: 420
        repeat: true
        running: false
        onTriggered: {
            interval = 55;
            if (root.directInputMode) {
                if (root.isBackspace) root.directBackspace();
                else if (root.isArrowLeft) root.directArrow(-1);
                else if (root.isArrowRight) root.directArrow(1);
            } else if (root.keyHeld) {
                Ydotool.release(root.keycode);
                Ydotool.press(root.keycode);
            }
        }
    }

    function startRepeat() {
        repeatTimer.interval = 420;
        repeatTimer.restart();
    }

    function stopRepeat() {
        repeatTimer.stop();
    }

    downAction: () => {
        if (root.directInputMode) {
            if (root.isShift) {
                if (root.directShiftMode === 0) {
                    root.directShiftToggle(1);
                    capsLockTimer.startWaiting();
                } else if (root.directShiftMode === 1) {
                    if (capsLockTimer.canCaps) {
                        capsLockTimer.stop();
                        root.directShiftToggle(2);
                    } else {
                        capsLockTimer.stop();
                        root.directShiftToggle(0);
                    }
                } else {
                    capsLockTimer.stop();
                    root.directShiftToggle(0);
                }
            } else if (root.isBackspace) {
                root.directBackspace();
                root.startRepeat();
            } else if (root.isEnter) {
                root.directEnter();
            } else if (root.isEscape) {
                root.directEscape();
            } else if (root.isSpace) {
                root.directText(" ");
            } else if (root.isArrowLeft) {
                root.directArrow(-1);
                root.startRepeat();
            } else if (root.isArrowRight) {
                root.directArrow(1);
                root.startRepeat();
            } else if (root.type === "normal" && root.displayedChar.length > 0) {
                root.directText(root.displayedChar);
                if (root.directShiftMode === 1) {
                    root.directShiftToggle(0);
                }
            }
            return;
        }

        root.keyHeld = true;
        Ydotool.press(root.keycode);
        if (isShift && Ydotool.shiftMode === 0) Ydotool.shiftMode = 1;
        if (root.isRepeatable) root.startRepeat();
    }

    releaseAction: () => {
        root.stopRepeat();
        if (root.directInputMode) {
            return;
        }
        if (!root.keyHeld) return;
        root.keyHeld = false;

        if (root.type === "normal") {
            Ydotool.release(root.keycode);
            if (Ydotool.shiftMode === 1) {
                Ydotool.releaseShiftKeys();
            }
        } else if (isShift) {
            if (Ydotool.shiftMode === 1) {
                if (!capsLockTimer.hasStarted) {
                    capsLockTimer.startWaiting();
                } else {
                    if (capsLockTimer.canCaps) {
                        Ydotool.shiftMode = 2;
                    } else {
                        Ydotool.releaseShiftKeys();
                    }
                }
            } else if (Ydotool.shiftMode === 2) {
                Ydotool.releaseShiftKeys();
            }
        } else if (root.type === "modkey") {
            root.toggled = !root.toggled;
            if (!root.toggled) {
                Ydotool.release(root.keycode);
            }
        }
    }

    cancelAction: () => {
        root.stopRepeat();
        if (root.directInputMode) return;
        if (!root.keyHeld) return;
        root.keyHeld = false;
        if (isShift) {
            if (Ydotool.shiftMode === 1) Ydotool.releaseShiftKeys();
        } else if (root.type === "normal") {
            Ydotool.release(root.keycode);
        }
    }

    contentItem: StyledText {
        id: keyText
        anchors.fill: parent
        font.family: root.isIconKey ? Appearance.font.family.iconMaterial : Appearance.font.family.main
        font.pixelSize: root.shape === "fn"
            ? Math.max(11, Math.round(root.baseHeight * 0.24))
            : root.isIconKey
                ? Math.max(20, Math.round(root.baseHeight * 0.44))
                : (root.key.length > 2 && !root.isSpace)
                    ? Math.max(12, Math.round(root.baseHeight * 0.27))
                    : Math.max(16, Math.round(root.baseHeight * 0.36))
        horizontalAlignment: Text.AlignHCenter
        verticalAlignment: Text.AlignVCenter
        color: root.toggled ? Appearance.m3colors.m3onPrimary : Appearance.colors.colOnLayer1
        text: root.isBackspace ? "backspace"
            : root.isEnter ? "subdirectory_arrow_left"
            : root.isArrowLeft ? "arrow_back"
            : root.isArrowRight ? "arrow_forward"
            : root.isSpace ? ""
            : root.displayedChar
    }
}
