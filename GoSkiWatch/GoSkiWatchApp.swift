import CloudKit
import GoSkiKit
import HealthKit
import SwiftUI
import WatchKit

@main
struct GoSkiWatchApp: App {
    @WKApplicationDelegateAdaptor private var delegate: WatchDelegate
    @State private var model = AppModel.shared
    @Environment(\.scenePhase) private var phase

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(model)
                .tint(Style.accent)
                .fontDesign(.rounded)
                // The "Start ride" button on the watch face.
                .onOpenURL { if $0 == GlanceStore.startURL { Task { await model.startRide() } } }
        }
        .onChange(of: phase, initial: true) { if phase == .active {
            model.syncRides()
            Task { await model.pro.refresh() }
        } }
    }
}

final class WatchDelegate: NSObject, WKApplicationDelegate {
    /// "Start on Apple Watch" was tapped on the phone.
    func handle(_ workoutConfiguration: HKWorkoutConfiguration) {
        Task { @MainActor in await AppModel.shared.startRideFromPhone() }
    }

    func userDidAcceptCloudKitShare(with invitation: CKShare.Metadata) {
        Task { @MainActor in await AppModel.shared.joinGroup(invitation) }
    }

    func handleActiveWorkoutRecovery() {
        Task { @MainActor in await AppModel.shared.workoutOutlivedApp() }
    }
}

struct RootView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        @Bindable var recorder = model.recorder
        Group {
            if recorder.rescue.isShowing {
                RescueView()
            } else if let ride = model.pendingRide {
                FinishView(summary: ride.summary)
            } else if let number = recorder.countdown {
                CountdownView(number: number)
            } else if recorder.isActive {
                RideView()
            } else if AppModel.demoScreen == "logbook" {
                NavigationStack { LogbookView() }
            } else if ["summary", "map"].contains(AppModel.demoScreen), let ride = model.rides.first(where: { $0.laps == nil }) {
                NavigationStack { SummaryView(summary: ride) }
            } else if AppModel.demoScreen == "charts", let ride = model.rides.first(where: { $0.laps == nil }) {
                NavigationStack { ChartsDemo(summary: ride) }
            } else if AppModel.demoScreen == "ski" {
                NavigationStack { SkiForm(id: model.settings.skiID) }
            } else if AppModel.demoScreen == "skis" {
                NavigationStack { List { SkiRows() }.navigationTitle("Jet skis") }
            } else if AppModel.demoScreen == "spots" {
                NavigationStack { List { SpotRows() }.navigationTitle("Spots") }
            } else if AppModel.demoScreen == "checklist" {
                NavigationStack { List { ChecklistRows() }.navigationTitle("Checklist") }
            } else if AppModel.demoScreen == "zones" {
                NavigationStack { List { SlowZoneRows() }.navigationTitle("Slow zones") }
            } else if AppModel.demoScreen == "service" {
                NavigationStack { ServiceView(id: model.settings.skiID) }
            } else if AppModel.demoScreen == "records" {
                NavigationStack { RecordsView() }
            } else if AppModel.demoScreen == "complications" {
                ComplicationDemo()
            } else if AppModel.demoScreen == "pro" {
                NavigationStack { ProView() }
            } else if AppModel.demoScreen == "emergency" {
                NavigationStack { EmergencySettings() }
            } else if AppModel.demoScreen == "season" {
                NavigationStack { SeasonDemo() }
            } else if AppModel.demoScreen == "conditions" {
                NavigationStack { ConditionsView() }
            } else {
                HomeView()
            }
        }
        .modifier(ResumePrompt())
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

/// Like Apple's own workouts. A tap starts the ride at once.
private struct CountdownView: View {
    @Environment(AppModel.self) private var model
    let number: Int

    var body: some View {
        ZStack {
            Circle().stroke(.white.opacity(0.15), lineWidth: 12)
            Circle().trim(from: 0, to: Double(number) / 3)
                .stroke(Style.brand, style: StrokeStyle(lineWidth: 12, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .animation(.linear(duration: 0.9), value: number)
            Text("\(number)")
                .font(.system(size: 92, weight: .black, design: .rounded))
                .contentTransition(.numericText(countsDown: true))
                .animation(.snappy, value: number)
        }
        .padding(14)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .contentShape(Rectangle())
        .onTapGesture { model.recorder.skipCountdown() }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Starting in \(number)")
        .accessibilityAddTraits(.isButton)
        .accessibilityHint("Starts now")
        .accessibilityAction { model.recorder.skipCountdown() }
    }
}

/// The graphs sit below the fold in the ride summary; this brings them into view for a screenshot.
private struct ChartsDemo: View {
    @Environment(AppModel.self) private var model
    let summary: RideSummary
    @State private var points: [TrackPoint] = []
    @State private var selection: TrackPoint?

    var body: some View {
        ScrollView {
            RideCharts(points: points, start: summary.start, units: model.settings.units, selection: $selection)
        }
        .task {
            points = await model.loadRide(summary.id).map { Analysis.charted($0, limit: 150) } ?? []
            if !points.isEmpty { selection = points[points.count / 3] }
        }
    }
}
