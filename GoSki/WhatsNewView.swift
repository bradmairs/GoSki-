import GoSkiKit
import SwiftUI

/// What changed, with pictures. Opens by itself after an update, and from Garage at any time.
struct WhatsNewView: View {
    let releases: [Release]
    /// Nil when it's a page under Garage.
    var onDone: (() -> Void)?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if onDone != nil {
                    Text("What's new").font(.system(.largeTitle, design: .rounded, weight: .black)).foregroundStyle(Style.brand)
                        .padding(.top, 24).accessibilityAddTraits(.isHeader)
                    if releases.count > 1 { Text("\(releases.count) updates since you were last here").font(.subheadline.weight(.semibold)).foregroundStyle(.secondary) }
                }
                ForEach(releases) { release in
                    // Only worth telling apart when there's more than one.
                    if releases.count > 1 { Text("Build \(release.build)").font(.caption.bold()).foregroundStyle(.secondary).padding(.top, 4) }
                    ForEach(release.items) { card($0) }
                }
            }
            .frame(maxWidth: 560)
            .padding()
            .frame(maxWidth: .infinity)
        }
        .background(OceanBackground())
        .safeAreaInset(edge: .bottom) {
            if let onDone {
                Button(action: onDone) { Text("Continue").font(.title3.bold()).frame(maxWidth: .infinity, minHeight: 50) }
                    .buttonStyle(BrandButtonStyle()).padding().background(.ultraThinMaterial)
            }
        }
    }

    private func card(_ item: Release.Item) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 14) {
                Image(systemName: item.symbol).font(.title2).foregroundStyle(Style.accent).frame(width: 34).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    Text(item.title).font(.headline)
                    Text(item.text).font(.subheadline).foregroundStyle(.secondary)
                }
            }
            switch item.picture {
            case .weather:
                ConditionsCard(loader: .sample, isSample: true).allowsHitTesting(false).accessibilityHidden(true)
            case .image(let name):
                Image(name).resizable().scaledToFit().frame(maxWidth: .infinity, maxHeight: 320)
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .accessibilityHidden(true)
            case nil: EmptyView()
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding()
        .glassCard()
    }
}

/// Shows what's new once after each update.
struct WhatsNewPrompt: ViewModifier {
    @Environment(AppModel.self) private var model
    @Environment(\.scenePhase) private var phase
    @State private var releases: [Release] = []
    private static let key = "whatsNewSeen"

    func body(content: Content) -> some View {
        content
            .sheet(isPresented: Binding { !releases.isEmpty } set: { if !$0 { finish() } }) {
                WhatsNewView(releases: releases, onDone: finish).fontDesign(.rounded).preferredColorScheme(.dark).tint(Style.accent)
            }
            .task(id: phase) {
                guard phase == .active else { return }
                if AppModel.demoScreen == "whatsnew" { releases = Release.unseen(since: nil, hasUsedApp: true) }
                guard !AppModel.isDemo else { return }
                let seen = UserDefaults.standard.object(forKey: Self.key) as? Int
                let unseen = Release.unseen(since: seen, hasUsedApp: model.hasBeenUsed)
                guard !unseen.isEmpty else {
                    remember()
                    return
                }
                // Anything about a ride comes first. It'll be there the next time the app opens.
                try? await Task.sleep(for: .seconds(1))
                guard !Task.isCancelled, !model.isBusy else { return }
                releases = unseen
            }
    }

    private func finish() {
        releases = []
        remember()
    }

    private func remember() {
        let build = Int(Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "") ?? 0
        UserDefaults.standard.set(Release.seen(in: build), forKey: Self.key)
    }
}
