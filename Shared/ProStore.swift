import Foundation
import GoSkiKit
import Observation
import StoreKit

/// Whether Pro is on, and buying it. Checked with StoreKit on the device: no server.
@MainActor
@Observable
final class ProStore {
    /// Bought, as opposed to on for testing.
    private(set) var purchased: Bool { didSet { changed(from: oldValue, to: purchased, key: Self.purchasedKey) } }
    /// Turned off by a tester, to see what's locked.
    var isOff: Bool { didSet { changed(from: oldValue, to: isOff, key: Self.offKey) } }
    /// On the watch, what the iPhone last said.
    private(set) var phoneSays: Bool?
    /// What the App Store has on sale.
    private(set) var products: [Product] = []
    private(set) var hasLoaded = false
    /// The App Store couldn't be asked, which isn't the same as having nothing on sale.
    private(set) var couldNotLoad = false
    private(set) var isWorking = false
    var message: String?

    /// Tells the watch.
    @ObservationIgnored var onChange: () -> Void = {}
    @ObservationIgnored private var updates: Task<Void, Never>?
    @ObservationIgnored private let isDemo = ProcessInfo.processInfo.arguments.contains("-demo")

    private static let purchasedKey = "proPurchased", offKey = "proTesterOff", phoneKey = "proOnPhone"
    private static let offline = "The App Store can't be reached. Check your connection and try again."
    private static let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""

    static var isFreeForTesting: Bool { Pro.isFreeForTesting(version: version) }

    var isPro: Bool {
        if isDemo { return !isOff }
        return Pro.isUnlocked(purchased: purchased, version: Self.version, isOff: isOff, phoneSays: phoneSays)
    }

    init() {
        let defaults = UserDefaults.standard
        // The last answer, until StoreKit gives a fresh one.
        purchased = defaults.bool(forKey: Self.purchasedKey)
        isOff = defaults.bool(forKey: Self.offKey) || ProcessInfo.processInfo.arguments.contains("-nopro")
        #if os(watchOS)
        phoneSays = defaults.object(forKey: Self.phoneKey) as? Bool
        #endif
        guard !isDemo else { return }
        updates = Task { [weak self] in
            await self?.refresh()
            for await result in Transaction.updates {
                if case .verified(let transaction) = result { await transaction.finish() }
                await self?.refresh()
            }
        }
    }

    private func changed(from old: Bool, to new: Bool, key: String) {
        guard old != new, !isDemo else { return }
        UserDefaults.standard.set(new, forKey: key)
        onChange()
    }

    func hear(fromPhone isPro: Bool) {
        phoneSays = isPro
        UserDefaults.standard.set(isPro, forKey: Self.phoneKey)
    }

    /// Asks what's been bought. Also on coming back to the app, as a subscription can end while it's closed.
    func refresh() async {
        guard !isDemo else { return }
        var found = false
        for await result in Transaction.currentEntitlements {
            if case .verified(let transaction) = result, transaction.revocationDate == nil, Pro.products.contains(transaction.productID) { found = true }
        }
        purchased = found
        // Bought or approved since: whatever it said before is out of date.
        if found { message = nil }
    }

    func load() async {
        guard !isDemo else { return }
        couldNotLoad = false
        guard let found = try? await Product.products(for: Pro.products) else {
            couldNotLoad = true
            return
        }
        products = found.sorted { Pro.products.firstIndex(of: $0.id) ?? 0 < Pro.products.firstIndex(of: $1.id) ?? 0 }
        hasLoaded = true
    }

    func buy(_ product: Product) async {
        await work {
            switch try await product.purchase() {
            case .success(.verified(let transaction)):
                await transaction.finish()
                await refresh()
            case .success(.unverified): message = "The App Store couldn't confirm that purchase. Try Restore purchases in a moment."
            case .pending: message = "Waiting for approval. Pro turns on as soon as it's through."
            default: break
            }
        }
    }

    func restore() async {
        await work {
            try await AppStore.sync()
            await refresh()
            if !purchased { message = "No Pro purchase was found for this Apple Account." }
        }
    }

    private func work(_ action: () async throws -> Void) async {
        guard !isWorking else { return }
        isWorking = true
        message = nil
        do {
            try await action()
        } catch StoreKitError.userCancelled {
            // Nothing went wrong.
        } catch StoreKitError.networkError {
            message = Self.offline
        } catch is URLError {
            message = Self.offline
        } catch {
            message = "The App Store couldn't do that: \(error.localizedDescription)"
        }
        isWorking = false
    }
}
