import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// A video's poster, from the source alone: the cover inside it, or an image
/// beside it. Nothing is looked up.
public enum VideoPoster {
    /// Longest side. The player's screen is 320 by 240 and it keeps smaller copies.
    static let maximumEdge = 600

    /// The poster's bytes for `info`, or nil when the source has none.
    /// `scratch` is a folder on the Mac for the cover on its way out.
    static func find(for info: VideoSourceInfo, kind: VideoKind, converter: VideoConverter, scratch: URL) async -> Data? {
        if let index = info.coverIndex {
            let file = scratch.appendingPathComponent("cover.png")
            if (try? await converter.extractCover(index, of: info.url, to: file)) != nil,
               let data = try? Data(contentsOf: file), let poster = prepare(data) { return poster }
        }
        for candidate in imagesBeside(info.url, kind: kind) {
            if let data = try? Data(contentsOf: candidate), let poster = prepare(data) { return poster }
        }
        return nil
    }

    /// Images that are this video's, best first: named after it, then
    /// "poster", "cover" and "folder" where the folder is its own. An
    /// episode's folder is the show's, and so is the one above a season's.
    static func imagesBeside(_ url: URL, kind: VideoKind) -> [URL] {
        let folder = url.deletingLastPathComponent()
        let stem = url.deletingPathExtension().lastPathComponent
        var found = images(in: folder, named: [stem, stem + "-poster"])
        let general = ["poster", "cover", "folder"]
        if kind == .tvShow {
            found += images(in: folder, named: general)
            if VideoGuess.isSeasonFolder(folder.lastPathComponent) {
                found += images(in: folder.deletingLastPathComponent(), named: general)
            }
        } else if videoCount(in: folder) == 1 {
            found += images(in: folder, named: general)
        }
        return found
    }

    /// A baseline JPEG in sRGB with no metadata, the whole picture, at most
    /// `maximumEdge` on its long side. nil for anything that is not an image.
    static func prepare(_ data: Data) -> Data? {
        guard data.count <= ArtistPictureImage.maximumSourceBytes,
              let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
              ArtistPictureImage.isWhole(data, type: CGImageSourceGetType(source) as String?),
              let size = ArtistPictureImage.headerSize(source), min(size.width, size.height) >= 32,
              size.width * size.height <= CGFloat(ArtistPictureImage.maximumSourceArea)
        else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: min(maximumEdge, Int(max(size.width, size.height))),
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary),
              let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8,
                                      bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
        else { return nil }
        let bounds = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        context.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1))
        context.fill(bounds)
        context.draw(image, in: bounds)

        let output = NSMutableData()
        guard let drawn = context.makeImage(),
              let destination = CGImageDestinationCreateWithData(output, UTType.jpeg.identifier as CFString, 1, nil)
        else { return nil }
        CGImageDestinationAddImage(destination, drawn, [kCGImageDestinationLossyCompressionQuality: 0.85] as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return ArtistPictureImage.strippingMetadata(output as Data)
    }

    private static func images(in folder: URL, named names: [String]) -> [URL] {
        let files = contents(of: folder)
        return names.flatMap { name in
            ["jpg", "jpeg", "png", "webp"].compactMap { ext in
                files.first { FATName.collides($0.lastPathComponent, "\(name).\(ext)") }
            }
        }
    }

    private static func videoCount(in folder: URL) -> Int {
        contents(of: folder).filter { VideoSourceInfo.fileExtensions.contains($0.pathExtension.lowercased()) }.count
    }

    private static func contents(of folder: URL) -> [URL] {
        (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil,
                                                      options: .skipsHiddenFiles)) ?? []
    }
}
