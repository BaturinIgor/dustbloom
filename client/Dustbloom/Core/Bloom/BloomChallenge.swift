import Foundation
import GameKit
import UIKit

/// Daily challenge and weekly league. No server: the arena is generated from the UTC date, so every
/// player gets the same one; scores go to Game Center recurring leaderboards, which reset by themselves.
struct ChallengeLive: Equatable {
    var endsAt: Date
    var score: Int
}

struct ChallengeResult: Equatable {
    let score: Int
    let best: Int
    let newBest: Bool
    let coins: Int
    let gems: Int
}

/// Deterministic generator (SplitMix64): the same seed gives the same arena on every device.
struct SeededRNG: RandomNumberGenerator {
    private var x: UInt64
    init(_ seed: UInt64) { x = seed }
    mutating func next() -> UInt64 {
        x &+= 0x9E37_79B9_7F4A_7C15
        var z = x
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

enum BloomChallenge {
    static let seconds = 120.0
    static let unlockLevel = 5
    static let tryGems = 10
    /// Fixed for everyone, so the board measures skill, not upgrades.
    static let damage = 3
    /// Points per thing broken. Harder things pay more per hit.
    static let points: [GatherKind: Int] = [.tree: 10, .pine: 12, .rock: 10, .bush_berry: 4, .bush_cotton: 4,
                                            .rock_iron: 26, .rock_gold: 42, .crystal: 75]
    static let kinds: [GatherKind] = [.tree, .tree, .pine, .rock, .rock, .bush_berry, .bush_cotton, .rock_iron, .rock_iron, .rock_gold, .crystal]
    static let leagues = ["Бронзовая лига", "Серебряная лига", "Золотая лига", "Алмазная лига"]
    static let leagueIcons = ["bloom_league_0", "bloom_league_1", "bloom_league_2", "bloom_league_3"]
    /// Without Game Center the league comes from your own weekly points.
    static let leaguePoints = [0, 2000, 5000, 8000]
    static let leagueGems = [10, 20, 35, 60]

    static var utc: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        return c
    }
    static func dayKey(_ d: Date = Date()) -> String {
        let c = utc.dateComponents([.year, .month, .day], from: d)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }
    /// Weeks start on Monday 00:00 UTC, like the Game Center weekly board.
    static func weekKey(_ d: Date = Date()) -> String {
        var c = utc
        c.firstWeekday = 2
        c.minimumDaysInFirstWeek = 4
        let w = c.dateComponents([.yearForWeekOfYear, .weekOfYear], from: d)
        return String(format: "%04d-W%02d", w.yearForWeekOfYear ?? 0, w.weekOfYear ?? 0)
    }
    static func seed(_ day: String) -> UInt64 {
        day.unicodeScalars.reduce(UInt64(1_469_598_103_934_665_603)) { ($0 ^ UInt64($1.value)) &* 1_099_511_628_211 }
    }
    static func leagueFor(points: Int) -> Int { leaguePoints.lastIndex { points >= $0 } ?? 0 }
    /// Game Center rank -> league: top 5% diamond, top 20% gold, top half silver.
    static func leagueFor(rank: Int, of total: Int) -> Int {
        guard rank > 0, total > 0 else { return 0 }
        let p = Double(rank) / Double(total)
        return p <= 0.05 ? 3 : p <= 0.2 ? 2 : p <= 0.5 ? 1 : 0
    }
}

extension BloomGame {
    var challengeUnlocked: Bool { s.level >= BloomChallenge.unlockLevel }

    private func rollChallengeDay() {
        let d = BloomChallenge.dayKey()
        if s.chDay != d { s.chDay = d; s.chTries = 0; s.chBest = 0; s.chAd = false }
        let w = BloomChallenge.weekKey()
        if s.weekKey != w {
            // a new week: last week's league is settled from Game Center (or the points) on the next sync
            if let old = s.weekKey, s.weekPoints > 0 { s.lastWeek = old; s.lastWeekPoints = s.weekPoints }
            s.weekKey = w; s.weekPoints = 0; s.weekDays = [:]; s.leagueRank = nil
        }
    }

    var challengeTries: Int { BloomChallenge.dayKey() == s.chDay ? s.chTries : 0 }
    var challengeBest: Int { BloomChallenge.dayKey() == s.chDay ? s.chBest : 0 }
    var challengeFree: Bool { challengeTries == 0 }
    var challengeAdReady: Bool { !(BloomChallenge.dayKey() == s.chDay && s.chAd) && RewardedAds.isAvailable }
    var weekPoints: Int { BloomChallenge.weekKey() == s.weekKey ? s.weekPoints : 0 }
    /// Current league: Game Center rank when known, else own points.
    var league: Int { max(s.leagueRank ?? 0, BloomChallenge.leagueFor(points: weekPoints)) }
    var challengeSeed: UInt64 { BloomChallenge.seed(BloomChallenge.dayKey()) }

    enum ChallengePay { case free, gems, ad }

    func startChallenge(_ pay: ChallengePay) {
        guard challengeUnlocked, challenge == nil, !inDungeon else { Sfx.play(.error); return }
        rollChallengeDay()
        switch pay {
        case .free:
            guard challengeFree else { Sfx.play(.error); return }
        case .gems:
            guard s.gems >= BloomChallenge.tryGems else { Sfx.play(.error); panel = .shop; return }
            _ = spend(BloomChallenge.tryGems, "challenge")
        case .ad:
            RewardedAds.show { [weak self] ok in
                guard let self, ok else { return }
                self.s.chAd = true
                Analytics.shared.track("bloom_ad_challenge", ["level": self.level])
                self.beginChallenge()
            }
            return
        }
        beginChallenge()
    }

    private func beginChallenge() {
        s.chTries += 1
        panel = nil
        challenge = ChallengeLive(endsAt: Date().addingTimeInterval(BloomChallenge.seconds), score: 0)
        Analytics.shared.track("bloom_challenge_start", ["try": s.chTries, "level": level])
        save()
        onStartChallenge?()
    }

    func addChallengePoints(_ n: Int) {
        guard var c = challenge else { return }
        c.score += n
        challenge = c
    }

    /// Called by the scene when the time is up. Rewards: coins for every run, dew for a new daily best.
    func finishChallenge() {
        guard let c = challenge else { return }
        challenge = nil
        rollChallengeDay()
        let newBest = c.score > s.chBest
        let coins = coinUnit * c.score / 400
        var gems = s.chTries == 1 ? 3 : 0
        if newBest {
            // the week counts each day's best once
            s.weekPoints += c.score - s.chBest
            s.weekDays[s.chDay ?? "", default: 0] = c.score
            s.chBest = c.score
            if c.score > s.chBestEver { s.chBestEver = c.score; gems += 2 }
        }
        s.coins += coins
        s.gems += gems
        bump("challenge")
        challengeResult = ChallengeResult(score: c.score, best: s.chBest, newBest: newBest, coins: coins, gems: gems)
        Analytics.shared.track("bloom_challenge", ["score": c.score, "best": s.chBest, "try": s.chTries, "level": level])
        BloomGameCenter.shared.submitChallenge(daily: s.chBest, weekly: s.weekPoints)
        save()
        BloomGameCenter.shared.refreshLeague(self)
    }

    /// Last week's league reward, once. `tier` comes from Game Center or from the points.
    func settleLastWeek(tier: Int) {
        guard let w = s.lastWeek, s.leagueClaimed != w else { return }
        s.leagueClaimed = w
        let t = max(0, min(3, tier))
        let gems = BloomChallenge.leagueGems[t]
        let coins = coinUnit * (t + 1) * 2
        s.gems += gems
        s.coins += coins
        Sfx.play(.victory)
        showToast(BloomToast(title: tr("Итоги недели: %@", tr(BloomChallenge.leagues[t])), subtitle: tr("+%@ монет, +%@ росинок", coins, gems)))
        Analytics.shared.track("bloom_league", ["tier": t, "points": s.lastWeekPoints])
        save()
    }

    /// Without Game Center, last week settles by its own points.
    func settleOffline() {
        rollChallengeDay()
        if s.lastWeek != nil, s.leagueClaimed != s.lastWeek, !BloomGameCenter.shared.signedIn {
            settleLastWeek(tier: BloomChallenge.leagueFor(points: s.lastWeekPoints))
        }
    }
}

extension BloomGameCenter {
    func submitChallenge(daily: Int, weekly: Int) {
        guard signedIn else { return }
        if daily > 0 { GKLeaderboard.submitScore(daily, context: 0, player: GKLocalPlayer.local, leaderboardIDs: ["bloom.lb.daily"]) { _ in } }
        if weekly > 0 { GKLeaderboard.submitScore(weekly, context: 0, player: GKLocalPlayer.local, leaderboardIDs: ["bloom.lb.weekly"]) { _ in } }
    }

    /// Reads this week's rank (league now) and last week's (reward). Quiet if anything fails.
    func refreshLeague(_ game: BloomGame) {
        guard signedIn else { game.settleOffline(); return }
        Task { @MainActor in
            guard let lb = try? await GKLeaderboard.loadLeaderboards(IDs: ["bloom.lb.weekly"]).first else { return }
            if let r = try? await lb.loadEntries(for: .global, timeScope: .allTime, range: NSRange(location: 1, length: 1)),
               let me = r.0 {
                game.s.leagueRank = BloomChallenge.leagueFor(rank: me.rank, of: r.2)
                game.challengeRank = me.rank
            }
            if game.s.lastWeek != nil, game.s.leagueClaimed != game.s.lastWeek {
                var tier = BloomChallenge.leagueFor(points: game.s.lastWeekPoints)
                if let prev = try? await lb.loadPreviousOccurrence(),
                   let r = try? await prev.loadEntries(for: .global, timeScope: .allTime, range: NSRange(location: 1, length: 1)),
                   let me = r.0 {
                    tier = max(tier, BloomChallenge.leagueFor(rank: me.rank, of: r.2))
                }
                game.settleLastWeek(tier: tier)
            }
        }
    }

    func openChallengeBoard() {
        guard signedIn else { onSignedOut?(); return }
        let vc = GKGameCenterViewController(leaderboardID: "bloom.lb.daily", playerScope: .global, timeScope: .allTime)
        vc.gameCenterDelegate = ChallengeBoardDismisser.shared
        UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow?.rootViewController }
            .first?.present(vc, animated: true)
    }
}

private final class ChallengeBoardDismisser: NSObject, GKGameCenterControllerDelegate {
    static let shared = ChallengeBoardDismisser()
    func gameCenterViewControllerDidFinish(_ vc: GKGameCenterViewController) { vc.dismiss(animated: true) }
}
