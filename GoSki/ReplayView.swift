import AVKit
import GoSkiKit
import SwiftUI

struct ReplayView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let ride: Ride
    @State private var showsMap = false
    @State private var progress = 0.0
    @State private var video: URL?
    @State private var player: AVPlayer?
    @State private var failure: String?

    var body: some View {
        NavigationStack {
            VStack(spacing: 16) {
                Group {
                    if let player {
                        VideoPlayer(player: player)
                    } else if let failure {
                        ContentUnavailableView(failure, systemImage: "film")
                    } else {
                        ProgressView("Making your video…", value: progress).padding(40)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .aspectRatio(9 / 16, contentMode: .fit)
                .clipShape(RoundedRectangle(cornerRadius: 20))
                Toggle("Show the map", isOn: $showsMap)
                Text("Leave the map off to share the ride without showing where you were.").font(.footnote).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if let video {
                    ShareLink(item: video) {
                        Label("Share video", systemImage: "square.and.arrow.up").font(.title3).frame(maxWidth: .infinity, minHeight: 50)
                    }
                    .buttonStyle(BrandButtonStyle())
                }
            }
            .padding()
            .background(OceanBackground())
            .navigationTitle("Ride replay")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() } } }
        }
        .task(id: showsMap) { await make() }
        .onDisappear { removeVideo() }
    }

    private func make() async {
        removeVideo()
        failure = nil
        progress = 0
        let (ride, units, showsMap) = (ride, model.settings.units, showsMap)
        let work = Task.detached(priority: .userInitiated) {
            try await ReplayRenderer.render(ride, units: units, showsMap: showsMap) { value in
                Task { @MainActor in progress = value }
            }
        }
        do {
            let url = try await withTaskCancellationHandler { try await work.value } onCancel: { work.cancel() }
            guard !Task.isCancelled else { return }
            video = url
            let player = AVPlayer(url: url)
            self.player = player
            player.play()
        } catch is CancellationError {
        } catch {
            failure = error.localizedDescription
        }
    }

    private func removeVideo() {
        player?.pause()
        player = nil
        if let video { try? FileManager.default.removeItem(at: video) }
        video = nil
    }
}
