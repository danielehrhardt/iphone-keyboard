import Testing
import UIKit
@testable import Umlaut

@MainActor
struct TrailLayerTests {
    @Test func aNewGlideNeverShowsTheLastOne() async throws {
        let trail = TrailLayer()
        trail.add([CGPoint(x: 0, y: 0), CGPoint(x: 60, y: 0), CGPoint(x: 120, y: 40)])
        for _ in 0..<100 where trail.root.path == nil { try await Task.sleep(for: .milliseconds(10)) }
        #expect(trail.root.path != nil)
        trail.end()
        #expect(trail.root.path != nil)
        trail.add([CGPoint(x: 200, y: 80)])
        #expect(trail.root.opacity == 1)
        #expect(trail.root.path == nil)
        trail.end()
    }
}
