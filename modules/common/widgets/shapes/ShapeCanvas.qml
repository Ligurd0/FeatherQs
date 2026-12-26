import QtQuick
import QtQuick.Shapes
import "material-shapes.js" as MaterialShapes
import "shapes/morph.js" as Morph

Item {
    id: root
    property color color: "#685496"
    property var roundedPolygon: null
    property bool polygonIsNormalized: true
    property real borderWidth: 0
    property color borderColor: color
    property bool debug: false
    property real xOffset: 0
    property real yOffset: 0

    // Canvas drop-in compatibility API (e.g. CenteredWallpaper mask readiness)
    signal painted()
    property int renderStrategy: 0
    property int renderTarget: 0
    function requestPaint() {
        if (root.svgPath.length > 0) root.painted();
    }

    onSvgPathChanged: {
        if (root.svgPath.length > 0 && root.progress >= 1) {
            Qt.callLater(() => {
                if (root && root.svgPath.length > 0 && root.progress >= 1) root.painted();
            });
        }
    }

    onProgressChanged: {
        if (root.progress >= 1 && root.morph !== null) {
            root.morph = null;
        }
    }

    Component.onCompleted: {
        if (root.svgPath.length > 0) {
            Qt.callLater(() => {
                if (root && root.svgPath.length > 0) root.painted();
            });
        }
    }

    // Internals: size
    property var bounds: {
        if (!roundedPolygon)
            return [0, 0, 0, 0];
        if (!roundedPolygon._cachedBounds)
            roundedPolygon._cachedBounds = roundedPolygon.calculateBounds();
        return roundedPolygon._cachedBounds;
    }
    implicitWidth: bounds[2] - bounds[0]
    implicitHeight: bounds[3] - bounds[1]

    // Internals: anim
    property var prevRoundedPolygon: null
    property double progress: 1
    property var morph: null
    property Animation animation: NumberAnimation {
        duration: 350
        easing.type: Easing.BezierSpline
        easing.bezierCurve: [0.42, 1.67, 0.21, 0.90, 1, 1]
    }

    readonly property real renderSize: Math.min(root.width, root.height)
    readonly property string svgPath: {
        if (!root.roundedPolygon) return "";
        const scale = root.polygonIsNormalized ? 100 : 1;
        if (root.morph && root.progress < 1) {
            return root.morph.toSvgPath(root.progress, scale);
        }
        return MaterialShapes.getSvgPath(root.roundedPolygon, scale);
    }

    onRoundedPolygonChanged: {
        if (!root.roundedPolygon)
            return;
        if (!root.prevRoundedPolygon || root.prevRoundedPolygon === root.roundedPolygon || !root.visible) {
            root.prevRoundedPolygon = root.roundedPolygon;
            root.morph = null;
            morphBehavior.enabled = false;
            root.progress = 1;
            morphBehavior.enabled = true;
            return;
        }
        root.morph = Morph.getCached(root.prevRoundedPolygon, root.roundedPolygon);
        morphBehavior.enabled = false;
        root.progress = 0;
        morphBehavior.enabled = true;
        root.progress = 1;
        root.prevRoundedPolygon = root.roundedPolygon;
    }

    Behavior on progress {
        id: morphBehavior
        animation: root.animation
    }

    Shape {
        id: shapeItem
        width: root.polygonIsNormalized ? 100 : root.width
        height: root.polygonIsNormalized ? 100 : root.height
        visible: root.svgPath.length > 0 && (!root.polygonIsNormalized || root.renderSize > 0)
        preferredRendererType: Shape.CurveRenderer
        asynchronous: false
        containsMode: Shape.BoundingRectContains
        transformOrigin: Item.TopLeft

        transform: [
            Scale {
                xScale: root.polygonIsNormalized ? root.renderSize / 100 : 1
                yScale: root.polygonIsNormalized ? root.renderSize / 100 : 1
            },
            Translate {
                x: root.polygonIsNormalized ? root.xOffset * 100 : root.xOffset
                y: root.polygonIsNormalized ? root.yOffset * 100 : root.yOffset
            }
        ]

        ShapePath {
            fillColor: root.color
            strokeColor: root.borderWidth > 0 ? root.borderColor : "transparent"
            strokeWidth: root.borderWidth > 0
                ? (root.polygonIsNormalized ? root.borderWidth * 100 / Math.max(1, root.renderSize) : root.borderWidth)
                : -1
            joinStyle: ShapePath.RoundJoin

            PathSvg {
                path: root.svgPath
            }
        }
    }

    Loader {
        anchors.fill: parent
        active: root.debug && root.roundedPolygon !== null
        sourceComponent: Canvas {
            onPaint: {
                var ctx = getContext("2d");
                ctx.clearRect(0, 0, width, height);
                if (!root.roundedPolygon) return;
                const cubics = (root.morph && root.progress < 1)
                    ? root.morph.asCubics(root.progress)
                    : root.roundedPolygon.cubics;
                if (!cubics || cubics.length === 0) return;
                ctx.save();
                if (root.polygonIsNormalized) {
                    ctx.scale(root.renderSize, root.renderSize);
                }
                ctx.translate(root.xOffset, root.yOffset);
                ctx.fillStyle = "red";
                for (let i = 0; i < cubics.length; ++i) {
                    const c = cubics[i];
                    ctx.beginPath();
                    ctx.arc(c.anchor1X, c.anchor1Y, root.polygonIsNormalized ? 0.02 : 2, 0, Math.PI * 2);
                    ctx.fill();
                }
                ctx.restore();
            }
        }
    }
}
