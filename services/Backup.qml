pragma Singleton
pragma ComponentBehavior: Bound

import QtQuick
import Quickshell
import Quickshell.Io
import qs
import qs.modules.common
import qs.modules.common.functions

Singleton {
    id: root

    property bool running: false
    readonly property string backupDir: `${FileUtils.trimFileProtocol(Directories.home)}/Backups/end4-pC`
    readonly property string scriptPath: FileUtils.trimFileProtocol(Quickshell.shellPath("scripts/backup/create_backup.py"))
    readonly property string shellDir: FileUtils.trimFileProtocol(Quickshell.shellPath(""))

    property string lastZipPath: ""
    property string lastZipName: ""
    property int lastFileCount: 0
    property double lastSizeBytes: 0
    property var lastGroups: ({})
    property string lastError: ""

    function formatBytes(bytes) {
        if (!bytes || bytes <= 0) return "0 B";
        const units = ["B", "KB", "MB", "GB"];
        let idx = 0;
        let val = bytes;
        while (val >= 1024 && idx < units.length - 1) {
            val /= 1024;
            idx++;
        }
        return (idx === 0 ? Math.round(val) : val.toFixed(1)) + " " + units[idx];
    }

    function restoreCommand() {
        if (root.lastZipPath === "") return "";
        const escaped = root.lastZipPath.replace(/'/g, "'\\''");
        return `bash -c 'd=$(mktemp -d) && unzip -q "${escaped}" -d "$d" && bash "$d/restore.sh"; rm -rf "$d"'`;
    }

    function copyRestoreCommand() {
        const cmd = root.restoreCommand();
        if (cmd === "") return;
        Quickshell.clipboardText = cmd;
        Quickshell.execDetached([
            "notify-send",
            "-a", "Backup",
            Translation.tr("Restore command copied"),
            cmd
        ]);
    }

    function openBackupFolder() {
        Quickshell.execDetached([
            "bash", "-c",
            `mkdir -p '${StringUtils.shellSingleQuoteEscape(root.backupDir)}' && xdg-open '${StringUtils.shellSingleQuoteEscape(root.backupDir)}'`
        ]);
    }

    function createBackup() {
        if (root.running) return;
        root.running = true;
        root.lastError = "";
        backupProc.command = [
            "python3",
            root.scriptPath,
            "--output-dir", root.backupDir,
            "--shell-dir", root.shellDir
        ];
        backupProc.running = true;
    }

    Process {
        id: backupProc
        stdout: StdioCollector { id: backupOut }
        stderr: StdioCollector { id: backupErr }
        onExited: code => {
            root.running = false;
            const outText = backupOut.text.trim();
            if (code !== 0 || outText.length === 0) {
                root.lastError = backupErr.text.trim() || Translation.tr("Failed to create backup");
                Quickshell.execDetached([
                    "notify-send",
                    "-u", "critical",
                    "-a", "Backup",
                    Translation.tr("Backup failed"),
                    root.lastError
                ]);
                return;
            }
            try {
                const lines = outText.split("\n");
                const data = JSON.parse(lines[lines.length - 1]);
                root.lastZipPath = data.zip_path ?? "";
                root.lastZipName = data.zip_name ?? "";
                root.lastFileCount = data.file_count ?? 0;
                root.lastSizeBytes = data.size_bytes ?? 0;
                root.lastGroups = data.groups ?? ({});
                root.lastError = "";
                Quickshell.execDetached([
                    "notify-send",
                    "-a", "Backup",
                    Translation.tr("Backup created"),
                    Translation.tr("Saved to %1 (%2, %3 files)")
                        .arg(root.lastZipPath)
                        .arg(root.formatBytes(root.lastSizeBytes))
                        .arg(root.lastFileCount)
                ]);
            } catch (e) {
                root.lastError = String(e);
                Quickshell.execDetached([
                    "notify-send",
                    "-u", "critical",
                    "-a", "Backup",
                    Translation.tr("Backup failed"),
                    root.lastError
                ]);
            }
        }
    }
}
