pragma Singleton
pragma ComponentBehavior: Bound
import QtQuick
import Quickshell
import qs.modules.common

Singleton {
    id: root
    
    signal requestCenter(string identifier)

    property bool animOpen: false
    property bool contentShown: false
    readonly property int animDuration: Math.round(110 / Appearance.animation.speedScale)
    readonly property bool anyOpenPinned: Persistent.ready && Persistent.states.overlay.open.some(id => Persistent.states.overlay[id]?.pinned ?? false)
    property list<string> closingWidgets: []

    Timer {
        id: widgetGcTimer
        interval: 1500
        repeat: false
        onTriggered: {
            if (root.closingWidgets.length === 0) {
                Qt.callLater(() => gc());
            }
        }
    }

    function openWidget(identifier: string) {
        if (!identifier) return;
        // Add to open FIRST before removing from closingWidgets so the live delegate is reused seamlessly
        if (!Persistent.states.overlay.open.includes(identifier)) {
            Persistent.states.overlay.open = [...Persistent.states.overlay.open, identifier];
        }
        if (root.closingWidgets.includes(identifier)) {
            root.closingWidgets = root.closingWidgets.filter(id => id !== identifier);
        }
    }

    function closeWidget(identifier: string) {
        if (!identifier) return;
        if (!Persistent.states.overlay.open.includes(identifier)) return;
        // Add to closingWidgets FIRST before removing from open so the delegate stays alive for exit animation
        if (root.animOpen && root.contentShown) {
            if (!root.closingWidgets.includes(identifier)) {
                root.closingWidgets = [...root.closingWidgets, identifier];
            }
        } else {
            root.closingWidgets = root.closingWidgets.filter(id => id !== identifier);
        }
        Persistent.states.overlay.open = Persistent.states.overlay.open.filter(id => id !== identifier);
    }

    function toggleWidget(identifier: string) {
        if (!identifier) return;
        if (Persistent.states.overlay.open.includes(identifier)) {
            root.closeWidget(identifier);
        } else {
            root.openWidget(identifier);
        }
    }

    function finishClosingWidget(identifier: string) {
        if (!identifier || !root.closingWidgets.includes(identifier)) return;
        root.closingWidgets = root.closingWidgets.filter(id => id !== identifier);
        widgetGcTimer.restart();
    }

    function widgetMeta(identifier: string): var {
        return root.availableWidgets.find(w => w.identifier === identifier)
            ?? { identifier: identifier, materialSymbol: "widgets" };
    }

    function findFreePosition(preferredX, preferredY, w, h, canvasW, canvasH, otherRects) {
        if (canvasW <= 0 || canvasH <= 0 || w <= 0 || h <= 0) {
            return { x: Math.round(preferredX), y: Math.round(preferredY), moved: false };
        }
        const margin = 16;
        const gap = 14;
        const minX = (w + margin * 2 <= canvasW) ? margin : 0;
        const maxX = Math.max(minX, canvasW - w - minX);
        const minY = (h + margin * 2 <= canvasH) ? margin : 0;
        const maxY = Math.max(minY, canvasH - h - minY);
        const prefX = Math.round(Math.max(minX, Math.min(preferredX, maxX)));
        const prefY = Math.round(Math.max(minY, Math.min(preferredY, maxY)));
        const wasClamped = (prefX !== Math.round(preferredX) || prefY !== Math.round(preferredY));

        const taskbarRect = {
            x: Math.max(0, canvasW / 2 - 260),
            y: 0,
            width: Math.min(canvasW, 520),
            height: 112
        };

        function overlapArea(ax, ay, aw, ah, b) {
            const ox = Math.max(0, Math.min(ax + aw, b.x + b.width) - Math.max(ax, b.x));
            const oy = Math.max(0, Math.min(ay + ah, b.y + b.height) - Math.max(ay, b.y));
            return ox * oy;
        }

        function isBlocked(x, y) {
            if (overlapArea(x, y, w, h, taskbarRect) > 0) return true;
            const selfArea = w * h;
            const titleH = Math.min(48, h);
            const titleArea = w * titleH;
            for (let i = 0; i < otherRects.length; i++) {
                const r = otherRects[i];
                const area = overlapArea(x, y, w, h, r);
                if (area <= 0) continue;
                const minArea = Math.max(1, Math.min(selfArea, r.width * r.height));
                if (area / minArea >= 0.15) return true;
                const titleOverlap = overlapArea(x, y, w, titleH, r);
                if (titleArea > 0 && titleOverlap / titleArea >= 0.35) return true;
            }
            return false;
        }

        if (!isBlocked(prefX, prefY)) {
            return { x: prefX, y: prefY, moved: wasClamped };
        }

        function clampCandidate(cx, cy) {
            return {
                x: Math.round(Math.max(minX, Math.min(cx, maxX))),
                y: Math.round(Math.max(minY, Math.min(cy, maxY)))
            };
        }

        let bestX = prefX;
        let bestY = prefY;
        let bestOverlap = Infinity;
        let bestDist = Infinity;

        function evaluate(rawX, rawY) {
            const c = clampCandidate(rawX, rawY);
            let total = 0.5 * overlapArea(c.x, c.y, w, h, taskbarRect);
            for (let i = 0; i < otherRects.length; i++) {
                total += overlapArea(c.x, c.y, w, h, otherRects[i]);
            }
            const dist = Math.hypot(c.x - prefX, c.y - prefY);
            if (total < bestOverlap || (total === bestOverlap && dist < bestDist)) {
                bestOverlap = total;
                bestDist = dist;
                bestX = c.x;
                bestY = c.y;
            }
        }

        // 1. Adjacent spots around every other open widget
        for (let i = 0; i < otherRects.length; i++) {
            const b = otherRects[i];
            evaluate(b.x + b.width + gap, prefY);
            evaluate(b.x + b.width + gap, b.y);
            evaluate(b.x - w - gap, prefY);
            evaluate(b.x - w - gap, b.y);
            evaluate(prefX, b.y + b.height + gap);
            evaluate(b.x, b.y + b.height + gap);
            evaluate(prefX, b.y - h - gap);
            evaluate(b.x, b.y - h - gap);
        }
        evaluate(prefX, taskbarRect.height + gap);

        // 2. Coarse grid scan across safe screen bounds (including maxX / maxY edges)
        const step = 48;
        const xs = [];
        for (let x = minX; x < maxX; x += step) xs.push(x);
        xs.push(maxX);
        const ys = [];
        for (let y = minY; y < maxY; y += step) ys.push(y);
        ys.push(maxY);
        for (let yi = 0; yi < ys.length; yi++) {
            for (let xi = 0; xi < xs.length; xi++) {
                evaluate(xs[xi], ys[yi]);
            }
        }

        return { x: Math.round(bestX), y: Math.round(bestY), moved: true };
    }

    function clearClosingWidgets() {
        if (root.closingWidgets.length === 0) return;
        root.closingWidgets = [];
        widgetGcTimer.restart();
    }

    readonly property list<var> availableWidgets: [
        { identifier: "crosshair", materialSymbol: "point_scan" },
        { identifier: "fpsLimiter", materialSymbol: "animation" },
        { identifier: "floatingImage", materialSymbol: "imagesmode" },
        { identifier: "recorder", materialSymbol: "screen_record" },
        { identifier: "resources", materialSymbol: "browse_activity" },
        { identifier: "notes", materialSymbol: "note_stack" },
        { identifier: "volumeMixer", materialSymbol: "volume_up" },
    ]
    
    readonly property bool hasPinnedWidgets: root.pinnedWidgetIdentifiers.length > 0

    property list<string> pinnedWidgetIdentifiers: []
    property list<var> clickableWidgets: []

    function pin(identifier: string, pin = true) {
        if (pin) {
            if (!root.pinnedWidgetIdentifiers.includes(identifier)) {
                root.pinnedWidgetIdentifiers.push(identifier)
            }
        } else {
            root.pinnedWidgetIdentifiers = root.pinnedWidgetIdentifiers.filter(id => id !== identifier)
        }
    }

    function registerClickableWidget(widget: var, clickable = true) {
        if (clickable) {
            if (!root.clickableWidgets.includes(widget)) {
                root.clickableWidgets.push(widget)
            }
        } else {
            root.clickableWidgets = root.clickableWidgets.filter(w => w !== widget)
        }
    }
}
