import GoSkiKit
import HealthKit
import HealthKitUI
import SwiftUI

/// Today's Activity rings, which rides count towards.
struct HealthCard: View {
    @Environment(AppModel.self) private var model
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage("healthConnected") private var isConnected = false
    @State private var activity: HKActivitySummary?

    var body: some View {
        if HKHealthStore.isHealthDataAvailable() {
            Group {
                if isConnected {
                    HStack(spacing: 18) {
                        ActivityRings(summary: activity).frame(width: 84, height: 84).accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Today's activity").font(.headline)
                            if let activity {
                                goal("Move", activity.activeEnergyBurned, activity.activeEnergyBurnedGoal, .kilocalorie(), "kcal", .pink)
                                goal("Exercise", activity.appleExerciseTime, activity.exerciseTimeGoal ?? HKQuantity(unit: .minute(), doubleValue: 30), .minute(), "min", .green)
                                goal("Stand", activity.appleStandHours, activity.standHoursGoal ?? HKQuantity(unit: .count(), doubleValue: 12), .count(), "h", .cyan)
                            } else {
                                Text("No activity to show yet. If this stays empty, check PWC Tracker's access in the Health app.")
                                    .font(.footnote).foregroundStyle(.secondary)
                            }
                        }
                        Spacer(minLength: 0)
                    }
                } else {
                    Button {
                        Task {
                            await model.health.requestAuthorization()
                            isConnected = true
                        }
                    } label: {
                        HStack(spacing: 14) {
                            Image(systemName: "heart.fill").font(.title).foregroundStyle(.pink.gradient)
                            VStack(alignment: .leading) {
                                Text("Connect Apple Health").font(.headline)
                                Text("Save rides to Health and Fitness, and close your rings.").font(.footnote).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Image(systemName: "chevron.right").foregroundStyle(.secondary)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding()
            .glassCard()
            .task(id: "\(isConnected)\(scenePhase)") {
                if isConnected, scenePhase == .active { activity = await model.health.todaysActivity() }
            }
        }
    }

    private func goal(_ name: String, _ value: HKQuantity, _ goal: HKQuantity, _ unit: HKUnit, _ label: String, _ color: Color) -> some View {
        HStack {
            Text(name).foregroundStyle(color)
            Spacer()
            Text("\(Int(value.doubleValue(for: unit)))/\(Int(goal.doubleValue(for: unit))) \(label)").monospacedDigit()
        }
        .font(.subheadline.weight(.semibold))
    }
}

private struct ActivityRings: UIViewRepresentable {
    let summary: HKActivitySummary?

    func makeUIView(context: Context) -> HKActivityRingView { HKActivityRingView() }

    func updateUIView(_ view: HKActivityRingView, context: Context) {
        view.setActivitySummary(summary, animated: true)
    }
}
