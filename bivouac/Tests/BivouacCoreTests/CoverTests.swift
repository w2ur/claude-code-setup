import CoreGraphics
import Foundation
import Testing
@testable import BivouacCore

@Suite struct Cover {
    let frame = CGRect(x: 195, y: 84, width: 1070, height: 720)
    func w(_ x: Double, _ y: Double, _ width: Double, _ height: Double, layer: Int = 0) -> [String: Any] {
        [kCGWindowLayer as String: layer, kCGWindowBounds as String: ["X": x, "Y": y, "Width": width, "Height": height]]
    }

    // Regression: a strip still in sight counted as in front, and the click on the tent closed the window.
    @Test func aWindowThatOnlyPeeksOutIsCovered() { #expect(isCovered(frame, by: [w(150, 207, 1274, 674)])) }

    @Test func nothingInFrontOrBesideItOrOnAnotherLayer() {
        #expect(!isCovered(frame, by: []))
        #expect(!isCovered(frame, by: [w(1265, 84, 100, 720), w(0, 0, 1440, 900, layer: 25), [:]]))
    }
}
