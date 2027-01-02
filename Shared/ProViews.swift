import GoSkiKit
import StoreKit
import SwiftUI

/// Does something that's part of Pro. Without Pro it shows what Pro is instead.
struct ProButton<Content: View>: View {
    @Environment(AppModel.self) private var model
    @State private var showsPro = false
    let feature: Pro.Feature
    let action: () -> Void
    @ViewBuilder let label: Content

    init(_ feature: Pro.Feature, action: @escaping () -> Void, @ViewBuilder label: () -> Content) {
        (self.feature, self.action, self.label) = (feature, action, label())
    }

    var body: some View {
        Button {
            if model.pro.isPro { action() } else { showsPro = true }
        } label: {
            label
        }
        .proSheet(feature, isPresented: $showsPro)
    }
}

/// Stands where a Pro feature would be.
struct ProRow: View {
    let feature: Pro.Feature

    var body: some View {
        ProButton(feature) {} label: {
            HStack(spacing: 12) {
                Image(systemName: feature.symbol).font(.title3).foregroundStyle(Style.accent).frame(width: 34).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(feature.title).font(.headline)
                    Text(feature.detail).font(.caption).foregroundStyle(.secondary)
                }
                .multilineTextAlignment(.leading)
                Spacer(minLength: 0)
                Image(systemName: "lock.fill").font(.footnote).foregroundStyle(.secondary).accessibilityLabel("Part of Pro")
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// Turning the checklist on is part of Pro. Turning it off never is.
struct ChecklistToggle: View {
    @Environment(AppModel.self) private var model
    @State private var showsPro = false
    let title: String

    var body: some View {
        Toggle(title, isOn: Binding { model.settings.usesChecklist } set: { isOn in
            if isOn, !model.pro.isPro { showsPro = true } else { withAnimation { model.settings.usesChecklist = isOn } }
        })
        .proSheet(.checklist, isPresented: $showsPro)
    }
}

extension View {
    func proSheet(_ feature: Pro.Feature, isPresented: Binding<Bool>) -> some View {
        sheet(isPresented: isPresented) { NavigationStack { ProView(reason: feature) } }
    }
}

/// What Pro adds and, on the iPhone, the ways to get it.
struct ProView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    /// What the rider was after, shown first.
    var reason: Pro.Feature?

    private var features: [Pro.Feature] { (reason.map { [$0] } ?? []) + Pro.Feature.allCases.filter { $0 != reason } }

    var body: some View {
        @Bindable var pro = model.pro
        List {
            SwiftUI.Group {
                Section {
                    status
                } footer: {
                    Text("Recording rides, your logbook, Health, the emergency check and the ride alerts are free. What you've already saved stays and keeps working without Pro.")
                }
                #if os(iOS)
                if ProStore.isFreeForTesting {
                    Section {
                        Toggle("Pro on for testing", isOn: Binding { !pro.isOff } set: { pro.isOff = !$0 })
                    } footer: {
                        Text("Pro is free until PWC Tracker is on the App Store. Turn it off to see the free version, here and on your Apple Watch.")
                    }
                }
                #endif
                Section("In Pro") {
                    ForEach(features) { feature in
                        HStack(alignment: .top, spacing: 12) {
                            Image(systemName: feature.symbol).foregroundStyle(Style.accent).frame(width: 30).accessibilityHidden(true)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(feature.title).font(.headline)
                                Text(feature.detail).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        .accessibilityElement(children: .combine)
                    }
                }
                #if os(iOS)
                if !pro.purchased { shop }
                #endif
            }
            .themedRow()
        }
        .themedList()
        .navigationTitle("PWC Tracker Pro")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { if reason != nil { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } } }
        .task { if !pro.hasLoaded { await pro.load() } }
        #endif
        .onChange(of: pro.isPro) { _, isPro in if isPro, reason != nil { dismiss() } }
    }

    @ViewBuilder private var status: some View {
        if model.pro.purchased {
            Label("Pro is yours. Thank you!", systemImage: "checkmark.seal.fill").font(.headline).foregroundStyle(.green)
        } else if model.pro.isPro {
            Label("Pro is on", systemImage: "checkmark.seal.fill").font(.headline).foregroundStyle(.green)
        } else {
            #if os(iOS)
            Label(reason.map { "\($0.title): part of Pro" } ?? "You have the free version", systemImage: "lock.fill").font(.headline)
            #else
            Text("Part of Pro. Turn it on in PWC Tracker on your iPhone, under Garage.").font(.headline)
            #endif
        }
    }

    #if os(iOS)
    @ViewBuilder private var shop: some View {
        let pro = model.pro
        Section {
            ForEach(pro.products, id: \.id) { product in
                Button { Task { await pro.buy(product) } } label: {
                    LabeledContent(product.displayName, value: price(product))
                }
            }
            if pro.hasLoaded, pro.products.isEmpty { Text("There's nothing to buy yet.").foregroundStyle(.secondary) }
            if pro.couldNotLoad {
                Text("The App Store can't be reached.").foregroundStyle(.secondary)
                Button("Try again") { Task { await pro.load() } }
            }
            if let message = pro.message { Text(message).font(.footnote).foregroundStyle(.yellow) }
            Button("Restore purchases") { Task { await pro.restore() } }
        } footer: {
            if pro.products.contains(where: { $0.subscription != nil }) {
                Text("Subscriptions renew at the price shown until you cancel, at least 24 hours before they renew, in Settings → your name → Subscriptions.")
            }
        }
        .disabled(pro.isWorking)
    }

    private func price(_ product: Product) -> String {
        switch product.subscription?.subscriptionPeriod.unit {
        case .year: "\(product.displayPrice) a year"
        case .month: "\(product.displayPrice) a month"
        case nil: "\(product.displayPrice) once"
        default: product.displayPrice
        }
    }
    #endif
}

extension AppModel {
    /// Without Pro, only mates in trouble: that's never locked.
    var shownRiders: [Rider] { pro.isPro ? group.riders : group.riders.filter { $0.needsHelp || $0.isOverboard } }
}
