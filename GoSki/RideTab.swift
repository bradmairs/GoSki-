import GoSkiKit
import SwiftUI

struct RideTab: View {
    @Environment(AppModel.self) private var model
    @State private var path = AppModel.demoScreen == "group" ? ["group"] : []

    var body: some View {
        NavigationStack(path: $path) {
            Group {
                if let ride = model.pendingRide {
                    FinishView(summary: ride.summary)
                } else if model.recorder.isActive {
                    LiveView(live: model.recorder.snapshot, facing: model.recorder.facing, isRemote: false)
                } else if let live = model.watchLive {
                    LiveView(live: live, facing: nil, isRemote: true)
                } else {
                    StartView()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(OceanBackground())
            .navigationDestination(for: String.self) { _ in GroupView() }
            .navigationTitle(model.recorder.isActive ? "Riding" : model.watchLive != nil ? "Live from Apple Watch" : "PWC Tracker")
            .navigationBarTitleDisplayMode(model.recorder.isActive || model.watchLive != nil ? .inline : .large)
        }
    }
}

private struct StartView: View {
    @Environment(AppModel.self) private var model
    @State private var isStarting = false

    var body: some View {
        GeometryReader { page in
            content(topInset: page.safeAreaInsets.top)
        }
        // The header has the name.
        .toolbar(.hidden, for: .navigationBar)
    }

    private func content(topInset: CGFloat) -> some View {
        @Bindable var model = model
        return ScrollView {
            RideHeader(topInset: topInset)
            VStack(spacing: 16) {
                hero
                ChecklistCard()
                ExpiryNotices()
                ConditionsCard()
                if model.settings.ski.service.status(at: .now) != .fine {
                    NavigationLink { ServiceView(id: model.settings.skiID) } label: {
                        Label(model.settings.service.message(at: .now), systemImage: "wrench.adjustable.fill")
                            .font(.headline).foregroundStyle(model.settings.service.color)
                            .frame(maxWidth: .infinity, alignment: .leading).padding().glassCard()
                    }
                }
                GroupCard()
                HealthCard()

                VStack(alignment: .leading) {
                    HStack {
                        Label("Fuel in \(model.settings.ski.name)", systemImage: "fuelpump.fill")
                        Spacer()
                        Text(model.fuelFraction, format: .percent.precision(.fractionLength(0))).monospacedDigit()
                    }
                    Slider(value: $model.fuelFraction, in: 0...1, step: 0.05) { Text("Fuel level") }
                }
                .padding()
                .glassCard()

                Text("The watch records heart rate and is the better jump sensor. If you ride with the phone, keep it in a waterproof case, fixed to you or the ski.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            .padding([.horizontal, .bottom])
            .padding(.top, 8)
        }
        .ignoresSafeArea(.container, edges: .top)
        .disabled(isStarting)
    }

    private var hero: some View {
        VStack(spacing: 12) {
            if let last = model.rides.first {
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("LAST RIDE").font(.caption.bold()).foregroundStyle(.secondary)
                        Text(model.settings.units.speedText(last.topSpeed)).font(.system(size: 40, weight: .black, design: .rounded)).foregroundStyle(Style.brand)
                            .lineLimit(1).minimumScaleFactor(0.6).accessibilityLabel("Top speed \(model.settings.units.speedText(last.topSpeed))")
                        Text(last.title).font(.subheadline.bold())
                        Text("\(model.settings.units.distanceText(last.distance)) in \(Format.duration(last.activeDuration))").font(.subheadline).foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                    RouteIcon(outline: last.outline)
                }
            } else {
                Text("Ready to ride?").font(.system(size: 40, weight: .black, design: .rounded)).foregroundStyle(Style.brand)
            }
            SkiPicker().tint(.white)
            ModePicker()
            Button {
                run { try await model.health.startOnWatch() }
            } label: {
                Label("Start on Apple Watch", systemImage: "applewatch").font(.title3).frame(maxWidth: .infinity, minHeight: 56)
            }
            .buttonStyle(BrandButtonStyle())
            Button {
                run { await model.startRide() }
            } label: {
                Label("Record with this iPhone", systemImage: "iphone").font(.headline).frame(maxWidth: .infinity, minHeight: 48)
                    .background(.ultraThinMaterial, in: Capsule())
            }
            .buttonStyle(.plain)
        }
        .padding(16)
        .frame(maxWidth: .infinity)
        .background(alignment: .bottom) { Waves().frame(height: 170) }
        .clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
        .glassCard(28)
    }

    private func run(_ action: @escaping () async throws -> Void) {
        isStarting = true
        Task {
            do {
                try await action()
            } catch {
                model.errorMessage = "Couldn't reach your Apple Watch. You can start the ride from PWC Tracker on the watch itself. (\(error.localizedDescription))"
            }
            isStarting = false
        }
    }
}

struct LiveView: View {
    @Environment(AppModel.self) private var model
    let live: LiveSnapshot
    let facing: Double?
    let isRemote: Bool
    @State private var confirmsEnd = false

    var body: some View {
        let units = model.settings.units
        let target = live.overboard?.coordinate ?? live.launchPoint
        ScrollView {
            VStack(spacing: 14) {
                if live.needsHelp == true {
                    Text("May need help: a possible fall, and no answer").font(.headline).padding().frame(maxWidth: .infinity)
                        .background(Style.danger, in: RoundedRectangle(cornerRadius: 14))
                }
                if let alert = model.recorder.alert, !isRemote {
                    Text(alert.message).font(.headline).padding().frame(maxWidth: .infinity)
                        .background(alert.isWarning ? Style.danger : .purple, in: RoundedRectangle(cornerRadius: 14))
                }
                ZStack {
                    SpeedDial(speed: live.speed, topSpeed: live.topSpeed, fullScale: model.settings.craft.maxSpeed, lineWidth: 20)
                    VStack(spacing: 0) {
                        Text(units.speed(live.speed), format: .number.precision(.fractionLength(0)))
                            .font(.system(size: 112, weight: .black, design: .rounded))
                            .monospacedDigit()
                            .contentTransition(.numericText(value: live.speed))
                            .animation(.smooth, value: live.speed)
                        Text(live.isPaused ? live.isAutoPaused == true ? "AUTO-PAUSED" : "PAUSED" : live.hasGPS ? units.speedLabel : "WAITING FOR GPS")
                            .font(.title3.bold())
                            .foregroundStyle(live.isPaused || !live.hasGPS ? .yellow : Style.accent)
                    }
                }
                .frame(maxWidth: 340)
                .aspectRatio(1, contentMode: .fit)
                .overlay(alignment: .bottom) { SlowZoneBadge(live: live).padding(.bottom, 48) }
                // The dial is open at the bottom.
                .padding(.bottom, -44)

                if live.mode != .free { ModeStats(live: live, isRemote: isRemote).padding().glassCard() }
                HStack(spacing: 16) {
                    if !isRemote {
                        DirectionArrow(bearing: live.bearing(to: target), facing: facing, color: live.overboard == nil ? Style.accent : Style.danger)
                            .frame(width: 50, height: 50)
                    }
                    VStack(alignment: .leading) {
                        Text(live.overboard?.name ?? "Back to launch").font(.headline)
                        if let distance = live.distance(to: target), let bearing = live.bearing(to: target) {
                            Text("\(units.distanceText(distance)) \(Angle.compassPoint(bearing))").monospacedDigit()
                        }
                    }
                    Spacer()
                    if live.overboard != nil, !isRemote {
                        Button("Everyone's safe") { model.recorder.clearOverboard() }.buttonStyle(.bordered).tint(.green)
                    }
                }
                .padding()
                .glassCard()

                if !isRemote, model.pro.isPro || !model.settings.spots.isEmpty {
                    VStack(alignment: .leading, spacing: 14) {
                        SpotArrows(live: live, facing: facing, limit: 4)
                        if model.pro.isPro {
                            Button("Save this spot", systemImage: "mappin.and.ellipse") { if let place = live.position { model.addSpot(at: place) } }
                                .disabled(live.position == nil)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding().glassCard()
                }

                TileGrid {
                    Tile(title: "Time", value: Format.duration(live.elapsed))
                    Tile(title: "Distance", value: units.distanceText(live.distance))
                    Tile(title: "Max speed", value: units.speedText(live.topSpeed))
                    Tile(title: "Average speed", value: units.speedText(live.averageSpeed))
                    if let bpm = live.heartRate { Tile(title: "Heart rate", value: "\(Int(bpm)) bpm", color: Style.zones[live.zone ?? 0]) }
                    Tile(title: "Jumps", value: "\(live.jumpCount)")
                    Tile(title: "Turns / donuts", value: "\(live.turnCount) / \(live.donutCount)")
                    Tile(title: "Max G", value: live.maxG > 0 ? String(format: "%.1f", live.maxG) : "–")
                    Tile(title: "Fuel (est.)", value: live.fuelFraction.formatted(.percent.precision(.fractionLength(0))), color: live.isFuelTight == true ? Style.danger : .primary)
                    if let sunset = live.sunset { Tile(title: "Sunset", value: sunset.formatted(date: .omitted, time: .shortened)) }
                }

                if !isRemote { GroupCard() }

                if let position = live.position {
                    PositionShareLink(position: position).font(.headline).frame(maxWidth: .infinity, minHeight: 48).glassCard()
                }
            }
            .padding()
        }
        .safeAreaInset(edge: .bottom) {
            // Always on screen: these matter most when there's no time to scroll.
            if !isRemote { controls.padding().background(.ultraThinMaterial) }
        }
        .confirmationDialog("End this ride?", isPresented: $confirmsEnd, titleVisibility: .visible) {
            Button("End ride", role: .destructive) { model.endRide() }
        }
    }

    private var controls: some View {
        VStack(spacing: 12) {
            Button { model.recorder.markOverboard() } label: {
                Label("Mark overboard", systemImage: "lifepreserver").font(.title3.bold()).frame(maxWidth: .infinity, minHeight: 48)
            }
            .tint(Style.danger)
            HStack {
                Button {
                    model.recorder.phase == .paused ? model.recorder.resume() : model.recorder.pause()
                } label: {
                    Label(model.recorder.phase == .paused ? "Resume" : "Pause", systemImage: model.recorder.phase == .paused ? "play.fill" : "pause.fill")
                        .frame(maxWidth: .infinity, minHeight: 36)
                }
                .tint(.gray)
                Button { confirmsEnd = true } label: {
                    Label("End", systemImage: "stop.fill").frame(maxWidth: .infinity, minHeight: 36)
                }
                .tint(.orange)
            }
        }
        .buttonStyle(.borderedProminent)
        // Words cut short or split in two are no help in a hurry.
        .lineLimit(1).minimumScaleFactor(0.6)
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
    }
}

private struct FinishView: View {
    @Environment(AppModel.self) private var model
    let summary: RideSummary
    @State private var confirmsDiscard = false

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                Text("Nice ride!").font(.largeTitle.bold())
                if model.settings.activeSkis.count > 1 {
                    HStack {
                        Text("Jet ski").font(.headline)
                        Spacer()
                        RideSkiPicker(ride: summary)
                    }
                    .padding()
                    .glassCard()
                }
                SummaryTiles(summary: summary)
            }
            .padding()
        }
        .safeAreaInset(edge: .bottom) {
            HStack(spacing: 16) {
                Button("Discard", role: .destructive) { confirmsDiscard = true }
                Button { model.savePendingRide() } label: {
                    Text("Save ride").font(.title3.bold()).frame(maxWidth: .infinity, minHeight: 50)
                }
                .buttonStyle(BrandButtonStyle())
            }
            .padding()
            .background(.ultraThinMaterial)
        }
        .confirmationDialog("Discard this ride?", isPresented: $confirmsDiscard, titleVisibility: .visible) {
            Button("Discard", role: .destructive) { model.discardPendingRide() }
        }
    }
}

/// Way in to the ride group, showing whether the rider can be seen.
private struct GroupCard: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let isSharing = model.settings.isSharing(at: .now)
        NavigationLink(value: "group") {
            HStack(spacing: 14) {
                Image(systemName: "person.3.fill").font(.title3).foregroundStyle(isSharing ? .green : Style.accent)
                VStack(alignment: .leading) {
                    Text("Ride group").font(.headline)
                    Text(isSharing ? "Sharing your location for this ride" : "See your mates and let them see you").font(.footnote).foregroundStyle(.secondary)
                }
                Spacer()
                Image(systemName: "chevron.right").foregroundStyle(.secondary)
            }
            .contentShape(Rectangle())
            .padding().glassCard()
        }
        .buttonStyle(.plain)
    }
}
