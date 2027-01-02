import GoSkiKit
import Photos
import SwiftUI

/// Photos taken during a ride, looked up in the photo library by time each time it's opened. Nothing is copied or kept.
@MainActor
@Observable
final class RidePhotos {
    enum Access { case unasked, allowed, refused }

    private(set) var access = Access.unasked
    private(set) var photos: [PhotoPins.Photo] = []
    @ObservationIgnored private var assets: [String: PHAsset] = [:]
    @ObservationIgnored private let manager = PHCachingImageManager()

    func load(from start: Date, to end: Date, askFirst: Bool = false) async {
        var status = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        if status == .notDetermined, askFirst { status = await PHPhotoLibrary.requestAuthorization(for: .readWrite) }
        switch status {
        case .authorized, .limited: access = .allowed
        case .notDetermined: access = .unasked
        default: access = .refused
        }
        guard access == .allowed else { return }
        let found = await Task.detached { () -> [PHAsset] in
            let options = PHFetchOptions()
            // A minute either side, for the one taken as you pushed off.
            options.predicate = NSPredicate(format: "creationDate >= %@ AND creationDate <= %@", start.addingTimeInterval(-60) as NSDate, end.addingTimeInterval(60) as NSDate)
            options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: true)]
            options.fetchLimit = 300
            var all: [PHAsset] = []
            PHAsset.fetchAssets(with: .image, options: options).enumerateObjects { asset, _, _ in
                if !asset.mediaSubtypes.contains(.photoScreenshot) { all.append(asset) }
            }
            return all
        }.value
        assets = Dictionary(found.map { ($0.localIdentifier, $0) }) { first, _ in first }
        photos = found.compactMap { asset in asset.creationDate.map { PhotoPins.Photo(id: asset.localIdentifier, time: $0) } }
    }

    /// May come from iCloud, if the phone only keeps small copies.
    func image(_ id: String, size: CGFloat, fills: Bool) async -> UIImage? {
        guard let asset = assets[id] else { return nil }
        let options = PHImageRequestOptions()
        options.deliveryMode = .highQualityFormat
        options.resizeMode = .fast
        options.isNetworkAccessAllowed = true
        return await withCheckedContinuation { continuation in
            manager.requestImage(for: asset, targetSize: CGSize(width: size, height: size), contentMode: fills ? .aspectFill : .aspectFit, options: options) { image, _ in
                continuation.resume(returning: image)
            }
        }
    }
}

struct PhotoThumbnail: View {
    let id: String
    let source: RidePhotos
    let size: CGFloat
    @State private var image: UIImage?

    var body: some View {
        ZStack {
            Color.white.opacity(0.1)
            if let image { Image(uiImage: image).resizable().scaledToFill() }
        }
        .frame(width: size, height: size)
        .clipped()
        .task(id: id) { image = await source.image(id, size: size * 3, fills: true) }
    }
}

/// The ride page's strip of photos.
struct PhotoStrip: View {
    let source: RidePhotos
    let summary: RideSummary
    @Binding var shown: PhotoPins.Photo?

    var body: some View {
        switch source.access {
        case .unasked:
            VStack(alignment: .leading, spacing: 8) {
                Button("Show photos from this ride", systemImage: "photo.on.rectangle.angled") {
                    Task { await source.load(from: summary.start, to: summary.end, askFirst: true) }
                }
                .font(.headline)
                Text("Finds photos you took while riding and pins them on the map. They stay in your photo library: none are copied or shared.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading).padding().glassCard()
        case .refused:
            Text("To see photos from this ride, turn on Photos for PWC Tracker in the Settings app.").font(.footnote).foregroundStyle(.secondary)
        case .allowed where !source.photos.isEmpty:
            VStack(alignment: .leading, spacing: 8) {
                Text("Photos").font(.headline)
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(spacing: 8) {
                        ForEach(source.photos, id: \.id) { photo in
                            Button { shown = photo } label: {
                                PhotoThumbnail(id: photo.id, source: source, size: 96).clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Photo at \(photo.time.formatted(date: .omitted, time: .shortened))")
                        }
                    }
                }
                .frame(height: 96)
            }
            .frame(maxWidth: .infinity, alignment: .leading).padding().glassCard()
        default: EmptyView()
        }
    }
}

struct PhotoViewer: View {
    @Environment(\.dismiss) private var dismiss
    let source: RidePhotos
    @State var id: String

    var body: some View {
        NavigationStack {
            TabView(selection: $id) {
                ForEach(source.photos, id: \.id) { FullPhoto(photo: $0, source: source).tag($0.id) }
            }
            .tabViewStyle(.page(indexDisplayMode: .never))
            .background(.black)
            .navigationTitle(source.photos.first { $0.id == id }?.time.formatted(date: .omitted, time: .shortened) ?? "")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close", systemImage: "xmark") { dismiss() } } }
        }
    }

    private struct FullPhoto: View {
        let photo: PhotoPins.Photo
        let source: RidePhotos
        @State private var image: UIImage?
        @State private var isMissing = false

        var body: some View {
            Group {
                if let image {
                    Image(uiImage: image).resizable().scaledToFit().accessibilityLabel("Photo at \(photo.time.formatted(date: .omitted, time: .shortened))")
                } else if isMissing {
                    ContentUnavailableView("This photo couldn't be loaded", systemImage: "icloud.slash", description: Text("It may still be in iCloud."))
                } else {
                    ProgressView()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .task {
                image = await source.image(photo.id, size: 2400, fills: false)
                isMissing = image == nil
            }
        }
    }
}
