#!/usr/bin/env python3
"""Sample a wallpaper image into a compact cols x rows RGB grid matching PreserveAspectCrop."""

import argparse
import json
import os
import sys


def strip_file_prefix(path: str) -> str:
    if path.startswith("file://"):
        return path[7:]
    return path


def crop_params(orig_w: int, orig_h: int, sw: int, sh: int):
    if orig_w <= 0 or orig_h <= 0 or sw <= 0 or sh <= 0:
        return 0, 0, orig_w, orig_h
    scale = max(sw / orig_w, sh / orig_h)
    crop_w = min(float(orig_w), sw / scale)
    crop_h = min(float(orig_h), sh / scale)
    x0 = max(0.0, (orig_w - crop_w) / 2.0)
    y0 = max(0.0, (orig_h - crop_h) / 2.0)
    return x0, y0, x0 + crop_w, y0 + crop_h


def sample_with_pil(path: str, sw: int, sh: int, cols: int, rows: int):
    from PIL import Image

    with Image.open(path) as img:
        try:
            img.draft("RGB", (max(256, cols * 8), max(256, rows * 8)))
        except Exception:
            pass
        img = img.convert("RGB")
        orig_w, orig_h = img.size
        x0, y0, x1, y1 = crop_params(orig_w, orig_h, sw, sh)
        cropped = img.crop((int(round(x0)), int(round(y0)), max(int(round(x0)) + 1, int(round(x1))), max(int(round(y0)) + 1, int(round(y1)))))
        resample = Image.Resampling.BOX if hasattr(Image, "Resampling") else Image.BOX
        grid = cropped.resize((cols, rows), resample=resample)
        pixels = list(grid.getdata())

    rgb = []
    sr = sg = sb = 0
    for r, g, b in pixels:
        ri, gi, bi = int(r), int(g), int(b)
        rgb.append(ri)
        rgb.append(gi)
        rgb.append(bi)
        sr += ri
        sg += gi
        sb += bi
    count = max(1, len(pixels))
    return {
        "cols": cols,
        "rows": rows,
        "rgb": rgb,
        "avg": [round(sr / count), round(sg / count), round(sb / count)],
    }


def sample_with_cv2(path: str, sw: int, sh: int, cols: int, rows: int):
    os.environ["OPENCV_LOG_LEVEL"] = "SILENT"
    import cv2

    img = cv2.imread(path, cv2.IMREAD_COLOR)
    if img is None:
        return {}
    img = cv2.cvtColor(img, cv2.COLOR_BGR2RGB)
    orig_h, orig_w = img.shape[:2]
    x0, y0, x1, y1 = crop_params(orig_w, orig_h, sw, sh)
    ix0, iy0 = int(round(x0)), int(round(y0))
    ix1 = max(ix0 + 1, min(orig_w, int(round(x1))))
    iy1 = max(iy0 + 1, min(orig_h, int(round(y1))))
    cropped = img[iy0:iy1, ix0:ix1]
    grid = cv2.resize(cropped, (cols, rows), interpolation=cv2.INTER_AREA)
    flat = grid.reshape(-1, 3)
    rgb = [int(v) for v in flat.flatten()]
    avg = [int(round(float(flat[:, c].mean()))) for c in range(3)]
    return {
        "cols": cols,
        "rows": rows,
        "rgb": rgb,
        "avg": avg,
    }


def main():
    parser = argparse.ArgumentParser(description="Sample wallpaper into an RGB grid.")
    parser.add_argument("image_path", help="Path to wallpaper image")
    parser.add_argument("--screen-width", type=int, default=1920)
    parser.add_argument("--screen-height", type=int, default=1080)
    parser.add_argument("--cols", type=int, default=32)
    parser.add_argument("--rows", type=int, default=18)
    args = parser.parse_args()

    path = strip_file_prefix(args.image_path.strip())
    if not path or not os.path.isfile(path):
        print("{}")
        return 0

    cols = max(1, int(args.cols))
    rows = max(1, int(args.rows))
    sw = max(1, int(args.screen_width))
    sh = max(1, int(args.screen_height))

    result = {}
    try:
        result = sample_with_pil(path, sw, sh, cols, rows)
    except Exception:
        try:
            result = sample_with_cv2(path, sw, sh, cols, rows)
        except Exception:
            result = {}

    print(json.dumps(result, separators=(",", ":")))
    return 0


if __name__ == "__main__":
    sys.exit(main())
