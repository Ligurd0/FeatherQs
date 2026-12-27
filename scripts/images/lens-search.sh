#!/usr/bin/env bash
# Open a screenshot (or cropped region) directly in Google Lens via the default web browser.
#   lens-search.sh <image> [WxH+X+Y] [query]
# Google Lens ties vsrid sessions to the uploading client's cookies, so the browser itself
# submits a self-posting HTML form with the image embedded inline as a compact JPEG.
set -euo pipefail

img=${1:?usage: lens-search.sh <image> [WxH+X+Y] [query]}
crop_geom=${2:-}
query=${3:-}
[[ -s "$img" ]] || { echo "lens-search: no image at $img" >&2; exit 1; }

# Resolve default HTTPS browser explicitly so broken text/html MIME associations never hijack it.
desktop=""
if [[ -z "${BROWSER:-}" ]]; then
    desktop=$(xdg-mime query default x-scheme-handler/https 2>/dev/null || true)
    if [[ -z "$desktop" ]]; then
        desktop=$(xdg-settings get default-web-browser 2>/dev/null || true)
    fi
fi

is_flatpak=0
desktop_path=""
if [[ -n "$desktop" ]]; then
    for app_dir in \
        "/var/lib/flatpak/exports/share/applications" \
        "$HOME/.local/share/flatpak/exports/share/applications"; do
        if [[ -f "$app_dir/$desktop" ]]; then
            is_flatpak=1
            desktop_path="$app_dir/$desktop"
            break
        fi
    done
    if [[ -z "$desktop_path" ]]; then
        for app_dir in \
            "$HOME/.local/share/applications" \
            "/usr/local/share/applications" \
            "/usr/share/applications"; do
            if [[ -f "$app_dir/$desktop" ]]; then
                desktop_path="$app_dir/$desktop"
                break
            fi
        done
    fi
fi

if (( is_flatpak )); then
    dir="${XDG_CACHE_HOME:-$HOME/.cache}/quickshell/lens"
else
    dir="${XDG_RUNTIME_DIR:-/tmp}/quickshell/lens"
fi
mkdir -p -m 700 "$dir"
find "$dir" -maxdepth 1 -name 'lens-*.html' -mmin +3 -delete 2>/dev/null || true

# Single-pass crop + resize + sharp 4:4:4 JPEG in memory (avoids writing multi-MB intermediate PNGs).
if [[ -n "$crop_geom" ]]; then
    b64=$(magick "${img}[0]" -crop "$crop_geom" +repage -resize '1280x1280>' -strip -sampling-factor 4:4:4 -quality 90 JPG:- | base64 -w0)
else
    b64=$(magick "${img}[0]" -resize '1280x1280>' -strip -sampling-factor 4:4:4 -quality 90 JPG:- | base64 -w0)
fi
[[ -n "$b64" ]] || { echo "lens-search: failed to encode image" >&2; exit 1; }
query_b64=$(printf '%s' "$query" | base64 -w0)

umask 077
page=$(mktemp "$dir/lens-XXXXXXXX.html")

{
    printf '%s' '<!doctype html>
<html><head><meta charset="utf-8"><title>Google Lens</title>
<meta name="color-scheme" content="dark light">
<style>
  html, body { height: 100%; margin: 0; }
  body { display: grid; place-items: center; font: 15px system-ui, sans-serif;
         background: #f8f9fa; color: #5f6368; }
  @media (prefers-color-scheme: dark) { body { background: #14161c; color: #9aa0a6; } }
  .wrap { display: flex; align-items: center; gap: 12px; }
  .spin { width: 18px; height: 18px; border: 2px solid currentColor; border-right-color: transparent;
          border-radius: 50%; animation: r 0.7s linear infinite; opacity: 0.75; }
  @keyframes r { to { transform: rotate(360deg); } }
  form { display: none; }
</style></head>
<body>
<div class="wrap"><div class="spin" id="s"></div><span id="m">Uploading to Google Lens…</span></div>
<form id="f" method="POST" enctype="multipart/form-data"><input type="file" name="encoded_image" id="i" hidden></form>
<script>
try {
  const b64 = "'
    printf '%s' "$b64"
    printf '%s' '";
  const bin = atob(b64);
  const bytes = new Uint8Array(bin.length);
  for (let k = 0; k < bin.length; k++) bytes[k] = bin.charCodeAt(k);
  const dt = new DataTransfer();
  dt.items.add(new File([bytes], "snip.jpg", { type: "image/jpeg" }));
  const input = document.getElementById("i");
  input.files = dt.files;
  if (!input.files || input.files.length === 0) throw new Error("Could not attach image to form");
  const qB64 = "'
    printf '%s' "$query_b64"
    printf '%s' '";
  let qParam = "";
  if (qB64) {
    const qBin = atob(qB64);
    const qBytes = new Uint8Array(qBin.length);
    for (let k = 0; k < qBin.length; k++) qBytes[k] = qBin.charCodeAt(k);
    const qStr = new TextDecoder("utf-8").decode(qBytes).trim();
    if (qStr) qParam = "&q=" + encodeURIComponent(qStr);
  }
  const form = document.getElementById("f");
  form.action = "https://lens.google.com/v3/upload?ep=ccm&s=&st=" + Date.now() + qParam;
  form.submit();
} catch (err) {
  document.getElementById("s").style.display = "none";
  document.getElementById("m").textContent = "Google Lens upload failed: " + (err && err.message ? err.message : err);
}
</script>
</body></html>
'
} > "$page"

uri="file://$page"
opened=0
if [[ -n "${BROWSER:-}" ]]; then
    "$BROWSER" "$uri" >/dev/null 2>&1 &
    opened=1
elif [[ -n "$desktop" ]] && command -v gtk-launch >/dev/null 2>&1; then
    if gtk-launch "$desktop" "$uri" >/dev/null 2>&1; then
        opened=1
    fi
fi

if (( ! opened )) && [[ -n "$desktop_path" ]] && command -v gio >/dev/null 2>&1; then
    if gio launch "$desktop_path" "$uri" >/dev/null 2>&1; then
        opened=1
    fi
fi

if (( ! opened )); then
    for bin in firefox zen-browser chromium google-chrome-stable brave; do
        if command -v "$bin" >/dev/null 2>&1; then
            "$bin" "$uri" >/dev/null 2>&1 &
            opened=1
            break
        fi
    done
fi

if (( ! opened )); then
    xdg-open "$uri" >/dev/null 2>&1 &
fi

cleanup_delay="${LENS_CLEANUP_DELAY:-30}"
setsid -f sh -c 'sleep "$1"; rm -f "$2"' sh "$cleanup_delay" "$page" >/dev/null 2>&1 \
    || (sleep "$cleanup_delay" && rm -f "$page") >/dev/null 2>&1 &
