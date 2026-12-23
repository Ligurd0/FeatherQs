#!/usr/bin/env python3
"""Real-window rendered visual & geometry self-verification suite for end4-pC settings."""
import json
import os
import subprocess
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
SCRATCH = Path(os.environ.get("SETTINGS_VERIFY_DIR", str(Path(tempfile.gettempdir()) / "quickshell-settings-verify")))
SCRATCH.mkdir(parents=True, exist_ok=True)

BAD_WARNING_KEYS = (
    "polish() loop",
    "recursive rearrange",
    "Binding loop",
    "ReferenceError",
    "TypeError",
    "is not a function",
    "Cannot read property",
    "ERROR:",
)

QML_EXPANDED_TEMPLATE = r"""
import QtQuick
import QtQuick.Window
import Quickshell
import qs
import qs.services
import qs.modules.common
import qs.modules.ii.settings

ShellRoot {
    id: root

    property var report: ({
        railSamples: [],
        railTabs: [],
        railOverflow: [],
        collapsedSamples: [],
        backupSection: {},
        descriptionRow: {},
        clockSliders: [],
        spinboxIssues: [],
        spinboxCount: 0,
        comboIssues: [],
        overlaps: [],
        visitedPages: [],
        darkmode: false,
        uiBg: ""
    })

    property bool themeWaitExpired: false
    readonly property bool translationReady: Object.keys(Translation.translations ?? ({})).length > 0
    readonly property bool shellReady: Config.ready && (translationReady || themeWaitExpired) && (Appearance.m3colors.darkmode || themeWaitExpired)
    Timer {
        interval: 2500
        running: true
        onTriggered: root.themeWaitExpired = true
    }

    Window {
        id: win
        readonly property Item sc: scLoader.item
        width: 980
        height: 665
        minimumWidth: 980
        maximumWidth: 980
        minimumHeight: 665
        maximumHeight: 665
        visible: true
        color: Appearance.colors.colUiBackground

        Rectangle {
            id: bgFrame
            anchors.fill: parent
            color: Appearance.colors.colUiBackground

            QtObject {
                id: vs
                property int currentPage: 0
                property bool showingProfile: true
                property var scrollY: ({})
            }

            Loader {
                id: scLoader
                anchors.fill: parent
                active: root.shellReady
                asynchronous: false
                sourceComponent: SettingsContent {
                    viewState: vs
                    panelActive: true
                }
                onLoaded: {
                    Qt.callLater(() => win.sampleRail("t0"));
                    railT20.restart();
                    railT120.restart();
                    railT350.restart();
                    runner.interval = 650;
                    runner.restart();
                }
            }
        }

        function findBy(obj, pred) {
            let found = null;
            function walk(o) {
                if (!o || found) return;
                if (pred(o)) { found = o; return; }
                if (o.children) {
                    for (let i = 0; i < o.children.length; i++) walk(o.children[i]);
                }
            }
            walk(obj);
            return found;
        }

        function findRailParts() {
            const wrapper = findBy(win.sc, o => o.radius !== undefined && o.clip === true && o.implicitWidth !== undefined && o.width >= 60 && o.width <= 260 && o.height > 400);
            const rail = wrapper ? findBy(wrapper, o => o.expanded !== undefined && o.currentIndex !== undefined && o.spacing !== undefined) : null;
            const fab = rail ? findBy(rail, o => o.iconText !== undefined && o.baseSize !== undefined && o.expanded !== undefined) : null;
            const tabs = [];
            if (rail) {
                function walkTabs(o) {
                    if (!o) return;
                    if (o.buttonText !== undefined && o.visualWidth !== undefined && o.expanded !== undefined) {
                        tabs.push(o);
                        return;
                    }
                    if (o.children) for (let i = 0; i < o.children.length; i++) walkTabs(o.children[i]);
                }
                walkTabs(rail);
            }
            return { wrapper, rail, fab, tabs };
        }

        function sampleRail(label) {
            const p = findRailParts();
            if (!p.wrapper || !p.rail || p.tabs.length === 0) {
                root.report.railSamples.push({ label, found: false });
                return;
            }
            const t0 = p.tabs[0];
            const t0Pos = t0.mapToItem(win.sc, 0, 0);
            const fabPos = p.fab ? p.fab.mapToItem(win.sc, 0, 0) : { x: -1, y: -1 };
            root.report.railSamples.push({
                label,
                found: true,
                scW: Math.round(win.sc.width),
                scH: Math.round(win.sc.height),
                wrapperW: Math.round(p.wrapper.width),
                wrapperH: Math.round(p.wrapper.height),
                expanded: p.rail.expanded,
                railW: Math.round(p.rail.width),
                fabX: Math.round(fabPos.x),
                fabW: p.fab ? Math.round(p.fab.width) : -1,
                tab0X: Math.round(t0Pos.x),
                tab0Y: Math.round(t0Pos.y),
                tab0W: Math.round(t0.width),
                tab0VisualW: Math.round(t0.visualWidth)
            });
        }

        function sampleCollapsed(label) {
            const inst = GlobalStates.currentPageInstance;
            if (!inst) {
                root.report.collapsedSamples.push({ label, found: false });
                return;
            }
            const sec = findSection(inst, Translation.tr("Color Schemes"));
            if (!sec) {
                root.report.collapsedSamples.push({ label, found: false });
                return;
            }
            const bw = sec.children.length >= 2 ? sec.children[1] : null;
            root.report.collapsedSamples.push({
                label,
                found: true,
                collapsed: sec.collapsed,
                h: Math.round(sec.height),
                y: Math.round(sec.y),
                bodyH: bw ? Math.round(bw.height) : -1,
                bodyVis: bw ? bw.visible : null
            });
        }

        function auditRailTabs() {
            const p = findRailParts();
            if (!p.wrapper || !p.rail) return;
            const tabInfos = [];
            const issues = [];
            for (let i = 0; i < p.tabs.length; i++) {
                const t = p.tabs[i];
                const pos = t.mapToItem(p.wrapper, 0, 0);
                const info = {
                    text: t.buttonText,
                    x: Math.round(pos.x),
                    y: Math.round(pos.y),
                    w: Math.round(t.width),
                    h: Math.round(t.height),
                    visW: Math.round(t.visualWidth),
                    railW: Math.round(p.rail.width),
                    wrapperH: Math.round(p.wrapper.height)
                };
                tabInfos.push(info);
                if (t.visualWidth > p.rail.width + 1) {
                    issues.push("tab clip X: " + t.buttonText + " visW=" + Math.round(t.visualWidth) + " railW=" + Math.round(p.rail.width));
                }
                if (pos.y + t.height > p.wrapper.height + 1) {
                    issues.push("tab overflow Y: " + t.buttonText + " bottom=" + Math.round(pos.y + t.height) + " wrapperH=" + Math.round(p.wrapper.height));
                }
            }
            root.report.railTabs = tabInfos;
            root.report.railOverflow = issues;
        }

        function findSection(pageObj, titleSub) {
            return findBy(pageObj, o => o.sectionId !== undefined && typeof o.title === "string" && o.title.indexOf(titleSub) !== -1);
        }

        function findGroupedList(obj) {
            return findBy(obj, o => o.syncAllVisibility !== undefined && o.items !== undefined);
        }

        function checkWidgets(pageObj, pageName) {
            const issues = [];
            function walk(o) {
                if (!o || !o.visible) return;
                if (o.shouldStack !== undefined && o.naturalLabelWidth !== undefined && o.children && o.children.length >= 2) {
                    const labelRow = o.children[0];
                    const flow = o.children[1];
                    if (o.width > 10 && flow.x + flow.width > o.width + 3) {
                        issues.push(pageName + " overflow: " + String(o.text) + " right=" + Math.round(flow.x + flow.width) + " w=" + Math.round(o.width));
                    }
                    if (!o.shouldStack && labelRow.visible && flow.visible && labelRow.width > 0 && flow.width > 0) {
                        if (labelRow.x + labelRow.width > flow.x + 2) {
                            issues.push(pageName + " overlap: " + String(o.text) + " labelRight=" + Math.round(labelRow.x + labelRow.width) + " flowX=" + Math.round(flow.x));
                        }
                    }
                }
                // StyledSpinBox overlap check
                if (o.baseHeight !== undefined && o.down !== undefined && o.up !== undefined && o.contentItem !== undefined && o.value !== undefined) {
                    const downInd = o.down.indicator;
                    const upInd = o.up.indicator;
                    const ci = o.contentItem;
                    if (downInd && upInd && ci && o.width > 0) {
                        root.report.spinboxCount++;
                        const dRight = downInd.x + downInd.width;
                        const uLeft = upInd.x;
                        let txt = null;
                        if (ci.children) {
                            for (let k = 0; k < ci.children.length; k++) {
                                if (ci.children[k].text !== undefined && ci.children[k].horizontalAlignment !== undefined) {
                                    txt = ci.children[k];
                                    break;
                                }
                            }
                        }
                        if (txt) {
                            const tPos = txt.mapToItem(o, 0, 0);
                            const tLeft = tPos.x;
                            const tRight = tPos.x + txt.width;
                            if (tLeft < dRight - 1 || tRight > uLeft + 1) {
                                root.report.spinboxIssues.push(
                                    pageName + " SpinBox overlap val=" + o.value +
                                    " text=[" + Math.round(tLeft) + "," + Math.round(tRight) + "]" +
                                    " safe=[" + Math.round(dRight) + "," + Math.round(uLeft) + "]" +
                                    " w=" + Math.round(o.width)
                                );
                            }
                        }
                    }
                }
                // ComboBox narrow check
                if (o.popup !== undefined && o.displayText !== undefined && o.model !== undefined && o.width > 0) {
                    if (o.width < 120) {
                        root.report.comboIssues.push(pageName + " ComboBox narrow w=" + Math.round(o.width) + " text=" + String(o.displayText));
                    }
                }
                if (o.children) for (let i = 0; i < o.children.length; i++) walk(o.children[i]);
            }
            walk(pageObj);
            return issues;
        }

        function checkDescriptionRow(profObj) {
            const found = findBy(profObj, o => o.shouldStack !== undefined && o.text === Translation.tr("Description text"));
            if (!found) return { found: false };
            const flow = found.children[1];
            const btns = [];
            if (flow && flow.children) {
                for (let i = 0; i < flow.children.length; i++) {
                    const c = flow.children[i];
                    if (c.buttonText !== undefined) btns.push({ text: c.buttonText, x: Math.round(c.x), y: Math.round(c.y), w: Math.round(c.width) });
                }
            }
            return {
                found: true,
                shouldStack: found.shouldStack,
                width: Math.round(found.width),
                naturalButtonsWidth: Math.round(found.naturalButtonsWidth),
                naturalLabelWidth: Math.round(found.naturalLabelWidth),
                sameLine: btns.length >= 2 ? Math.abs(btns[0].y - btns[1].y) < 2 : true,
                buttons: btns
            };
        }

        function checkClockSliders(deskObj) {
            const list = [];
            function walk(o) {
                if (!o) return;
                if (o.effectiveDraggingWidth !== undefined && o.visible) {
                    list.push({ w: Math.round(o.width), h: Math.round(o.height) });
                }
                if (o.children) for (let i = 0; i < o.children.length; i++) walk(o.children[i]);
            }
            walk(deskObj);
            return list;
        }

        function grab(name, nextCb) {
            bgFrame.grabToImage(res => {
                res.saveToFile("__SCRATCH__/" + name);
                nextCb();
            });
        }

        // Launch stability timers (started from scLoader.onLoaded, matching live-shell open)
        Timer { id: railT20; interval: 20; onTriggered: win.sampleRail("t20") }
        Timer { id: railT120; interval: 120; onTriggered: win.sampleRail("t120") }
        Timer { id: railT350; interval: 350; onTriggered: win.sampleRail("t350") }

        Timer { id: cs10; interval: 10; onTriggered: win.sampleCollapsed("t10") }
        Timer { id: cs80; interval: 80; onTriggered: win.sampleCollapsed("t80") }
        Timer { id: cs260; interval: 260; onTriggered: win.sampleCollapsed("t260") }
        Timer { id: cs450; interval: 450; onTriggered: win.sampleCollapsed("t450") }

        property int stage: 0

        Timer {
            id: runner
            interval: 600
            running: false
            onTriggered: {
                if (!root.shellReady || !win.sc) {
                    interval = 120;
                    restart();
                    return;
                }
                const s = win.stage;
                win.stage++;

                if (s === 0) {
                    root.report.darkmode = Appearance.m3colors.darkmode;
                    root.report.uiBg = String(Appearance.colors.colUiBackground);
                    win.sampleRail("settled");
                    win.auditRailTabs();
                    root.report.visitedPages.push("profile");
                    const inst = GlobalStates.currentPageInstance;
                    root.report.descriptionRow = win.checkDescriptionRow(inst);
                    const sec = win.findSection(inst, Translation.tr("Full backup"));
                    const gl = sec ? win.findGroupedList(sec) : null;
                    root.report.backupSection = {
                        secFound: !!sec,
                        secH: sec ? Math.round(sec.height) : -1,
                        glFound: !!gl,
                        glH: gl ? Math.round(gl.height) : -1,
                        glImpH: gl ? Math.round(gl.implicitHeight) : -1,
                        zipName: Backup.lastZipName,
                        zipErr: Backup.lastError,
                        rows: gl ? Array.from({length: gl.items.length}, (_, i) => ({
                            vis: gl.items[i].visible,
                            h: Math.round(gl.items[i].implicitHeight)
                        })) : []
                    };
                    root.report.overlaps = root.report.overlaps.concat(win.checkWidgets(inst, "Profile"));
                    win.grab("v2_profile_top.png", () => {
                        if (inst && sec) inst.contentY = Math.max(0, sec.y - 24);
                        runner.interval = 400;
                        runner.restart();
                    });
                } else if (s === 1) {
                    win.grab("v2_profile_backup.png", () => {
                        win.sc.showingProfile = false;
                        win.sc.currentPage = 0; // Quick
                        runner.interval = 600;
                        runner.restart();
                    });
                } else if (s === 2) {
                    root.report.visitedPages.push("quick");
                    const inst = GlobalStates.currentPageInstance;
                    root.report.overlaps = root.report.overlaps.concat(win.checkWidgets(inst, "Quick"));
                    win.grab("v2_quick.png", () => {
                        win.sc.currentPage = 1; // General
                        runner.interval = 500;
                        runner.restart();
                    });
                } else if (s === 3) {
                    root.report.visitedPages.push("general");
                    const inst = GlobalStates.currentPageInstance;
                    root.report.overlaps = root.report.overlaps.concat(win.checkWidgets(inst, "General"));
                    win.grab("v2_general.png", () => {
                        win.sc.currentPage = 2; // Bar
                        runner.interval = 550;
                        runner.restart();
                    });
                } else if (s === 4) {
                    root.report.visitedPages.push("bar");
                    const inst = GlobalStates.currentPageInstance;
                    if (inst) inst.goTo(Translation.tr("Bar style"), Translation.tr("Positioning & Styles"), "");
                    runner.interval = 650;
                    runner.restart();
                } else if (s === 5) {
                    const inst = GlobalStates.currentPageInstance;
                    root.report.overlaps = root.report.overlaps.concat(win.checkWidgets(inst, "Bar"));
                    win.grab("v2_bar_styles.png", () => {
                        win.sc.currentPage = 3; // Desktop
                        runner.interval = 600;
                        runner.restart();
                    });
                } else if (s === 6) {
                    root.report.visitedPages.push("desktop");
                    const inst = GlobalStates.currentPageInstance;
                    root.report.overlaps = root.report.overlaps.concat(win.checkWidgets(inst, "Desktop"));
                    win.grab("v2_desktop_top.png", () => {
                        if (inst) inst.goTo(Translation.tr("Clock style"), Translation.tr("Clock"), "");
                        runner.interval = 650;
                        runner.restart();
                    });
                } else if (s === 7) {
                    const inst = GlobalStates.currentPageInstance;
                    root.report.clockSliders = win.checkClockSliders(inst);
                    root.report.overlaps = root.report.overlaps.concat(win.checkWidgets(inst, "DesktopClock"));
                    win.grab("v2_desktop_clock.png", () => {
                        win.sc.currentPage = 4; // Interface
                        cs10.restart();
                        cs80.restart();
                        cs260.restart();
                        cs450.restart();
                        runner.interval = 500;
                        runner.restart();
                    });
                } else if (s === 8) {
                    root.report.visitedPages.push("interface");
                    const inst = GlobalStates.currentPageInstance;
                    root.report.overlaps = root.report.overlaps.concat(win.checkWidgets(inst, "Interface"));
                    win.grab("v2_interface.png", () => {
                        if (inst) inst.contentY = 800;
                        runner.interval = 180;
                        runner.restart();
                    });
                } else if (s === 9) {
                    win.sampleCollapsed("afterScrollDown");
                    const inst = GlobalStates.currentPageInstance;
                    if (inst) inst.contentY = 0;
                    runner.interval = 180;
                    runner.restart();
                } else if (s === 10) {
                    win.sampleCollapsed("afterScrollUp");
                    win.sc.currentPage = 5; // Services
                    runner.interval = 500;
                    runner.restart();
                } else if (s === 11) {
                    root.report.visitedPages.push("services");
                    const inst = GlobalStates.currentPageInstance;
                    root.report.overlaps = root.report.overlaps.concat(win.checkWidgets(inst, "Services"));
                    win.grab("v2_services.png", () => {
                        win.sc.currentPage = 6; // Hyprland
                        runner.interval = 550;
                        runner.restart();
                    });
                } else if (s === 12) {
                    root.report.visitedPages.push("hyprland");
                    const inst = GlobalStates.currentPageInstance;
                    root.report.overlaps = root.report.overlaps.concat(win.checkWidgets(inst, "Hyprland"));
                    win.grab("v2_hyprland.png", () => {
                        win.sc.currentPage = 7; // About
                        runner.interval = 550;
                        runner.restart();
                    });
                } else {
                    root.report.visitedPages.push("about");
                    const inst = GlobalStates.currentPageInstance;
                    root.report.overlaps = root.report.overlaps.concat(win.checkWidgets(inst, "About"));
                    win.grab("v2_about.png", () => {
                        console.log("REAL_WIN_JSON:" + JSON.stringify(root.report));
                        Qt.callLater(() => Qt.exit(0));
                    });
                }
            }
        }
    }

    Component.onCompleted: {
        Config.blockWrites = true;
        MaterialThemeLoader.reapplyTheme();
        Backup.refreshLatestBackup();
    }
}
""".replace("__SCRATCH__", str(SCRATCH))

QML_MODE_TEMPLATE = r"""
import QtQuick
import QtQuick.Window
import Quickshell
import qs
import qs.services
import qs.modules.common
import qs.modules.ii.settings

ShellRoot {
    id: root
    property bool themeWaitExpired: false
    Timer { interval: 2200; running: true; onTriggered: root.themeWaitExpired = true }

    Window {
        id: win
        width: __W__
        height: __H__
        minimumWidth: __W__
        maximumWidth: __W__
        minimumHeight: __H__
        maximumHeight: __H__
        visible: true
        color: Appearance.colors.colUiBackground

        Rectangle {
            id: bgFrame
            anchors.fill: parent
            color: Appearance.colors.colUiBackground

            QtObject {
                id: vs
                property int currentPage: 4
                property bool showingProfile: false
                property var scrollY: ({})
            }

            SettingsContent {
                id: sc
                anchors.fill: parent
                viewState: vs
                panelActive: true
            }
        }

        function findBy(obj, pred) {
            let found = null;
            function walk(o) {
                if (!o || found) return;
                if (pred(o)) { found = o; return; }
                if (o.children) for (let i = 0; i < o.children.length; i++) walk(o.children[i]);
            }
            walk(obj);
            return found;
        }

        Timer {
            interval: 700
            running: true
            onTriggered: {
                if (!Config.ready || (!Appearance.m3colors.darkmode && !root.themeWaitExpired)) {
                    interval = 120;
                    restart();
                    return;
                }
                Config.options.settings.style = "__STYLE__";
                finalizeTimer.restart();
            }
        }

        Timer {
            id: finalizeTimer
            interval: 550
            running: false
            onTriggered: {
                const wrapper = win.findBy(sc, o => o.radius !== undefined && o.clip === true && o.implicitWidth !== undefined && o.width >= 60 && o.width <= 260 && o.height > 300);
                const rail = wrapper ? win.findBy(wrapper, o => o.expanded !== undefined && o.currentIndex !== undefined && o.spacing !== undefined) : null;
                const issues = [];
                const tabs = [];
                if (rail) {
                    function walkTabs(o) {
                        if (!o) return;
                        if (o.buttonText !== undefined && o.visualWidth !== undefined && o.expanded !== undefined) {
                            tabs.push(o);
                            return;
                        }
                        if (o.children) for (let i = 0; i < o.children.length; i++) walkTabs(o.children[i]);
                    }
                    walkTabs(rail);
                }
                for (let i = 0; i < tabs.length; i++) {
                    const t = tabs[i];
                    const pos = t.mapToItem(wrapper, 0, 0);
                    if (pos.y + t.height > wrapper.height + 1) {
                        issues.push("overflowY: " + t.buttonText + " bottom=" + Math.round(pos.y + t.height) + " wrapperH=" + Math.round(wrapper.height));
                    }
                    if (pos.x + t.width > wrapper.width + 1) {
                        issues.push("overflowX: " + t.buttonText + " right=" + Math.round(pos.x + t.width) + " wrapperW=" + Math.round(wrapper.width));
                    }
                }
                const lastTabBottom = tabs.length > 0 ? Math.round(tabs[tabs.length - 1].mapToItem(wrapper, 0, 0).y + tabs[tabs.length - 1].height) : -1;
                bgFrame.grabToImage(res => {
                    res.saveToFile("__SCRATCH__/__PNG__");
                    console.log("MODE_JSON:" + JSON.stringify({
                        mode: "__STYLE__",
                        w: Math.round(sc.width),
                        h: Math.round(sc.height),
                        expanded: rail ? rail.expanded : null,
                        wrapperW: wrapper ? Math.round(wrapper.width) : -1,
                        wrapperH: wrapper ? Math.round(wrapper.height) : -1,
                        tabCount: tabs.length,
                        lastTabBottom: lastTabBottom,
                        issues: issues
                    }));
                    Qt.callLater(() => Qt.exit(0));
                });
            }
        }
    }

    Component.onCompleted: {
        Config.blockWrites = true;
        MaterialThemeLoader.reapplyTheme();
    }
}
"""


def run_qs_qml(qml_text: str, marker: str, tmp_name: str, timeout: int = 35):
    harness = ROOT / tmp_name
    harness.write_text(qml_text, encoding="utf-8")
    env = os.environ.copy()
    env["QS_NO_RELOAD_POPUP"] = "1"
    env["QT_QUICK_CONTROLS_STYLE"] = "Basic"

    bad_warnings = []
    payload = None
    proc = subprocess.Popen(["qs", "-p", str(harness)], env=env, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
    try:
        assert proc.stdout is not None
        for line in proc.stdout:
            line = line.rstrip("\n")
            if marker in line:
                payload = json.loads(line.split(marker, 1)[1].strip())
                break
            if any(k in line for k in BAD_WARNING_KEYS):
                bad_warnings.append(line.strip())
        proc.wait(timeout=timeout)
    finally:
        if proc.poll() is None:
            proc.kill()
        if harness.exists():
            harness.unlink()
    return payload, bad_warnings


def main():
    user_cfg = Path.home() / ".config/illogical-impulse/config.json"
    cfg_before = user_cfg.read_bytes() if user_cfg.exists() else None

    # 1. Main expanded 980x665 verification across ALL 9 tabs
    report, bad_warnings = run_qs_qml(QML_EXPANDED_TEMPLATE, "REAL_WIN_JSON:", ".tmp_real_win_verify.qml", timeout=40)
    assert report is not None, f"No REAL_WIN_JSON emitted! Warnings: {bad_warnings}"

    print(f"Theme: darkmode={report['darkmode']} uiBg={report['uiBg']}")
    print("Visited pages:", report["visitedPages"])
    print("Rail samples:", json.dumps(report["railSamples"], ensure_ascii=False))
    print("Rail overflow:", report["railOverflow"])
    print("Collapsed samples:", json.dumps(report["collapsedSamples"], ensure_ascii=False))
    print("Backup section:", json.dumps(report["backupSection"], ensure_ascii=False))
    print("Description row:", json.dumps(report["descriptionRow"], ensure_ascii=False))
    print("Clock sliders:", report["clockSliders"])
    print(f"SpinBoxes checked: {report['spinboxCount']}, issues: {report['spinboxIssues']}")
    print("ComboBox issues:", report["comboIssues"])
    print("Overlaps:", report["overlaps"])
    print(f"Expanded bad warnings count: {len(bad_warnings)}")
    for w in bad_warnings[:20]:
        print("  WARN:", w)

    # Assert left-rail & FAB launch stability
    samples = [s for s in report["railSamples"] if s.get("found")]
    assert len(samples) >= 4, f"Expected >=4 valid rail samples, got {report['railSamples']}"
    first = samples[0]
    for s in samples:
        assert s["expanded"] is True, f"Left rail started collapsed on launch! {samples}"
        assert abs(s["wrapperW"] - first["wrapperW"]) == 0, f"Left rail width drifted on launch! {samples}"
        assert abs(s["tab0X"] - first["tab0X"]) == 0, f"Left rail tab0 X shifted on launch! {samples}"
        assert abs(s["fabW"] - first["fabW"]) == 0, f"FAB width twitched on launch! {samples}"
        assert abs(s["fabX"] - first["fabX"]) == 0, f"FAB X shifted on launch! {samples}"
    assert len(report["railOverflow"]) == 0, f"Left rail overflow/clipping: {report['railOverflow']}"

    # Assert collapsed Color Schemes section height stability (no twitch/stretch)
    cs_samples = [s for s in report["collapsedSamples"] if s.get("found")]
    assert len(cs_samples) >= 5, f"Expected >=5 collapsed section samples, got {report['collapsedSamples']}"
    cs0 = cs_samples[0]
    for s in cs_samples:
        assert s["collapsed"] is True, f"Expected Color Schemes collapsed: {cs_samples}"
        assert abs(s["h"] - cs0["h"]) == 0, f"Collapsed section height changed! {cs_samples}"
        assert s["bodyH"] == 0, f"Collapsed section bodyWrapper height non-zero! {cs_samples}"
        assert s["bodyVis"] is False, f"Collapsed section bodyWrapper still visible! {cs_samples}"

    # Assert Backup section & Profile description row
    bs = report["backupSection"]
    assert bs["secFound"] and bs["secH"] > 200, f"Full backup section collapsed/missing: {bs}"
    assert bs["glFound"] and bs["glH"] > 150, f"Full backup GroupedList collapsed: {bs}"
    assert bs["zipName"] != "", f"Latest backup ZIP not populated: {bs}"
    assert len(bs["rows"]) == 3 and all(r["vis"] and r["h"] >= 30 for r in bs["rows"]), f"Backup rows invalid: {bs['rows']}"

    dr = report["descriptionRow"]
    assert dr["found"] and not dr["shouldStack"] and dr["sameLine"], f"Description row should be side-by-side: {dr}"

    # Assert sliders, spinboxes, comboboxes, overlaps
    assert len(report["clockSliders"]) >= 4, f"Expected >=4 visible clock sliders, got {report['clockSliders']}"
    for sl in report["clockSliders"]:
        assert sl["w"] >= 240, f"Slider crushed too narrow: {sl}"
    assert report["spinboxCount"] >= 8, f"Expected >=8 SpinBoxes checked, got {report['spinboxCount']}"
    assert len(report["spinboxIssues"]) == 0, f"SpinBox overlaps found: {report['spinboxIssues']}"
    assert len(report["comboIssues"]) == 0, f"ComboBox narrow issues found: {report['comboIssues']}"
    assert len(report["overlaps"]) == 0, f"Layout overlaps/overflows found: {report['overlaps']}"
    assert len(bad_warnings) == 0, f"Runtime/layout warnings detected in expanded run!"

    # 2. Narrow collapsed rail check (720x665, default style)
    narrow_qml = (
        QML_MODE_TEMPLATE
        .replace("__W__", "720")
        .replace("__H__", "665")
        .replace("__STYLE__", "default")
        .replace("__PNG__", "v2_narrow_rail.png")
        .replace("__SCRATCH__", str(SCRATCH))
    )
    narrow, narrow_warns = run_qs_qml(narrow_qml, "MODE_JSON:", ".tmp_narrow_verify.qml", timeout=25)
    assert narrow is not None, f"No MODE_JSON for narrow! {narrow_warns}"
    print("Narrow mode:", json.dumps(narrow, ensure_ascii=False))
    assert narrow["expanded"] is False, f"Narrow rail should be collapsed: {narrow}"
    assert len(narrow["issues"]) == 0, f"Narrow rail issues: {narrow['issues']}"
    assert len(narrow_warns) == 0, f"Narrow warnings: {narrow_warns}"

    # 3. Minimal mode check (735x500, minimal style)
    minimal_qml = (
        QML_MODE_TEMPLATE
        .replace("__W__", "735")
        .replace("__H__", "500")
        .replace("__STYLE__", "minimal")
        .replace("__PNG__", "v2_minimal_rail.png")
        .replace("__SCRATCH__", str(SCRATCH))
    )
    minimal, minimal_warns = run_qs_qml(minimal_qml, "MODE_JSON:", ".tmp_minimal_verify.qml", timeout=25)
    assert minimal is not None, f"No MODE_JSON for minimal! {minimal_warns}"
    print("Minimal mode:", json.dumps(minimal, ensure_ascii=False))
    assert minimal["expanded"] is False, f"Minimal rail should be collapsed: {minimal}"
    assert len(minimal["issues"]) == 0, f"Minimal rail issues: {minimal['issues']}"
    assert len(minimal_warns) == 0, f"Minimal warnings: {minimal_warns}"

    cfg_after = user_cfg.read_bytes() if user_cfg.exists() else None
    assert cfg_after == cfg_before, "verify_real_window.py mutated user config.json!"

    print("\nALL REAL-WINDOW VERIFICATIONS PASSED!")


if __name__ == "__main__":
    main()
