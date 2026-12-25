import CoreGraphics

typealias FPoint = SIMD2<Float>

extension SIMD2 where Scalar == Float {
    @inline(__always) var squaredLength: Float { x * x + y * y }
    @inline(__always) var length: Float { squaredLength.squareRoot() }
    @inline(__always) func dot(_ o: Self) -> Float { x * o.x + y * o.y }
}

enum PathGeometry {

    static func length(_ points: [FPoint]) -> Float {
        var sum: Float = 0
        for i in points.indices.dropFirst() { sum += (points[i] - points[i - 1]).length }
        return sum
    }

    /// Tames touch jitter without rounding corners much; the ends stay where they are.
    static func smooth(_ points: [FPoint], alpha: Float = 0.6) -> [FPoint] {
        guard points.count > 2 else { return points }
        var out = points
        for i in 1..<(points.count - 1) { out[i] = points[i] * alpha + (points[i - 1] + points[i + 1]) * ((1 - alpha) / 2) }
        return out
    }

    /// `n` points at equal distances along the path. A path without length gives `n` times its
    /// first point.
    static func resample(_ points: [FPoint], count n: Int) -> [FPoint] {
        guard let first = points.first else { return [] }
        let total = length(points)
        var out = [first]
        out.reserveCapacity(n)
        guard total > 0 else { return Array(repeating: first, count: n) }
        let step = total / Float(n - 1)
        var i = 1, start: Float = 0
        while out.count < n - 1, i < points.count {
            let segment = points[i] - points[i - 1], l = segment.length
            let at = Float(out.count) * step
            if start + l >= at, l > 0 { out.append(points[i - 1] + segment * ((at - start) / l)) } else { start += l; i += 1 }
        }
        while out.count < n { out.append(points[points.count - 1]) }
        return out
    }
}
