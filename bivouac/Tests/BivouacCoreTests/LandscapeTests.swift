import Foundation
import Testing
@testable import BivouacCore

@Suite struct LandscapeTests {
    @Test func anUnknownOrMissingChoiceIsTheFirstLandscape() {
        #expect(Landscape(saved: nil) == .bardenas)
        #expect(Landscape(saved: "atlantide") == .bardenas)
        #expect(Landscape(saved: "namibie") == .namibie)
    }

    /// A choice with no pictures would open a window that says « inconnu »; pictures with no choice would never be seen.
    @Test func theMenuAndTheFoldersAgree() throws {
        let folder = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../../scene/landscapes").standardizedFileURL
        let found = try FileManager.default.contentsOfDirectory(atPath: folder.path).filter { FileManager.default.fileExists(atPath: folder.appending(path: "\($0)/assets.json").path) }
        #expect(Set(found) == Set(Landscape.allCases.map(\.rawValue)))
    }
}
