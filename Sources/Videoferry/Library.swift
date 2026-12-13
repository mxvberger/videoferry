import AppKit
import AVFoundation
import Photos

/// Reads the photo library through PhotoKit. Only the user's own library is used:
/// videos in shared iCloud albums use no iCloud storage, and deleting them would
/// remove them for every member of the album.
final class LibraryService: @unchecked Sendable {
    static let shared = LibraryService()

    private let lock = NSLock()
    private var assets: [String: PHAsset] = [:]
    private let imageManager = PHCachingImageManager()

    func asset(_ id: String) -> PHAsset? {
        lock.lock(); defer { lock.unlock() }
        if let a = assets[id] { return a }
        return PHAsset.fetchAssets(withLocalIdentifiers: [id], options: nil).firstObject
    }

    func loadVideos() -> [VideoItem] {
        let options = PHFetchOptions()
        options.includeAssetSourceTypes = [.typeUserLibrary]
        options.includeHiddenAssets = false
        options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
        let result = PHAsset.fetchAssets(with: .video, options: options)
        // Album names, so the library on the drive keeps them after the videos leave Photos.
        var albums: [String: [String]] = [:]
        let videosOnly = PHFetchOptions()
        videosOnly.predicate = NSPredicate(format: "mediaType == %d", PHAssetMediaType.video.rawValue)
        PHAssetCollection.fetchAssetCollections(with: .album, subtype: .albumRegular, options: nil).enumerateObjects { album, _, _ in
            guard let title = album.localizedTitle, !title.isEmpty else { return }
            PHAsset.fetchAssets(in: album, options: videosOnly).enumerateObjects { a, _, _ in albums[a.localIdentifier, default: []].append(title) }
        }
        var items: [VideoItem] = []
        var map: [String: PHAsset] = [:]
        result.enumerateObjects { asset, _, _ in
            let resources = PHAssetResource.assetResources(for: asset)
            guard let original = resources.first(where: { $0.type == .video }) ?? resources.first(where: { $0.type == .fullSizeVideo }) else { return }
            let edited = resources.first(where: { $0.type == .fullSizeVideo })
            let size = (original.value(forKey: "fileSize") as? NSNumber)?.int64Value ?? 0
            let local = (original.value(forKey: "locallyAvailable") as? NSNumber)?.boolValue ?? true
            let editExt = edited.map { ($0.originalFilename as NSString).pathExtension.lowercased() } ?? "mov"
            items.append(VideoItem(
                id: asset.localIdentifier,
                date: asset.creationDate ?? .distantPast,
                duration: asset.duration,
                bytes: size,
                filename: original.originalFilename,
                isLocal: local,
                hasEdit: edited != nil && original.type == .video,
                editExtension: editExt.isEmpty ? "mov" : editExt,
                isFavorite: asset.isFavorite,
                albums: (albums[asset.localIdentifier] ?? []).sorted(),
                latitude: asset.location?.coordinate.latitude,
                longitude: asset.location?.coordinate.longitude,
                width: asset.pixelWidth,
                height: asset.pixelHeight))
            map[asset.localIdentifier] = asset
        }
        lock.lock(); assets = map; lock.unlock()
        return items
    }

    @discardableResult
    func thumbnail(_ id: String, side: CGFloat, completion: @escaping (NSImage?) -> Void) -> PHImageRequestID? {
        guard let asset = asset(id) else { completion(nil); return nil }
        let o = PHImageRequestOptions()
        o.deliveryMode = .opportunistic
        o.resizeMode = .fast
        o.isNetworkAccessAllowed = true
        return imageManager.requestImage(for: asset, targetSize: CGSize(width: side, height: side), contentMode: .aspectFill, options: o) { image, _ in
            DispatchQueue.main.async { completion(image) }
        }
    }

    func cancel(_ request: PHImageRequestID) { imageManager.cancelImageRequest(request) }

    func playerItem(_ id: String, completion: @escaping (AVPlayerItem?) -> Void) {
        guard let asset = asset(id) else { completion(nil); return }
        let o = PHVideoRequestOptions()
        o.isNetworkAccessAllowed = true
        o.deliveryMode = .automatic
        PHImageManager.default().requestPlayerItem(forVideo: asset, options: o) { item, _ in
            DispatchQueue.main.async { completion(item) }
        }
    }
}

enum Volumes {
    private static let keys: [URLResourceKey] = [
        .volumeNameKey, .volumeAvailableCapacityKey, .volumeTotalCapacityKey, .volumeIsInternalKey,
        .volumeIsBrowsableKey, .volumeIsReadOnlyKey, .volumeLocalizedFormatDescriptionKey,
    ]

    static func external() -> [Destination] {
        guard let urls = FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: keys, options: [.skipHiddenVolumes]) else { return [] }
        return urls.compactMap { url in
            guard let v = try? url.resourceValues(forKeys: Set(keys)),
                  v.volumeIsInternal == false, v.volumeIsBrowsable != false, v.volumeIsReadOnly != true else { return nil }
            return Destination(
                id: url.path, name: v.volumeName ?? url.lastPathComponent,
                folder: url.appendingPathComponent("videoferry", isDirectory: true),
                free: Int64(v.volumeAvailableCapacity ?? 0), capacity: Int64(v.volumeTotalCapacity ?? 0),
                format: v.volumeLocalizedFormatDescription ?? "", isVolume: true)
        }
    }

    static func folder(_ url: URL) -> Destination {
        let v = try? url.resourceValues(forKeys: Set(keys))
        return Destination(
            id: url.path, name: url.lastPathComponent, folder: url,
            free: Int64(v?.volumeAvailableCapacity ?? 0), capacity: Int64(v?.volumeTotalCapacity ?? 0),
            format: v?.volumeLocalizedFormatDescription ?? "", isVolume: false)
    }
}
