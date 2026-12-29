// Whether the open window is in front of the owner, or only peeks out from behind another.
import CoreGraphics
import Foundation

/// `above`: what the window server lists in front of the window. Only ordinary windows count: the menu bar, the Dock and overlays do not.
public func isCovered(_ frame: CGRect, by above: [[String: Any]]) -> Bool {
    above.contains { w in
        guard (w[kCGWindowLayer as String] as? NSNumber)?.intValue == 0, (w[kCGWindowAlpha as String] as? NSNumber)?.doubleValue ?? 1 > 0,
              let b = w[kCGWindowBounds as String] as? NSDictionary, let other = CGRect(dictionaryRepresentation: b) else { return false }
        let shared = other.intersection(frame)
        return shared.width > 1 && shared.height > 1
    }
}
