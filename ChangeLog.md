# Beta 0.1
Status: In progress
Date started: 20.12.2026
Date realesed: -

## Key changes:
### New:
- Live wallpaper selector and dedicated live wallpaper settings
- Tablet mode with auto-rotation, touch edge gestures, and automatic on-screen keyboard
- Configuration backup tool (`Settings > Profile`)
- Network speed monitoring and customizable bar clock
- Blur and color caching for faster wallpaper switching
- Adaptive desktop widget colors and loading placeholders
- Quick search inside Settings

### Reworked:
- Music player (Mornye-like design with synced lyrics and track quality badge)
- Caffeine mode (keeps laptop awake even with the lid closed)
- Sleep and wake transitions (smoother OLED-friendly fade)
- Static and live wallpaper transitions
- Lock screen (smoother transitions, embedded touch keyboard, and live wallpaper freeze/resume)
- Screen recording (accurate Night Light colors and hardware acceleration)

### Optimized:
- Settings menu (faster opening and lower memory usage)
- Lock screen and wallpaper transitions
- Search, overview, bar, and blur effects
- Background services and battery life

## Full changelog:
### New:
- **Mornye-style media player & synced lyrics** (`MediaControls`, `MornyePlayerCard`, `MornyeLyricsPane`, `MornyeSeekSlider`, `MornyeColorScheme`, `LyricsService`, `scripts/lyrics/`): cover-art-derived color palette, stable cover caching, audio track quality detection via local files and Mornye SQLite DBs (`track_quality.py`, `mornye_lookup.py`), word-by-word and line-synced lyrics with spring-damped staggered scroll cascade, backing vocals reveal, instrumental gap indicators, scrub sync, and click-to-seek.
- **Live wallpapers & unified wallpaper selector** (`LiveWallpaper`, `LiveWallpaperGrid`, `IncomingLiveTransition`, `scripts/colors/livewallpaper.sh`, `scripts/thumbnails/live-thumbnails.sh`, `scripts/colors/live-avg-blur.sh`): Live Wallpaper tab with cached video thumbnails/previews, QML wallpaper selector IPC (`wallpaperSelector.toggleQml`) and shortcut (`wallpaperSelectorQmlToggle`), plus dedicated live wallpaper settings (`stopOnPowerSaver`, `stopOnLock`, `pauseOnBattery`, `pauseBelowPercent`, and cached temporal-average `staticBlur`).
- **Wallpaper blur, color & theme caching** (`WallpaperCache`, `scripts/lib/wallpaper-cache.py`, `WallpaperColorSampler`, `scripts/images/wallpaper_grid.py`): persistent disk cache for adaptive-width lossless WebP blurs, gzipped theme bundles, blur index, and 32×18 wallpaper color grids (`cacheBlurAndColors` toggle), plus toggleable low-resolution upscale notification (`promptUpscale`).
- **Tablet Mode, Touch Edge Gestures & automatic Touch OSK** (`TabletMode`, `TouchOsk`, `TouchEdgeGestures`, `scripts/touch/touch_osk_watcher.c`): Classic and Android sidebar quick toggles for Tablet Mode with auto-rotation (`auto-rotate.sh` / `iio-sensor-proxy`), native Wayland `input-method-unstable-v2` + evdev C daemon for automatic touch OSK open/close, edge swipe gestures, OSK scale and Fn-row settings, touch popup dismissal, and embedded lockscreen touch OSK.
- **Configuration Backup & Profile settings page** (`Backup`, `scripts/backup/create_backup.py`, `Profile.qml`): integrity-verified ZIP backups of FeatherQs, Hyprland, and companion configs (GTK/Qt, Matugen, terminals, shell configs, assets) saved to `~/Backups/FeatherQs` with latest backup info in `Settings > Profile`.
- **Bar Network monitoring & customizable Bar Clock** (`Resources.qml`, `ResourcesPopup.qml`, `ResourceUsage.qml`, `ClockWidget.qml`, `BarConfig.qml`): live network upload/download rate and session totals in the bar (`alwaysShowNetwork`) and reorderable resource popup cards (`ram`, `swap`, `cpu`, `disk`, `network`); bar clock styles (`default`, `digital`, `pill`, `pixel`), weekday/seconds toggles, animated time change, custom color, and variable font settings (family, weight, size, width, roundness).
- **Adaptive desktop widget colors & loading placeholders** (`WidgetCard`, `TextPlaceholder`, `ColorUtils`, `AbstractBackgroundWidget`): local wallpaper luminance/color sampling behind translucent/glass widgets for automatic contrast-safe colors, plus animated skeleton placeholders while widget data loads.
- **Settings Quick Search & performance test suite** (`SettingsContent.qml`, `tests/settings_perf/`): built-in lightweight Quick Search bar with lazy results dropdown, plus automated settings benchmark, functional, UI, and backup verification tests.

### Reworked:
- **Caffeine / Idle inhibitor** (`Idle.qml`, `Persistent.qml`): writes runtime `$XDG_RUNTIME_DIR/quickshell-caffeine-active` flag so the laptop stays running even when the lid is closed, with persistent state sync across restarts.
- **OLED-friendly Sleep & Wake transitions** (`SleepTransition`, `scripts/sleep/sleep_inhibitor.py`, `scripts/sleep/display_fade.py`, `Session.qml`): systemd-logind delay sleep inhibitor streaming `PrepareForSleep` events paired with perceptually eased hardware backlight + Hyprsunset gamma fading and smooth curtain animations.
- **Multi-layer Wallpaper & Live Wallpaper transitions** (`WallpaperTransitionLayer`, `Background.qml`, `CenteredWallpaper.qml`, `shaders/`): parallel layered transition stack with alpha-compatible `Doom`, `crt`, `glitch`, and `pixelate` shaders; embedded per-layer live video players (`pinAsBase`/`pinForHandoff`) below widgets for seamless static↔live and dual-live handoffs via QtMultimedia + mpvpaper IPC `loadfile`; transparent centered wallpaper backdrop option (`centeredWallpaperTransparent`) and separate desktop/lock animations.
- **Lockscreen UX & transitions** (`Lock.qml`, `LockSurface.qml`, `LockContext.qml`, `LockScreen.qml`): two-stage battery-aware live wallpaper freeze/stop with unlock pre-warming for instant resume, smooth toolbar reveal/sleep-hide transitions, keyboard layout indicator, user avatar/username header, and swipe-down-dismissible embedded touch OSK.
- **Screen Recording** (`scripts/videos/record.sh`): exact Hyprsunset CTM color-temperature/gamma compensation (Tanner Helland formula), even-dimension region alignment, and automatic VAAPI hardware encoder detection.
- **Bar, Overview, Notifications & Sidebar UX** (`Workspaces.qml`, `NotificationPopup.qml`, `SidebarRight.qml`, `Overview.qml`, `ScreenFrame.qml`, `DesktopMenu.qml`): interactive workspace drag/hover preview, compact bar modes, center-only bar overlap behavior, multi-position notification popups, smoother panel transitions, and updated settings titles, descriptions, and EN/RU translations.
- **Project branding & updater** (`README.md`, `DotsUpdater.qml`, `Backup.qml`, translations): rebranded fork from `end4-pC` to **FeatherQs** by Ligurd, updated updater repo URL to `Ligurd0/FeatherQs`, rewrote `README.md`, and removed `README.ja.md`.

### Refactored:
- **Live & static wallpaper pipeline** (`LiveWallpaper.qml`, `livewallpaper.sh`, `switchwall.sh`, `MaterialThemeLoader.qml`): unified wallpaper switching with single-flight debounced `switchwall.sh`, detached background jobs, and consolidated blur/theme generation.
- **Settings pages & common UI primitives** (`ContentSection.qml`, `SettingsContent.qml`, `StyledText.qml`, `AnimatedStyledText.qml`, `ShapeCanvas.qml`, `material-shapes.js`, all settings pages): migrated heavy settings sections to viewport-driven lazy loading with height caching, split text animations out of `StyledText` into opt-in `AnimatedStyledText`, and replaced software Canvas 2D painting in `ShapeCanvas` with GPU-accelerated Qt Quick Shapes.
- **Mornye lookup & lyrics scripts** (`scripts/lyrics/mornye_lookup.py`, `scripts/lyrics/lyrics.py`, `scripts/lyrics/track_quality.py`, `services/LyricsService.qml`): extracted shared lazy read-only SQLite lookup helpers and unified player-scoped quality/lyrics resolution.

### Optimized:
- **Settings panel**: bounded LRU page cache (max 2 materialized pages while open, trimmed to 1 in warm standby), viewport-driven lazy sections, lazy-instantiated `RippleButton` ripples, GPU `ShapeCanvas`, and on-demand loading of icon/cursor/font lists in `SystemAppearance`.
- **Significant settings optimization** (`SettingsContent.qml`, `SettingsSearchIndex.qml`, `ContentSection.qml`, `ContentPage.qml`, `DateTime.qml`, `ServicesConfig.qml`, `WorldMap.qml`, `GeneralConfig.qml`): fixed `ContentSection` pre-layout eager materialization (`y === 0` before `ColumnLayout` placement) and added `_alive` destruction guard for `Qt.callLater`; removed `evict*` dead properties; eliminated `SettingsSearchIndex.searchResults` binding loop via non-notifying `_cache` + `revision`; moved `WorldMap` into the lazy Weather section and gated its 3 marker animations on visibility; gated `DateTime` 1-second ticks while Settings is open on `secondPrecision`; removed redundant time-preview `Timer` in `GeneralConfig.qml`. Cutting cold-open time by 16–60%, 4-tab QObjects from 15,477 → 2,117, RSS/PSS by ~125 MB, and idle CPU by ~68–78%.
- **Background services & battery life**: fixed `DateTime` 10 ms `/proc/uptime` polling to visibility-gated 60 s updates with minute-precision `SystemClock`; added sleep-aware gating and consumer-counted polling to `Battery`, `ResourceUsage`, `Weather`, `Network`, and `TextPlaceholder`; lazy-loaded optional `Football` and `Updates` services in `shell.qml`; tuned `mpvpaper` flags (`vaapi`-first, `rgba8`, `gpu-dumb-mode`, disabled Lua/ytdl/terminal, 2 decode threads, smaller demuxer buffers).
- **UI rendering, blur, overview & lyrics**: tiny 2×128 1D gradient FBO (~1 KB) and precomputed word stop times + adaptive gap timers in `MornyeLyricsPane`; lazy panel mounting (`panelLoaded`) and pre-flattened keybind index in `Overview`/`LauncherSearch`/`SidebarRight`; adaptive-width lossless WebP blurs, gzipped theme bundles, and persistent blur/grid caches in `WallpaperCache`/`FastBlurred`.

### Fixed:
- **Music player metadata & lyrics sync**: scoped Mornye DB quality lookups to Mornye and local-file tracks (`--no-mornye`), fixed `previous()` lyrics resync, synced lyrics on `baseTimeChanged`, and guarded seek-bar updates to the active lyrics player.
- **Live wallpaper IPC & lockscreen**: fixed Python 3.14 `SocketIO` timeout poisoning in `livewallpaper.sh`, tuned IPC handoff lead time, eliminated rapid-switch stop-frames, and fixed lockscreen solid-color flicker.
- **Locale, config & compositor edge cases**: forced `LC_NUMERIC=C` in `scripts/videos/record.sh`, fixed Hyprsunset identity-mode detection (`Hyprsunset.qml`), respected `Config.blockWrites`, and synced virtual keyboard layouts when OSK opens (`HyprlandXkb.qml`).
- **Settings visual & layout bugs** (`Settings.qml`, `SettingsContent.qml`, `NavigationRailButton.qml`, `NavigationRailTabArray.qml`, `ConfigSelectionArray.qml`, `ColorSelectionArray.qml`, `ConfigComboBox.qml`, `ConfigSlider.qml`, `ConfigSwitch.qml`, `ConfigRow.qml`, `ConfigTextArea.qml`, `PresetsCard.qml`, `InterfaceConfig.qml`, `BackgroundConfig.qml`, `BarConfig.qml`, `GeneralConfig.qml`, `HyprlandConfig.qml`, `About.qml`, `Profile.qml`, `translations/`): dedicated opaque search header and result cards with keyboard navigation and localized empty state; widened expanded nav rail (`212` → `224`) and removed `Layout.maximumWidth: 92` so uptime is no longer truncated; fixed right-shifted Left Sidebar selection arrays and widened Hot Corners comboboxes in `InterfaceConfig.qml`; moved window drag handle behind content (`z: 0`) so top controls remain clickable; centered minimal nav rail icons; added borders on dark color swatches, disabled opacity states, single-line vs multiline `ConfigTextArea` wrapping with visible placeholder, localized `PresetsCard` buttons with `Image.Error` fallback icon, and responsive 1–2 column preset cards.
