<div align="center">

<!-- Uncomment once logo-dark.png and logo-light.png are added to assets/images/
<picture>
  <source media="(prefers-color-scheme: dark)" srcset="assets/images/logo-dark.png">
  <source media="(prefers-color-scheme: light)" srcset="assets/images/logo-light.png">
  <img alt="FeatherQs" src="assets/images/logo-dark.png" width="140">
</picture>
-->

# FeatherQs

A fork of [end4-pC](https://github.com/pctrade/end4-pC)<br>
Customized by [Ligurd](https://github.com/Ligurd0/)

<p>
  <a href="LICENSE"><img src="https://img.shields.io/badge/License-GPL--3.0-blue.svg" alt="License: GPL-3.0" /></a>
  <img src="https://img.shields.io/badge/Version-Beta%200.1-informational" alt="Version: Beta 0.1" />
  <!-- Uncomment and replace YOUR_CHANNEL once ready:
  <a href="https://t.me/YOUR_CHANNEL"><img src="https://img.shields.io/badge/Telegram-Channel-26A5E4?logo=telegram&logoColor=white" alt="Telegram" /></a>
  -->
</p>

</div>

---

## What is FeatherQs?

FeatherQs is a Quickshell config focused on lightness, responsiveness, and optimization - without sacrificing appearance.
The goal is a clean, solid desktop shell that stays fast and easy on system resources.
Core features have been reworked and refactored for a better UX, lower system overhead, and improved battery life.

**Design direction:** a clean, modern, minimalist Material 3 Expressive-inspired design.

---

## Key changes

**New:**
- Mornye-like player
- Circle to search feature
- Live-wallpaper selector
- Built-in backup
- Bar clock customization

A bunch of other optimizations and fixes (check [ChangeLog](ChangeLog.md)).

---

## Showcase

<table>
  <tr>
    <td align="center" width="50%">
      <img src="screenshots/1.png" alt="Music player" width="100%" /><br>
      <sub><b>1. Music player</b></sub>
    </td>
    <td align="center" width="50%">
      <img src="screenshots/2.png" alt="Circle-to-search feature" width="100%" /><br>
      <sub><b>2. Circle-to-search feature</b></sub>
    </td>
  </tr>
  <tr>
    <td align="center" width="50%">
      <img src="screenshots/3.png" alt="Reworked settings" width="100%" /><br>
      <sub><b>3. Reworked settings</b></sub>
    </td>
    <td align="center" width="50%">
      <img src="screenshots/4.png" alt="Live wallpaper selector" width="100%" /><br>
      <sub><b>4. Live wallpaper selector</b></sub>
    </td>
  </tr>
</table>

---

## Installation

1. **Install `dots-hyprland` dependencies**
   ```bash
   git clone https://github.com/end-4/dots-hyprland.git
   cd dots-hyprland
   ./setup install
   ```

2. **Clone FeatherQs to your Quickshell config directory**
   ```bash
   git clone https://github.com/Ligurd0/FeatherQs.git ~/.config/quickshell/FeatherQs
   ```

3. **Install extra FeatherQs dependencies** (RapidOCR / Screen Translator, live wallpapers, preset tools):
   ```bash
   bash ~/.config/quickshell/FeatherQs/install.sh
   ```

4. **Start FeatherQs**
   ```bash
   killall qs 2>/dev/null; qs -c FeatherQs > /dev/null 2>&1 & disown
   ```

5. **Set as default shell on startup** — add the following line to your Hyprland Lua config (e.g., `~/.config/hypr/hyprland/env.lua` or `~/.config/hypr/hyprland/keybinds.lua`):
   ```lua
   hl.env("qsConfig", "FeatherQs")
   ```

---

## Updating

- **One-click:** open **Settings → Dashboard / About** and click **Update Dots**.
- **Manual:**
  ```bash
  cd ~/.config/quickshell/FeatherQs && git pull
  killall qs 2>/dev/null; qs -c FeatherQs > /dev/null 2>&1 & disown
  ```

---

## Credits & License

- [end-4](https://github.com/end-4) - creator of the original [dots-hyprland](https://github.com/end-4/dots-hyprland) / `illogical-impulse` shell.
- [pctrade](https://github.com/pctrade) - author of the [end4-pC](https://github.com/pctrade/end4-pC) fork that FeatherQs is built upon.

Licensed under the [GPL-3.0 License](LICENSE).
