import Foundation
import UserNotifications

/// Small rewards that make progress felt: a level-up gift card, a daily visit streak,
/// mastery of each kind of gathering, and a note when a garden hut is full.
struct Mastery: Identifiable {
    let id: String          // life counter key: gather.tree, gather.rock, ...
    let title: String
    let icon: String
}

enum BloomDopamine {
    static let masteries = [
        Mastery(id: "gather.tree", title: "Лесоруб", icon: "bloom_tree"),
        Mastery(id: "gather.rock", title: "Каменщик", icon: "bloom_rock"),
        Mastery(id: "gather.bush", title: "Собиратель", icon: "bloom_bush_berry"),
        Mastery(id: "gather.pond", title: "Рыбак", icon: "bloom_pond"),
    ]
    /// Lifetime count needed for each mastery level (level = how many are reached).
    static let masterySteps = [30, 100, 250, 600, 1500, 4000, 10000]
    /// Extra-item chance per mastery level.
    static let masteryBonus = 0.04
    static let streakGifts: [Int: Int] = [3: 5, 7: 10, 14: 20, 30: 40, 60: 60, 100: 100]

    static func masteryKey(_ k: GatherKind) -> String {
        switch k {
        case .tree, .pine, .palm, .snowpine, .skytree: return "gather.tree"
        case .rock, .rock_iron, .rock_gold, .crystal, .dune, .obsidian, .starstone, .iceberg, .coral, .ruin: return "gather.rock"
        case .bush_berry, .bush_cotton, .mushroom, .hive, .clam, .vine, .cloudpuff: return "gather.bush"
        case .pond: return "gather.pond"
        }
    }
}

extension BloomGame {
    // MARK: - level-up gift

    func levelGiftReward(_ l: Int) -> (coins: Int, gems: Int) { (coinUnit * (2 + l / 5), l % 5 == 0 ? 5 : 1) }

    func claimLevelGift() {
        guard let l = levelGift else { return }
        let r = levelGiftReward(l)
        s.coins += r.coins
        s.gems += r.gems
        levelGift = nil
        Sfx.play(.coin)
        onLevelGift?()
        save()
    }

    // MARK: - streak of days played

    var streak: Int { s.streak }

    /// Call when the game comes to the front. A missed day starts the count again.
    func updateStreak() {
        let today = BloomMeta.dayKey()
        guard s.streakDay != today else { return }
        let yesterday = BloomMeta.dayKey(Date().addingTimeInterval(-86_400))
        s.streak = s.streakDay == yesterday ? s.streak + 1 : 1
        s.streakDay = today
        if let g = BloomDopamine.streakGifts[s.streak] {
            s.gems += g
            showToast(BloomToast(title: tr("%@ дней подряд!", s.streak), subtitle: tr("+%@ росинок за верность", g)))
            Sfx.play(.victory)
        }
        s.bestStreak = max(s.bestStreak, s.streak)
        save()
    }

    // MARK: - mastery

    func masteryLevel(_ id: String) -> Int { BloomDopamine.masterySteps.filter { life(id) >= $0 }.count }
    func masteryProgress(_ id: String) -> (have: Int, need: Int?) {
        let l = masteryLevel(id)
        return (life(id), l < BloomDopamine.masterySteps.count ? BloomDopamine.masterySteps[l] : nil)
    }
    func masteryChance(_ k: GatherKind) -> Double { Double(masteryLevel(BloomDopamine.masteryKey(k))) * BloomDopamine.masteryBonus }

    /// After a gather: tells the player when a mastery level was just reached.
    func checkMastery(_ k: GatherKind) {
        let id = BloomDopamine.masteryKey(k)
        guard BloomDopamine.masterySteps.contains(life(id)), let m = BloomDopamine.masteries.first(where: { $0.id == id }) else { return }
        let l = masteryLevel(id)
        showToast(BloomToast(title: tr("%@: мастерство %@", tr(m.title), l), subtitle: tr("+%@% к добыче", Int(Double(l) * BloomDopamine.masteryBonus * 100))))
        Sfx.play(.levelUp)
        onMastery?()
        Analytics.shared.track("bloom_mastery", ["id": id, "level": l])
    }

    // MARK: - local notifications (asked for in our own card first, only after the first hut)

    var notifyAsked: Bool { UserDefaults.standard.bool(forKey: "dustbloom.notifyAsked") }

    func answerNotify(_ yes: Bool) {
        UserDefaults.standard.set(true, forKey: "dustbloom.notifyAsked")
        askNotify = false
        Analytics.shared.track("bloom_notify_ask", ["yes": yes])
        guard yes else { return }
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge]) { _, _ in }
    }

    /// When the app goes to the background: one note for the first hut to fill up, one for the daily challenge.
    func scheduleNotes() {
        let c = UNUserNotificationCenter.current()
        c.removeAllPendingNotificationRequests()
        guard notifyAsked else { return }
        let fills = s.huts.compactMap { k, h -> (Int, Double)? in
            guard let i = Int(k) else { return nil }
            return (i, hutCapSeconds(h.level) - Date().timeIntervalSince(h.since))
        }.filter { $0.1 > 60 }
        if let first = fills.min(by: { $0.1 < $1.1 }) {
            let n = UNMutableNotificationContent()
            n.title = tr("Домик полон")
            n.body = tr("Помощник на острове «%@» всё собрал. Загляни забрать!", tr(island(first.0).name))
            n.sound = .default
            c.add(UNNotificationRequest(identifier: "hut", content: n, trigger: UNTimeIntervalNotificationTrigger(timeInterval: first.1, repeats: false)))
        }
        if challengeUnlocked {
            var at = DateComponents()
            at.hour = 19
            let n = UNMutableNotificationContent()
            n.title = tr("Испытание дня")
            n.body = tr("Новая арена ждёт. Попробуй побить свой рекорд!")
            n.sound = .default
            c.add(UNNotificationRequest(identifier: "challenge", content: n, trigger: UNCalendarNotificationTrigger(dateMatching: at, repeats: false)))
        }
    }
}
