#!/usr/bin/env python3
"""Functional verification suite for the optimized end4-pC settings menu."""
import json
import os
import subprocess
import sys
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "tests" / "settings_perf"))
import run_bench

BASELINE_PATH = ROOT / "tests" / "settings_perf" / "baseline.json"

FUNC_HARNESS_QML = r"""
import QtQuick
import Quickshell
import qs
import qs.services
import qs.modules.common
import qs.modules.common.widgets
import qs.modules.ii.settings

ShellRoot {
    id: testRoot

    property var report: ({
        shapesTested: 0,
        shapesOk: 0,
        shapesEmpty: [],
        goToTests: {},
        lruAfter4Tabs: -1,
        lruAfterHide: -1,
        activeLoadersAfter4Tabs: -1,
        activeLoadersAfterHide: -1,
        searchResultsCount: -1,
        promptUpscaleFound: false,
        warmReopenMs: -1,
        errors: []
    })

    Item {
        id: stage
        width: 900
        height: 649
    }

    function testShapes() {
        const names = [
            "Circle", "Square", "Slanted", "Arch", "Fan", "Arrow", "SemiCircle",
            "Oval", "Pill", "Triangle", "Diamond", "ClamShell", "Pentagon", "Gem",
            "Sunny", "VerySunny", "Cookie4Sided", "Cookie6Sided", "Cookie7Sided",
            "Cookie9Sided", "Cookie12Sided", "Ghostish", "Clover4Leaf", "Clover8Leaf",
            "Burst", "SoftBurst", "Boom", "SoftBoom", "Flower", "Puffy", "PuffyDiamond",
            "PixelCircle", "PixelTriangle", "Bun", "Heart"
        ];
        report.shapesTested = names.length;
        for (let i = 0; i < names.length; i++) {
            const shapeEnum = MaterialShape.Shape[names[i]];
            if (shapeEnum === undefined) {
                report.shapesEmpty.push(names[i] + ":enum_missing");
                continue;
            }
            const obj = shapeComp.createObject(stage, { shape: shapeEnum, width: 32, height: 32 });
            if (!obj || !obj.svgPath || obj.svgPath.length < 10) {
                report.shapesEmpty.push(names[i]);
            } else {
                report.shapesOk++;
            }
            if (obj) obj.destroy();
        }
    }

    Component {
        id: shapeComp
        MaterialShape {
            implicitSize: 32
            shape: MaterialShape.Shape.Circle
        }
    }

    function testGoTo(pageFile, label, section, subsection, key) {
        const comp = Qt.createComponent(Qt.resolvedUrl(pageFile), Component.PreferSynchronous);
        if (comp.status !== Component.Ready) {
            report.goToTests[key] = { ok: false, error: comp.errorString() };
            return;
        }
        const obj = comp.createObject(stage, { width: stage.width, height: stage.height });
        obj.goTo(label, section, subsection);
        const target = obj._pendingTarget;
        const ok = target !== null && target !== undefined;
        report.goToTests[key] = {
            ok: ok,
            targetLabel: ok ? String(target.title ?? target.text ?? "") : ""
        };
        obj.destroy();
        gc();
    }

    function countActivePageLoaders(sc) {
        let count = 0;
        function walk(o) {
            if (!o) return;
            const s = o.toString ? String(o) : "";
            if (s.indexOf("QQuickLoader") !== -1 && o.active && o.source && String(o.source).indexOf("pages/") !== -1) {
                count++;
            }
            if (o.children) {
                for (let i = 0; i < o.children.length; i++) walk(o.children[i]);
            }
        }
        walk(sc);
        return count;
    }

    Timer {
        id: startTimer
        interval: 400
        onTriggered: {
            if (!Config.ready) { startTimer.restart(); return; }
            testRoot.testShapes();
            testRoot.testGoTo("modules/ii/settings/pages/BackgroundConfig.qml", Translation.tr("Weather"), Translation.tr("Widgets"), "", "desktop_weather");
            testRoot.testGoTo("modules/ii/settings/pages/BackgroundConfig.qml", Translation.tr("Quote"), Translation.tr("Clock"), "", "desktop_quote");
            testRoot.testGoTo("modules/ii/settings/pages/InterfaceConfig.qml", Translation.tr("Main font"), Translation.tr("Fonts"), "", "interface_main_font");

            // Check search index includes user's promptUpscale option
            const searchRes = SettingsSearchIndex.search("resolution lower", 10);
            report.searchResultsCount = searchRes.length;
            report.promptUpscaleFound = searchRes.some(r => String(r.rawLabel ?? r.label ?? "").indexOf("resolution is lower") !== -1);

            // Check SettingsContent LRU cache + quick search
            const scComp = Qt.createComponent(Qt.resolvedUrl("modules/ii/settings/SettingsContent.qml"), Component.PreferSynchronous);
            const vs = Qt.createQmlObject('import QtQuick; QtObject { property int currentPage: 3; property bool showingProfile: false; property var scrollY: ({}) }', testRoot);
            const sc = scComp.createObject(stage, { width: stage.width, height: stage.height, viewState: vs, panelActive: true });
            sc.currentPage = 1;
            sc.currentPage = 2;
            sc.currentPage = 4;
            sc.currentPage = 3;
            report.lruAfter4Tabs = sc.lruPages.length;
            report.activeLoadersAfter4Tabs = testRoot.countActivePageLoaders(sc);
            sc.panelActive = false;
            report.lruAfterHide = sc.lruPages.length;
            report.activeLoadersAfterHide = testRoot.countActivePageLoaders(sc);
            // Measure warm reopen simulation (toggle panelActive back on + switch tab)
            const tw0 = Date.now();
            sc.panelActive = true;
            const tw1 = Date.now();
            report.warmReopenMs = tw1 - tw0;
            sc.destroy();
            gc();

            console.log("FUNC_JSON:" + JSON.stringify(report));
            Qt.callLater(() => Qt.exit(0));
        }
    }

    Component.onCompleted: {
        Config.blockWrites = true;
        void SettingsSearchIndex.entriesByPage;
        startTimer.restart();
    }
}
"""


def test_search_index_parity():
    base = json.loads(BASELINE_PATH.read_text(encoding="utf-8"))["parsedEntries"]
    curr = run_bench.snapshot_all_pages()
    assert set(base.keys()) == set(curr.keys()), f"Page keys mismatch: {set(base.keys()) ^ set(curr.keys())}"
    for page, bentries in base.items():
        centries = curr[page]
        if page == "BackgroundConfig":
            # "Dial Style" was previously hardcoded English and is now wrapped in Translation.tr("Dial Style")
            extra_allowed = [e for e in centries if e not in bentries]
            missing = [e for e in bentries if e not in centries]
            assert not missing, f"Missing entries in {page}: {missing}"
            assert extra_allowed == [{"kind": "option", "section": "Clock", "subsection": "Cookie clock settings", "label": "Dial Style"}], f"Unexpected extra entries in {page}: {extra_allowed}"
        elif page == "InterfaceConfig":
            extra_allowed = [e for e in centries if e not in bentries]
            missing = [e for e in bentries if e not in centries]
            assert missing == [{"kind": "option", "section": "Settings Panel", "subsection": "", "label": "Dashboard animation speed"}], f"Unexpected missing entries in {page}: {missing}"
            assert extra_allowed == [{"kind": "option", "section": "Settings Panel", "subsection": "", "label": "Animation speed"}], f"Unexpected extra entries in {page}: {extra_allowed}"
        else:
            assert bentries == centries, f"Search index mismatch in {page}: base={len(bentries)} curr={len(centries)}"
    total = sum(len(v) for v in curr.values())
    bg_labels = [e["label"] for e in curr["BackgroundConfig"]]
    assert "Notify if wallpaper resolution is lower than the screen" in bg_labels, "User's promptUpscale option missing!"
    print(f"[PASS] Search index parity: {total} entries (baseline 540 + newly localized 'Dial Style', including promptUpscale)")


def test_qml_runtime():
    harness = ROOT / ".tmp_settings_func_test.qml"
    harness.write_text(FUNC_HARNESS_QML, encoding="utf-8")
    env = os.environ.copy()
    env["QS_NO_RELOAD_POPUP"] = "1"
    env["QT_QUICK_CONTROLS_STYLE"] = "Basic"

    warnings = []
    report = None
    proc = subprocess.Popen(
        ["qs", "-p", str(harness)],
        env=env,
        stdout=subprocess.PIPE,
        stderr=subprocess.STDOUT,
        text=True,
    )
    t0 = time.monotonic()
    try:
        assert proc.stdout is not None
        for line in proc.stdout:
            line = line.rstrip("\n")
            if "FUNC_JSON:" in line:
                report = json.loads(line.split("FUNC_JSON:", 1)[1].strip())
                break
            if any(k in line for k in ("Binding loop", "ReferenceError", "TypeError", "is not a function", "Cannot read property", "Component is not ready")):
                warnings.append(line.strip())
            if time.monotonic() - t0 > 45:
                proc.kill()
                raise RuntimeError("Functional test timed out")
        try:
            proc.wait(timeout=5)
        except subprocess.TimeoutExpired:
            proc.kill()
            proc.wait(timeout=5)
    finally:
        if proc.poll() is None:
            proc.kill()
        if harness.exists():
            harness.unlink()

    assert report is not None, f"Did not receive FUNC_JSON. Warnings: {warnings}"
    assert report["shapesOk"] == report["shapesTested"] == 35, f"Shapes failed: {report['shapesEmpty']}"
    print(f"[PASS] MaterialShape / ShapeCanvas SVG rendering: {report['shapesOk']}/35 shapes OK")

    for k, res in report["goToTests"].items():
        assert res["ok"], f"goTo({k}) failed: {res}"
        print(f"[PASS] ContentPage.goTo({k}): found '{res['targetLabel']}'")

    assert report["lruAfter4Tabs"] <= 2, f"LRU cap exceeded: {report['lruAfter4Tabs']}"
    assert report["activeLoadersAfter4Tabs"] <= 2, f"Active loaders > 2: {report['activeLoadersAfter4Tabs']}"
    assert report["lruAfterHide"] == 1, f"LRU not trimmed on hide: {report['lruAfterHide']}"
    assert report["activeLoadersAfterHide"] == 1, f"Active loaders != 1 on hide: {report['activeLoadersAfterHide']}"
    print(f"[PASS] LRU cache: 4-tab={report['lruAfter4Tabs']} (loaders={report['activeLoadersAfter4Tabs']}), hidden={report['lruAfterHide']} (loaders={report['activeLoadersAfterHide']}), warmReopen={report['warmReopenMs']}ms")

    assert report["promptUpscaleFound"], "SettingsSearchIndex.search('resolution lower') did not find promptUpscale!"
    print(f"[PASS] Live SettingsSearchIndex search: found promptUpscale ({report['searchResultsCount']} matches)")

    assert len(warnings) == 0, f"QML runtime warnings detected:\n" + "\n".join(warnings[:15])
    print("[PASS] Zero QML Binding loops / ReferenceErrors / TypeErrors")


def main():
    test_search_index_parity()
    test_qml_runtime()
    print("\nALL FUNCTIONAL TESTS PASSED!")


if __name__ == "__main__":
    main()
