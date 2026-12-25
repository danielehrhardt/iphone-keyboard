import Foundation
import CoreGraphics

/// A key placed on screen.
public struct KeyFrame: Hashable, Sendable {
    public let key: Key
    /// Visible cap rectangle.
    public let frame: CGRect
    /// Larger rectangle that owns touches (gaps are split between neighbours).
    public let hitFrame: CGRect

    public var center: CGPoint { CGPoint(x: frame.midX, y: frame.midY) }
}

/// Lays out a `KeyboardLayout` in a given size. Mirrors the proportions of the system keyboard:
/// small horizontal gaps, slightly taller vertical gaps, space bar takes the remaining width.
public struct KeyboardGeometry: Hashable, Sendable {
    public let layout: KeyboardLayout
    public let size: CGSize
    public let keyFrames: [KeyFrame]
    public let unitWidth: CGFloat
    public let rowHeight: CGFloat
    public let horizontalGap: CGFloat
    public let verticalGap: CGFloat

    public struct Metrics: Hashable, Sendable {
        public var horizontalGap: CGFloat
        public var verticalGap: CGFloat
        public var sideInset: CGFloat
        public var topInset: CGFloat
        public var bottomInset: CGFloat
        /// Empty width in the middle of the letter and symbol layers: each half sits at its edge,
        /// under a thumb, and nothing lies on the fold of a foldable. 0 keeps one block of keys.
        public var splitGap: CGFloat

        public init(horizontalGap: CGFloat = 6, verticalGap: CGFloat = 11, sideInset: CGFloat = 3, topInset: CGFloat = 8, bottomInset: CGFloat = 4, splitGap: CGFloat = 0) {
            self.horizontalGap = horizontalGap
            self.verticalGap = verticalGap
            self.sideInset = sideInset
            self.topInset = topInset
            self.bottomInset = bottomInset
            self.splitGap = splitGap
        }

        public static let phonePortrait = Metrics()
        public static let phoneLandscape = Metrics(horizontalGap: 6, verticalGap: 7, sideInset: 3, topInset: 5, bottomInset: 3)
        public static let pad = Metrics(horizontalGap: 8, verticalGap: 10, sideInset: 6, topInset: 8, bottomInset: 6)
        /// iPhone Duo inner display, upright (669 pt wide): squarer keys than a stretched phone row.
        public static let unfoldedPortrait = Metrics(horizontalGap: 7, verticalGap: 10, sideInset: 4, topInset: 8, bottomInset: 4)
        /// iPhone Duo inner display, sideways (951 pt wide) with the fold down the middle.
        public static func unfoldedLandscape(width: CGFloat, split: Bool) -> Metrics {
            Metrics(horizontalGap: 7, verticalGap: 9, sideInset: 6, topInset: 6, bottomInset: 4,
                    splitGap: split ? (width * splitGapFraction).rounded() : 0)
        }
        /// Share of the width left empty between the halves: each half stays within thumb reach.
        public static let splitGapFraction: CGFloat = 0.27
    }

    /// The right half of a split space bar; the left half keeps the layout's own key.
    public static let splitSpaceID = "space.right"

    /// Whether the keys keep a gap in the middle (the split keyboard).
    public let isSplit: Bool

    public init(layout: KeyboardLayout, size: CGSize, metrics: Metrics = .phonePortrait) {
        self.layout = layout
        self.size = size
        horizontalGap = metrics.horizontalGap
        verticalGap = metrics.verticalGap

        let horizontalGap = metrics.horizontalGap, verticalGap = metrics.verticalGap
        let splitGap = Self.splits(layout.layer) ? max(0, metrics.splitGap) : 0
        isSplit = splitGap > 0
        let usableWidth = size.width - metrics.sideInset * 2 - splitGap
        let unit = (usableWidth - horizontalGap * (layout.columns - 1)) / layout.columns
        unitWidth = unit
        let rowCount = CGFloat(layout.rows.count)
        let usableHeight = size.height - metrics.topInset - metrics.bottomInset
        let rh = (usableHeight - verticalGap * (rowCount - 1)) / rowCount
        rowHeight = rh

        var frames: [KeyFrame] = []
        for (rowIndex, row) in layout.rows.enumerated() {
            let y = metrics.topInset + CGFloat(rowIndex) * (rh + verticalGap)
            // Space bar (or any single width-1 flexible key marked "space") absorbs leftover width.
            let fixedWidths = row.keys.map { key -> CGFloat in
                key.action == .space ? 0 : key.width * unit + (key.width - 1) * horizontalGap
            }
            let fixedTotal = fixedWidths.reduce(0, +) + horizontalGap * CGFloat(row.keys.count - 1)
            let insets = (row.leadingInset + row.trailingInset) * (unit + horizontalGap)
            let hasSpace = row.keys.contains { $0.action == .space }
            let spaceWidth = hasSpace ? max(unit, usableWidth - fixedTotal - insets) : 0
            let rowWidth = fixedTotal + spaceWidth + insets
            // Rows framed by function keys fill the width, the slack widening those two keys.
            let flankExtra = row.stretchesFlankKeys && !hasSpace && row.keys.count > 2
                ? max(0, usableWidth - rowWidth) / 2 : 0
            var x = metrics.sideInset + (usableWidth - rowWidth - flankExtra * 2) / 2 + row.leadingInset * (unit + horizontalGap)

            var placed: [(key: Key, cap: CGRect)] = []
            for (i, key) in row.keys.enumerated() {
                let isFlank = i == 0 || i == row.keys.count - 1
                let w = key.action == .space ? spaceWidth : fixedWidths[i] + (isFlank ? flankExtra : 0)
                placed.append((key, CGRect(x: x, y: y, width: w, height: rh)))
                x += w + horizontalGap
            }
            if splitGap > 0 {
                placed = Self.split(placed, at: metrics.sideInset + usableWidth / 2, gap: splitGap,
                                    keyGap: horizontalGap, unit: unit)
            }

            // Gaps are split between neighbours, so no touch inside the row falls between keys.
            let caps = placed.map { $0.cap }
            for (i, (key, frame)) in placed.enumerated() {
                let isFirst = i == 0, isLast = i == placed.count - 1
                let left = isFirst ? 0 : (caps[i - 1].maxX + frame.minX) / 2
                let right = isLast ? size.width : (frame.maxX + caps[i + 1].minX) / 2
                let hit = CGRect(x: left, y: frame.minY - verticalGap / 2,
                                 width: right - left, height: rh + verticalGap).integral
                frames.append(KeyFrame(key: key, frame: frame, hitFrame: hit))
            }
        }
        keyFrames = frames
    }

    /// The layers that split; the numeric pads stay one block.
    static func splits(_ layer: KeyboardLayer) -> Bool {
        switch layer {
        case .letters, .symbols, .extraSymbols: return true
        case .numberPad, .decimalPad, .phonePad: return false
        }
    }

    /// Moves the keys of the right half (centre at or right of `mid`) over by `gap`. A space bar
    /// across the middle becomes two, one per half, so either thumb has one.
    static func split(_ row: [(key: Key, cap: CGRect)], at mid: CGFloat, gap: CGFloat, keyGap: CGFloat, unit: CGFloat) -> [(key: Key, cap: CGRect)] {
        var result: [(key: Key, cap: CGRect)] = []
        for (key, cap) in row {
            if key.action == .space, cap.minX < mid - unit / 2, cap.maxX > mid + unit / 2 {
                let right = Key(id: splitSpaceID, action: .space, label: key.label, width: key.width, isFunction: key.isFunction)
                result.append((key, CGRect(x: cap.minX, y: cap.minY, width: mid - keyGap / 2 - cap.minX, height: cap.height)))
                result.append((right, CGRect(x: mid + keyGap / 2 + gap, y: cap.minY, width: cap.maxX - mid - keyGap / 2, height: cap.height)))
            } else if cap.midX >= mid - unit / 4 {
                result.append((key, cap.offsetBy(dx: gap, dy: 0)))
            } else {
                result.append((key, cap))
            }
        }
        return result
    }

    public func keyFrame(at point: CGPoint) -> KeyFrame? {
        if let exact = keyFrames.first(where: { $0.hitFrame.contains(point) }) { return exact }
        // Outside every hit box (e.g. beyond the last row): pick the nearest key on the nearest row.
        return keyFrames.min { distanceSquared($0.hitFrame, point) < distanceSquared($1.hitFrame, point) }
    }

    /// Tunables for the probabilistic hit test, in units of the key pitch (key + gap).
    public enum HitTuning {
        /// Assumed touch scatter around the intended key centre. With a flat prior the decision
        /// boundary between neighbours stays at the midpoint, exactly like the plain hit test.
        public static let sigmaX: CGFloat = 0.3
        public static let sigmaY: CGFloat = 0.3
        /// Tempering of the prior (1 = trust it fully). Keeps the Gaussian term meaningful: a
        /// moderately likely key wins the gap and a sliver of its neighbour, only a near-certain
        /// one reaches the cap below.
        public static let priorWeight: CGFloat = 0.75
        /// How far a likely key may reach beyond its own hit box. The winner takes the whole gap
        /// plus a good part of the neighbour's cap edge, so a slightly off tap towards a likely
        /// letter lands on it instead of feeling like it hit dead space. The neighbour always
        /// keeps the central half of its cap (see `HitTargetTests`), well inside normal touch
        /// scatter, so a deliberate tap on an "unexpected" key is never stolen.
        public static let maxReachX: CGFloat = 0.26
        public static let maxReachY: CGFloat = 0.2
        /// The space bar's vertical reach into the bottom row once the word looks finished: the
        /// row gap and the bottom edge of the caps above, no more than a letter reaches into its
        /// neighbours. A wrong space splits a word and autocorrect cannot mend that ("den" + a
        /// low "n" for "denn"), so the letter keeps all but the bottom ~12 % of its cap.
        public static let maxReachSpaceY: CGFloat = 0.2
        /// How likely the other keys around the letters are, as a share of all taps: hardly anybody
        /// presses shift inside a word, but an "a" often lands on its edge ("etwS").
        static let shiftInWord: Float = 0.003, shiftAtStart: Float = 0.12
        /// 123 together with the end of a word ("?") and before one (a number); backspace anywhere.
        static let symbolsAtEnd: Float = 0.03, symbolsAtStart: Float = 0.005, backspace: Float = 0.02
        /// Period and comma together with the end of a word; and the space bar before a word.
        static let punctuationAtEnd: Float = 0.12, punctuationAtStart: Float = 0.002, spaceAtStart: Float = 0.02
        /// Finger pads land a little below where the user believes they tapped; touches are
        /// nudged upward to compensate (fraction of the row height). Part of the feature, so
        /// disabling dynamic hit targets restores the plain hit test exactly.
        public static let touchOffsetY: CGFloat = 0.08
    }

    /// Hit test with dynamic hit-target resizing: on the letters layer, letter keys that are
    /// likely to be typed next (`prior`) own the gaps around them and a good part of their
    /// neighbours' edges. Shift, 123, period and comma give way inside a word, and the space bar grows
    /// into the bottom row or shrinks with the odds that the word ends here. The drawn keys never
    /// change, only the invisible touch areas. Without a prior, or for any other key, this is the
    /// plain geometric hit test.
    public func keyFrame(at touch: CGPoint, prior: LetterPrior?) -> KeyFrame? {
        guard let prior, layout.layer == .letters else { return keyFrame(at: touch) }
        let point = CGPoint(x: touch.x, y: touch.y - rowHeight * HitTuning.touchOffsetY)
        return predictedKeyFrame(at: point, prior: prior, shift: { _ in .zero })
    }

    /// The shared core of the predictive hit tests: every letter key, judged from its centre moved
    /// by `shift` (the learned tap-map offset, `.zero` for the printed centre), the space bar, shift,
    /// 123, backspace, period and comma compete for the touch by
    /// `priorWeight · log P(key) − ½ · normalised squared distance`. A candidate must reach the
    /// touch within `maxReachX/Y` of its own hit box. Any other key keeps its plain hit box.
    func predictedKeyFrame(at point: CGPoint, prior: LetterPrior, shift: (UInt8) -> CGPoint) -> KeyFrame? {
        guard let plain = keyFrame(at: point) else { return nil }
        guard Self.logPrior(plain.key, prior) != nil else { return plain }

        let pitchX = unitWidth + horizontalGap, pitchY = rowHeight + verticalGap
        let sigmaX = pitchX * HitTuning.sigmaX, sigmaY = pitchY * HitTuning.sigmaY
        let reachX = pitchX * HitTuning.maxReachX, reachY = pitchY * HitTuning.maxReachY

        var best: KeyFrame?
        var bestScore = -CGFloat.infinity
        for kf in keyFrames {
            guard let logPrior = Self.logPrior(kf.key, prior) else { continue }
            let offset = kf.key.isLetter ? kf.key.character.flatMap(KeyAlphabet.code).map(shift) ?? .zero : .zero
            let reach = kf.key.action == .space ? pitchY * HitTuning.maxReachSpaceY : reachY
            guard kf.hitFrame.offsetBy(dx: offset.x, dy: offset.y).insetBy(dx: -reachX, dy: -reach).contains(point) else { continue }
            // A wide key (the space bar) is as close as its nearest key-sized slot, not its middle.
            let halfSpan = max(0, (kf.frame.width - unitWidth) / 2)
            let cx = min(max(point.x, kf.center.x + offset.x - halfSpan), kf.center.x + offset.x + halfSpan)
            let dx = (point.x - cx) / sigmaX, dy = (point.y - kf.center.y - offset.y) / sigmaY
            let score = HitTuning.priorWeight * CGFloat(logPrior) - 0.5 * (dx * dx + dy * dy)
            if score > bestScore { bestScore = score; best = kf }
        }
        return best ?? plain
    }

    /// ln P(the next tap is this key); nil for keys that take no part.
    private static func logPrior(_ key: Key, _ prior: LetterPrior) -> Float? {
        let isInWord = prior.endProbability > 0
        switch key.action {
        case .character(let text):
            if key.isLetter { return key.character.flatMap(KeyAlphabet.code).map(prior.logProbability) }
            guard text == "." || text == "," else { return nil }
            return log(isInWord ? prior.endProbability * HitTuning.punctuationAtEnd : HitTuning.punctuationAtStart)
        case .space: return isInWord ? prior.logEndProbability : log(HitTuning.spaceAtStart)
        case .shift: return log(isInWord ? HitTuning.shiftInWord : HitTuning.shiftAtStart)
        case .switchLayer: return log(isInWord ? prior.endProbability * HitTuning.symbolsAtEnd : HitTuning.symbolsAtStart)
        case .backspace: return log(HitTuning.backspace)
        default: return nil
        }
    }

    public func keyFrame(for key: Key) -> KeyFrame? {
        keyFrames.first { $0.key.id == key.id }
    }

    private func distanceSquared(_ rect: CGRect, _ p: CGPoint) -> CGFloat {
        let dx = max(rect.minX - p.x, 0, p.x - rect.maxX)
        let dy = max(rect.minY - p.y, 0, p.y - rect.maxY)
        return dx * dx + dy * dy
    }
}
