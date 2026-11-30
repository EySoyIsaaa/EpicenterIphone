import AVFoundation
import Foundation
import XCTest
@testable import EpicenterDSP

final class CommercialUpgradeTests: XCTestCase {
    func testOnlyCurrentHostOutputsCanPermitRendering() {
        let wired = (AVAudioSession.Port.headphones, "Auriculares", "jack")
        let bt = (AVAudioSession.Port.bluetoothA2DP, "Mis EpicenterDSP Global Headphones", "bt-id")
        let own = (AVAudioSession.Port.airPlay, "Global", "route:45504943-474C-4F42-8000-000000000001")
        XCTAssertNil(EpicenterGlobalRoute.outputBlockReason([wired, bt]))
        XCTAssertNotNil(EpicenterGlobalRoute.outputBlockReason([]))
        XCTAssertNotNil(EpicenterGlobalRoute.outputBlockReason([wired, own]))
        XCTAssertNotNil(EpicenterGlobalRoute.outputBlockReason([(.airPlay, "AirPlay", "?")]))
        XCTAssertNotNil(EpicenterGlobalRoute.outputBlockReason([(.airPlay, "EpicenterDSP Global", "unknown")]))
    }

    func testVirtualOrUnidentifiedOutputCannotOpenGateWithAPhysicalPort() {
        let speaker = (AVAudioSession.Port.builtInSpeaker, "Speaker", "Speaker")
        for port in ["MediaDeviceExtension", "unknown-future-output"] {
            XCTAssertNotNil(EpicenterGlobalRoute.outputBlockReason([speaker, (.init(rawValue: port), "Otro", "123")]))
        }
        for port in [AVAudioSession.Port.usbAudio, .carAudio, .headphones, .bluetoothA2DP] {
            XCTAssertNil(EpicenterGlobalRoute.outputBlockReason([(port, "Test", "id")]))
        }
        let options: AVAudioSession.CategoryOptions = [.mixWithOthers, .defaultToSpeaker, .allowBluetoothA2DP]
        XCTAssertEqual(options.rawValue, 41)
    }

    func testIsolationVariantsExcludeLocalMedia() {
        for variant in [RoutingExperiment.prototype, .isolated, .localEngine, .localObservers, .multiRoute] {
            XCTAssertTrue(variant.isolatedLaunch)
            XCTAssertFalse(variant.usesLocalMedia)
        }
        XCTAssertFalse(RoutingExperiment.withoutMedia.isolatedLaunch)
        XCTAssertFalse(RoutingExperiment.withoutMedia.usesLocalMedia)
        XCTAssertTrue(RoutingExperiment.unified.usesLocalMedia)
    }

    func testCommercialFavoritesPlaylistsAndHistoryKeepTrackIDs() throws {
        let suite = "build24.tests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(["track-a"], forKey: "epicenter.favorites.v1")
        defaults.set(["track-b", "track-a"], forKey: "epicenter.recentlyPlayed.v1")
        let playlist = #"[{"id":"set-1","trackIds":["track-a","track-b"],"name":"Mi lista","createdAt":1234}]"#
        defaults.set(Data(playlist.utf8), forKey: "epicenter.playlists.v1")
        let library = LibraryStore(defaults: defaults)
        XCTAssertTrue(library.isFavorite("track-a"))
        XCTAssertEqual(library.recentlyPlayedIds, ["track-b", "track-a"])
        XCTAssertEqual(library.playlist("set-1")?.trackIds, ["track-a", "track-b"])
        library.renamePlaylist("set-1", to: "Lista 20")
        let reopened = LibraryStore(defaults: defaults)
        XCTAssertEqual(reopened.playlist("set-1")?.name, "Lista 20")
        XCTAssertEqual(reopened.playlist("set-1")?.trackIds, ["track-a", "track-b"])
    }

    func testImportedMediaSurvivesContainerMove() throws {
        let documents = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let library = documents.appendingPathComponent("AudioLibrary/Artwork")
        try FileManager.default.createDirectory(at: library, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: documents) }
        let file = library.appendingPathComponent("disco 1.png")
        try Data([1]).write(to: file)
        let old = "/private/var/mobile/Containers/Data/Application/00000000-0000-0000-0000-000000000012/Documents/AudioLibrary/Artwork/disco 1.png"
        XCTAssertEqual(ImportedMediaPath.resolve(old, documents: documents), file.path)
        XCTAssertEqual(ImportedMediaPath.resolve(URL(fileURLWithPath: old).absoluteString, documents: documents), file.absoluteString)
        XCTAssertEqual(ImportedMediaPath.resolve(file.path, documents: documents), file.path)
        for untouched in [old + ".missing", "/other/Documents/AudioLibrary/Artwork/disco 1.png", "https://example.com/art", "/other/file.wav",
                          "/Documents/AudioLibrary/../Artwork/disco 1.png"] {
            XCTAssertEqual(ImportedMediaPath.resolve(untouched, documents: documents), untouched)
        }
    }
}
