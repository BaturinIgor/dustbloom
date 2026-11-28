import Foundation

/// Living play: the wandering merchant's deals and the thief's loot.
/// The scene does the running about; the rules live here.
struct MerchantDeal: Identifiable, Equatable {
    enum Kind { case buys, sells }
    let id: Int
    let kind: Kind
    let item: BItem
    let n: Int
    let coins: Int
}

extension BloomGame {
    /// Draws three deals: buys two things you have plenty of at a good rate, sells something the next bridge needs.
    func makeMerchantDeals() {
        var deals: [MerchantDeal] = []
        let plenty = BItem.allCases.filter { count($0) >= 10 && $0 != .flower }
            .sorted { sellValue($0, count($0)) > sellValue($1, count($1)) }
        for (k, it) in plenty.prefix(2).enumerated() {
            let n = min(count(it), 30 + level * 2)
            deals.append(MerchantDeal(id: k, kind: .buys, item: it, n: n, coins: max(10, Int(Double(sellValue(it, n)) * 2.2))))
        }
        // what the next bridge still misses: the merchant has some, at a price
        let next = (0..<world.islands.count).first { !owned.contains($0) }
        let missing = next.map { id in islandCost(id).filter { count($0.0) < $0.1 } } ?? []
        if let m = missing.first {
            let it = m.0
            let n = min(m.1 - count(it), 10)
            deals.append(MerchantDeal(id: 2, kind: .sells, item: it, n: n, coins: max(30, it.price * n * 3)))
        } else {
            let rare: [BItem] = [.iron_bar, .gold_bar, .glass, .crystal]
            let it = rare[min(rare.count - 1, owned.count / 5)]
            deals.append(MerchantDeal(id: 2, kind: .sells, item: it, n: 4, coins: max(30, it.price * 4 * 3)))
        }
        merchantDeals = deals
        merchantTaken = []
    }

    func canTake(_ d: MerchantDeal) -> Bool {
        guard !merchantTaken.contains(d.id) else { return false }
        return d.kind == .buys ? count(d.item) >= d.n : s.coins >= d.coins
    }

    func take(_ d: MerchantDeal) {
        guard canTake(d) else { Sfx.play(.error); return }
        switch d.kind {
        case .buys:
            s.inv[d.item.rawValue] = count(d.item) - d.n
            s.coins += d.coins
            Sfx.play(.coin)
        case .sells:
            s.coins -= d.coins
            add(d.item, d.n)
            Sfx.play(.buy)
        }
        merchantTaken.insert(d.id)
        bump("merchant")
        Analytics.shared.track("bloom_merchant", ["kind": d.kind == .buys ? "buys" : "sells", "item": d.item.rawValue])
        save()
    }

    /// Level 4: a hedgehog joins for free and picks flowers near the hero.
    func grantStarterPet() {
        guard level >= 4, !s.pets.contains("hog") else { return }
        s.pets.append("hog")
        if s.pet == nil { s.pet = "hog"; onPetChanged?() }
        showToast(BloomToast(title: tr("Ёжик с тобой!"), subtitle: tr("Он сам собирает цветы рядом")))
        save()
    }

    /// Coins in the thief's sack: grows with the level and the islands, so it always matters a little.
    var thiefCoins: Int { 12 + level * 4 + owned.count * 8 }
}

extension BItem {
    private static let world = BloomWorld.load()
    /// Where it comes from, for the backpack: the workshop that makes it, or what drops it.
    var origin: String {
        if let r = BloomBalance.shared.recipes[rawValue], let b = BuildKind(rawValue: r.at) {
            return tr("Делается: %@", b.title)
        }
        let from = GatherKind.allCases.filter { k in k.drops.contains { $0.item == self } }
        if self == .flower { return tr("Растут на цветущих островах, просто пробеги по ним") }
        guard !from.isEmpty else { return tr("Награды, сундуки и события") }
        let isl = Self.world.islands.filter { i in from.contains { i.spawn[$0.rawValue] != nil } }.map { tr($0.name) }
        return isl.isEmpty ? tr("Награды, сундуки и события") : tr("Добывается: %@", isl.prefix(3).joined(separator: ", "))
    }
}
