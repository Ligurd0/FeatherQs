#!/usr/bin/env python3

import argparse
import cv2
import json
import numpy as np
import sys

DEFAULT_IMAGE_PATH = '/tmp/quickshell/media/screenshot/image'


def iou(boxA, boxB):
    # Compute intersection over union for two boxes
    xA = max(boxA['x'], boxB['x'])
    yA = max(boxA['y'], boxB['y'])
    xB = min(boxA['x'] + boxA['width'], boxB['x'] + boxB['width'])
    yB = min(boxA['y'] + boxA['height'], boxB['y'] + boxB['height'])
    interW = max(0, xB - xA)
    interH = max(0, yB - yA)
    interArea = interW * interH
    boxAArea = boxA['width'] * boxA['height']
    boxBArea = boxB['width'] * boxB['height']
    unionArea = float(boxAArea + boxBArea - interArea)
    return interArea / unionArea if unionArea > 0 else 0.0


def _strip_median(arr, y0, y1, x0, x1, axis, target_len, sh, sw):
    s = arr[max(0, y0):min(sh, y1), max(0, x0):min(sw, x1)]
    if s.size == 0 or s.shape[1 - axis] != target_len:
        return np.full(target_len, 999.0, dtype=np.float32)
    return np.median(s, axis=axis).astype(np.float32)


def _side_coverage(peak, quiet):
    return float(np.mean((peak >= 3.5) & (peak > quiet * 2.2 + 2.0) & (quiet <= 4.0)))


def _snap_to_full_res(image, fx0, fy0, fx1, fy1, rad):
    orig_h, orig_w = image.shape[:2]
    mx = int((fx1 - fx0) * 0.15)
    my = int((fy1 - fy0) * 0.15)

    for side in ('top', 'bot'):
        yc = fy0 if side == 'top' else fy1
        ya = max(1, yc - rad)
        yb = min(orig_h - 1, yc + rad + 1)
        xa = max(0, fx0 + mx)
        xb = min(orig_w, fx1 - mx)
        if yb > ya and xb > xa:
            strip = image[ya - 1:yb + 1, xa:xb]
            prof = np.mean(np.max(cv2.absdiff(strip[2:, :], strip[:-2, :]), axis=2), axis=1)
            if float(np.max(prof)) >= 3.0:
                best = ya + int(np.argmax(prof))
                if side == 'top':
                    fy0 = best
                else:
                    fy1 = best

    for side in ('left', 'right'):
        xc = fx0 if side == 'left' else fx1
        xa = max(1, xc - rad)
        xb = min(orig_w - 1, xc + rad + 1)
        ya = max(0, fy0 + my)
        yb = min(orig_h, fy1 - my)
        if xb > xa and yb > ya:
            strip = image[ya:yb, xa - 1:xb + 1]
            prof = np.mean(np.max(cv2.absdiff(strip[:, 2:], strip[:, :-2]), axis=2), axis=0)
            if float(np.max(prof)) >= 3.0:
                best = xa + int(np.argmax(prof))
                if side == 'left':
                    fx0 = best
                else:
                    fx1 = best

    fx0 = max(0, min(orig_w, fx0))
    fy0 = max(0, min(orig_h, fy0))
    fx1 = max(0, min(orig_w, fx1))
    fy1 = max(0, min(orig_h, fy1))
    return fx0, fy0, fx1, fy1


def find_regions(
    image_path,
    min_width=None,
    min_height=None,
    max_width=None,
    max_height=None,
    screen_width=None,
    screen_height=None,
    quality=False,
    k=3000,
    min_size=50,
    sigma=0.6,
    resize_factor=0.1,
    image=None,
):
    del quality, k, min_size, sigma, resize_factor  # Legacy CLI compatibility

    cv2.setNumThreads(2)

    if image is None:
        image = cv2.imread(image_path)
    if image is None:
        print(f'Error: Could not load image {image_path}', file=sys.stderr)
        sys.exit(1)

    orig_h, orig_w = image.shape[:2]
    if orig_w < 32 or orig_h < 32:
        return [], image

    out_w = screen_width if (screen_width is not None and screen_width > 0) else orig_w
    out_h = screen_height if (screen_height is not None and screen_height > 0) else orig_h

    eff_min_w = min_width if min_width is not None else max(60, int(round(out_w * 0.045)))
    eff_min_h = min_height if min_height is not None else max(52, int(round(out_h * 0.052)))
    eff_max_w = max_width if max_width is not None else int(round(out_w * 0.85))
    eff_max_h = max_height if max_height is not None else int(round(out_h * 0.85))

    # Normalize working resolution (~960px long side) for consistent speed & behavior across displays
    target_long = 960.0
    work_scale = min(1.0, target_long / max(orig_w, orig_h))
    sw = max(64, int(round(orig_w * work_scale)))
    sh = max(64, int(round(orig_h * work_scale)))
    small = cv2.resize(image, (sw, sh), interpolation=cv2.INTER_AREA) if work_scale < 1.0 else image

    w_ratio = sw / float(out_w)
    h_ratio = sh / float(out_h)
    min_sw = max(8, int(round(eff_min_w * w_ratio)))
    min_sh = max(8, int(round(eff_min_h * h_ratio)))
    max_sw = int(round(eff_max_w * w_ratio))
    max_sh = int(round(eff_max_h * h_ratio))
    min_area = sw * sh * 0.0075
    max_area = sw * sh * 0.52

    # 1px and 2px multi-channel directional gradients (B, G, R max)
    gx1 = np.max(cv2.absdiff(small[:, 1:], small[:, :-1]), axis=2)
    gy1 = np.max(cv2.absdiff(small[1:, :], small[:-1, :]), axis=2)
    gx2 = np.max(cv2.absdiff(small[:, 2:], small[:, :-2]), axis=2)
    gy2 = np.max(cv2.absdiff(small[2:, :], small[:-2, :]), axis=2)

    gx = np.maximum(np.pad(gx1, ((0, 0), (0, 1))), np.pad(gx2, ((0, 0), (1, 1))))
    gy = np.maximum(np.pad(gy1, ((0, 1), (0, 0))), np.pad(gy2, ((1, 1), (0, 0))))
    gmax = np.maximum(gx, gy)

    kh = cv2.getStructuringElement(cv2.MORPH_RECT, (5, 1))
    kv = cv2.getStructuringElement(cv2.MORPH_RECT, (1, 5))
    kc = cv2.getStructuringElement(cv2.MORPH_RECT, (3, 3))
    k_island = cv2.getStructuringElement(cv2.MORPH_RECT, (7, 7))

    raw_boxes = []
    # Pass 1: Cards, images, video frames, code blocks, modals, hairline borders
    for thresh in (4, 10, 24, 52):
        bh = cv2.morphologyEx((gy >= thresh).astype(np.uint8) * 255, cv2.MORPH_CLOSE, kh)
        bv = cv2.morphologyEx((gx >= thresh).astype(np.uint8) * 255, cv2.MORPH_CLOSE, kv)
        combined = cv2.morphologyEx(cv2.bitwise_or(bh, bv), cv2.MORPH_CLOSE, kc)
        contours, _ = cv2.findContours(combined, cv2.RETR_LIST, cv2.CHAIN_APPROX_SIMPLE)
        for c in contours:
            x, y, w, h = cv2.boundingRect(c)
            if min_sw <= w <= max_sw and min_sh <= h <= max_sh and min_area <= w * h <= max_area:
                raw_boxes.append((x, y, w, h, False))

    # Pass 2: Dense 2D media blocks and QR codes without a solid outer border
    island_mask = cv2.morphologyEx((gmax >= 28).astype(np.uint8) * 255, cv2.MORPH_CLOSE, k_island)
    contours, _ = cv2.findContours(island_mask, cv2.RETR_EXTERNAL, cv2.CHAIN_APPROX_SIMPLE)
    for c in contours:
        x, y, w, h = cv2.boundingRect(c)
        if min_sw <= w <= max_sw and min_sh <= h <= max_sh and min_area <= w * h <= max_area:
            raw_boxes.append((x, y, w, h, True))

    seen = set()
    candidates = []
    for (x, y, w, h, is_island) in raw_boxes:
        aspect = w / float(h)
        if aspect > 6.5 or aspect < 0.16:
            continue
        # Reject narrow bars/docks hugging screen edges
        near_tb = (y <= int(sh * 0.015) or (y + h) >= int(sh * 0.985)) and h < int(sh * 0.075)
        near_lr = (x <= int(sw * 0.015) or (x + w) >= int(sw * 0.985)) and w < int(sw * 0.065)
        if near_tb or near_lr:
            continue
        key = (x // 3, y // 3, w // 3, h // 3, is_island)
        if key in seen:
            continue
        seen.add(key)

        # Trim 14% near corners to tolerate rounded rectangles
        mx = max(2, int(w * 0.14))
        my = max(2, int(h * 0.14))
        if w <= mx * 2 + 6 or h <= my * 2 + 6:
            continue

        pad = 2
        top_on = gy[max(0, y - pad):min(sh, y + pad + 1), x + mx:x + w - mx]
        bot_on = gy[max(0, y + h - 1 - pad):min(sh, y + h + pad), x + mx:x + w - mx]
        lef_on = gx[y + my:y + h - my, max(0, x - pad):min(sw, x + pad + 1)]
        rig_on = gx[y + my:y + h - my, max(0, x + w - 1 - pad):min(sw, x + w + pad)]
        if top_on.size == 0 or bot_on.size == 0 or lef_on.size == 0 or rig_on.size == 0:
            continue

        top_peak = np.max(top_on, axis=0).astype(np.float32)
        bot_peak = np.max(bot_on, axis=0).astype(np.float32)
        lef_peak = np.max(lef_on, axis=1).astype(np.float32)
        rig_peak = np.max(rig_on, axis=1).astype(np.float32)

        tlen_x = w - 2 * mx
        tlen_y = h - 2 * my
        top_q = np.minimum(
            _strip_median(gy, y - 8, y - 4, x + mx, x + w - mx, 0, tlen_x, sh, sw),
            _strip_median(gy, y + 4, y + 8, x + mx, x + w - mx, 0, tlen_x, sh, sw),
        )
        bot_q = np.minimum(
            _strip_median(gy, y + h + 4, y + h + 8, x + mx, x + w - mx, 0, tlen_x, sh, sw),
            _strip_median(gy, y + h - 8, y + h - 4, x + mx, x + w - mx, 0, tlen_x, sh, sw),
        )
        lef_q = np.minimum(
            _strip_median(gx, y + my, y + h - my, x - 8, x - 4, 1, tlen_y, sh, sw),
            _strip_median(gx, y + my, y + h - my, x + 4, x + 8, 1, tlen_y, sh, sw),
        )
        rig_q = np.minimum(
            _strip_median(gx, y + my, y + h - my, x + w + 4, x + w + 8, 1, tlen_y, sh, sw),
            _strip_median(gx, y + my, y + h - my, x + w - 8, x + w - 4, 1, tlen_y, sh, sw),
        )

        tc = _side_coverage(top_peak, top_q)
        bc = _side_coverage(bot_peak, bot_q)
        lc = _side_coverage(lef_peak, lef_q)
        rc = _side_coverage(rig_peak, rig_q)
        sides = sorted([tc, bc, lc, rc])
        mean_cov = 0.25 * (tc + bc + lc + rc)
        quiet_med = 0.25 * (
            float(np.median(top_q)) + float(np.median(bot_q)) +
            float(np.median(lef_q)) + float(np.median(rig_q))
        )
        if quiet_med > 2.5:
            continue

        valid_border = (
            (sides[0] >= 0.52 and mean_cov >= 0.74)
            or (sides[0] >= 0.32 and sides[1] >= 0.68 and mean_cov >= 0.76)
        )
        valid_qr = False
        if is_island and not valid_border and 0.65 <= aspect <= 1.55:
            ext_med = 0.25 * (
                float(np.median(_strip_median(gmax, y - 8, y - 4, x + mx, x + w - mx, 0, tlen_x, sh, sw))) +
                float(np.median(_strip_median(gmax, y + h + 4, y + h + 8, x + mx, x + w - mx, 0, tlen_x, sh, sw))) +
                float(np.median(_strip_median(gmax, y + my, y + h - my, x - 8, x - 4, 1, tlen_y, sh, sw))) +
                float(np.median(_strip_median(gmax, y + my, y + h - my, x + w + 4, x + w + 8, 1, tlen_y, sh, sw)))
            )
            if ext_med <= 1.5 and mean_cov >= 0.45:
                inner_g = gmax[y:y + h, x:x + w]
                row_active = float(np.mean(np.mean(inner_g >= 24, axis=1) >= 0.22))
                col_active = float(np.mean(np.mean(inner_g >= 24, axis=0) >= 0.22))
                if row_active >= 0.85 and col_active >= 0.85:
                    valid_qr = True

        if not (valid_border or valid_qr):
            continue

        sharpness = 0.25 * (
            float(np.median(top_peak)) + float(np.median(bot_peak)) +
            float(np.median(lef_peak)) + float(np.median(rig_peak))
        )
        score = mean_cov * min(2.0, float(np.log1p(max(sharpness, 4.0))) / 2.0)
        candidates.append((score, x, y, w, h, is_island))

    # NMS sorted by score descending, favoring tighter box on score ties
    candidates.sort(key=lambda r: (round(r[0], 2), -(r[3] * r[4])), reverse=True)
    kept = []
    for cand in candidates:
        _, cx, cy, cw, ch, _ = cand
        box_c = {'x': cx, 'y': cy, 'width': cw, 'height': ch}
        duplicate = False
        for (_, kx, ky, kw, kh_k, _) in kept:
            if iou(box_c, {'x': kx, 'y': ky, 'width': kw, 'height': kh_k}) > 0.60:
                duplicate = True
                break
        if not duplicate:
            kept.append(cand)
        if len(kept) >= 16:
            break

    inv_x = orig_w / float(sw)
    inv_y = orig_h / float(sh)
    rad = max(2, int(np.ceil(max(inv_x, inv_y) * 1.5)))

    regions = []
    for (_, x, y, w, h, is_island) in kept:
        fx0 = int(round(x * inv_x))
        fy0 = int(round(y * inv_y))
        fx1 = int(round((x + w) * inv_x))
        fy1 = int(round((y + h) * inv_y))
        if not is_island:
            fx0, fy0, fx1, fy1 = _snap_to_full_res(image, fx0, fy0, fx1, fy1, rad)

        ox0 = int(round(fx0 * out_w / float(orig_w)))
        oy0 = int(round(fy0 * out_h / float(orig_h)))
        ox1 = int(round(fx1 * out_w / float(orig_w)))
        oy1 = int(round(fy1 * out_h / float(orig_h)))
        if ox1 > ox0 and oy1 > oy0:
            regions.append({'x': ox0, 'y': oy0, 'width': ox1 - ox0, 'height': oy1 - oy0})

    return regions, image


def draw_regions(image, regions, output_path, out_w=None, out_h=None):
    orig_h, orig_w = image.shape[:2]
    sx = orig_w / float(out_w) if (out_w is not None and out_w > 0) else 1.0
    sy = orig_h / float(out_h) if (out_h is not None and out_h > 0) else 1.0
    canvas = image.copy()
    for region in regions:
        if 'x' in region:
            x, y, w, h = region['x'], region['y'], region['width'], region['height']
        elif 'at' in region and 'size' in region:
            x, y = region['at']
            w, h = region['size']
        else:
            continue
        x1 = int(round(x * sx))
        y1 = int(round(y * sy))
        x2 = int(round((x + w) * sx))
        y2 = int(round((y + h) * sy))
        cv2.rectangle(canvas, (x1, y1), (x2, y2), (0, 0, 255), 2)
    cv2.imwrite(output_path, canvas)


def main():
    parser = argparse.ArgumentParser(description='Find rectangular content regions in a screenshot.')
    parser.add_argument('-i', '--image', default=DEFAULT_IMAGE_PATH, help='Path to input image')
    parser.add_argument('-do', '--debug-output', help='Path to save debug image with rectangles')
    parser.add_argument('--screen-width', type=int, default=None, help='Target logical screen width for output coordinates')
    parser.add_argument('--screen-height', type=int, default=None, help='Target logical screen height for output coordinates')
    parser.add_argument('--min-width', type=int, default=None, help='Minimum width of detected region')
    parser.add_argument('--min-height', type=int, default=None, help='Minimum height of detected region')
    parser.add_argument('--max-width', type=int, default=None, help='Maximum width of detected region')
    parser.add_argument('--max-height', type=int, default=None, help='Maximum height of detected region')
    parser.add_argument('--single', action='store_true', help='Only output the most likely (largest) region')
    parser.add_argument('--quality', action='store_true', help='Legacy flag (kept for CLI compatibility)')
    parser.add_argument('--k', type=int, default=3000, help='Legacy flag (kept for CLI compatibility)')
    parser.add_argument('--min-size', type=int, default=50, help='Legacy flag (kept for CLI compatibility)')
    parser.add_argument('--sigma', type=float, default=0.6, help='Legacy flag (kept for CLI compatibility)')
    parser.add_argument('--resize-factor', type=float, default=0.1, help='Legacy flag (kept for CLI compatibility)')
    parser.add_argument('--hyprctl', action='store_true', help="Mimics hyprctl's window output, like {\"at\": [x, y], \"size\": [w, h]}")
    args = parser.parse_args()

    regions, image = find_regions(
        args.image,
        min_width=args.min_width,
        min_height=args.min_height,
        max_width=args.max_width,
        max_height=args.max_height,
        screen_width=args.screen_width,
        screen_height=args.screen_height,
        quality=args.quality,
        k=args.k,
        min_size=args.min_size,
        sigma=args.sigma,
        resize_factor=args.resize_factor,
    )
    if args.single and regions:
        largest = max(regions, key=lambda r: r['width'] * r['height'])
        regions = [largest]
    if args.hyprctl:
        regions = [{'at': [r['x'], r['y']], 'size': [r['width'], r['height']]} for r in regions]
    print(json.dumps(regions))
    if args.debug_output:
        draw_regions(image, regions, args.debug_output, out_w=args.screen_width, out_h=args.screen_height)


if __name__ == '__main__':
    main()
