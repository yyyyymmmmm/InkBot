// [device-access] PhotoKit is for explicit searches only. A near filter never exports coordinates.
import ImageIO
import Foundation
import Photos
import UIKit

nonisolated enum PhotosLookup {
    /// Up to 2000 of the newest assets in range are scanned when `near` needs a distance check PhotoKit can't do itself.
    private static let nearScanLimit = 2000
    /// docs/device-access.md: a sent photo stays well under this.
    private static let jpegCeiling = 3 * 1024 * 1024

    @concurrent static func search(_ request: DeviceAccess.Request) async -> DeviceAccess.Answer {
        let plan = DeviceAccess.photoSearchPlan(request)
        let options = PHFetchOptions()
        options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
        options.predicate = predicate(for: plan)
        options.fetchLimit = plan.near == nil ? plan.limit + 1 : nearScanLimit
        let result = PHAsset.fetchAssets(with: options)
        var matches: [DeviceAccess.PhotoSummary] = []
        var more = false
        result.enumerateObjects { asset, _, stop in
            if Task.isCancelled { stop.pointee = true; return }
            if let near = plan.near {
                guard let location = asset.location,
                      DeviceAccess.kmBetween(location.coordinate.latitude, location.coordinate.longitude, near.latitude, near.longitude) <= near.radiusKm
                else { return }
            }
            if matches.count == plan.limit { more = true; stop.pointee = true; return }
            matches.append(summary(for: asset))
        }
        return .list("photos", matches.map(searchResult), more: more)
    }

    /// The shared wire type can encode a place. Suppress it even if a future search supplies one.
    static func searchResult(_ summary: DeviceAccess.PhotoSummary) -> JSONValue {
        var result = summary
        result.place = nil
        return result.wire
    }

    // MARK: PhotoKit

    private static func predicate(for plan: DeviceAccess.PhotoSearchPlan) -> NSPredicate {
        var parts: [NSPredicate] = []
        if let start = plan.start { parts.append(NSPredicate(format: "creationDate >= %@", start as NSDate)) }
        if let end = plan.end { parts.append(NSPredicate(format: "creationDate <= %@", end as NSDate)) }
        if let favorites = plan.favorites { parts.append(NSPredicate(format: "favorite == %@", NSNumber(value: favorites))) }
        switch plan.media {
        case .photo:
            parts.append(NSPredicate(format: "mediaType == %d", PHAssetMediaType.image.rawValue))
            parts.append(NSPredicate(format: "NOT ((mediaSubtype & %d) != 0)",
                                     PHAssetMediaSubtype.photoScreenshot.rawValue | PHAssetMediaSubtype.photoLive.rawValue))
        case .video: parts.append(NSPredicate(format: "mediaType == %d", PHAssetMediaType.video.rawValue))
        case .screenshot: parts.append(NSPredicate(format: "(mediaSubtype & %d) != 0", PHAssetMediaSubtype.photoScreenshot.rawValue))
        case .live: parts.append(NSPredicate(format: "(mediaSubtype & %d) != 0", PHAssetMediaSubtype.photoLive.rawValue))
        case .any: break
        }
        return NSCompoundPredicate(andPredicateWithSubpredicates: parts)
    }

    private static func summary(for asset: PHAsset) -> DeviceAccess.PhotoSummary {
        let isVideo = asset.mediaType == .video
        let isScreenshot = asset.mediaSubtypes.contains(.photoScreenshot)
        let isLive = asset.mediaSubtypes.contains(.photoLive)
        return DeviceAccess.PhotoSummary(id: asset.localIdentifier, date: asset.creationDate,
                                         kind: DeviceAccess.photoKind(isScreenshot: isScreenshot, isLive: isLive, isVideo: isVideo),
                                         width: asset.pixelWidth, height: asset.pixelHeight,
                                         durationS: (isVideo || isLive) && asset.duration > 0 ? asset.duration : nil,
                                         favorite: asset.isFavorite, place: nil)
    }

    /// Bake in orientation, then render into a fresh sRGB buffer. No source metadata, filename or asset ID.
    static func selectedImage(_ input: CGImageSource, maxPixels: Int) -> DeviceAccess.Answer {
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                        kCGImageSourceCreateThumbnailWithTransform: true,
                                        kCGImageSourceThumbnailMaxPixelSize: maxPixels]
        guard let image = CGImageSourceCreateThumbnailAtIndex(input, 0, options as CFDictionary),
              let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8,
                                      bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
        else { return .failed("That photo couldn’t be opened.") }
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        guard let pixels = context.makeImage() else { return .failed("That photo couldn’t be opened.") }
        let copy = UIImage(cgImage: pixels)
        for quality: CGFloat in [0.85, 0.65, 0.45, 0.25] {
            if let data = copy.jpegData(compressionQuality: quality), data.count < jpegCeiling {
                return DeviceAccess.Answer(status: .done, file: .init(data: data, type: "image/jpeg", name: "photo.jpg"))
            }
        }
        return .failed("That photo couldn’t be shared.")
    }
}
