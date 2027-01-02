# Agent Guidelines for FeatherQs

## Invisible / Background Testing Only
- Always run all tests, benchmarks, and QML verification scripts out of the user's sight so they never pop up on screen, steal focus, tile into Hyprland/Niri, or interrupt parallel work.
- Prefer pure headless `ShellRoot { Item { ... } }` harnesses (no `Window`).
- Never run visible `Window { visible: true }` harnesses (for example `tests/settings_perf/verify_real_window.py`) unless the user explicitly asks to see a test window.
- When a Wayland surface or `FrameAnimation` vsync loop is required, use an invisible, click-through, non-focusing `PanelWindow` on `WlrLayer.Background`:
  - `exclusiveZone: 0`
  - `WlrLayershell.namespace: "quickshell:hidden_test"`
  - `WlrLayershell.layer: WlrLayer.Background`
  - `WlrLayershell.keyboardFocus: WlrKeyboardFocus.None`
  - `color: "transparent"`
  - `mask: Region {}`
  - Inner container with `opacity: 0.001`

## Quickshell Live Hot-Reload Safety
- Avoid introducing new inline `component Name: ...` declarations inside already-loaded QML files (Qt 6 / Quickshell hot-reload fails with `<Name> is not a type`); use built-in QtQuick primitives or separate component files instead.
- After QML edits, check `qs log -c FeatherQs` to confirm the live shell reloaded cleanly (`INFO: Configuration Loaded`).
