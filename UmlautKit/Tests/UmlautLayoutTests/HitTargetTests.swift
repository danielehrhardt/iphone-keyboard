import CoreGraphics
import XCTest
@testable import UmlautLayout

/// Which key a touch belongs to when the likely next letters are known.
final class HitTargetTests: XCTestCase {
    let geometry = KeyboardGeometry(layout: GermanLayouts.letters(), size: CGSize(width: 390, height: 216))

    private func frame(_ c: Character) -> KeyFrame { geometry.keyFrames.first { $0.key.character == c && $0.key.isLetter }! }
    private func frame(_ action: KeyAction) -> KeyFrame { geometry.keyFrames.first { $0.key.action == action }! }

    /// `likely` is almost certain; `end` the odds that the word ends here, nil before a word.
    private func prior(_ likely: Character, end: Float? = nil) -> LetterPrior {
        var weights = [Float](repeating: 0, count: KeyAlphabet.count)
        weights[Int(KeyAlphabet.code(for: likely)!)] = 1
        return LetterPrior(weights: weights, endProbability: end)!
    }

    private func hit(_ x: CGFloat, _ y: CGFloat, _ prior: LetterPrior?) -> String? {
        // Touches are nudged up a little; these tests think in what is drawn.
        geometry.keyFrame(at: CGPoint(x: x, y: y + geometry.rowHeight * KeyboardGeometry.HitTuning.touchOffsetY), prior: prior)?.key.id
    }

    func testALikelyLetterTakesTheGapAndItsNeighboursEdge() {
        let o = frame("o"), p = frame("p")
        for x in [(o.frame.maxX + p.frame.minX) / 2, p.frame.minX + 1.5, p.frame.minX + p.frame.width * 0.2] {
            XCTAssertEqual(hit(x, p.frame.midY, prior("o")), "o")
            XCTAssertEqual(hit(x, p.frame.midY, prior("p")), "p")
        }
        let w = frame("w"), s = frame("s")
        XCTAssertEqual(hit(w.center.x, s.frame.minY + 0.5, nil), "s")
        XCTAssertEqual(hit(w.center.x, s.frame.minY + 0.5, prior("w")), "w")
    }

    func testTheMiddleOfAKeyIsNeverStolen() {
        for kf in geometry.keyFrames {
            for likely in "eaymnl" {
                for end in [nil, 0.05, 0.95] as [Float?] {
                    XCTAssertEqual(hit(kf.center.x, kf.center.y, prior(likely, end: end)), kf.key.id, "by \(likely)")
                }
            }
        }
        let o = frame("o"), p = frame("p")
        XCTAssertEqual(hit(p.center.x - p.frame.width * 0.25, p.frame.midY, prior("o")), "p")
        XCTAssertEqual(hit(o.center.x + o.frame.width * 0.25, o.frame.midY, prior("p")), "o")
    }

    /// "etwas" with the a on the top edge of shift is not "etwS".
    func testShiftGivesWayInsideAWord() {
        let shift = frame(.shift), a = frame("a")
        let edge = shift.frame.minY + 2
        XCTAssertEqual(hit(a.center.x, edge, nil), "shift")
        XCTAssertEqual(hit(a.center.x, edge, prior("a", end: 0.05)), "a")
        XCTAssertEqual(hit(shift.center.x, shift.frame.midY, prior("a", end: 0.05)), "shift")
        // Before a noun a tap there means shift, unless hardly any other letter can come.
        XCTAssertEqual(hit(a.center.x, edge, prior("e")), "shift")
    }

    /// A capital with the shift tap a little low does not open the symbols, "im" with the m a
    /// little far right does not delete the i.
    func testSymbolsAndBackspaceGiveWayAtTheirEdges() {
        let shift = frame(.shift), symbols = frame(.switchLayer(.symbols))
        XCTAssertEqual(hit(symbols.center.x, symbols.frame.minY + 2, nil), symbols.key.id)
        XCTAssertEqual(hit(symbols.center.x, symbols.frame.minY + 2, prior("e")), shift.key.id)
        let m = frame("m"), backspace = frame(.backspace)
        XCTAssertEqual(hit(backspace.frame.minX + 1, m.center.y, nil), backspace.key.id)
        XCTAssertEqual(hit(backspace.frame.minX + 1, m.center.y, prior("m", end: 0.05)), "m")
        XCTAssertEqual(hit(backspace.frame.minX + 1, m.center.y, prior("e", end: 0.05)), backspace.key.id)
    }

    /// "einen" with the n on the period or the space bar is not "eine." or "eine ".
    func testPeriodAndSpaceGiveWayWhileTheWordGoesOn() {
        let space = frame(.space), n = frame("n"), m = frame("m")
        let period = geometry.keyFrames.first { $0.key.action == .character(".") }!
        XCTAssertEqual(hit(n.center.x, space.frame.minY + 2, prior("n", end: 0.05)), "n")
        XCTAssertEqual(hit(n.center.x, space.frame.minY + 2, prior("n", end: 0.95)), "space")
        XCTAssertEqual(hit(n.center.x, space.frame.minY + 2, prior("n")), "n", "nobody starts a word with a space")
        XCTAssertEqual(hit(n.center.x, space.frame.minY + space.frame.height * 0.35, prior("n", end: 0.05)), "space")
        let overPeriod = min(max(m.center.x, period.frame.minX + 1), period.frame.maxX - 1)
        XCTAssertEqual(hit(overPeriod, period.frame.minY + 2, prior("m", end: 0.05)), "m")
        XCTAssertEqual(hit(period.center.x, period.center.y, prior("m", end: 0.05)), period.key.id)
    }

    /// "die.Ukraine": between words the space bar owns the edge of the period, a deliberate tap keeps it.
    func testSpaceTakesTheEdgeOfThePeriodAtTheEndOfAWord() {
        let period = geometry.keyFrames.first { $0.key.action == .character(".") }!
        let y = period.center.y
        for end in [0.05, 0.5, 0.95] as [Float] {
            XCTAssertEqual(hit(period.frame.minX + period.frame.width * 0.1, y, prior("n", end: end)), "space")
            XCTAssertEqual(hit(period.frame.minX + period.frame.width * 0.25, y, prior("n", end: end)), period.key.id)
        }
    }

    func testBackspaceKeepsAllButItsEdge() {
        let backspace = frame(.backspace), m = frame("m")
        XCTAssertEqual(hit(backspace.frame.minX + backspace.frame.width * 0.25, backspace.frame.midY, prior("m")), "backspace")
        XCTAssertEqual(hit(m.frame.maxX - 3, m.frame.midY, prior("n")), "m")
    }

    func testWithoutAPriorItIsThePlainHitTest() {
        for y in stride(from: 0, through: 216, by: 3) {
            for x in stride(from: 0, through: 390, by: 3) {
                let p = CGPoint(x: x, y: y)
                XCTAssertEqual(geometry.keyFrame(at: p, prior: nil)?.key.id, geometry.keyFrame(at: p)?.key.id)
            }
        }
    }
}
