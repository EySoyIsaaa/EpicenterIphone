import AVFoundation
import CryptoKit
import Foundation
import UIKit
import UniformTypeIdentifiers

final class NativeTrackImporter: NSObject, UIDocumentPickerDelegate {
    private static let audioDocumentTypes = [
        "public.audio",
        "public.mp3",
        "public.mpeg-4-audio",
        "com.apple.m4a-audio",
        "com.apple.protected-mpeg-4-audio",
        "org.xiph.flac",
        "com.microsoft.waveform-audio",
        "public.aifc-audio",
        "public.aiff-audio",
    ]

    private let repository: NativeTrackRepository
    private var completion: ((Result<[NativeTrack], Error>) -> Void)?

    private lazy var audioLibraryDirectory: URL = {
        let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first!
        let directory = documents.appendingPathComponent("AudioLibrary", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }()

    private lazy var artworkDirectory: URL = {
        let directory = audioLibraryDirectory.appendingPathComponent("Artwork", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }()

    // Highest sample rate the DSP engine can play. Must stay in sync with
    // NativeAudioEngine.maxSafeDSPSampleRate so an import is only marked "ready" when
    // playback can actually handle it.
    private static let maxSupportedSampleRate = 192_000.0

    init(repository: NativeTrackRepository = NativeTrackRepository()) {
        self.repository = repository
        super.init()
    }

    func importTracks(from presenter: UIViewController, completion: @escaping (Result<[NativeTrack], Error>) -> Void) {
        self.completion = completion
        let lyricTypes=["lrc","ttml"].compactMap{UTType(filenameExtension:$0)?.identifier}
        let picker = UIDocumentPickerViewController(documentTypes: Self.audioDocumentTypes + lyricTypes, in: .open)
        picker.delegate = self
        picker.allowsMultipleSelection = true
        presenter.present(picker, animated: true)
    }

    func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
        completion?(.success([]))
        completion = nil
    }

    func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self = self else { return }
            var importedTracks: [NativeTrack] = []
            let sidecars=urls.filter{["lrc","ttml"].contains($0.pathExtension.lowercased())}
            for url in urls where !sidecars.contains(url) {
                do {
                    let track = try self.importSingleTrack(from: url)
                    let savedTrack = try self.repository.save(track)
                    self.removeDuplicateSandboxCopyIfNeeded(importedTrack: track, savedTrack: savedTrack)
                    self.importSidecar(for:url,selected:sidecars,track:savedTrack)
                    importedTracks.append(savedTrack)
                } catch {
                    NSLog("NativeTrackImporter failed for \(url.lastPathComponent): \(error.localizedDescription)")
                }
            }
            DispatchQueue.main.async { [weak self] in
                self?.completion?(.success(importedTracks))
                self?.completion = nil
            }
        }
    }

    private func importSidecar(for original:URL,selected:[URL],track:NativeTrack) {
        guard let local=track.localFilePath else{return}
        let base=original.deletingPathExtension()
        let candidates=selected.filter{$0.deletingPathExtension()==base} + ["lrc","ttml"].map{base.appendingPathExtension($0)}
        for candidate in candidates {
            let scoped=candidate.startAccessingSecurityScopedResource()
            defer{if scoped{candidate.stopAccessingSecurityScopedResource()}}
            let ext=candidate.pathExtension.lowercased()
            guard ["lrc","ttml"].contains(ext),let file=try? FileHandle(forReadingFrom:candidate) else{continue}
            defer{try? file.close()}
            guard let bytes=try? file.read(upToCount:1048577),bytes.count<=1048576 else{continue}
            let dest=URL(fileURLWithPath:local).deletingPathExtension().appendingPathExtension(ext)
            if (try? bytes.write(to:dest,options:.atomic)) != nil {return}
        }
    }
    private func importSingleTrack(from sourceURL: URL) throws -> NativeTrack {
        let didAccess = sourceURL.startAccessingSecurityScopedResource()
        defer {
            if didAccess {
                sourceURL.stopAccessingSecurityScopedResource()
            }
        }

        let resourceValues = try sourceURL.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
        let originalSizeBytes = Int64(resourceValues.fileSize ?? 0)
        let copiedURL = try copyIntoAudioLibrary(sourceURL)
        let copiedSizeBytes = Int64((try? copiedURL.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? Int(originalSizeBytes))
        let asset = AVURLAsset(url: copiedURL)
        let fallbackTitle = sourceURL.deletingPathExtension().lastPathComponent
        let metadata = readMetadata(from: asset)
        let audioProperties = readAudioProperties(from: asset, sizeBytes: copiedSizeBytes, fileExtension: copiedURL.pathExtension.lowercased())
        let durationMs = durationMs(for: asset)
        let now = Date()
        let bookmarkData = try? copiedURL.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil)
        let stableId = stableId(originalFileName: sourceURL.lastPathComponent, sizeBytes: copiedSizeBytes, durationMs: durationMs)
        if let item=asset.metadata.first(where:{ ($0.identifier?.rawValue ?? "").lowercased().hasSuffix("tsrc") || ($0.key as? String)?.lowercased()=="isrc" }),
           let value=item.stringValue, value.range(of:"^[A-Za-z]{2}[A-Za-z0-9]{3}[0-9]{7}$",options:.regularExpression) != nil {
            UserDefaults.standard.set(value.uppercased(),forKey:"fusion.isrc."+stableId)
        }
        let albumArtUri = try saveArtworkIfPresent(metadata.artworkData, stableId: stableId)
        let fileName = copiedURL.lastPathComponent
        let fileExtension = copiedURL.pathExtension.lowercased()
        let resolvedTitle = metadata.title?.nilIfBlank ?? fallbackTitle
        let optimization = optimizeForPlaybackIfNeeded(
            sourceURL: copiedURL,
            stableId: stableId,
            title: resolvedTitle,
            properties: audioProperties,
            fileExtension: fileExtension
        )

        let track = NativeTrack(
            id: UUID().uuidString,
            stableId: stableId,
            title: resolvedTitle,
            artist: metadata.artist?.nilIfBlank,
            album: metadata.album?.nilIfBlank,
            durationMs: durationMs,
            fileName: fileName,
            fileExtension: fileExtension,
            codec: audioProperties.codec,
            qualityClass: qualityClass(sampleRate: audioProperties.sampleRate, bitDepth: audioProperties.bitDepth, bitrate: audioProperties.bitrate, codec: audioProperties.codec, fileExtension: fileExtension),
            sourceUri: sourceURL.absoluteString,
            originalUrl: copiedURL.path,
            playbackUrl: optimization.playbackURL?.path,
            optimizedUrl: optimization.optimizedURL?.path,
            optimizedForPlayback: optimization.optimizedForPlayback,
            optimizationStatus: optimization.status,
            optimizationError: optimization.error,
            originalBitDepth: audioProperties.bitDepth,
            originalSampleRate: audioProperties.sampleRate,
            originalBitrate: audioProperties.bitrate,
            originalFormat: fileExtension,
            bookmarkData: bookmarkData,
            localFilePath: copiedURL.path,
            sourceType: NativeTrackSourceType.manualIOS.rawValue,
            addedAt: now,
            updatedAt: now,
            sizeBytes: copiedSizeBytes,
            sampleRate: audioProperties.sampleRate,
            bitDepth: audioProperties.bitDepth,
            bitrate: audioProperties.bitrate,
            channelCount: audioProperties.channelCount,
            albumArtUri: albumArtUri,
            isAvailable: FileManager.default.fileExists(atPath: copiedURL.path),
            playCount: 0,
            lastPlayedAt: nil
        )
        logImportedMetadata(title: resolvedTitle, properties: audioProperties, fileExtension: fileExtension)
        return track
    }

    private func removeDuplicateSandboxCopyIfNeeded(importedTrack: NativeTrack, savedTrack: NativeTrack) {
        guard importedTrack.id != savedTrack.id else { return }
        if let localFilePath = importedTrack.localFilePath, localFilePath != savedTrack.localFilePath {
            try? FileManager.default.removeItem(atPath: localFilePath)
        }
        if let albumArtUri = importedTrack.albumArtUri, albumArtUri != savedTrack.albumArtUri {
            try? FileManager.default.removeItem(atPath: albumArtUri)
        }
        if let optimizedUrl = importedTrack.optimizedUrl, optimizedUrl != savedTrack.optimizedUrl {
            try? FileManager.default.removeItem(atPath: optimizedUrl)
        }
    }


    private func optimizeForPlaybackIfNeeded(
        sourceURL: URL,
        stableId: String,
        title: String,
        properties: (sampleRate: Int?, bitDepth: Int?, bitrate: Int?, channelCount: Int?, codec: String?),
        fileExtension: String
    ) -> (playbackURL: URL?, optimizedURL: URL?, optimizedForPlayback: Bool, status: String, error: String?) {
        NSLog("[ImportOptimizer] original metadata id=\(stableId) title=\(title) bitDepth=\(properties.bitDepth.map(String.init) ?? "unknown") sampleRate=\(properties.sampleRate.map(String.init) ?? "unknown") bitrate=\(properties.bitrate.map(String.init) ?? "unknown") format=\(properties.codec ?? fileExtension)")

        // Native Hi-Res playback: keep the original file at full resolution and let the
        // audio engine decode/play it directly. We deliberately no longer downsample
        // Hi-Res to 16-bit/44.1kHz — that destroyed the exact quality this player exists
        // to deliver and was the reason 24/48kHz-and-up tracks failed to play. We only
        // validate that the engine's decoder (AVAudioFile / float32) can open the file and
        // that its sample rate is within the DSP engine's supported range.
        let originalInfo = fileInfo(at: sourceURL)
        NSLog("[ImportOptimizer] native playback candidate url=\(sourceURL.path) exists=\(originalInfo.exists) size=\(originalInfo.size)")
        guard originalInfo.exists, originalInfo.size > 0 else {
            return (nil, nil, false, "failed", "Original copied audio file is missing or empty")
        }
        do {
            try validatePlayableSource(at: sourceURL)
            NSLog("[ImportOptimizer] native Hi-Res playback ready \(sourceURL.path)")
            return (sourceURL, nil, false, "ready", nil)
        } catch {
            NSLog("[ImportOptimizer] source not directly playable error=\(error.localizedDescription)")
            return (nil, nil, false, "failed", error.localizedDescription)
        }
    }

    /// Validates that the audio engine will be able to open and play the file as-is, using
    /// the same decoder path the engine uses (AVAudioFile decoded to float32). This keeps
    /// the import-time "ready" decision in sync with what playback can actually handle.
    private func validatePlayableSource(at url: URL) throws {
        let file: AVAudioFile
        do {
            file = try AVAudioFile(forReading: url, commonFormat: .pcmFormatFloat32, interleaved: false)
        } catch {
            throw NSError(domain: "ImportOptimizer", code: 20, userInfo: [NSLocalizedDescriptionKey: "Unable to decode audio file for playback: \(error.localizedDescription)"])
        }
        guard file.length > 0 else {
            throw NSError(domain: "ImportOptimizer", code: 21, userInfo: [NSLocalizedDescriptionKey: "Audio file has no playable frames"])
        }
        let format = file.processingFormat
        guard format.sampleRate > 0, format.channelCount > 0 else {
            throw NSError(domain: "ImportOptimizer", code: 22, userInfo: [NSLocalizedDescriptionKey: "Audio file is missing sample rate or channel information"])
        }
        guard format.sampleRate <= NativeTrackImporter.maxSupportedSampleRate else {
            throw NSError(domain: "ImportOptimizer", code: 23, userInfo: [NSLocalizedDescriptionKey: "Sample rate \(Int(format.sampleRate)) Hz exceeds the supported maximum of \(Int(NativeTrackImporter.maxSupportedSampleRate)) Hz"])
        }
    }

    private func fileInfo(at url: URL) -> (exists: Bool, size: Int64) {
        guard FileManager.default.fileExists(atPath: url.path) else {
            return (false, 0)
        }
        let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        return (true, Int64(size))
    }

    private func copyIntoAudioLibrary(_ sourceURL: URL) throws -> URL {
        let fileManager = FileManager.default
        let originalExtension = sourceURL.pathExtension
        let baseName = sourceURL.deletingPathExtension().lastPathComponent.sanitizedFileName
        let uniqueName = "\(baseName)-\(UUID().uuidString).\(originalExtension)"
        let destinationURL = audioLibraryDirectory.appendingPathComponent(uniqueName)
        try fileManager.copyItem(at: sourceURL, to: destinationURL)
        return destinationURL
    }

    private func durationMs(for asset: AVURLAsset) -> Int64 {
        let seconds = CMTimeGetSeconds(asset.duration)
        guard seconds.isFinite, !seconds.isNaN, seconds > 0 else { return 0 }
        return Int64((seconds * 1000).rounded())
    }

    private func readMetadata(from asset: AVURLAsset) -> (title: String?, artist: String?, album: String?, artworkData: Data?) {
        let metadataGroups = [asset.commonMetadata, asset.metadata] + asset.availableMetadataFormats.map { asset.metadata(forFormat: $0) }
        let items = metadataGroups.flatMap { $0 }
        let title = firstMetadataString(in: items, identifiers: [.commonIdentifierTitle], keys: ["title", "tit2", "©nam", "name", "songName"])
        let artist = firstMetadataString(in: items, identifiers: [.commonIdentifierArtist], keys: ["artist", "tpe1", "©art", "author", "performer"])
        let album = firstMetadataString(in: items, identifiers: [.commonIdentifierAlbumName], keys: ["album", "talb", "©alb", "albumName"])
        let artworkData = firstArtworkData(in: items)
        return (title, artist, album, artworkData)
    }

    private func firstMetadataString(in items: [AVMetadataItem], identifiers: [AVMetadataIdentifier], keys: [String]) -> String? {
        for identifier in identifiers {
            if let value = AVMetadataItem.metadataItems(from: items, filteredByIdentifier: identifier).first?.stringValue?.nilIfBlank {
                return value
            }
        }
        let normalizedKeys = Set(keys.map { $0.lowercased() })
        for item in items {
            let keyCandidates = [
                item.commonKey?.rawValue,
                item.identifier?.rawValue,
                item.key as? String,
                item.key.map { String(describing: $0) },
            ].compactMap { $0?.lowercased() }
            guard keyCandidates.contains(where: { candidate in normalizedKeys.contains(where: { candidate.contains($0) }) }) else { continue }
            if let value = item.stringValue?.nilIfBlank { return value }
            if let value = item.value as? String, let clean = value.nilIfBlank { return clean }
        }
        return nil
    }

    private func firstArtworkData(in items: [AVMetadataItem]) -> Data? {
        let artworkCandidates = items.filter { item in
            if item.identifier == .commonIdentifierArtwork { return true }
            let keyCandidates = [
                item.commonKey?.rawValue,
                item.identifier?.rawValue,
                item.key as? String,
                item.key.map { String(describing: $0) },
            ].compactMap { $0?.lowercased() }
            return keyCandidates.contains { $0.contains("artwork") || $0.contains("apic") || $0.contains("covr") || $0.contains("cover") }
        }
        for item in artworkCandidates {
            if let data = item.dataValue, !data.isEmpty { return data }
            if let data = item.value as? Data, !data.isEmpty { return data }
            if let dictionary = item.value as? [String: Any], let data = dictionary["data"] as? Data, !data.isEmpty { return data }
        }
        return nil
    }

    private func readAudioProperties(
        from asset: AVURLAsset,
        sizeBytes: Int64,
        fileExtension: String
    ) -> (sampleRate: Int?, bitDepth: Int?, bitrate: Int?, channelCount: Int?, codec: String?) {
        var sampleRate: Int?
        var bitDepth: Int?
        var channelCount: Int?
        var codec: String?

        if let file = try? AVAudioFile(forReading: asset.url) {
            let description = file.fileFormat.streamDescription.pointee
            sampleRate = Int(description.mSampleRate.rounded())
            bitDepth = normalizedBitDepth(Int(description.mBitsPerChannel), commonFormat: file.fileFormat.commonFormat)
            channelCount = Int(description.mChannelsPerFrame)
            codec = normalizedCodec(for: fourCharCode(description.mFormatID), fileExtension: fileExtension)
        }

        if sampleRate == nil || bitDepth == nil || channelCount == nil || codec == nil {
            if let track = asset.tracks(withMediaType: .audio).first {
                for formatDescription in track.formatDescriptions {
                    let audioFormatDescription = formatDescription as! CMAudioFormatDescription

                    guard let audioDescription =
                        CMAudioFormatDescriptionGetStreamBasicDescription(audioFormatDescription) else {
                        continue
                    }

                    sampleRate = Int(audioDescription.pointee.mSampleRate.rounded())
                    bitDepth = normalizedBitDepth(Int(audioDescription.pointee.mBitsPerChannel))
                    channelCount = Int(audioDescription.pointee.mChannelsPerFrame)
                    codec = normalizedCodec(
                        for: fourCharCode(audioDescription.pointee.mFormatID),
                        fileExtension: fileExtension
                    )
                    break
                }
            }
        }

        let seconds = CMTimeGetSeconds(asset.duration)
        let bitrate = seconds.isFinite && seconds > 0 ? Int(Double(sizeBytes * 8) / seconds) : nil
        return (sampleRate, bitDepth, bitrate, channelCount == 0 ? nil : channelCount, codec ?? normalizedCodec(for: nil, fileExtension: fileExtension))
    }

    private func normalizedBitDepth(_ value: Int) -> Int? {
        guard value > 0 else { return nil }
        return value
    }

    private func normalizedBitDepth(_ value: Int, commonFormat: AVAudioCommonFormat?) -> Int? {
        if value > 0 { return value }
        switch commonFormat {
        case .pcmFormatFloat32: return 32
        case .pcmFormatFloat64: return 64
        case .pcmFormatInt16: return 16
        case .pcmFormatInt32: return 32
        default: return nil
        }
    }

    private func normalizedCodec(for formatCode: String?, fileExtension: String) -> String? {
        let normalizedFormat = formatCode?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        switch normalizedFormat {
        case "lpcm": return "lpcm"
        case "alac": return "alac"
        case "flac": return "flac"
        case "mp3", ".mp3": return "mp3"
        case "aac", "aac ", "mp4a": return "aac"
        default:
            switch fileExtension.lowercased() {
            case "wav", "wave", "aif", "aiff", "aifc", "caf": return "lpcm"
            case "flac": return "flac"
            case "alac": return "alac"
            case "mp3": return "mp3"
            case "aac", "m4a", "mp4", "m4b": return "aac"
            default: return normalizedFormat?.nilIfBlank ?? fileExtension.lowercased().nilIfBlank
            }
        }
    }

    private func fourCharCode(_ value: AudioFormatID) -> String {
        let bytes: [UInt8] = [
            UInt8((value >> 24) & 0xff),
            UInt8((value >> 16) & 0xff),
            UInt8((value >> 8) & 0xff),
            UInt8(value & 0xff),
        ]
        return String(bytes: bytes, encoding: .macOSRoman) ?? ""
    }

    private func isHiResMetadata(sampleRate: Int?, bitDepth: Int?, codec: String?, fileExtension: String) -> Bool {
        qualityClass(sampleRate: sampleRate, bitDepth: bitDepth, bitrate: nil, codec: codec, fileExtension: fileExtension) == "hi-res" ||
        qualityClass(sampleRate: sampleRate, bitDepth: bitDepth, bitrate: nil, codec: codec, fileExtension: fileExtension) == "studio"
    }

    private func qualityClass(sampleRate: Int?, bitDepth: Int?, bitrate: Int?, codec: String?, fileExtension: String) -> String {
        let sampleRateValue = sampleRate ?? 0
        let bitDepthValue = bitDepth ?? 0
        let codecToken = codec?.lowercased()
        let extensionToken = fileExtension.lowercased()
        let losslessTokens = ["lpcm", "alac", "flac", "wav", "wave", "aif", "aiff", "aifc", "caf"]
        let lossyTokens = ["mp3", "aac", "mp4a", "m4a", "mp4", "ogg", "opus"]
        let isLossless = [codecToken, extensionToken].compactMap { $0 }.contains { losslessTokens.contains($0) }
        let isLossy = [codecToken, extensionToken].compactMap { $0 }.contains { lossyTokens.contains($0) }
        if bitDepthValue >= 32 && sampleRateValue >= 48_000 && isLossless { return "studio" }
        if bitDepthValue >= 24 && sampleRateValue >= 48_000 { return "hi-res" }
        if bitDepth == nil && sampleRateValue >= 88_200 && isLossless && !isLossy { return "hi-res" }
        if bitDepthValue == 16 && sampleRateValue == 44_100 { return "cd" }
        if isLossless { return "lossless" }
        if isLossy || (bitrate ?? 0) > 0 && bitDepth == nil { return "lossy" }
        if bitDepth != nil || sampleRate != nil || bitrate != nil { return "standard" }
        return "unknown"
    }

    private func logImportedMetadata(
        title: String,
        properties: (sampleRate: Int?, bitDepth: Int?, bitrate: Int?, channelCount: Int?, codec: String?),
        fileExtension: String
    ) {
        NSLog("[iOS Metadata] title=\(title)")
        NSLog("[iOS Metadata] sampleRate=\(properties.sampleRate.map(String.init) ?? "unknown")")
        NSLog("[iOS Metadata] bitDepth=\(properties.bitDepth.map(String.init) ?? "unknown")")
        NSLog("[iOS Metadata] bitrate=\(properties.bitrate.map(String.init) ?? "unknown")")
        NSLog("[iOS Metadata] codec=\(properties.codec ?? fileExtension)")
        NSLog("[iOS Metadata] isHiRes=\(isHiResMetadata(sampleRate: properties.sampleRate, bitDepth: properties.bitDepth, codec: properties.codec, fileExtension: fileExtension))")
    }

    private func stableId(originalFileName: String, sizeBytes: Int64, durationMs: Int64) -> String {
        let seed = "manual-ios|\(originalFileName)|\(sizeBytes)|\(durationMs)"
        let digest = SHA256.hash(data: Data(seed.utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    private func saveArtworkIfPresent(_ data: Data?, stableId: String) throws -> String? {
        guard let data = data, !data.isEmpty, let image = UIImage(data: data) else { return nil }
        let imageData: Data
        let fileExtension: String
        if data.prefix(4).elementsEqual([UInt8(0x89), UInt8(0x50), UInt8(0x4e), UInt8(0x47)]), let pngData = image.pngData() {
            imageData = pngData
            fileExtension = "png"
        } else if let jpegData = image.jpegData(compressionQuality: 0.92) {
            imageData = jpegData
            fileExtension = "jpg"
        } else {
            return nil
        }
        let fileURL = artworkDirectory.appendingPathComponent("\(stableId).\(fileExtension)")
        try imageData.write(to: fileURL, options: [.atomic])
        return fileURL.path
    }
}

private extension String {
    var nilIfBlank: String? {
        let trimmed = trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    var sanitizedFileName: String {
        let invalid = CharacterSet(charactersIn: "/\\?%*|\"<>:")
        let cleaned = components(separatedBy: invalid).joined(separator: "-")
        let trimmed = cleaned.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "track" : trimmed
    }
}
