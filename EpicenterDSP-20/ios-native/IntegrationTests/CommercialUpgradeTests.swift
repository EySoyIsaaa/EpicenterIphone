import Foundation
import XCTest
@testable import EpicenterDSP

final class CommercialUpgradeTests: XCTestCase {
    func testImportedMediaSurvivesContainerMove() throws {
        let documents = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let library = documents.appendingPathComponent("AudioLibrary/Artwork")
        try FileManager.default.createDirectory(at: library, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: documents) }
        let file = library.appendingPathComponent("disco 1.png")
        try Data([1]).write(to: file)
        let old = "/private/var/mobile/Containers/Data/Application/OLD/Documents/AudioLibrary/Artwork/disco 1.png"
        XCTAssertEqual(ImportedMediaPath.resolve(old, documents: documents), file.path)
        XCTAssertEqual(ImportedMediaPath.resolve(URL(fileURLWithPath: old).absoluteString, documents: documents), file.absoluteString)
        XCTAssertEqual(ImportedMediaPath.resolve(file.path, documents: documents), file.path)
        for untouched in [old + ".missing", "https://example.com/art", "/other/file.wav",
                          "/Documents/AudioLibrary/../Artwork/disco 1.png"] {
            XCTAssertEqual(ImportedMediaPath.resolve(untouched, documents: documents), untouched)
        }
    }
}
