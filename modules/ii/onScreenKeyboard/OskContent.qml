import qs.modules.common
import qs.services
import "layouts.js" as Layouts
import QtQuick
import QtQuick.Layouts

Item {
    id: root
    property var layouts: Layouts.byName
    property real availableWidth: 1100
    property bool portrait: false
    property bool showFnRow: Config.options?.osk?.showFnRow ?? true
    property bool directInputMode: false
    property int directShiftMode: 0

    signal directText(string text)
    signal directBackspace()
    signal directEnter()
    signal directEscape()
    signal directArrow(int delta)

    function resetDirectShift() {
        root.directShiftMode = 0;
    }

    readonly property real oskScale: Math.max(0.8, Math.min(1.3, Config.options?.osk?.scale ?? 1.0))
    readonly property real keySpacing: root.portrait ? 5 : 6
    readonly property real keyUnitWidth: Math.max(44, Math.min(82, ((root.availableWidth - 14 * root.keySpacing) / 15.0) * root.oskScale))
    readonly property real keyBaseHeight: Math.round((root.portrait
        ? Math.max(54, Math.min(66, root.keyUnitWidth * 0.96))
        : Math.max(52, Math.min(64, root.keyUnitWidth * 0.78))) * root.oskScale)

    readonly property string liveLayoutCode: (WM.compositor === "niri" ? NiriXkb.currentLayoutCode : HyprlandXkb.currentLayoutCode) || ""
    readonly property string liveLayoutName: (WM.compositor === "niri" ? NiriXkb.currentLayoutName : HyprlandXkb.currentLayoutName) || ""

    property string activeLayoutName: {
        const code = root.liveLayoutCode.toLowerCase();
        if (code.startsWith("ru") && root.layouts.hasOwnProperty("Russian")) return "Russian";
        if (code.startsWith("de") && root.layouts.hasOwnProperty("German")) return "German";
        if (code.startsWith("us") && root.layouts.hasOwnProperty("English (US)")) return "English (US)";

        const liveName = root.liveLayoutName;
        if (liveName && root.layouts.hasOwnProperty(liveName)) return liveName;
        if (liveName) {
            const keys = Object.keys(root.layouts);
            const match = keys.find(k => k.toLowerCase().startsWith(liveName.toLowerCase()) || liveName.toLowerCase().startsWith(k.toLowerCase()));
            if (match) return match;
        }

        const cfg = Config.options?.osk?.layout ?? "";
        if (cfg && root.layouts.hasOwnProperty(cfg)) return cfg;
        if (cfg) {
            const keys = Object.keys(root.layouts);
            const match = keys.find(k => k.toLowerCase().startsWith(cfg.toLowerCase()) || cfg.toLowerCase().startsWith(k.toLowerCase()));
            if (match) return match;
        }
        return Layouts.defaultLayout;
    }
    property var currentLayout: root.layouts[root.activeLayoutName] ?? root.layouts[Layouts.defaultLayout]
    readonly property var displayedRows: root.showFnRow ? root.currentLayout.keys : root.currentLayout.keys.slice(1)

    implicitWidth: Math.max(keyRows.implicitWidth, Math.min(root.availableWidth, 14 * root.keySpacing + 15 * root.keyUnitWidth))
    implicitHeight: keyRows.implicitHeight

    ColumnLayout {
        id: keyRows
        anchors.fill: parent
        spacing: root.keySpacing

        Repeater {
            model: root.displayedRows

            delegate: RowLayout {
                id: keyRow
                required property var modelData
                Layout.fillWidth: true
                spacing: root.keySpacing

                Repeater {
                    model: keyRow.modelData
                    delegate: OskKey {
                        required property var modelData
                        keyData: modelData
                        baseWidth: root.keyUnitWidth
                        baseHeight: root.keyBaseHeight
                        directInputMode: root.directInputMode
                        directShiftMode: root.directShiftMode
                        onDirectText: text => root.directText(text)
                        onDirectBackspace: root.directBackspace()
                        onDirectEnter: root.directEnter()
                        onDirectEscape: root.directEscape()
                        onDirectArrow: delta => root.directArrow(delta)
                        onDirectShiftToggle: mode => root.directShiftMode = mode
                    }
                }
            }
        }
    }
}
