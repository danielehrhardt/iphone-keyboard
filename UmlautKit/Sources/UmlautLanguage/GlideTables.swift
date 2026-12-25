import CoreGraphics
import Foundation
import UmlautLayout

typealias Float8 = SIMD8<Float>

@inline(__always) func lesser(_ a: Float8, _ b: Float8) -> Float8 { a.replacing(with: b, where: b .< a) }
@inline(__always) func lesser(_ a: SIMD4<Float>, _ b: SIMD4<Float>) -> SIMD4<Float> { a.replacing(with: b, where: b .< a) }
@inline(__always) private func least8(_ v: Float8) -> Float {
    let h = v.lowHalf.replacing(with: v.highHalf, where: v.highHalf .< v.lowHalf)
    let q = h.lowHalf.replacing(with: h.highHalf, where: h.highHalf .< h.lowHalf)
    return min(q.x, q.y)
}

/// Cost of a bit of path in direction d for a finger going straight from key a along `ab`: how far
/// off the line it is, how far it points elsewhere. r is its place as seen from a.
@inline(__always)
private func stepCost(_ rx: Float8, _ ry: Float8, _ dx: Float8, _ dy: Float8, _ abx: Float8, _ aby: Float8, _ inverse: Float8,
                      _ ux: Float8, _ uy: Float8, _ cap: Float8, _ location: Float8, _ direction: Float8) -> Float8 {
    var f = (rx * abx + ry * aby) * inverse
    f = lesser(f.replacing(with: 0, where: f .< 0), Float8(repeating: 1))
    let ex = rx - f * abx, ey = ry - f * aby
    return lesser(ex * ex + ey * ey, cap) * location + (1 - (dx * ux + dy * uy)) * direction
}

/// A glide (or the part of one that belongs to one word) against every key it comes near. All
/// scoring is table lookup after this: `step(a, b)` holds, summed up along the path, how badly
/// each bit of it fits a finger on its way from key a to key b.
final class GlideTables {
    /// Points along the path, equally far apart.
    let n: Int
    /// `n` rounded up to whole vectors.
    let stride: Int
    /// Keys the path comes near; the others can't be part of the word.
    let keyCount: Int
    /// Letter code → row in the tables, −1 for keys the path doesn't reach.
    let rowOfCode: [Int8]
    /// ä, ö and ü → row of a, o and u, −1 where they share a key anyway.
    let rowOfBase: [Int8]
    /// The codes that have one.
    let umlautsOnBase: UInt32
    private let codeOfRow: [UInt8]
    private(set) var codeMask: UInt32 = 0
    private(set) var startMask: UInt32 = 0
    private(set) var endMask: UInt32 = 0
    /// Codes that can still follow at or after a sample.
    private(set) var maskFrom: [UInt32]

    private let memory: UnsafeMutableRawPointer
    /// Cost of the key being meant at a sample in the middle of the word, `key * stride + t`.
    let key: UnsafeMutablePointer<Float>
    /// The same for the first letter, minus `key`: the glide starts on it, or comes up from the space bar.
    let first: UnsafeMutablePointer<Float>
    /// The same for the last letter, path after it included.
    let last: UnsafeMutablePointer<Float>
    /// Least cost of everything from here on, the key itself included, whatever the word.
    let rest: UnsafeMutablePointer<Float>
    /// Least value of `rest` from a block of four samples on, `key * stride / 4 + block`.
    let restFrom: UnsafeMutablePointer<Float>
    /// Least cost of any word at all.
    private(set) var best: Float = .infinity

    /// Cost at which `GlideSearch` starts to blame a sloppy finger rather than the word.
    let scale: Float

    static let unreachable: Float = 1e6

    private let steps: UnsafeMutablePointer<Float>
    private let stepReady: UnsafeMutablePointer<Bool>
    /// Middle and direction of each step, x and y.
    private let midX, midY, dirX, dirY: UnsafeMutablePointer<Float8>
    private let centers: [FPoint]
    /// First and last sample each key is near.
    let nearFrom: [Int], nearTo: [Int]
    private let location: Float, locationCap: Float, direction: Float

    init?(points raw: [FPoint], reached: [Float]?, keys allCenters: [FPoint], entersFromSpace: Bool, leavesToSpace: Bool, parameters p: GlideDecoder.Parameters) {
        let length = PathGeometry.length(raw)
        guard length > p.minLength else { return nil }
        n = min(p.maxSamples, max(p.minSamples, Int(length * p.samplesPerKey)))
        stride = (n + 7) / 8 * 8
        let n = self.n, stride = self.stride
        let points = PathGeometry.resample(raw, count: n)
        let spacing = length / Float(n - 1)
        scale = p.scale + p.scalePerLength * length
        let slowness = p.slow > 0 ? Self.slowness(raw, reached, count: n, spacing: spacing) : nil
        location = p.location * spacing; direction = p.direction * spacing; locationCap = p.locationCap

        let reach = p.reach * p.reach
        // Squared distance of every key to the bit of path around every sample.
        let near = Self.distances(allCenters, points, stride: stride)
        var close: [(code: Int, from: Int, to: Int)] = []
        for c in allCenters.indices {
            var from = n, to = -1
            for t in 0..<n where near[c * stride + t] <= reach { to = t; if from == n { from = t } }
            if to >= 0 { close.append((c, from, to)) }
        }
        // Keys the path leaves late come first: near its end `boundRest` needs only those.
        close.sort { $0.to > $1.to }
        let codes = close.map(\.code), centers = codes.map { allCenters[$0] }
        var rows = [Int8](repeating: -1, count: allCenters.count)
        for (row, c) in codes.enumerated() { rows[c] = Int8(row) }
        guard !codes.isEmpty else { return nil }
        maskFrom = [UInt32](repeating: 0, count: n)
        let bases = allCenters.indices.map { c -> Int8 in
            guard c >= KeyAlphabet.baseCount, let base = Self.bases[UInt8(c)].map(Int.init), allCenters[base] != allCenters[c] else { return -1 }
            return rows[base]
        }
        rowOfBase = bases
        umlautsOnBase = bases.indices.reduce(0) { $0 | (bases[$1] >= 0 ? 1 << UInt32($1) : 0) }
        codeOfRow = codes.map(UInt8.init)
        rowOfCode = rows; keyCount = codes.count; self.centers = centers
        nearFrom = close.map(\.from); nearTo = close.map(\.to)
        let k = keyCount
        let floats = (4 * k + k * k + 4) * stride + k * stride / 4
        memory = .allocate(byteCount: floats * 4 + k * k, alignment: 32)
        let base = memory.bindMemory(to: Float.self, capacity: floats)
        key = base; first = base + k * stride; last = base + 2 * k * stride; rest = base + 3 * k * stride
        steps = base + 4 * k * stride
        restFrom = base + (4 * k + k * k + 4) * stride
        stepReady = (memory + floats * 4).bindMemory(to: Bool.self, capacity: k * k)
        stepReady.initialize(repeating: false, count: k * k)
        let scratch = UnsafeMutableRawPointer(base + (4 * k + k * k) * stride).bindMemory(to: Float8.self, capacity: stride / 2)
        midX = scratch; midY = scratch + stride / 8; dirX = scratch + stride / 4; dirY = scratch + 3 * stride / 8
        for t in 0..<stride {
            let i = min(t, n - 2)
            let s = points[i + 1] - points[i], m = (points[i + 1] + points[i]) * 0.5, u = s / max(s.length, 1e-6)
            midX[t / 8][t % 8] = m.x; midY[t / 8][t % 8] = m.y; dirX[t / 8][t % 8] = u.x; dirY[t / 8][t % 8] = u.y
        }

        key.update(repeating: Self.unreachable, count: 4 * k * stride)
        restFrom.update(repeating: Self.unreachable, count: k * stride / 4)
        for (row, c) in codes.enumerated() {
            let center = centers[row], bit = UInt32(1) << UInt32(c)
            codeMask |= bit
            let key = self.key + row * stride, first = self.first + row * stride, last = self.last + row * stride
            for t in nearFrom[row]...nearTo[row] where near[c * stride + t] <= reach {
                key[t] = p.key * near[c * stride + t] + p.letter - p.slow * (slowness?[t] ?? 0)
            }
            for t in 0...nearTo[row] { maskFrom[t] |= bit }

            if entersFromSpace {
                fillSteps(from: points[0], to: center, first)
                startMask |= bit
            } else {
                let d = (points[0] - center).squaredLength
                if d <= p.startReach * p.startReach {
                    first[0] = p.start * d - key[0]
                    startMask |= bit
                }
            }
            if leavesToSpace {
                fillSteps(from: center, to: points[n - 1], last)
                let total = last[n - 1]
                for t in 0..<n { last[t] = key[t] + total - last[t] }
                endMask |= bit
            } else {
                var t = n - 1
                while t >= 0, Float(n - 1 - t) * spacing <= p.maxTail {
                    let d = (points[t] - center).squaredLength
                    if d <= p.endReach * p.endReach {
                        last[t] = p.end * d + p.tail * Float(n - 1 - t) * spacing
                        endMask |= bit
                    }
                    t -= 1
                }
            }
        }
        boundRest()
    }

    deinit { memory.deallocate() }

    private static let bases = Dictionary(uniqueKeysWithValues: (0..<UInt8(KeyAlphabet.count)).compactMap { c in KeyAlphabet.baseCode(for: c).map { (c, $0) } })

    @inline(__always) func row(of code: UInt8, _ onBaseKeys: Bool) -> Int8 {
        onBaseKeys && rowOfBase[Int(code)] >= 0 ? rowOfBase[Int(code)] : rowOfCode[Int(code)]
    }

    /// A key's bit in the masks.
    @inline(__always) func bitOfRow(_ row: Int8) -> UInt32 { 1 << UInt32(codeOfRow[Int(row)]) }

    /// Costs of the path up to each sample as part of a run from key `a` to key `b`.
    @inline(__always)
    func step(_ a: Int, _ b: Int) -> UnsafePointer<Float> {
        let out = steps + (a * keyCount + b) * stride
        if !stepReady[a * keyCount + b] {
            fillSteps(from: centers[a], to: centers[b], out)
            stepReady[a * keyCount + b] = true
        }
        return UnsafePointer(out)
    }

    private func fillSteps(from a: FPoint, to b: FPoint, _ out: UnsafeMutablePointer<Float>) {
        let run = Run(from: a, to: b)
        let vectors = UnsafeMutableRawPointer(out).assumingMemoryBound(to: Float8.self)
        let ax = Float8(repeating: a.x), ay = Float8(repeating: a.y)
        let abx = Float8(repeating: run.along.x), aby = Float8(repeating: run.along.y), inverse = Float8(repeating: run.inverse)
        let ux = Float8(repeating: run.unit.x), uy = Float8(repeating: run.unit.y)
        let cap = Float8(repeating: locationCap), location = Float8(repeating: self.location), direction = Float8(repeating: self.direction)
        for i in 0..<(stride / 8) {
            vectors[i] = stepCost(midX[i] - ax, midY[i] - ay, dirX[i], dirY[i], abx, aby, inverse, ux, uy, cap, location, direction)
        }
        var sum: Float = 0
        for t in 0..<stride { let v = out[t]; out[t] = sum; if t < n - 1 { sum += v } }
    }

    private struct Run {
        let along: FPoint, unit: FPoint, inverse: Float
        init(from a: FPoint, to b: FPoint) {
            along = b - a
            let l = along.length
            unit = l > 1e-3 ? along / l : FPoint(0, 0)
            inverse = 1 / max(l * l, 1e-6)
        }
    }

    /// Fills `rest` from the end of the path to its start: the cheapest way on from every key at
    /// every sample if any letter could follow any other.
    private func boundRest() {
        let k = keyCount, blocks = (k + 7) / 8, n = self.n, stride = self.stride
        let cap = Float8(repeating: locationCap), location = Float8(repeating: self.location), direction = Float8(repeating: self.direction)
        let none = Float8(repeating: Self.unreachable)
        // For every key a the runs to all keys b, eight at a time: six fields, then what is ahead.
        withUnsafeTemporaryAllocation(of: Float8.self, capacity: (6 * k + 1) * blocks) { m in
            let runs = m.baseAddress!, now = runs + 6 * k * blocks
            let nowScalars = UnsafeMutableRawPointer(now).assumingMemoryBound(to: Float.self)
            for a in 0..<k {
                let r = runs + a * 6 * blocks
                let f = UnsafeMutableRawPointer(r).assumingMemoryBound(to: Float.self), width = blocks * 8
                for b in 0..<width {
                    let run = Run(from: centers[a], to: centers[min(b, k - 1)])
                    f[b] = run.along.x; f[width + b] = run.along.y; f[2 * width + b] = run.inverse
                    f[3 * width + b] = run.unit.x; f[4 * width + b] = run.unit.y
                }
                for i in 0..<blocks { r[5 * blocks + i] = none }
            }
            for i in 0..<blocks { now[i] = none }
            let mx = UnsafeRawPointer(midX).assumingMemoryBound(to: Float.self), my = UnsafeRawPointer(midY).assumingMemoryBound(to: Float.self)
            let dx = UnsafeRawPointer(dirX).assumingMemoryBound(to: Float.self), dy = UnsafeRawPointer(dirY).assumingMemoryBound(to: Float.self)
            var live = 0
            for t in Swift.stride(from: n - 1, through: 0, by: -1) {
                var least = Self.unreachable
                while live < blocks, nearTo[live * 8] > t { live += 1 }
                let dirX = Float8(repeating: dx[t]), dirY = Float8(repeating: dy[t])
                for a in 0..<k {
                    var on = Self.unreachable
                    if t < n - 1, t >= nearFrom[a] {
                        let r = runs + a * 6 * blocks
                        let rx = Float8(repeating: mx[t] - centers[a].x), ry = Float8(repeating: my[t] - centers[a].y)
                        var low = none
                        for i in 0..<live {
                            let c = stepCost(rx, ry, dirX, dirY, r[i], r[blocks + i], r[2 * blocks + i], r[3 * blocks + i], r[4 * blocks + i], cap, location, direction)
                            let ahead = lesser(r[5 * blocks + i], now[i]) + c
                            r[5 * blocks + i] = ahead
                            low = lesser(low, ahead)
                        }
                        on = least8(low)
                    }
                    let v = min(last[a * stride + t], key[a * stride + t] + on)
                    rest[a * stride + t] = v
                    least = min(least, v)
                }
                for a in 0..<k {
                    let v = min(rest[a * stride + t], key[a * stride + t] + least)
                    rest[a * stride + t] = v
                    nowScalars[a] = v
                    let block = a * stride / 4 + t / 4
                    restFrom[block] = min(v, t % 4 == 3 && t + 1 < n ? restFrom[block + 1] : t == n - 1 ? Self.unreachable : restFrom[block])
                    best = min(best, first[a * stride + t] + v)
                }
            }
        }
    }

    /// `key * stride + t`: squared distance to the path between the neighbours of sample t.
    private static func distances(_ keys: [FPoint], _ points: [FPoint], stride: Int) -> [Float] {
        let n = points.count, blocks = (keys.count + 7) / 8
        var out = [Float](repeating: .infinity, count: blocks * 8 * stride)
        for block in 0..<blocks {
            var x = Float8(repeating: 1e4), y = x
            for i in 0..<8 where block * 8 + i < keys.count { x[i] = keys[block * 8 + i].x; y[i] = keys[block * 8 + i].y }
            var previous = Float8(repeating: .infinity)
            for t in 0..<n {
                var d = previous
                if t + 1 < n {
                    let s = points[t + 1] - points[t], inverse = 1 / max(s.squaredLength, 1e-9)
                    let ax = points[t].x - x, ay = points[t].y - y
                    var f = (ax * s.x + ay * s.y) * -inverse
                    f = lesser(f.replacing(with: 0, where: f .< 0), Float8(repeating: 1))
                    let ex = ax + f * s.x, ey = ay + f * s.y
                    previous = ex * ex + ey * ey
                    d = lesser(d, previous)
                }
                for i in 0..<8 { out[(block * 8 + i) * stride + t] = d[i] }
            }
        }
        return out
    }

    /// How slow the finger is around each sample: logarithm of the time spent there over the
    /// average, nil without usable times.
    private static func slowness(_ path: [FPoint], _ reached: [Float]?, count n: Int, spacing: Float) -> [Float]? {
        guard let reached, reached.count == path.count, reached[path.count - 1] > 0 else { return nil }
        var spent = [Float](repeating: 0, count: n)
        var arc: Float = 0
        for i in 1..<path.count {
            // A long silence (the app stalled) is not a pause the user made.
            let time = min(0.25, max(0, reached[i] - reached[i - 1]))
            let from = arc / spacing
            arc += (path[i] - path[i - 1]).length
            let to = arc / spacing
            var x = from
            while x < to {
                let bin = min(n - 1, Int(x + 0.5)), edge = bin == n - 1 ? to : min(to, Float(bin) + 0.5)
                spent[bin] += time * (edge - x) / (to - from)
                x = max(edge, x.nextUp)
            }
        }
        let mean = max(1e-4, spent[1..<(n - 1)].reduce(0, +) / Float(n - 2))
        var out = [Float](repeating: 0, count: n)
        for t in 1..<(n - 1) {
            let s = 0.25 * spent[t - 1] + 0.5 * spent[t] + 0.25 * spent[t + 1]
            out[t] = min(1.5, max(-1, log(max(s, 1e-4) / mean)))
        }
        return out
    }
}
