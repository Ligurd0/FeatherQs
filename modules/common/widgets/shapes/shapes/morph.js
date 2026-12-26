.pragma library

.import "rounded-polygon.js" as RoundedPolygon
.import "cubic.js" as Cubic
.import "polygon-measure.js" as PolygonMeasure
.import "feature-mapping.js" as FeatureMapping
.import "utils.js" as Utils

const _morphCache = new WeakMap()

function getCached(start, end) {
    if (!start || !end) return new Morph(start, end)
    let inner = _morphCache.get(start)
    if (!inner) {
        inner = new WeakMap()
        _morphCache.set(start, inner)
    }
    let cached = inner.get(end)
    if (!cached) {
        cached = new Morph(start, end)
        inner.set(end, cached)
    }
    return cached
}

class Morph {
    constructor(start, end) {
        this.morphMatch = this.match(start, end)
        const n = this.morphMatch.length
        this._n = n
        this._a = new Float64Array(n * 8)
        this._b = new Float64Array(n * 8)
        this._parts = new Array(n + 2)
        for (let i = 0; i < n; i++) {
            const base = i * 8
            const pa = this.morphMatch[i].a.points
            const pb = this.morphMatch[i].b.points
            for (let j = 0; j < 8; j++) {
                this._a[base + j] = pa[j]
                this._b[base + j] = pb[j]
            }
        }
    }

    toSvgPath(progress, scale = 100) {
        const n = this._n
        if (n === 0) return ""
        const a = this._a
        const b = this._b
        const parts = this._parts
        const inv = 1 - progress
        const s100 = scale * 100

        const x0 = Math.round((a[0] * inv + b[0] * progress) * s100) / 100
        const y0 = Math.round((a[1] * inv + b[1] * progress) * s100) / 100
        parts[0] = "M " + x0 + " " + y0

        const last = n - 1
        for (let i = 0; i < n; i++) {
            const base = i * 8
            const c0x = Math.round((a[base + 2] * inv + b[base + 2] * progress) * s100) / 100
            const c0y = Math.round((a[base + 3] * inv + b[base + 3] * progress) * s100) / 100
            const c1x = Math.round((a[base + 4] * inv + b[base + 4] * progress) * s100) / 100
            const c1y = Math.round((a[base + 5] * inv + b[base + 5] * progress) * s100) / 100
            const ax = i === last ? x0 : Math.round((a[base + 6] * inv + b[base + 6] * progress) * s100) / 100
            const ay = i === last ? y0 : Math.round((a[base + 7] * inv + b[base + 7] * progress) * s100) / 100
            parts[i + 1] = "C " + c0x + " " + c0y + " " + c1x + " " + c1y + " " + ax + " " + ay
        }
        parts[n + 1] = "Z"
        return parts.join(" ")
    }

    asCubics(progress) {
        const ret = []

        // The first/last mechanism here ensures that the final anchor point in the shape
        // exactly matches the first anchor point. There can be rendering artifacts introduced
        // by those points being slightly off, even by much less than a pixel
        let firstCubic = null
        let lastCubic = null
        for (let i = 0; i < this.morphMatch.length; i++) {
            const cubic = new Cubic.Cubic(Array.from({ length: 8 }).map((_, it) => Utils.interpolate(
                    this.morphMatch[i].a.points[it],
                    this.morphMatch[i].b.points[it],
                    progress,
                )))
            if (firstCubic == null)
                firstCubic = cubic
            if (lastCubic != null)
                ret.push(lastCubic)
            lastCubic = cubic
        }
        if (lastCubic != null && firstCubic != null)
            ret.push(
                new Cubic.Cubic([
                    lastCubic.anchor0X,
                    lastCubic.anchor0Y,
                    lastCubic.control0X,
                    lastCubic.control0Y,
                    lastCubic.control1X,
                    lastCubic.control1Y,
                    firstCubic.anchor0X,
                    firstCubic.anchor0Y,
                ])
            )
        return ret
    }

    forEachCubic(progress, mutableCubic, callback) {
        for (let i = 0; i < this.morphMatch.length; i++) {
            mutableCubic.interpolate(this.morphMatch[i].a, this.morphMatch[i].b, progress)
            callback(mutableCubic)
        }
    }

    match(p1, p2) {
        const measurer = new PolygonMeasure.LengthMeasurer()
        const measuredPolygon1 = PolygonMeasure.MeasuredPolygon.measurePolygon(measurer, p1)
        const measuredPolygon2 = PolygonMeasure.MeasuredPolygon.measurePolygon(measurer, p2)

        const features1 = measuredPolygon1.features
        const features2 = measuredPolygon2.features

        const doubleMapper = FeatureMapping.featureMapper(features1, features2)

        const polygon2CutPoint = doubleMapper.map(0)

        const bs1 = measuredPolygon1
        const bs2 = measuredPolygon2.cutAndShift(polygon2CutPoint)

        const ret = []

        let i1 = 0
        let i2 = 0

        let b1 = bs1.cubics[i1++]
        let b2 = bs2.cubics[i2++]

        while (b1 != null && b2 != null) {
            const b1a = (i1 == bs1.cubics.length) ? 1 : b1.endOutlineProgress
            const b2a = (i2 == bs2.cubics.length) ? 1 : doubleMapper.mapBack(Utils.positiveModulo(b2.endOutlineProgress + polygon2CutPoint, 1))
            const minb = Math.min(b1a, b2a)
            const { a: seg1, b: newb1 } = b1a > minb + Utils.AngleEpsilon ? b1.cutAtProgress(minb) : { a: b1, b: bs1.cubics[i1++] }
            const { a: seg2, b: newb2 } = b2a > minb + Utils.AngleEpsilon ? b2.cutAtProgress(Utils.positiveModulo(doubleMapper.map(minb) - polygon2CutPoint, 1)) : { a: b2, b: bs2.cubics[i2++] }

            ret.push({ a: seg1.cubic, b: seg2.cubic })
            b1 = newb1
            b2 = newb2
        }

        return ret
    }
}