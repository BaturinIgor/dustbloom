import Foundation

/// What the late islands do differently, on paper (the scene runs them):
/// 12 tundra: ice patches you slide on, ice blocks broken only by a dash;
/// 13 reef: bubbling spots off the shore, a short tap-dive for pearls;
/// 14 ruins: spike traps that rise in turn, a hidden cache found by "warmer, colder" rings;
/// 15 cloud garden: an updraft that throws you to a floating cloud with a sky chest.
enum BloomIsles {
    static let tundra = 12, reef = 13, ruins = 14, clouds = 15
    static let diveSeconds = 12.0
    static let diveCooldown = 150.0
    static let blockEvery = 120.0
    static let cacheEvery = 100.0
    static let skyChestEvery = 240.0
}

extension BloomGame {
    /// An ice block shattered by a dash. nil item = coins.
    func iceBlockLoot() -> [(BItem?, Int)] {
        bump("isle.ice")
        var out: [(BItem?, Int)] = [(.ice, Int.random(in: 4...7)), (nil, coinUnit / 3 + level * 2)]
        if Double.random(in: 0..<1) < 0.3 { out.append((.pearl, 1)) }
        if Double.random(in: 0..<1) < 0.12 { s.gems += 1; showToast(BloomToast(title: tr("Ледяная находка"), subtitle: tr("+%@ росинок", 1))) }
        return out
    }

    /// A hidden cache in the ruins.
    func cacheLoot() -> [(BItem?, Int)] {
        bump("isle.cache")
        let gems = Int.random(in: 1...3)
        s.gems += gems
        showToast(BloomToast(title: tr("Тайник найден!"), subtitle: tr("+%@ росинок", gems)))
        Analytics.shared.track("bloom_isle", ["what": "cache", "level": level])
        return [(.old_coin, Int.random(in: 4...8)), (.gold_ore, Int.random(in: 2...4)), (nil, coinUnit / 2 + level * 3)]
    }

    /// The sky chest on the floating cloud.
    func skyChestLoot() -> [(BItem?, Int)] {
        bump("isle.sky")
        s.gems += 2
        showToast(BloomToast(title: tr("Небесный сундук"), subtitle: tr("+%@ росинок", 2)))
        Analytics.shared.track("bloom_isle", ["what": "sky", "level": level])
        var out: [(BItem?, Int)] = [(.fluff, Int.random(in: 5...8)), (.stardust, 2), (nil, coinUnit / 2 + level * 3)]
        if Double.random(in: 0..<1) < 0.35 { out.append((.cloud_silk, 1)) }
        return out
    }

    /// A dive ended: pearls and corals go straight to the backpack.
    func finishDive(score: Int, pearls: Int, corals: Int) -> MiniResult {
        bump("isle.dive")
        add(.pearl, pearls)
        add(.coral, corals)
        let coins = coinUnit / 4 + score * max(1, coinUnit / 40)
        s.coins += coins
        let old = s.carn.best["dive"] ?? 0
        let newBest = score > old && old > 0
        s.carn.best["dive"] = max(old, score)
        let gems = newBest ? 2 : 0
        s.gems += gems
        Analytics.shared.track("bloom_isle", ["what": "dive", "score": score, "pearls": pearls, "level": level])
        save()
        return MiniResult(game: "dive", title: "Ныряние", score: score, best: max(old, score), newBest: newBest,
                          tickets: 0, bonus: 0, coins: coins, gems: gems)
    }
}
