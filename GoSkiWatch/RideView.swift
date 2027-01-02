import GoSkiKit
import SwiftUI
import WatchKit

/// Pages scroll with the Digital Crown, which works with wet hands when the touchscreen doesn't.
struct RideView: View {
    @Environment(AppModel.self) private var model
    @State private var page = ["stats": 1, "nav": 2, "controls": 3, "laps": 4, "tow": 4, "groupride": 5, "spotarrows": 6][AppModel.demoScreen ?? ""] ?? 0

    var body: some View {
        @Bindable var recorder = model.recorder
        TabView(selection: $page) {
            SpeedPage().containerBackground(Style.accent.gradient.opacity(0.35), for: .tabView).tag(0)
            if model.recorder.snapshot.mode != .free {
                ModePage().containerBackground(Style.violet.gradient.opacity(0.35), for: .tabView).tag(4)
            }
            StatsPage().containerBackground(Style.violet.gradient.opacity(0.35), for: .tabView).tag(1)
            NavigationPage().containerBackground(Color.blue.gradient.opacity(0.35), for: .tabView).tag(2)
            if model.settings.groupID != nil {
                GroupList().containerBackground(Color.green.gradient.opacity(0.25), for: .tabView).tag(5)
            }
            ControlsPage().containerBackground(Color.gray.gradient.opacity(0.35), for: .tabView).tag(3)
            // Last, so a long list never stands between the rider and the controls.
            if model.pro.isPro || !model.settings.spots.isEmpty { SpotsPage().containerBackground(Color.teal.gradient.opacity(0.3), for: .tabView).tag(6) }
        }
        .tabViewStyle(.verticalPage)
        .sheet(isPresented: $recorder.showsFinish) { FinishPanel() }
        .overlay(alignment: .top) {
            if let alert = model.recorder.alert {
                Text(alert.message)
                    .font(.caption.bold())
                    .multilineTextAlignment(.center)
                    .padding(8)
                    .frame(maxWidth: .infinity)
                    .background(alert.isWarning ? Style.danger : .purple, in: RoundedRectangle(cornerRadius: 12))
                    .transition(.move(edge: .top).combined(with: .opacity))
            } else if let problem = model.recorder.waterLockProblem {
                Button { model.recorder.lockScreen() } label: {
                    Text("\(problem). Tap to try again.").font(.caption2.bold()).multilineTextAlignment(.center)
                        .padding(8).frame(maxWidth: .infinity).background(.blue, in: RoundedRectangle(cornerRadius: 12))
                }
                .buttonStyle(.plain)
            }
        }
        .animation(.default, value: model.recorder.alert)
    }
}

private struct SpeedPage: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let live = model.recorder.snapshot
        let units = model.settings.units
        ZStack {
            SpeedDial(speed: live.speed, topSpeed: live.topSpeed, fullScale: model.settings.craft.maxSpeed, lineWidth: 11)
            VStack(spacing: -6) {
                Text(units.speed(live.speed), format: .number.precision(.fractionLength(0)))
                    .font(.system(size: 66, weight: .black, design: .rounded))
                    .monospacedDigit()
                    .minimumScaleFactor(0.5)
                    .lineLimit(1)
                    .contentTransition(.numericText(value: live.speed))
                    .animation(.smooth, value: live.speed)
                if live.slowZone != nil, !live.isPaused {
                    SlowZoneBadge(live: live).frame(maxWidth: 110).padding(.top, 6)
                } else {
                    Text(live.isPaused ? live.isAutoPaused == true ? "AUTO-PAUSED" : "PAUSED" : live.hasGPS ? units.speedLabel : "NO GPS YET")
                        .font(.caption.bold())
                        .foregroundStyle(live.isPaused || !live.hasGPS ? .yellow : Style.accent)
                }
            }
        }
        .padding(.bottom, 30)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        // Average and max sit in the corners, heart rate in the dial's open end.
        .overlay(alignment: .bottom) {
            HStack(alignment: .bottom) {
                Stat(title: "AVG", value: String(format: "%.0f", units.speed(live.averageSpeed)))
                Spacer()
                if let bpm = live.heartRate {
                    Label("\(Int(bpm))", systemImage: "heart.fill")
                        .labelStyle(.titleAndIcon)
                        .font(.footnote.bold().monospacedDigit())
                        .foregroundStyle(Style.zones[live.zone ?? 0])
                    Spacer()
                }
                Stat(title: "MAX", value: String(format: "%.0f", units.speed(live.topSpeed)))
            }
            .padding(.horizontal, 14)
            .padding(.bottom, 10)
        }
        .ignoresSafeArea(edges: .bottom)
        .overlay(alignment: .topLeading) {
            // Level with the clock.
            Text(Format.duration(live.elapsed))
                .font(.headline.monospacedDigit())
                .foregroundStyle(live.isPaused ? .yellow : .primary)
                .padding(.leading, 24)
                .padding(.top, 20)
                .ignoresSafeArea()
        }
    }
}

private struct ModePage: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        ModeStats(live: model.recorder.snapshot).padding(.horizontal, 6)
    }
}

private struct StatsPage: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let live = model.recorder.snapshot
        let units = model.settings.units
        Grid(horizontalSpacing: 12, verticalSpacing: 6) {
            GridRow {
                Stat(title: units.distanceLabel.uppercased(), value: String(format: "%.2f", units.distance(live.distance)))
                Stat(title: "KCAL", value: live.activeEnergy.map { "\(Int($0))" } ?? "–")
            }
            GridRow {
                Stat(title: "JUMPS", value: "\(live.jumpCount)")
                Stat(title: "LAST AIR", value: live.lastJump.map { String(format: "%.1fs", $0.airtime) } ?? "–")
            }
            GridRow {
                Stat(title: "TURNS", value: "\(live.turnCount)")
                Stat(title: "DONUTS", value: "\(live.donutCount)")
            }
            GridRow {
                Stat(title: "MAX G", value: live.maxG > 0 ? String(format: "%.1f", live.maxG) : "–")
                Stat(title: "FUEL", value: live.fuelFraction.formatted(.percent.precision(.fractionLength(0))))
            }
        }
        .frame(maxWidth: .infinity)
    }
}

private struct NavigationPage: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let recorder = model.recorder
        let live = recorder.snapshot
        let target = live.overboard?.coordinate ?? live.launchPoint
        VStack(spacing: 4) {
            Text(live.overboard?.name.uppercased() ?? "BACK TO LAUNCH")
                .font(.caption.bold())
                .foregroundStyle(live.overboard == nil ? Style.accent : Style.danger)
            DirectionArrow(bearing: live.bearing(to: target), facing: recorder.facing, color: live.overboard == nil ? Style.accent : Style.danger)
                .frame(maxHeight: 70)
            HStack {
                Text(live.distance(to: target).map(model.settings.units.distanceText) ?? "–").font(.title3.bold().monospacedDigit())
                if let position = live.position {
                    PositionShareLink(position: position).labelStyle(.iconOnly).font(.title3).buttonStyle(.plain).foregroundStyle(Style.accent)
                }
            }
            if live.overboard != nil {
                Button("Everyone's safe") { recorder.clearOverboard() }.tint(.green)
            } else {
                HStack {
                    Label(live.fuelFraction.formatted(.percent.precision(.fractionLength(0))), systemImage: "fuelpump.fill")
                        .foregroundStyle(live.isFuelTight == true ? Style.danger : .primary)
                        .accessibilityHint(live.isFuelTight == true ? "May only just get you back" : "")
                    Spacer()
                    if let sunset = live.sunset { Label(sunset.formatted(date: .omitted, time: .shortened), systemImage: "sunset.fill") }
                }
                .font(.caption)
            }
        }
        .padding(.horizontal, 6)
    }
}

private struct SpotsPage: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let live = model.recorder.snapshot
        List {
            SpotArrows(live: live, facing: model.recorder.facing)
            if model.pro.isPro { Button("Save this spot", systemImage: "mappin.and.ellipse") {
                if let place = live.position {
                    model.addSpot(at: place)
                    WKInterfaceDevice.current().play(.success)
                }
            }
            .disabled(live.position == nil) }
        }
        .navigationTitle("Spots")
    }
}

private struct ControlsPage: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let recorder = model.recorder
        Grid {
            GridRow {
                RideControl("Overboard", "lifepreserver", Style.danger) { recorder.markOverboard() }
                RideControl("Lock", "drop.fill", .cyan) { recorder.lockScreen() }
            }
            GridRow {
                if recorder.phase == .paused {
                    RideControl("Resume", "play.fill", .green) { recorder.resume() }
                } else {
                    RideControl("Pause", "pause.fill", .yellow) { recorder.pause() }
                }
                RideControl("End", "stop.fill", .orange) { recorder.showsFinish = true }
            }
        }
    }
}

private struct RideControl: View {
    let title: String
    let icon: String
    let color: Color
    let action: () -> Void

    init(_ title: String, _ icon: String, _ color: Color, action: @escaping () -> Void) {
        (self.title, self.icon, self.color, self.action) = (title, icon, color, action)
    }

    var body: some View {
        Button(action: action) {
            VStack(spacing: 4) {
                Image(systemName: icon).font(.title3)
                Text(title).font(.caption2).lineLimit(1).minimumScaleFactor(0.7)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .buttonStyle(.borderedProminent)
        .buttonBorderShape(.roundedRectangle(radius: 14))
        .tint(color.opacity(0.35))
    }
}

/// Comes up by itself when the watch is unlocked. One long press ends the ride; a splash or a brush can't.
struct FinishPanel: View {
    @Environment(AppModel.self) private var model
    @State private var isHolding = false
    private static let hold = 1.2

    var body: some View {
        let recorder = model.recorder
        VStack(spacing: 8) {
            Text(isHolding ? "Keep holding…" : "Hold to finish")
                .font(.title3.weight(.black))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(alignment: .leading) {
                    GeometryReader { box in
                        Style.danger.opacity(0.45)
                        Style.danger.frame(width: isHolding ? box.size.width : 0)
                            .animation(isHolding ? .linear(duration: Self.hold) : .snappy, value: isHolding)
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
                .contentShape(Rectangle())
                // Wet fingers slide, so movement is allowed.
                .onLongPressGesture(minimumDuration: Self.hold, maximumDistance: 80) {
                    model.endRide()
                } onPressingChanged: { isHolding = $0 }
                .accessibilityAddTraits(.isButton)
                .accessibilityLabel("Finish ride")
                .accessibilityAction { model.endRide() }
            HStack {
                if recorder.phase == .paused {
                    RideControl("Resume", "play.fill", .green) { recorder.resume() }
                } else {
                    RideControl("Pause", "pause.fill", .yellow) { recorder.pause() }
                }
                RideControl("Lock", "drop.fill", .cyan) { recorder.lockScreen() }
            }
        }
        .task(id: recorder.phase) {
            // Unlocked by accident, or forgotten: protect the screen again.
            guard AppModel.demoScreen == nil, model.settings.autoWaterLock else { return }
            try? await Task.sleep(for: .seconds(20))
            if !Task.isCancelled, recorder.showsFinish, !isHolding, recorder.phase == .recording { recorder.lockScreen() }
        }
    }
}

private struct Stat: View {
    let title: String
    let value: String

    var body: some View {
        VStack(spacing: 0) {
            Text(value).font(.title3.bold().monospacedDigit())
            Text(title).font(.caption2).foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
    }
}
