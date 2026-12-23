#!/usr/bin/env python3
"""Benchmark & search-index snapshot harness for end4-pC settings menu.

Usage:
  python3 tests/settings_perf/run_bench.py --save-baseline tests/settings_perf/baseline.json
  python3 tests/settings_perf/run_bench.py --compare tests/settings_perf/baseline.json
"""
import argparse
import json
import os
import re
import subprocess
import sys
import tempfile
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
PAGES_DIR = ROOT / "modules" / "ii" / "settings" / "pages"

HARNESS_QML = r"""
import QtQuick
import Quickshell
import Quickshell.Io
import qs
import qs.services
import qs.modules.common
import qs.modules.ii.settings

ShellRoot {
    id: benchRoot

    property var results: ({
        pages: {},
        settingsCycles: [],
        memory: {},
        cpu: {},
        dashboard: {},
        searchIndex: {},
        warnings: []
    })

    property var pageOrder: [
        { id: "quick",     file: "modules/ii/settings/pages/QuickConfig.qml" },
        { id: "general",   file: "modules/ii/settings/pages/GeneralConfig.qml" },
        { id: "bar",       file: "modules/ii/settings/pages/BarConfig.qml" },
        { id: "desktop",   file: "modules/ii/settings/pages/BackgroundConfig.qml" },
        { id: "interface", file: "modules/ii/settings/pages/InterfaceConfig.qml" },
        { id: "services",  file: "modules/ii/settings/pages/ServicesConfig.qml" },
        { id: "hyprland",  file: "modules/ii/settings/pages/HyprlandConfig.qml" },
        { id: "about",     file: "modules/ii/settings/pages/About.qml" },
        { id: "profile",   file: "modules/ii/settings/pages/Profile.qml" }
    ]

    function countTree(obj) {
        const stats = { qobjects: 0, items: 0, canvas: 0, shapes: 0, glass: 0, multieffect: 0, loaders: 0, activeLoaders: 0, repeaters: 0, timers: 0, images: 0, opacityMask: 0 };
        const seen = new Set();
        function walk(o) {
            if (!o || seen.has(o)) return;
            seen.add(o);
            stats.qobjects++;
            const s = o.toString ? String(o) : "";
            if (s.indexOf("Canvas") !== -1 && s.indexOf("ShapeCanvas") === -1 && s.indexOf("QQuickCanvasItem") !== -1) stats.canvas++;
            else if (o.getContext !== undefined && o.requestPaint !== undefined) stats.canvas++;
            if (s.indexOf("QQuickShape") !== -1 && s.indexOf("ShapePath") === -1) stats.shapes++;
            if (s.indexOf("WindowGlass") !== -1) stats.glass++;
            if (s.indexOf("MultiEffect") !== -1) stats.multieffect++;
            if (s.indexOf("OpacityMask") !== -1) stats.opacityMask++;
            if (s.indexOf("QQuickLoader") !== -1) {
                stats.loaders++;
                if (o.active) stats.activeLoaders++;
            }
            if (s.indexOf("QQuickRepeater") !== -1) stats.repeaters++;
            if (s.indexOf("QQmlTimer") !== -1) stats.timers++;
            if (s.indexOf("QQuickImage") !== -1) stats.images++;
            if (o.children && o.children.length !== undefined) {
                stats.items++;
                for (let i = 0; i < o.children.length; i++) walk(o.children[i]);
            }
            if (o.resources && o.resources.length !== undefined) {
                for (let i = 0; i < o.resources.length; i++) walk(o.resources[i]);
            }
            if (o.data && o.data.length !== undefined) {
                for (let i = 0; i < o.data.length; i++) walk(o.data[i]);
            }
            if (o.contentItem && o.contentItem !== o) walk(o.contentItem);
            if (o.flickableItem && o.flickableItem !== o) walk(o.flickableItem);
        }
        walk(obj);
        return stats;
    }

    function readProcMem(tag) {
        console.log("BENCH_MEM_MARK:" + tag);
    }

    function snapshotSearchIndex() {
        const out = {};
        for (const page of SettingsPages.pages) {
            const entries = SettingsSearchIndex.entriesByPage[page.id] ?? [];
            out[page.id] = entries.length;
        }
        results.searchIndex = out;
        results.searchTotal = SettingsSearchIndex.search("blur", 50).length;
    }

    Item {
        id: stage
        width: 900
        height: 649
        visible: true
    }

    Item {
        id: dashPager
        width: 1068
        height: 600
        property string searchQuery: ""
        property var thumbsRequested: ({})
        signal pageExitRequested()
    }

    property int stepIdx: 0
    property var activeInstance: null
    property var settingsInstance: null

    Timer {
        id: startTimer
        interval: 400
        repeat: false
        onTriggered: {
            if (!Config.ready) {
                startTimer.restart();
                return;
            }
            console.log("BENCH_MEM_MARK:before_pages");
            // Ensure SettingsSearchIndex has finished loading files
            stepTimer.restart();
        }
    }

    property string phase: "pages"
    property int pageCursor: 0
    property int cycleCursor: 0
    property double cycleT0: 0
    property var modeSettingsHost: null

    Timer {
        id: stepTimer
        interval: 80
        repeat: false
        onTriggered: benchRoot.runStep()
    }

    function runStep() {
        console.log("BENCH_STEP:phase=" + phase + ",cursor=" + pageCursor);
        if (phase === "pages") {
            if (activeInstance) {
                activeInstance.destroy();
                activeInstance = null;
                gc();
            }
            if (pageCursor >= pageOrder.length) {
                console.log("BENCH_MEM_MARK:after_pages");
                phase = "desktop_detail";
                stepTimer.restart();
                return;
            }
            const info = pageOrder[pageCursor];
            pageCursor++;
            const url = Qt.resolvedUrl(info.file);
            const t0 = Date.now();
            const comp = Qt.createComponent(url, Component.PreferSynchronous);
            if (comp.status !== Component.Ready) {
                results.pages[info.id] = { error: comp.errorString() };
                console.log("BENCH_PAGE_ERR:" + info.id + ":" + comp.errorString());
                stepTimer.restart();
                return;
            }
            const tComp = Date.now();
            const obj = comp.createObject(stage, { width: stage.width, height: stage.height });
            const tCreate = Date.now();
            activeInstance = obj;
            console.log("BENCH_STEP:page_" + info.id + "_created_" + (tCreate - t0) + "ms");
            // Let bindings settle one tick
            Qt.callLater(() => {
                const tSettle = Date.now();
                const tree = benchRoot.countTree(obj);
                results.pages[info.id] = {
                    compileMs: tComp - t0,
                    createMs: tCreate - tComp,
                    totalColdMs: tSettle - t0,
                    contentHeight: obj.contentHeight ?? 0,
                    tree: tree
                };
                if (info.id === "desktop") {
                    console.log("BENCH_MEM_MARK:with_desktop");
                }
                console.log("BENCH_STEP:page_" + info.id + "_done_" + (tSettle - t0) + "ms");
                stepTimer.restart();
            });
            return;
        }

        if (phase === "desktop_detail") {
            const url = Qt.resolvedUrl("modules/ii/settings/pages/BackgroundConfig.qml");
            const comp = Qt.createComponent(url, Component.PreferSynchronous);
            const obj = comp.createObject(stage, { width: stage.width, height: stage.height });
            activeInstance = obj;
            Qt.callLater(() => {
                // Also test goTo deep-link into bottom section
                const tGo = Date.now();
                if (typeof obj.goTo === "function") {
                    obj.goTo("Weather", "Widgets", "");
                }
                const tGoDone = Date.now();
                results.desktopGoToMs = tGoDone - tGo;
                results.desktopAfterGoToTree = benchRoot.countTree(obj);
                // Measure idle CPU on Desktop tab
                console.log("BENCH_CPU_START:desktop_open");
                cpuTimer.interval = 800;
                cpuTimer.nextPhase = "desktop_cpu_done";
                cpuTimer.restart();
            });
            return;
        }

        if (phase === "desktop_cpu_done") {
            console.log("BENCH_CPU_END:desktop_open");
            if (activeInstance) {
                activeInstance.destroy();
                activeInstance = null;
                gc();
            }
            console.log("BENCH_MEM_MARK:desktop_destroyed");
            phase = "dashboard";
            stepTimer.restart();
            return;
        }

        if (phase === "dashboard") {
            const prevGroup = GlobalStates.dashboardGroup;
            GlobalStates.dashboardGroup = "";
            const url = Qt.resolvedUrl("modules/ii/settings/DashboardSettingsPage.qml");
            const t0 = Date.now();
            const comp = Qt.createComponent(url, Component.PreferSynchronous);
            if (comp.status !== Component.Ready) {
                results.dashboard = { error: comp.errorString() };
                console.log("BENCH_STEP:dashboard_err=" + comp.errorString());
                phase = "settings_host";
                stepTimer.restart();
                return;
            }
            const tComp = Date.now();
            const obj = comp.createObject(dashPager, { width: dashPager.width, height: dashPager.height, pager: dashPager });
            const tCreate = Date.now();
            activeInstance = obj;
            Qt.callLater(() => {
                const tSettle = Date.now();
                const tree = benchRoot.countTree(obj);
                // Also measure switching to Desktop group
                const tGrp0 = Date.now();
                GlobalStates.dashboardGroup = Translation.tr("Desktop");
                Qt.callLater(() => {
                    const tGrp1 = Date.now();
                    const grpTree = benchRoot.countTree(obj);
                    results.dashboard = {
                        compileMs: tComp - t0,
                        createMs: tCreate - tComp,
                        totalColdMs: tSettle - t0,
                        allEntriesCount: obj.allEntries ? obj.allEntries.length : -1,
                        layoutItemCount: obj.layoutResult ? obj.layoutResult.count : -1,
                        allTree: tree,
                        desktopGroupSwitchMs: tGrp1 - tGrp0,
                        desktopGroupTree: grpTree
                    };
                    GlobalStates.dashboardGroup = prevGroup;
                    if (activeInstance) {
                        activeInstance.destroy();
                        activeInstance = null;
                        gc();
                    }
                    phase = "settings_host";
                    stepTimer.restart();
                });
            });
            return;
        }

        if (phase === "settings_host") {
            const url = Qt.resolvedUrl("modules/ii/settings/SettingsContent.qml");
            const comp = Qt.createComponent(url, Component.PreferSynchronous);
            if (comp.status !== Component.Ready) {
                results.settingsContentError = comp.errorString();
                phase = "done";
                stepTimer.restart();
                return;
            }
            const viewStateObj = Qt.createQmlObject('import QtQuick; QtObject { property int currentPage: 3; property bool showingProfile: false; property var scrollY: ({}) }', benchRoot);
            const t0 = Date.now();
            const sc = comp.createObject(stage, { width: stage.width, height: stage.height, viewState: viewStateObj });
            const t1 = Date.now();
            activeInstance = sc;
            results.settingsContentDesktopInitMs = t1 - t0;
            // Cycle 4 tabs (with brief settle ticks so async loaders actually mount)
            let tabSeq = [1, 2, 4, 3];
            let tabPos = 0;
            const tTab0 = Date.now();
            function nextTab() {
                if (tabPos >= tabSeq.length) {
                    const tTab1 = Date.now();
                    results.settingsTabCycle4Ms = tTab1 - tTab0;
                    results.settingsContentAfterCycleTree = benchRoot.countTree(sc);
                    console.log("BENCH_MEM_MARK:after_4_tabs");
                    sc.destroy();
                    activeInstance = null;
                    gc();
                    console.log("BENCH_CPU_START:closed_idle");
                    cpuTimer.interval = 600;
                    cpuTimer.nextPhase = "done";
                    cpuTimer.restart();
                    return;
                }
                sc.currentPage = tabSeq[tabPos++];
                tabCycleTimer.restart();
            }
            tabCycleTimer._cb = nextTab;
            tabCycleTimer.restart();
            return;
        }

        if (phase === "done") {
            console.log("BENCH_CPU_END:closed_idle");
            snapshotSearchIndex();
            console.log("BENCH_MEM_MARK:final");
            console.log("BENCH_JSON:" + JSON.stringify(results));
            Qt.callLater(() => Qt.exit(0));
        }
    }

    Timer {
        id: tabCycleTimer
        interval: 250
        repeat: false
        property var _cb: null
        onTriggered: if (_cb) _cb()
    }

    Timer {
        id: cpuTimer
        repeat: false
        property string nextPhase: ""
        onTriggered: {
            benchRoot.phase = nextPhase;
            benchRoot.runStep();
        }
    }

    Component.onCompleted: {
        Config.blockWrites = true;
        // Force SettingsSearchIndex instantiation
        void SettingsSearchIndex.entriesByPage;
        startTimer.restart();
    }
}
"""


def parse_proc_mem(pid: int) -> dict:
    mem = {}
    try:
        for line in Path(f"/proc/{pid}/status").read_text().splitlines():
            for key in ("VmRSS", "VmPeak", "VmSize"):
                if line.startswith(key + ":"):
                    mem[key + "_MB"] = round(int(line.split()[1]) / 1024.0, 2)
    except Exception:
        pass
    try:
        for line in Path(f"/proc/{pid}/smaps_rollup").read_text().splitlines():
            for key in ("Pss", "Private_Dirty", "Rss"):
                if line.startswith(key + ":"):
                    mem[key + "_MB"] = round(int(line.split()[1]) / 1024.0, 2)
    except Exception:
        pass
    return mem


def parse_proc_cpu_ticks(pid: int) -> int:
    try:
        data = Path(f"/proc/{pid}/stat").read_text()
        after_comm = data[data.rfind(")") + 2:].split()
        # utime is index 11, stime is index 12 after comm
        return int(after_comm[11]) + int(after_comm[12])
    except Exception:
        return 0


def python_parse_page_entries(path: Path) -> list:
    """Mirrors SettingsSearchIndex.parsePage() to snapshot exact entries per page."""
    labelled_types = {
        "ConfigSwitch", "ConfigSpinBox", "ConfigTextArea", "ConfigSelectionArray",
        "ConfigComboBox", "ConfigSlider", "ConfigSelectionShapeArray", "ConfigRow",
        "ColorSelectionArray", "ContentSubsection",
    }
    type_open = re.compile(r"^\s*([A-Z][\w.]*)\s*\{")
    label_prop = re.compile(r"""^\s*(title|text):\s*Translation\.tr\(\s*(?:"((?:[^"\\]|\\.)*)"|'((?:[^'\\]|\\.)*)')\s*\)""")
    entries = []
    stack = []
    section = ""
    subsection = ""
    for line in path.read_text(encoding="utf-8").split("\n"):
        prop = label_prop.match(line)
        cur_type = stack[-1] if stack else None
        if prop and cur_type:
            raw = prop.group(2) if prop.group(2) is not None else prop.group(3)
            label = re.sub(r'\\(["\'])', r'\1', raw)
            if cur_type == "ContentSection" and prop.group(1) == "title":
                section = label
                subsection = ""
                entries.append({"kind": "section", "section": label, "subsection": "", "label": label})
            elif cur_type in labelled_types:
                entries.append({
                    "kind": "option",
                    "section": section,
                    "subsection": "" if cur_type == "ContentSubsection" else subsection,
                    "label": label,
                })
                if cur_type == "ContentSubsection":
                    subsection = label
        opens = line.count("{")
        closes = line.count("}")
        for _ in range(closes):
            if stack:
                stack.pop()
        tm = type_open.match(line)
        for i in range(opens):
            stack.append(tm.group(1) if i == 0 and tm else None)
    return entries


def snapshot_all_pages() -> dict:
    snap = {}
    for qml in sorted(PAGES_DIR.glob("*.qml")):
        snap[qml.stem] = python_parse_page_entries(qml)
    return snap


def run_benchmark() -> dict:
    harness_path = ROOT / ".tmp_settings_bench.qml"
    harness_path.write_text(HARNESS_QML, encoding="utf-8")
    env = os.environ.copy()
    env["QS_NO_RELOAD_POPUP"] = "1"
    env["QT_QUICK_CONTROLS_STYLE"] = "Basic"

    mem_marks = {}
    cpu_starts = {}
    cpu_deltas = {}
    warnings = []
    bench_json = None
    hz = os.sysconf("SC_CLK_TCK")

    proc = subprocess.Popen(
        ["qs", "-p", str(harness_path)],
        env=env,
        stdout=subprocess.PIPE,
        stderr=subprocess.STDOUT,
        text=True,
        bufsize=1,
    )
    t_start = time.monotonic()
    recent_lines = []
    try:
        assert proc.stdout is not None
        for line in proc.stdout:
            line = line.rstrip("\n")
            recent_lines.append(line)
            if len(recent_lines) > 80:
                recent_lines.pop(0)
            if "BENCH_MEM_MARK:" in line:
                tag = line.split("BENCH_MEM_MARK:", 1)[1].strip()
                mem_marks[tag] = parse_proc_mem(proc.pid)
            elif "BENCH_CPU_START:" in line:
                tag = line.split("BENCH_CPU_START:", 1)[1].strip()
                cpu_starts[tag] = (time.monotonic(), parse_proc_cpu_ticks(proc.pid))
            elif "BENCH_CPU_END:" in line:
                tag = line.split("BENCH_CPU_END:", 1)[1].strip()
                if tag in cpu_starts:
                    t0, ticks0 = cpu_starts[tag]
                    dt = time.monotonic() - t0
                    dticks = parse_proc_cpu_ticks(proc.pid) - ticks0
                    cpu_ms = round((dticks / hz) * 1000.0, 1)
                    cpu_deltas[tag] = {
                        "wallMs": round(dt * 1000.0, 1),
                        "cpuMs": cpu_ms,
                        "cpuPct": round((cpu_ms / max(1.0, dt * 1000.0)) * 100.0, 2),
                    }
            elif "BENCH_JSON:" in line:
                raw = line.split("BENCH_JSON:", 1)[1].strip()
                bench_json = json.loads(raw)
                break
            elif "BENCH_STEP:" in line:
                print(line.strip(), flush=True)
            elif any(k in line for k in ("Binding loop", "ReferenceError", "TypeError", "is not a function", "Cannot read property")):
                warnings.append(line.strip())
            if time.monotonic() - t_start > 90:
                proc.kill()
                raise RuntimeError("Benchmark timed out after 90s")
        try:
            proc.wait(timeout=5)
        except subprocess.TimeoutExpired:
            proc.kill()
            proc.wait(timeout=5)
    finally:
        if proc.poll() is None:
            proc.kill()
        if harness_path.exists():
            harness_path.unlink()

    if bench_json is None:
        print("\n".join(recent_lines), file=sys.stderr)
        raise RuntimeError("Benchmark did not emit BENCH_JSON")

    bench_json["memory"] = mem_marks
    bench_json["cpu"] = cpu_deltas
    bench_json["runtimeWarnings"] = warnings
    bench_json["parsedEntries"] = snapshot_all_pages()
    return bench_json


def fmt_tree(t: dict) -> str:
    if not t:
        return "-"
    return (
        f"obj={t.get('qobjects',0)} itm={t.get('items',0)} "
        f"cv={t.get('canvas',0)} sh={t.get('shapes',0)} "
        f"me={t.get('multieffect',0)} wg={t.get('glass',0)} "
        f"ld={t.get('activeLoaders',0)}/{t.get('loaders',0)}"
    )


def print_summary(data: dict, label: str = "RUN"):
    print(f"\n=== SETTINGS BENCHMARK ({label}) ===")
    print(f"{'Page':<12} {'Compile':>8} {'Create':>8} {'ColdTot':>8}  Tree")
    for pid, info in data.get("pages", {}).items():
        if "error" in info:
            print(f"{pid:<12} ERROR: {info['error']}")
            continue
        print(
            f"{pid:<12} {info['compileMs']:>6}ms {info['createMs']:>6}ms {info['totalColdMs']:>6}ms  "
            f"{fmt_tree(info.get('tree', {}))}"
        )
    print(f"\nDesktop goTo('Weather','Widgets'): {data.get('desktopGoToMs', -1)}ms  {fmt_tree(data.get('desktopAfterGoToTree', {}))}")
    print(f"SettingsContent Desktop init: {data.get('settingsContentDesktopInitMs', -1)}ms")
    print(f"SettingsContent 4-tab cycle:  {data.get('settingsTabCycle4Ms', -1)}ms  {fmt_tree(data.get('settingsContentAfterCycleTree', {}))}")
    d = data.get("dashboard", {})
    if d and "error" not in d:
        print(f"Dashboard SettingsPage cold:  {d.get('totalColdMs', -1)}ms (entries={d.get('allEntriesCount')}, placed={d.get('layoutItemCount')})  {fmt_tree(d.get('allTree', {}))}")
        print(f"Dashboard -> Desktop group:   {d.get('desktopGroupSwitchMs', -1)}ms  {fmt_tree(d.get('desktopGroupTree', {}))}")
    elif d:
        print(f"Dashboard ERROR: {d.get('error')}")
    print("\nMemory (MB):")
    for tag, m in data.get("memory", {}).items():
        print(f"  {tag:<18} RSS={m.get('VmRSS_MB','-'):>7}  Peak={m.get('VmPeak_MB','-'):>7}  Pss={m.get('Pss_MB','-'):>7}  PrivDirty={m.get('Private_Dirty_MB','-'):>7}")
    print("\nIdle CPU:")
    for tag, c in data.get("cpu", {}).items():
        print(f"  {tag:<18} wall={c['wallMs']}ms  cpu={c['cpuMs']}ms  ({c['cpuPct']}%)")
    total_idx = sum(len(v) for v in data.get("parsedEntries", {}).values())
    print(f"\nParsed Search Index Entries: {total_idx} (QS search 'blur': {data.get('searchTotal', -1)})")
    print(f"Runtime Warnings (binding/ref/type): {len(data.get('runtimeWarnings', []))}")
    for w in data.get("runtimeWarnings", [])[:10]:
        print("  WARN:", w)


def print_comparison(base: dict, curr: dict):
    print("\n=== BEFORE vs AFTER COMPARISON ===")
    print(f"{'Page':<12} {'Cold(B)':>8} {'Cold(A)':>8} {'Delta':>9}  {'Obj(B->A)':>14}  {'Canvas(B->A)':>12}  {'ME(B->A)':>8}")
    for pid in base.get("pages", {}):
        b = base["pages"].get(pid, {})
        c = curr["pages"].get(pid, {})
        if "error" in b or "error" in c:
            continue
        bc, cc = b["totalColdMs"], c["totalColdMs"]
        pct = ((cc - bc) / max(1, bc)) * 100.0
        bt, ct = b.get("tree", {}), c.get("tree", {})
        print(
            f"{pid:<12} {bc:>6}ms {cc:>6}ms {pct:>+8.1f}%  "
            f"{bt.get('qobjects',0):>6}->{ct.get('qobjects',0):<6}  "
            f"{bt.get('canvas',0):>4}->{ct.get('canvas',0):<4}      "
            f"{bt.get('multieffect',0):>2}->{ct.get('multieffect',0):<2}"
        )
    for k, label in (
        ("settingsContentDesktopInitMs", "SettingsContent Desktop init"),
        ("settingsTabCycle4Ms", "SettingsContent 4-tab cycle"),
        ("desktopGoToMs", "Desktop goTo deep-link"),
    ):
        bv, cv = base.get(k, 0), curr.get(k, 0)
        print(f"{label:<30} {bv:>6}ms -> {cv:>6}ms")
    bt4 = base.get("settingsContentAfterCycleTree", {})
    ct4 = curr.get("settingsContentAfterCycleTree", {})
    print(f"After 4-tab cycle qobjects:    {bt4.get('qobjects',0)} -> {ct4.get('qobjects',0)}")
    bd, cd = base.get("dashboard", {}), curr.get("dashboard", {})
    if "totalColdMs" in bd and "totalColdMs" in cd:
        print(f"Dashboard cold open:           {bd['totalColdMs']}ms -> {cd['totalColdMs']}ms  obj: {bd['allTree']['qobjects']} -> {cd['allTree']['qobjects']}")
        print(f"Dashboard Desktop group:       {bd['desktopGroupSwitchMs']}ms -> {cd['desktopGroupSwitchMs']}ms  obj: {bd['desktopGroupTree']['qobjects']} -> {cd['desktopGroupTree']['qobjects']}")
    for tag in ("before_pages", "with_desktop", "after_pages", "after_4_tabs", "final"):
        bm = base.get("memory", {}).get(tag, {})
        cm = curr.get("memory", {}).get(tag, {})
        if bm and cm:
            print(f"Mem {tag:<16} RSS: {bm.get('VmRSS_MB','-')} -> {cm.get('VmRSS_MB','-')} MB   Pss: {bm.get('Pss_MB','-')} -> {cm.get('Pss_MB','-')} MB")
    for tag in ("desktop_open", "closed_idle"):
        bc = base.get("cpu", {}).get(tag, {})
        cc = curr.get("cpu", {}).get(tag, {})
        if bc and cc:
            print(f"CPU {tag:<16} {bc.get('cpuPct')}% -> {cc.get('cpuPct')}%  ({bc.get('cpuMs')}ms -> {cc.get('cpuMs')}ms)")


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--save-baseline", type=Path)
    ap.add_argument("--compare", type=Path)
    ap.add_argument("--save-json", type=Path)
    args = ap.parse_args()

    data = run_benchmark()
    print_summary(data, "AFTER" if args.compare else "BASELINE")

    if args.save_baseline:
        args.save_baseline.write_text(json.dumps(data, indent=2, ensure_ascii=False), encoding="utf-8")
        print(f"\nSaved baseline to {args.save_baseline}")
    if args.save_json:
        args.save_json.write_text(json.dumps(data, indent=2, ensure_ascii=False), encoding="utf-8")
        print(f"Saved JSON to {args.save_json}")
    if args.compare:
        base = json.loads(args.compare.read_text(encoding="utf-8"))
        print_comparison(base, data)


if __name__ == "__main__":
    main()
