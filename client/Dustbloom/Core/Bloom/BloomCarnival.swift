import Foundation

/// The Carnival Isle: a world apart, reached by balloon from the home island (level 5+).
/// Three booths with short games, played for carnival tickets. Each week starts a fresh season:
/// a ticket track (free row and a pass row) and a small ticket shop. Lanterns are the entry:
/// one per game, they refill on their own; dew or a short video tops them up.
struct CarnivalState: Codable, Equatable {
    var week = ""
    var tickets = 0           // to spend in the ticket shop
    var earned = 0            // this week: moves the track
    var free: [Int] = []
    var prem: [Int] = []
    var pass = false          // the pass row is open this week
    var lamps = BloomCarnival.lampMax
    var lampAt: Date?         // when the next lantern lights up again
    var adDay: String?
    var adCount = 0
    var best: [String: Int] = [:]
    var decor: [String: Int] = [:]   // carnival decorations waiting to be placed, for free
    var games = 0             // games played, lifetime

    init() {}
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        week = try c.decodeIfPresent(String.self, forKey: .week) ?? ""
        tickets = try c.decodeIfPresent(Int.self, forKey: .tickets) ?? 0
        earned = try c.decodeIfPresent(Int.self, forKey: .earned) ?? 0
        free = try c.decodeIfPresent([Int].self, forKey: .free) ?? []
        prem = try c.decodeIfPresent([Int].self, forKey: .prem) ?? []
        pass = try c.decodeIfPresent(Bool.self, forKey: .pass) ?? false
        lamps = try c.decodeIfPresent(Int.self, forKey: .lamps) ?? BloomCarnival.lampMax
        lampAt = try c.decodeIfPresent(Date.self, forKey: .lampAt)
        adDay = try c.decodeIfPresent(String.self, forKey: .adDay)
        adCount = try c.decodeIfPresent(Int.self, forKey: .adCount) ?? 0
        best = try c.decodeIfPresent([String: Int].self, forKey: .best) ?? [:]
        decor = try c.decodeIfPresent([String: Int].self, forKey: .decor) ?? [:]
        games = try c.decodeIfPresent(Int.self, forKey: .games) ?? 0
    }
}

/// One booth game. The scene plays it; these are its rules on paper.
struct CarnivalGame: Identifiable {
    let id: String
    let title: String
    let text: String
    let seconds: Double
    let icon: String
    /// Tickets for a score: a floor for trying, then per point.
    let base: Int
    let perPoint: Int
}

struct CarnivalReward: Equatable {
    var coins = 0         // in coin units (BloomGame.coinUnit)
    var gems = 0
    var lamps = 0
    var golden = false
    var skin: String?
    var pet: String?
    var decor: String?
}

/// A minigame running now: shown in the bar at the top.
struct MiniLive: Equatable {
    let game: String
    let title: String
    let icon: String
    var score: Int
    let endsAt: Date
}

struct MiniResult: Equatable {
    let game: String
    let title: String
    let score: Int
    let best: Int
    let newBest: Bool
    let tickets: Int
    let bonus: Int        // extra from the pass
    let coins: Int
    let gems: Int
}

enum BloomCarnival {
    static let unlockLevel = 5
    static let lampMax = 5
    static let lampMaxPass = 8
    static let lampMinutes = 30.0
    static let lampMinutesPass = 20.0
    static let lampRefillGems = 15
    static let adLamps = 2
    static let adPerDay = 3
    static let passBonus = 0.5

    static let games: [CarnivalGame] = [
        CarnivalGame(id: "tir", title: "Тир", text: "Жми на уточек, пока не спрятались. Золотая даёт три очка, бомбу не трогай",
                     seconds: 20, icon: "bloom_booth_tir", base: 8, perPoint: 2),
        CarnivalGame(id: "candy", title: "Сладкий дождь", text: "Бегай под падающие конфеты. Тёмные горчат и замедляют",
                     seconds: 25, icon: "bloom_booth_candy", base: 8, perPoint: 3),
        CarnivalGame(id: "race", title: "Гонка огоньков", text: "Собери как можно больше огоньков. Рывок очень помогает",
                     seconds: 30, icon: "bloom_booth_race", base: 8, perPoint: 3),
    ]
    static func game(_ id: String) -> CarnivalGame? { games.first { $0.id == id } }

    /// Tickets earned this week for each step of the track.
    static let steps = [60, 150, 280, 450, 650, 900, 1200, 1550, 1950, 2400]

    /// The free row ends with the week's prize, which turns over every week (see `prize`).
    static let free: [CarnivalReward] = [
        CarnivalReward(coins: 2), CarnivalReward(gems: 10), CarnivalReward(lamps: 3), CarnivalReward(gems: 15),
        CarnivalReward(golden: true), CarnivalReward(coins: 4), CarnivalReward(gems: 20), CarnivalReward(lamps: 5),
        CarnivalReward(gems: 25), CarnivalReward(),
    ]
    /// The pass row: fixed rewards only (no random boxes), the carnival outfit at the end.
    static let premium: [CarnivalReward] = [
        CarnivalReward(gems: 40), CarnivalReward(lamps: 5), CarnivalReward(gems: 60), CarnivalReward(coins: 10),
        CarnivalReward(gems: 80), CarnivalReward(decor: "balloons"), CarnivalReward(gems: 100), CarnivalReward(lamps: 10),
        CarnivalReward(gems: 150), CarnivalReward(skin: "carnival"),
    ]

    /// The week's prize at the end of the free row: a companion, a carousel or a balloon stall.
    static let prizes: [CarnivalReward] = [CarnivalReward(pet: "cat"), CarnivalReward(decor: "carousel"), CarnivalReward(decor: "stall")]
    static func prize(week: Int = BloomEvents.weekIndex()) -> CarnivalReward { prizes[((week % prizes.count) + prizes.count) % prizes.count] }

    struct ShopItem: Identifiable {
        let id: String
        let title: String
        let icon: String
        let tickets: Int
        let reward: CarnivalReward
    }
    static let shop: [ShopItem] = [
        ShopItem(id: "lamps", title: "3 фонарика", icon: "bloom_icon_lamp", tickets: 90, reward: CarnivalReward(lamps: 3)),
        ShopItem(id: "gems", title: "20 росинок", icon: "bloom_item_gem", tickets: 260, reward: CarnivalReward(gems: 20)),
        ShopItem(id: "coins", title: "Мешок монет", icon: "bloom_item_coin", tickets: 160, reward: CarnivalReward(coins: 3)),
        ShopItem(id: "golden", title: "Золотой час", icon: "bloom_fx_star", tickets: 220, reward: CarnivalReward(golden: true)),
    ]

    static let decor: [DecorDef] = [
        DecorDef(id: "carousel", title: "Карусель", gems: 0),
        DecorDef(id: "balloons", title: "Связка шаров", gems: 0),
        DecorDef(id: "stall", title: "Сладкая лавка", gems: 0),
    ]
}

extension BloomGame {
    var carnivalUnlocked: Bool { level >= BloomCarnival.unlockLevel }
    var carnKey: String { "w\(BloomEvents.weekIndex())" }
    var carnLampMax: Int { s.carn.pass && s.carn.week == carnKey ? BloomCarnival.lampMaxPass : BloomCarnival.lampMax }
    var carnPassActive: Bool { s.carn.week == carnKey && s.carn.pass }
    var carnEarned: Int { s.carn.week == carnKey ? s.carn.earned : 0 }
    func carnFreeClaimed(_ i: Int) -> Bool { s.carn.week == carnKey && s.carn.free.contains(i) }
    func carnPremClaimed(_ i: Int) -> Bool { s.carn.week == carnKey && s.carn.prem.contains(i) }
    func carnReward(_ i: Int, premium: Bool) -> CarnivalReward {
        premium ? BloomCarnival.premium[i] : (i == BloomCarnival.steps.count - 1 ? BloomCarnival.prize() : BloomCarnival.free[i])
    }
    var carnReadyCount: Int {
        guard carnivalUnlocked else { return 0 }
        let p = carnEarned
        let steps = BloomCarnival.steps.indices.filter { p >= BloomCarnival.steps[$0] }
        return steps.filter { !carnFreeClaimed($0) }.count + (carnPassActive ? steps.filter { !carnPremClaimed($0) }.count : 0)
    }
    var adLampsLeft: Int { s.carn.adDay == BloomMeta.dayKey() ? max(0, BloomCarnival.adPerDay - s.carn.adCount) : BloomCarnival.adPerDay }

    /// A new week: a fresh track. Tickets in the pocket and decorations stay.
    func refreshCarnival() {
        refillLamps()
        guard s.carn.week != carnKey else { return }
        let first = s.carn.week.isEmpty
        s.carn.week = carnKey
        s.carn.earned = 0
        s.carn.free = []
        s.carn.prem = []
        s.carn.pass = false
        if !first { s.carn.lamps = max(s.carn.lamps, BloomCarnival.lampMax) }
        Analytics.shared.track("bloom_carnival_week", ["level": level, "games": s.carn.games])
    }

    /// Lanterns light up again one by one while below the cap.
    func refillLamps(_ now: Date = Date()) {
        let cap = carnLampMax
        guard s.carn.lamps < cap else { s.carn.lampAt = nil; return }
        let step = (carnPassActive ? BloomCarnival.lampMinutesPass : BloomCarnival.lampMinutes) * 60
        guard let at = s.carn.lampAt else { s.carn.lampAt = now.addingTimeInterval(step); return }
        if now >= at {
            let n = 1 + Int(now.timeIntervalSince(at) / step)
            s.carn.lamps = min(cap, s.carn.lamps + n)
            s.carn.lampAt = s.carn.lamps < cap ? at.addingTimeInterval(Double(n) * step) : nil
        }
    }

    /// "12:34" until the next lantern, or nil when full.
    var lampLeft: String? {
        guard s.carn.lamps < carnLampMax, let at = s.carn.lampAt else { return nil }
        let sec = max(0, Int(at.timeIntervalSinceNow))
        return String(format: "%d:%02d", sec / 60, sec % 60)
    }

    func buyLamps() {
        guard spend(BloomCarnival.lampRefillGems, "carnival.lamps") else { panel = .shop; return }
        s.carn.lamps = max(s.carn.lamps, carnLampMax)
        s.carn.lampAt = nil
        Sfx.play(.buy)
        save()
    }

    func adLamps() {
        guard adLampsLeft > 0 else { Sfx.play(.error); return }
        RewardedAds.show { [weak self] ok in
            guard let self, ok else { return }
            let day = BloomMeta.dayKey()
            if self.s.carn.adDay != day { self.s.carn.adDay = day; self.s.carn.adCount = 0 }
            self.s.carn.adCount += 1
            self.s.carn.lamps += BloomCarnival.adLamps
            Analytics.shared.track("bloom_ad_lamps", ["level": self.level])
            Sfx.play(.coin)
            self.save()
        }
    }

    /// Takes a lantern for a game; false when there are none.
    func useLamp(_ game: String) -> Bool {
        refreshCarnival()
        guard s.carn.lamps > 0 else { Sfx.play(.error); return false }
        if s.carn.lamps == carnLampMax { s.carn.lampAt = nil }
        s.carn.lamps -= 1
        refillLamps()
        Analytics.shared.track("bloom_carnival_play", ["game": game, "lamps": s.carn.lamps, "level": level])
        return true
    }

    /// A booth game ended: tickets, a few coins, a little dew for a record.
    @discardableResult
    func finishMini(_ id: String, score: Int) -> MiniResult? {
        guard let g = BloomCarnival.game(id) else { return nil }
        refreshCarnival()
        let base = g.base + score * g.perPoint
        let bonus = carnPassActive ? Int(Double(base) * BloomCarnival.passBonus) : 0
        let t = base + bonus
        let before = s.carn.earned
        s.carn.tickets += t
        s.carn.earned += t
        s.carn.games += 1
        let old = s.carn.best[id] ?? 0
        let newBest = score > old && old > 0
        s.carn.best[id] = max(old, score)
        let coins = coinUnit / 4 + score * max(1, coinUnit / 40)
        let gems = newBest ? 2 : 0
        s.coins += coins
        s.gems += gems
        bump("carnival")
        bump("carnival." + id)
        if let step = BloomCarnival.steps.firstIndex(where: { before < $0 && s.carn.earned >= $0 }) {
            Analytics.shared.track("bloom_carnival_step", ["step": step + 1, "pass": carnPassActive])
        }
        Analytics.shared.track("bloom_carnival_score", ["game": id, "score": score, "tickets": t, "best": newBest])
        save()
        return MiniResult(game: id, title: g.title, score: score, best: max(old, score), newBest: newBest, tickets: t, bonus: bonus, coins: coins, gems: gems)
    }

    func claimCarnival(_ i: Int, premium: Bool) {
        refreshCarnival()
        guard i < BloomCarnival.steps.count, s.carn.earned >= BloomCarnival.steps[i] else { Sfx.play(.error); return }
        if premium {
            guard carnPassActive, !s.carn.prem.contains(i) else { Sfx.play(.error); return }
            s.carn.prem.append(i)
        } else {
            guard !s.carn.free.contains(i) else { Sfx.play(.error); return }
            s.carn.free.append(i)
        }
        give(carnReward(i, premium: premium))
        Analytics.shared.track("bloom_carnival_claim", ["step": i + 1, "premium": premium])
        Sfx.play(.chest)
        save()
    }

    func buyCarnival(_ item: BloomCarnival.ShopItem) {
        guard s.carn.tickets >= item.tickets else { Sfx.play(.error); return }
        s.carn.tickets -= item.tickets
        give(item.reward)
        Analytics.shared.track("bloom_carnival_shop", ["item": item.id])
        Sfx.play(.buy)
        save()
    }

    func give(_ r: CarnivalReward) {
        s.coins += r.coins * coinUnit
        s.gems += r.gems
        s.carn.lamps += r.lamps
        if r.golden { onGoldenRequested?(BloomBalance.shared.shop.adGoldenSeconds) }
        if let sk = r.skin {
            if s.skins.contains(sk) { s.gems += 150 } else {
                s.skins.append(sk)
                s.skin = sk
                showToast(BloomToast(title: tr("Новый облик!"), subtitle: tr(BloomEvents.skins.first { $0.id == sk }?.title ?? "")))
            }
        }
        if let p = r.pet {
            if s.pets.contains(p) { s.gems += 100 } else {
                s.pets.append(p)
                s.pet = p
                onPetChanged?()
                showToast(BloomToast(title: tr("Новый спутник!"), subtitle: tr(BloomOffers.pets.first { $0.id == p }?.title ?? "")))
            }
        }
        if let d = r.decor {
            s.carn.decor[d, default: 0] += 1
            showToast(BloomToast(title: tr(BloomCarnival.decor.first { $0.id == d }?.title ?? ""), subtitle: tr("Поставь её в «Украшениях», бесплатно")))
        }
    }

    func placeCarnivalDecor(_ d: DecorDef) {
        guard (s.carn.decor[d.id] ?? 0) > 0, !inCarnival else { Sfx.play(.error); return }
        guard let cell = placeDecorCell?() else {
            Sfx.play(.error); showToast(BloomToast(title: tr("Здесь тесно"), subtitle: tr("Отойди на свободное место"))); return
        }
        s.carn.decor[d.id, default: 0] -= 1
        let pd = PlacedDecor(kind: d.id, cell: cell)
        s.decor.append(pd)
        bump("decor")
        panel = nil
        onDecorPlaced?(pd)
        save()
    }

    func grantCarnivalPass() {
        refreshCarnival()
        s.carn.pass = true
        s.carn.lamps = max(s.carn.lamps, BloomCarnival.lampMaxPass)
        showToast(BloomToast(title: tr("Карнавальный пропуск"), subtitle: tr("Правый ряд открыт, билетиков на половину больше")))
    }
}
