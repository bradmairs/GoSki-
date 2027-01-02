import GoSkiKit
import SwiftUI

@main
struct GoSkiApp: App {
    @UIApplicationDelegateAdaptor private var delegate: PhoneDelegate
    @State private var model = AppModel.shared
    @Environment(\.scenePhase) private var phase

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environment(model)
                .tint(Style.accent)
                .preferredColorScheme(.dark)
                .fontDesign(.rounded)
        }
        .onChange(of: phase, initial: true) {
            guard phase == .active else { return }
            model.syncRides()
            model.backup.opened()
            model.planReminders()
            Task { await model.pro.refresh() }
            // One can only start while the app is open.
            model.updateLockScreen()
        }
    }
}

struct ContentView: View {
    @Environment(AppModel.self) private var model
    @State private var tab = ["logbook": 1, "detail": 1, "jumps": 1, "allrides": 1, "charts": 1, "graphs": 1, "map": 1, "replay": 1, "lapresults": 1, "compare": 1, "filter": 1, "records": 2, "season": 2, "garage": 3, "whatsnewall": 3, "zones": 3, "service": 3, "emergency": 3, "ski": 3, "backup": 3, "spots": 3, "checklistedit": 3, "pro": 3][AppModel.demoScreen ?? ""] ?? 0

    var body: some View {
        @Bindable var model = model
        @Bindable var recorder = model.recorder
        TabView(selection: $tab) {
            SwiftUI.Group {
                if AppModel.demoScreen == "weather" {
                    ScrollView { ConditionsCard().padding() }.background(OceanBackground())
                } else {
                    RideTab()
                }
            }
            .tabItem { Label("Ride", systemImage: "water.waves") }.tag(0)
            LogbookTab().tabItem { Label("Logbook", systemImage: "book.fill") }.tag(1)
            SwiftUI.Group {
                if AppModel.demoScreen == "season" { NavigationStack { SeasonDemo() } } else { RecordsTab() }
            }
            .tabItem { Label("Records", systemImage: "trophy.fill") }.tag(2)
            SwiftUI.Group {
                switch AppModel.demoScreen {
                case "zones": NavigationStack { SlowZonesView() }
                case "spots": NavigationStack { SpotsView() }
                case "checklistedit": NavigationStack { ChecklistEditor() }
                case "ski": NavigationStack { SkiForm(id: model.settings.skiID) }
                case "emergency": NavigationStack { EmergencySettings() }
                case "whatsnewall": NavigationStack { WhatsNewView(releases: Release.all) }
                case "pro": NavigationStack { ProView() }
                case "backup": NavigationStack { BackupView() }
                case "service": NavigationStack { ServiceView(id: model.settings.skiID) }
                default: SettingsTab()
                }
            }
            .tabItem { Label("Garage", systemImage: "wrench.and.screwdriver.fill") }.tag(3)
        }
        .fullScreenCover(isPresented: Binding { recorder.rescue.isShowing } set: { _ in }) { RescueView().environment(model) }
        .modifier(ResumePrompt())
        .modifier(WhatsNewPrompt())
        .modifier(BackupReport())
        .alert("PWC Tracker", isPresented: Binding(get: { recorder.errorMessage != nil }, set: { if !$0 { recorder.errorMessage = nil } })) {
            Button("OK") {}
        } message: {
            Text(recorder.errorMessage ?? "")
        }
        .alert("PWC Tracker", isPresented: Binding(get: { model.errorMessage != nil }, set: { if !$0 { model.errorMessage = nil } })) {
            Button("OK") {}
        } message: {
            Text(model.errorMessage ?? "")
        }
    }
}

struct Tile: View {
    let title: String
    let value: String
    var color = Color.primary

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            Text(value).font(.title3.bold().monospacedDigit()).foregroundStyle(color).lineLimit(1).minimumScaleFactor(0.6).contentTransition(.numericText())
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .glassCard()
        .accessibilityElement(children: .combine)
    }
}

/// As many tiles across as fit; fewer with larger text, so the values aren't cut off.
struct TileGrid<Content: View>: View {
    @ScaledMetric(relativeTo: .title3) private var width = 105
    @ViewBuilder let content: Content

    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: min(width, 300)), spacing: 10)], spacing: 10) { content }
    }
}
