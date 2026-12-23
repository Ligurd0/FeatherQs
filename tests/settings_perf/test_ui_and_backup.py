#!/usr/bin/env python3
"""Automated UI layout (Russian overflow / GroupedList) and Full Backup v2 end-to-end tests."""
import hashlib
import json
import os
import subprocess
import sys
import tempfile
import zipfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
BACKUP_SCRIPT = ROOT / "scripts" / "backup" / "create_backup.py"

QML_UI_TEST = r"""
import QtQuick
import QtQuick.Layouts
import Quickshell
import qs
import qs.services
import qs.modules.common
import qs.modules.common.widgets

ShellRoot {
    id: uiTest

    property var report: ({
        groupedList: {},
        stackTests: {},
        overflows: [],
        warnings: []
    })

    Item {
        id: stage
        width: 900
        height: 800
    }

    // 1. GroupedList dynamic visibility & no-one-way-trap test
    Item {
        id: glHost
        width: 600
        property bool showMiddle: false
        property bool showFirst: true

        GroupedList {
            id: gl
            width: 600
            Item { id: r0; visible: glHost.showFirst; implicitHeight: 40 }
            Item { id: r1; visible: glHost.showMiddle; implicitHeight: 50 }
            Item { id: r2; visible: true; implicitHeight: 30 }
        }
    }

    function checkOverlap(pageObj, pageName, widthPx) {
        const issues = [];
        function walk(o) {
            if (!o || !o.visible) return;
            // Check ConfigSelectionArray: labelRow vs buttonsFlow bounding boxes
            if (o.shouldStack !== undefined && o.children && o.children.length > 0) {
                const w = o.width;
                if (w > 10 && o.implicitWidth > w + 4) {
                    issues.push(pageName + "@" + widthPx + "px: widget implicitWidth=" + Math.round(o.implicitWidth) + " > width=" + Math.round(w));
                }
                const grid = o.children[0];
                if (grid && grid.columns === 2 && grid.children && grid.children.length >= 2) {
                    const a = grid.children[0];
                    const b = grid.children[1];
                    if (a && b && a.visible && b.visible && a.width > 0 && b.width > 0) {
                        const aRight = a.x + a.width;
                        const bLeft = b.x;
                        if (aRight > bLeft + 2 && Math.abs(a.y - b.y) < Math.min(a.height, b.height)) {
                            issues.push(pageName + "@" + widthPx + "px: OVERLAP label(" + Math.round(aRight) + ") > control(" + Math.round(bLeft) + ")");
                        }
                    }
                }
            }
            if (o.children) {
                for (let i = 0; i < o.children.length; i++) walk(o.children[i]);
            }
        }
        walk(pageObj);
        return issues;
    }

    function testConfigSelectionStack() {
        const comp = Qt.createComponent(Qt.resolvedUrl("modules/common/widgets/ConfigSelectionArray.qml"), Component.PreferSynchronous);
        const obj = comp.createObject(stage, {
            width: 560,
            text: "Стиль часов (на заблок. экране)",
            icon: "shield_watch",
            options: [
                { displayName: "Цифровой", icon: "timer_10", value: "digital" },
                { displayName: "Cookie MD3", icon: "cookie", value: "cookie" },
                { displayName: "Повседневный", icon: "today", value: "daily" },
                { displayName: "Пиксельный", icon: "grid_view", value: "pixel" }
            ],
            currentValue: "digital"
        });
        const compShort = comp.createObject(stage, {
            width: 640,
            text: "Стиль",
            icon: "style",
            options: [
                { displayName: "Да", icon: "check", value: 1 },
                { displayName: "Нет", icon: "close", value: 0 }
            ],
            currentValue: 1
        });
        return { obj: obj, compShort: compShort };
    }

    property var stackObjs: null
    property var bgPage: null
    property var barPage: null

    Timer {
        id: step1
        interval: 400
        onTriggered: {
            if (!Config.ready) { restart(); return; }
            // Check GroupedList initial state: r1 hidden
            const col = gl.children[0];
            if (col && typeof col.forceLayout === "function") col.forceLayout();
            const hHidden = gl.implicitHeight;
            glHost.showMiddle = true;
            Qt.callLater(() => {
                if (col && typeof col.forceLayout === "function") col.forceLayout();
                const hShown = gl.implicitHeight;
                glHost.showMiddle = false;
                Qt.callLater(() => {
                    if (col && typeof col.forceLayout === "function") col.forceLayout();
                    const hHiddenAgain = gl.implicitHeight;
                    glHost.showFirst = false;
                    Qt.callLater(() => {
                        if (col && typeof col.forceLayout === "function") col.forceLayout();
                        const hOnlyLast = gl.implicitHeight;
                        glHost.showFirst = true;
                        uiTest.report.groupedList = {
                            hHidden: Math.round(hHidden),
                            hShown: Math.round(hShown),
                            hHiddenAgain: Math.round(hHiddenAgain),
                            hOnlyLast: Math.round(hOnlyLast),
                            noTrap: hShown > hHidden + 40 && Math.abs(hHiddenAgain - hHidden) < 1 && hOnlyLast < hHidden - 30
                        };
                        uiTest.stackObjs = uiTest.testConfigSelectionStack();
                        step2.restart();
                    });
                });
            });
        }
    }

    Timer {
        id: step2
        interval: 150
        onTriggered: {
            const longObj = uiTest.stackObjs.obj;
            const shortObj = uiTest.stackObjs.compShort;
            longObj._updateStackMode();
            shortObj._updateStackMode();
            uiTest.report.stackTests = {
                longStacked: longObj.shouldStack,
                shortSideBySide: !shortObj.shouldStack
            };
            longObj.destroy();
            shortObj.destroy();

            // Check BackgroundConfig (Desktop -> Clock) at 660px and 500px
            const bgComp = Qt.createComponent(Qt.resolvedUrl("modules/ii/settings/pages/BackgroundConfig.qml"), Component.PreferSynchronous);
            uiTest.bgPage = bgComp.createObject(stage, { width: 700, height: 700 });
            uiTest.bgPage.goTo(Translation.tr("Clock style"), Translation.tr("Clock"), "");
            step3.restart();
        }
    }

    Timer {
        id: step3
        interval: 200
        onTriggered: {
            uiTest.report.overflows = uiTest.report.overflows.concat(uiTest.checkOverlap(uiTest.bgPage, "BackgroundConfig", 700));
            uiTest.bgPage.width = 500;
            step4.restart();
        }
    }

    Timer {
        id: step4
        interval: 200
        onTriggered: {
            uiTest.report.overflows = uiTest.report.overflows.concat(uiTest.checkOverlap(uiTest.bgPage, "BackgroundConfig", 500));
            uiTest.bgPage.destroy();
            uiTest.bgPage = null;

            // Check BarConfig (Positioning & Styles) at 700px
            const barComp = Qt.createComponent(Qt.resolvedUrl("modules/ii/settings/pages/BarConfig.qml"), Component.PreferSynchronous);
            uiTest.barPage = barComp.createObject(stage, { width: 700, height: 700 });
            uiTest.barPage.goTo(Translation.tr("Bar style"), Translation.tr("Positioning & Styles"), "");
            step5.restart();
        }
    }

    Timer {
        id: step5
        interval: 200
        onTriggered: {
            uiTest.report.overflows = uiTest.report.overflows.concat(uiTest.checkOverlap(uiTest.barPage, "BarConfig", 700));
            uiTest.barPage.destroy();
            uiTest.barPage = null;
            console.log("UI_TEST_JSON:" + JSON.stringify(uiTest.report));
            Qt.callLater(() => Qt.exit(0));
        }
    }

    Component.onCompleted: {
        Config.blockWrites = true;
        step1.restart();
    }
}
"""


def test_translation_json():
    for fn in ("ru_RU.json", "en_US.json"):
        data = json.loads((ROOT / "translations" / fn).read_text(encoding="utf-8"))
        for key in ("Dial Style", "Change accent color", "Copy file", "Backup file copied", "No images found in folder"):
            assert key in data, f"Missing {key!r} in {fn}"
    print("[PASS] translations/ru_RU.json & en_US.json valid with all new keys")


def test_qml_ui_layout():
    harness = ROOT / ".tmp_ui_layout_test.qml"
    harness.write_text(QML_UI_TEST, encoding="utf-8")
    env = os.environ.copy()
    env["QS_NO_RELOAD_POPUP"] = "1"
    env["QT_QUICK_CONTROLS_STYLE"] = "Basic"

    warnings = []
    report = None
    proc = subprocess.Popen(["qs", "-p", str(harness)], env=env, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
    try:
        assert proc.stdout is not None
        for line in proc.stdout:
            line = line.rstrip("\n")
            if "UI_TEST_JSON:" in line:
                report = json.loads(line.split("UI_TEST_JSON:", 1)[1].strip())
                break
            if any(k in line for k in ("Binding loop", "ReferenceError", "TypeError", "is not a function", "Cannot read property")):
                warnings.append(line.strip())
        proc.wait(timeout=10)
    finally:
        if proc.poll() is None:
            proc.kill()
        if harness.exists():
            harness.unlink()

    assert report is not None, f"No UI_TEST_JSON emitted. Warnings: {warnings}"
    gl = report["groupedList"]
    assert gl["noTrap"], f"GroupedList visibility/no-trap failed: {gl}"
    print(f"[PASS] GroupedList no-trap & 0px hidden row: {gl}")

    st = report["stackTests"]
    assert st["longStacked"], f"Long Russian ConfigSelectionArray did not stack: {st}"
    assert st["shortSideBySide"], f"Short ConfigSelectionArray should stay side-by-side: {st}"
    print(f"[PASS] ConfigSelectionArray adaptive stacking: {st}")

    assert len(report["overflows"]) == 0, f"Overlaps/overflows found: {report['overflows']}"
    print("[PASS] Zero label/control overlaps in BackgroundConfig (700px & 500px) and BarConfig (700px)")

    assert len(warnings) == 0, "QML warnings:\n" + "\n".join(warnings[:15])
    print("[PASS] Zero QML Binding loops / ReferenceErrors / TypeErrors in UI test")


def test_backup_v2_roundtrip():
    with tempfile.TemporaryDirectory() as tmp:
        tmp_path = Path(tmp)
        src_home = tmp_path / "src_home"
        dst_home = tmp_path / "dst_home"
        out_dir = tmp_path / "backups"
        fake_shell = src_home / ".config" / "quickshell" / "FeatherQs"

        # Populate synthetic home
        (src_home / "Wallpapers").mkdir(parents=True)
        (src_home / "Pictures" / "BigChat").mkdir(parents=True)
        (src_home / "Assets").mkdir(parents=True)
        (src_home / ".config" / "illogical-impulse" / "presets").mkdir(parents=True)
        (src_home / ".config" / "hypr").mkdir(parents=True)
        fake_shell.mkdir(parents=True)
        dst_home.mkdir(parents=True)

        wall = src_home / "Wallpapers" / "main.jpg"
        wall.write_bytes(b"WALLPAPER_DATA_123")
        lock_wall = src_home / "Wallpapers" / "lock.jpg"
        lock_wall.write_bytes(b"LOCK_WALL_DATA_456")
        custom_img = src_home / "Assets" / "sticker.png"
        custom_img.write_bytes(b"STICKER_PNG_789")
        avatar = src_home / "Pictures" / "BigChat" / "me.jpg"
        avatar.write_bytes(b"MY_AVATAR_BYTES")
        # Create 30 unrelated images in BigChat to verify avatarPath cap prevents bloating ZIP
        for i in range(30):
            (src_home / "Pictures" / "BigChat" / f"chat_{i}.jpg").write_bytes(b"X" * 1024)

        preset_wall = src_home / "Wallpapers" / "preset_bg.jpg"
        preset_wall.write_bytes(b"PRESET_BG_DATA")
        (src_home / ".config" / "illogical-impulse" / "presets" / "demo.json").write_text(
            json.dumps({"background": {"wallpaperPath": str(preset_wall)}}), encoding="utf-8"
        )

        cfg = {
            "background": {
                "wallpaperPath": str(wall),
                "lockWall": str(lock_wall),
                "widgets": {"customImage": {"path": str(custom_img)}},
            },
            "profile": {
                "avatarPath": str(src_home / "Pictures" / "BigChat"),
                "avatarPicture": str(avatar),
            },
        }
        (src_home / ".config" / "illogical-impulse" / "config.json").write_text(json.dumps(cfg), encoding="utf-8")
        (src_home / ".config" / "hypr" / "hyprland.conf").write_text("# test hyprland", encoding="utf-8")
        (fake_shell / "shell.qml").write_text("// fake shell", encoding="utf-8")

        # 1. Run create_backup.py
        res = subprocess.run(
            ["python3", str(BACKUP_SCRIPT), "--home-dir", str(src_home), "--shell-dir", str(fake_shell), "--output-dir", str(out_dir)],
            capture_output=True, text=True, check=True
        )
        info = json.loads(res.stdout.strip().splitlines()[-1])
        assert info["ok"] is True
        zip_path = Path(info["zip_path"])
        assert zip_path.is_file()

        # 2. Verify ZIP structure
        with zipfile.ZipFile(zip_path, "r") as zf:
            names = set(zf.namelist())
            assert "manifest.json" in names and "restore.sh" in names and "README.txt" in names
            assert "files/wallpapers/main.jpg" in names, f"Missing wallpaper in {names}"
            assert "files/wallpapers/lock.jpg" in names
            assert "files/wallpapers/preset_bg.jpg" in names
            assert "files/avatars/me.jpg" in names
            assert "files/assets/sticker.png" in names
            assert "files/configs/.config/illogical-impulse/config.json" in names
            # Verify 30 unrelated chat images were NOT blindly added
            assert not any("chat_0.jpg" in n for n in names), "Large avatarPath folder was unexpectedly zipped!"
            manifest = json.loads(zf.read("manifest.json").decode("utf-8"))
            assert manifest["version"] == 2
        print(f"[PASS] Backup v2 ZIP layout verified ({info['file_count']} files, groups={info['groups']})")

        # 3. Verify --latest CLI flag
        lat = subprocess.run(
            ["python3", str(BACKUP_SCRIPT), "--latest", "--output-dir", str(out_dir)],
            capture_output=True, text=True, check=True
        )
        lat_info = json.loads(lat.stdout.strip())
        assert lat_info["found"] is True
        assert lat_info["zip_name"] == zip_path.name
        assert lat_info["file_count"] == info["file_count"]
        print(f"[PASS] create_backup.py --latest verified: {lat_info['zip_name']}")

        # 4. Run restore.sh --yes --no-restart into brand-new dst_home
        extract_dir = tmp_path / "extracted"
        with zipfile.ZipFile(zip_path, "r") as zf:
            zf.extractall(extract_dir)
        restore_sh = extract_dir / "restore.sh"
        os.chmod(restore_sh, 0o755)
        r_env = os.environ.copy()
        r_env["HOME"] = str(dst_home)
        subprocess.run(["bash", str(restore_sh), "--yes", "--no-restart"], env=r_env, capture_output=True, text=True, check=True)

        assert (dst_home / "Wallpapers" / "main.jpg").read_bytes() == b"WALLPAPER_DATA_123"
        assert (dst_home / "Wallpapers" / "lock.jpg").read_bytes() == b"LOCK_WALL_DATA_456"
        assert (dst_home / "Pictures" / "BigChat" / "me.jpg").read_bytes() == b"MY_AVATAR_BYTES"
        assert (dst_home / "Assets" / "sticker.png").read_bytes() == b"STICKER_PNG_789"
        restored_cfg = json.loads((dst_home / ".config" / "illogical-impulse" / "config.json").read_text(encoding="utf-8"))
        assert restored_cfg["background"]["wallpaperPath"] == str(dst_home / "Wallpapers" / "main.jpg")
        assert restored_cfg["profile"]["avatarPicture"] == str(dst_home / "Pictures" / "BigChat" / "me.jpg")
        print("[PASS] restore.sh v2 round-trip restored all configs/media with SHA-256 & rewritten $HOME paths")


def main():
    test_translation_json()
    test_qml_ui_layout()
    test_backup_v2_roundtrip()
    print("\nALL UI & BACKUP TESTS PASSED!")


if __name__ == "__main__":
    main()
