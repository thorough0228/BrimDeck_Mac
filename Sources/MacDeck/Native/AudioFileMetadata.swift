import AVFoundation
import ImageIO
import UniformTypeIdentifiers

enum AudioFileMetadata {
    static func read(_ url: URL) async -> (title: String, artist: String, album: String, artwork: Data?) {
        let empty: (String, String, String, Data?) = ("", "", "", nil)
        guard !Task.isCancelled, url.isFileURL, url.host?.isEmpty != false || url.host == "localhost" else { return empty }
        let asset = AVURLAsset(url: url, options: [AVURLAssetReferenceRestrictionsKey: AVAssetReferenceRestrictions.forbidAll.rawValue,
                                                  AVURLAssetAllowsExpensiveNetworkAccessKey: false])
        guard let metadata = try? await asset.load(.commonMetadata), !Task.isCancelled else { return empty }
        func text(_ key: AVMetadataKey) async -> String {
            for item in AVMetadataItem.metadataItems(from: metadata, withKey: key, keySpace: .common).prefix(4) {
                guard !Task.isCancelled, let string = try? await item.load(.stringValue) else { continue }
                let cleaned = string.prefix(512).split(whereSeparator: \.isWhitespace).joined(separator: " ")
                if !cleaned.isEmpty { return cleaned }
            }
            return ""
        }
        let title = await text(.commonKeyTitle)
        let artist = await text(.commonKeyArtist)
        let album = await text(.commonKeyAlbumName)
        var artwork: Data?
        if !Task.isCancelled, let item = AVMetadataItem.metadataItems(from: metadata, withKey: AVMetadataKey.commonKeyArtwork,
                                                                      keySpace: .common).first,
           let bytes = try? await item.load(.dataValue), !Task.isCancelled {
            artwork = thumbnail(bytes)
        }
        return Task.isCancelled ? empty : (title, artist, album, artwork)
    }

    /// Keep the cover in memory only. Reject oversized payloads before decoding.
    static func thumbnail(_ data: Data) -> Data? {
        let options = [kCGImageSourceShouldCache: false] as CFDictionary
        guard !data.isEmpty, data.count <= 8 * 1024 * 1024,
              let source = CGImageSourceCreateWithData(data as CFData, options),
              let type = CGImageSourceGetType(source) as String?,
              [UTType.jpeg.identifier, UTType.png.identifier, UTType.heic.identifier, UTType.tiff.identifier].contains(type),
              let info = CGImageSourceCopyPropertiesAtIndex(source, 0, options) as? [CFString: Any],
              let width = info[kCGImagePropertyPixelWidth] as? Int, let height = info[kCGImagePropertyPixelHeight] as? Int,
              (1...8192).contains(width), (1...8192).contains(height), width * height <= 24_000_000 else { return nil }
        let settings: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 512, kCGImageSourceShouldCache: false
        ]
        let bytes = NSMutableData()
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, settings as CFDictionary),
              let destination = CGImageDestinationCreateWithData(bytes, UTType.png.identifier as CFString, 1, nil)
        else { return nil }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return bytes as Data
    }
}
