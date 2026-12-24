import CoreImage
import ImageIO
import Photos
import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// Read-only access to the user's photo library. TripLune stores PHAsset local identifiers only — photos are never
/// copied to a server. Photos added with the system picker also keep a small on-device thumbnail so they still show
/// when TripLune has no (or limited) library access.
nonisolated enum MemoryPhotoSource {
    nonisolated struct AssetInfo: Hashable, Sendable, Identifiable {
        var id: String
        var date: Date?
        var lat: Double?
        var lon: Double?
    }

    static var status: PHAuthorizationStatus { PHPhotoLibrary.authorizationStatus(for: .readWrite) }
    static var canRead: Bool { status == .authorized || status == .limited }

    static func requestRead() async -> PHAuthorizationStatus {
        await PHPhotoLibrary.requestAuthorization(for: .readWrite)
    }

    /// Image assets created within [from, to), oldest first.
    static func assets(from: Date, to: Date, excluding: Set<String>) -> [AssetInfo] {
        guard canRead else { return [] }
        let options = PHFetchOptions()
        options.predicate = NSPredicate(format: "mediaType == %d AND creationDate >= %@ AND creationDate < %@",
                                        PHAssetMediaType.image.rawValue, from as NSDate, to as NSDate)
        options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: true)]
        let result = PHAsset.fetchAssets(with: options)
        var out: [AssetInfo] = []
        result.enumerateObjects { asset, _, _ in
            guard !excluding.contains(asset.localIdentifier) else { return }
            out.append(AssetInfo(id: asset.localIdentifier, date: asset.creationDate,
                                 lat: asset.location?.coordinate.latitude, lon: asset.location?.coordinate.longitude))
        }
        return out
    }

    static func info(for id: String) -> AssetInfo? {
        guard canRead, let asset = PHAsset.fetchAssets(withLocalIdentifiers: [id], options: nil).firstObject else { return nil }
        return AssetInfo(id: id, date: asset.creationDate, lat: asset.location?.coordinate.latitude,
                         lon: asset.location?.coordinate.longitude)
    }

    /// Asynchronous library image (aspect-fill thumbnails or aspect-fit large images).
    static func image(assetID: String, target: CGSize, fill: Bool = true) async -> UIImage? {
        guard canRead, let asset = PHAsset.fetchAssets(withLocalIdentifiers: [assetID], options: nil).firstObject else { return nil }
        let options = PHImageRequestOptions()
        options.deliveryMode = .highQualityFormat
        options.resizeMode = .fast
        options.isNetworkAccessAllowed = true
        return await withCheckedContinuation { continuation in
            PHImageManager.default().requestImage(for: asset, targetSize: target, contentMode: fill ? .aspectFill : .aspectFit,
                                                  options: options) { image, _ in
                continuation.resume(returning: image)
            }
        }
    }

    /// Synchronous, upright CGImage for background rendering (recap video).
    static func cgImageSync(assetID: String, maxPixel: CGFloat) -> CGImage? {
        guard canRead, let asset = PHAsset.fetchAssets(withLocalIdentifiers: [assetID], options: nil).firstObject else { return nil }
        let options = PHImageRequestOptions()
        options.deliveryMode = .highQualityFormat
        options.resizeMode = .exact
        options.isNetworkAccessAllowed = true
        options.isSynchronous = true
        var result: UIImage?
        PHImageManager.default().requestImage(for: asset, targetSize: CGSize(width: maxPixel, height: maxPixel),
                                              contentMode: .aspectFit, options: options) { image, _ in result = image }
        return result.flatMap(upright)
    }

    /// Redraws an image so its pixels are oriented `.up` (CGImage ignores UIImage orientation).
    static func upright(_ image: UIImage) -> CGImage? {
        if image.imageOrientation == .up, let cg = image.cgImage { return cg }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let size = CGSize(width: image.size.width * image.scale, height: image.size.height * image.scale)
        return UIGraphicsImageRenderer(size: size, format: format).image { _ in image.draw(in: CGRect(origin: .zero, size: size)) }.cgImage
    }

    /// Date and GPS from image metadata (for photos picked without library access).
    static func metadata(_ data: Data) -> (date: Date?, lat: Double?, lon: Double?) {
        guard let src = CGImageSourceCreateWithData(data as CFData, nil),
              let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any] else { return (nil, nil, nil) }
        var date: Date?
        if let exif = props[kCGImagePropertyExifDictionary] as? [CFString: Any],
           let raw = exif[kCGImagePropertyExifDateTimeOriginal] as? String {
            let f = DateFormatter()
            f.locale = Locale(identifier: "en_US_POSIX")
            f.dateFormat = "yyyy:MM:dd HH:mm:ss"
            if let offset = exif[kCGImagePropertyExifOffsetTimeOriginal] as? String {
                f.dateFormat = "yyyy:MM:dd HH:mm:ssZZZZZ"
                date = f.date(from: raw + offset)
            } else {
                date = f.date(from: raw)
            }
        }
        var lat: Double?, lon: Double?
        if let gps = props[kCGImagePropertyGPSDictionary] as? [CFString: Any],
           let la = gps[kCGImagePropertyGPSLatitude] as? Double, let lo = gps[kCGImagePropertyGPSLongitude] as? Double {
            lat = (gps[kCGImagePropertyGPSLatitudeRef] as? String) == "S" ? -la : la
            lon = (gps[kCGImagePropertyGPSLongitudeRef] as? String) == "W" ? -lo : lo
        }
        return (date, lat, lon)
    }

    /// Downscaled, upright JPEG thumbnail (ImageIO, memory-efficient).
    static func thumbnailJPEG(_ data: Data, maxPixel: Int) -> Data? {
        guard let src = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let opts: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixel,
        ]
        guard let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary) else { return nil }
        return UIImage(cgImage: cg).jpegData(compressionQuality: 0.8)
    }

    static func cgImage(contentsOf url: URL, maxPixel: Int) -> CGImage? {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let opts: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixel,
        ]
        return CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary)
    }
}

/// On-device thumbnails (Application Support, never synced) for photos added through the system picker.
nonisolated enum MemoryThumbCache {
    static var directory: URL {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("MemoryThumbs", isDirectory: true)
        if !FileManager.default.fileExists(atPath: dir.path) {
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            var mutable = dir
            try? mutable.setResourceValues(values)
        }
        return dir
    }

    static func url(for photoID: UUID) -> URL { directory.appendingPathComponent(photoID.uuidString + ".jpg") }
    static func exists(_ photoID: UUID) -> Bool { FileManager.default.fileExists(atPath: url(for: photoID).path) }

    static func save(original data: Data, for photoID: UUID) {
        guard let jpeg = MemoryPhotoSource.thumbnailJPEG(data, maxPixel: 1400) else { return }
        try? jpeg.write(to: url(for: photoID), options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }

    static func image(for photoID: UUID, maxPixel: Int) -> UIImage? {
        MemoryPhotoSource.cgImage(contentsOf: url(for: photoID), maxPixel: maxPixel).map { UIImage(cgImage: $0) }
    }

    static func remove(_ photoID: UUID) { try? FileManager.default.removeItem(at: url(for: photoID)) }
    static func removeAll() { try? FileManager.default.removeItem(at: directory) }
}

/// Memory cache for decoded thumbnails.
nonisolated final class MemoryImageCache: @unchecked Sendable {
    static let shared = MemoryImageCache()
    private let cache = NSCache<NSString, UIImage>()
    init() { cache.countLimit = 400 }
    func get(_ key: String) -> UIImage? { cache.object(forKey: key as NSString) }
    func set(_ image: UIImage, _ key: String) { cache.setObject(image, forKey: key as NSString) }
}

/// Loads a memory photo: decoded cache → library (if allowed) → on-device thumbnail.
enum MemoryImageLoader {
    static func image(photoID: UUID, assetID: String, pixel: CGFloat) async -> UIImage? {
        let key = "\(assetID)#\(Int(pixel))"
        if let hit = MemoryImageCache.shared.get(key) { return hit }
        var image = await MemoryPhotoSource.image(assetID: assetID, target: CGSize(width: pixel, height: pixel), fill: pixel < 600)
        if image == nil { image = MemoryThumbCache.image(for: photoID, maxPixel: Int(pixel)) }
        if let image { MemoryImageCache.shared.set(image, key) }
        return image
    }

    static func image(for photo: MemoryPhoto, pixel: CGFloat) async -> UIImage? {
        await image(photoID: photo.id, assetID: photo.assetID, pixel: pixel)
    }
}

/// Square or fitted thumbnail of a memory photo.
struct MemoryPhotoImage: View {
    let photo: MemoryPhoto
    var pixel: CGFloat = 300
    var fill = true
    @State private var image: UIImage?
    @State private var failed = false

    var body: some View {
        ZStack {
            if let image {
                Image(uiImage: image).resizable().aspectRatio(contentMode: fill ? .fill : .fit)
                    .transition(.opacity)
            } else if failed {
                ZStack {
                    Lune.dusk.opacity(0.25)
                    Image(systemName: "photo.badge.exclamationmark").foregroundStyle(.secondary)
                }
            } else {
                Rectangle().fill(.quaternary).shimmering()
            }
        }
        .task(id: "\(photo.assetID)#\(pixel)") {
            let loaded = await MemoryImageLoader.image(for: photo, pixel: pixel)
            withAnimation(.easeOut(duration: 0.2)) {
                image = loaded
                failed = loaded == nil
            }
        }
        .accessibilityElement()
        .accessibilityLabel(Text(accessibilityText))
        .accessibilityAddTraits(.isImage)
    }

    private var accessibilityText: String {
        var parts: [String] = [photo.caption?.isEmpty == false ? photo.caption! : String(localized: "Photo")]
        if let place = photo.placeName { parts.append(place) }
        if let t = photo.takenAt { parts.append(t.formatted(date: .abbreviated, time: .shortened)) }
        if photo.isFavorite { parts.append(String(localized: "Favourite")) }
        return parts.joined(separator: ", ")
    }
}

/// Saving finished recaps and cards to the library uses add-only access (TripLune can't read the library this way).
enum MemoryLibrarySaver {
    enum SaveError: LocalizedError {
        case denied
        var errorDescription: String? { String(localized: "TripLune doesn't have permission to add to your photo library. You can allow it in Settings.") }
    }

    static func ensureAddAccess() async throws {
        var status = PHPhotoLibrary.authorizationStatus(for: .addOnly)
        if status == .notDetermined { status = await PHPhotoLibrary.requestAuthorization(for: .addOnly) }
        guard status == .authorized || status == .limited else { throw SaveError.denied }
    }

    static func saveVideo(_ url: URL) async throws {
        try await ensureAddAccess()
        try await PHPhotoLibrary.shared().performChanges(MemoryLibrarySaver.videoChange(url))
    }

    static func saveImage(_ data: Data) async throws {
        try await ensureAddAccess()
        try await PHPhotoLibrary.shared().performChanges(MemoryLibrarySaver.imageChange(data))
    }

    nonisolated static func videoChange(_ url: URL) -> @Sendable () -> Void {
        { _ = PHAssetChangeRequest.creationRequestForAssetFromVideo(atFileURL: url) }
    }

    nonisolated static func imageChange(_ data: Data) -> @Sendable () -> Void {
        { PHAssetCreationRequest.forAsset().addResource(with: .photo, data: data, options: nil) }
    }
}

/// Renders SwiftUI views into real image files (share cards, collages, year in travel).
enum KeepsakeRenderer {
    nonisolated struct Rendered: Sendable {
        let image: UIImage
        let png: Data
        let url: URL
    }

    static func render<V: View>(_ view: V, size: CGSize, scale: CGFloat = 3, filename: String) -> Rendered? {
        let renderer = ImageRenderer(content: view.frame(width: size.width, height: size.height).environment(\.colorScheme, .dark))
        renderer.scale = scale
        renderer.isOpaque = true
        guard let image = renderer.uiImage, let png = image.pngData() else { return nil }
        let safe = filename.components(separatedBy: CharacterSet(charactersIn: "/\\:?%*|\"<>")).joined(separator: "-")
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(safe)
        do { try png.write(to: url, options: .atomic) } catch { return nil }
        return Rendered(image: image, png: png, url: url)
    }

    static func safeName(_ s: String) -> String {
        let parts = s.components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty }
        return parts.isEmpty ? "TripLune" : parts.joined(separator: "-")
    }
}

/// Opens the app's page in Settings (permissions).
enum AppSettingsOpener {
    static func open() {
        if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
    }
}
