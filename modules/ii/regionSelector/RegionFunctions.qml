pragma Singleton
import Quickshell

Singleton {
    id: root

    function intersectionOverUnion(regionA, regionB) {
        // region: { at: [x, y], size: [w, h] }
        const ax1 = regionA.at[0], ay1 = regionA.at[1];
        const ax2 = ax1 + regionA.size[0], ay2 = ay1 + regionA.size[1];
        const bx1 = regionB.at[0], by1 = regionB.at[1];
        const bx2 = bx1 + regionB.size[0], by2 = by1 + regionB.size[1];

        const interX1 = Math.max(ax1, bx1);
        const interY1 = Math.max(ay1, by1);
        const interX2 = Math.min(ax2, bx2);
        const interY2 = Math.min(ay2, by2);

        const interArea = Math.max(0, interX2 - interX1) * Math.max(0, interY2 - interY1);
        const areaA = (ax2 - ax1) * (ay2 - ay1);
        const areaB = (bx2 - bx1) * (by2 - by1);
        const unionArea = areaA + areaB - interArea;

        return unionArea > 0 ? interArea / unionArea : 0;
    }

    function intersectionArea(regionA, regionB) {
        // region: { at: [x, y], size: [w, h] }
        const ax1 = regionA.at[0], ay1 = regionA.at[1];
        const ax2 = ax1 + regionA.size[0], ay2 = ay1 + regionA.size[1];
        const bx1 = regionB.at[0], by1 = regionB.at[1];
        const bx2 = bx1 + regionB.size[0], by2 = by1 + regionB.size[1];

        const interX1 = Math.max(ax1, bx1);
        const interY1 = Math.max(ay1, by1);
        const interX2 = Math.min(ax2, bx2);
        const interY2 = Math.min(ay2, by2);

        return Math.max(0, interX2 - interX1) * Math.max(0, interY2 - interY1);
    }

    function isRedundantWrapper(parent, candidates, parentIndex) {
        const parentArea = parent.size[0] * parent.size[1];
        if (parentArea <= 0) return false;
        const px1 = parent.at[0], py1 = parent.at[1];
        const px2 = px1 + parent.size[0], py2 = py1 + parent.size[1];
        const xs = [];
        const ys = [];
        const clipped = [];

        for (let j = 0; j < candidates.length; ++j) {
            if (j === parentIndex) continue;
            const child = candidates[j];
            const childArea = child.size[0] * child.size[1];
            if (childArea <= 0 || childArea >= parentArea) continue;
            if (intersectionArea(parent, child) / childArea < 0.85) continue;

            const cx1 = Math.max(px1, child.at[0]);
            const cy1 = Math.max(py1, child.at[1]);
            const cx2 = Math.min(px2, child.at[0] + child.size[0]);
            const cy2 = Math.min(py2, child.at[1] + child.size[1]);
            if (cx2 > cx1 && cy2 > cy1) {
                clipped.push([cx1, cy1, cx2, cy2]);
                xs.push(cx1, cx2);
                ys.push(cy1, cy2);
            }
        }
        if (clipped.length < 2) return false;

        xs.sort((a, b) => a - b);
        ys.sort((a, b) => a - b);
        let coveredArea = 0;
        for (let xi = 0; xi < xs.length - 1; ++xi) {
            const dx = xs[xi + 1] - xs[xi];
            if (dx <= 0) continue;
            for (let yi = 0; yi < ys.length - 1; ++yi) {
                const dy = ys[yi + 1] - ys[yi];
                if (dy <= 0) continue;
                for (let c = 0; c < clipped.length; ++c) {
                    const r = clipped[c];
                    if (r[0] <= xs[xi] && xs[xi + 1] <= r[2] && r[1] <= ys[yi] && ys[yi + 1] <= r[3]) {
                        coveredArea += dx * dy;
                        break;
                    }
                }
            }
        }
        return (coveredArea / parentArea) >= 0.65;
    }

    function filterOverlappingImageRegions(regions) {
        let removed = new Set();
        for (let i = 0; i < regions.length; ++i) {
            if (removed.has(i)) continue;
            let regionA = regions[i];
            let areaA = regionA.size[0] * regionA.size[1];
            for (let j = i + 1; j < regions.length; ++j) {
                if (removed.has(j)) continue;
                let regionB = regions[j];
                let interArea = intersectionArea(regionA, regionB);
                if (interArea <= 0) continue;

                let areaB = regionB.size[0] * regionB.size[1];
                let minArea = Math.min(areaA, areaB);
                let maxArea = Math.max(areaA, areaB);
                let unionArea = areaA + areaB - interArea;
                let iou = unionArea > 0 ? interArea / unionArea : 0;
                let containment = minArea > 0 ? interArea / minArea : 0;

                // Deduplicate near-identical or concentric frames of the same element
                if (iou > 0.55 || (containment >= 0.85 && minArea > 0.55 * maxArea)) {
                    removed.add(j);
                    continue;
                }
                // Partial overlap without clean nesting: keep the smaller region
                if (containment < 0.90 && iou > 0.08) {
                    if (areaA <= areaB) {
                        removed.add(j);
                    } else {
                        removed.add(i);
                        break;
                    }
                }
            }
        }

        let candidates = [];
        for (let i = 0; i < regions.length; ++i) {
            if (!removed.has(i)) candidates.push(regions[i]);
        }

        let keep = [];
        for (let i = 0; i < candidates.length; ++i) {
            if (!isRedundantWrapper(candidates[i], candidates, i)) {
                keep.push(candidates[i]);
            }
        }

        // Smallest first so hit-testing picks nested blocks before their outer container
        keep.sort((a, b) => (a.size[0] * a.size[1]) - (b.size[0] * b.size[1]));
        return keep;
    }

    function filterWindowRegionsByLayers(windowRegions, layerRegions) {
        return windowRegions.filter(windowRegion => {
            for (let i = 0; i < layerRegions.length; ++i) {
                if (intersectionOverUnion(windowRegion, layerRegions[i]) > 0)
                    return false;
            }
            return true;
        });
    }

    function filterImageRegions(regions, windowRegions, threshold = 0.8) {
        if (!Array.isArray(regions)) return [];
        const validWindows = Array.isArray(windowRegions) ? windowRegions : [];
        // Remove invalid entries and duplicates matching whole window frames
        let filtered = regions.filter(region => {
            if (!region?.at || !region?.size || region.size[0] <= 0 || region.size[1] <= 0)
                return false;
            for (let i = 0; i < validWindows.length; ++i) {
                if (intersectionOverUnion(region, validWindows[i]) > threshold)
                    return false;
            }
            return true;
        });
        return filterOverlappingImageRegions(filtered);
    }
}
