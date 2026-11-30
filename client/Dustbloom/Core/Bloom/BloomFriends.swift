import CloudKit
import Foundation
import GameKit

/// Neighbours: other players' islands through iCloud's public database (Apple's, no server of ours).
/// Each player publishes a small snapshot of the island; others can look, like it and send a daily gift.
/// Names are Game Center nicknames only, so there is no free text to moderate.
/// Schema and indexes: client/cloudkit/schema.ckdb (import once with cktool).
struct Neighbor: Identifiable, Equatable {
    let id: String
    let name: String
    let level: Int
    let islands: Int
    let buildings: Int
    let huts: Int
    let springs: Int
    let skin: String?
    let decor: [String]
}

@MainActor
final class BloomFriends: ObservableObject {
    static let shared = BloomFriends()
    static let containerID = "iCloud.game.dustbloom.app"
    static let likesPerDay = 10
    static let giftsPerDay = 3

    @Published private(set) var neighbors: [Neighbor] = []
    @Published private(set) var loading = false
    @Published private(set) var failed = false
    @Published private(set) var needsICloud = false
    @Published private(set) var myLikes = 0

    private var db: CKDatabase { CKContainer(identifier: Self.containerID).publicCloudDatabase }
    private let ud = UserDefaults.standard

    /// This install's island id (one per device; a new spring keeps it).
    var myID: String {
        if let id = ud.string(forKey: "dustbloom.islandID") { return id }
        let id = "isl-" + UUID().uuidString.lowercased()
        ud.set(id, forKey: "dustbloom.islandID")
        return id
    }

    private var today: String { BloomChallenge.dayKey() }
    private func used(_ what: String) -> [String] {
        ud.string(forKey: "dustbloom.\(what).day") == today ? (ud.stringArray(forKey: "dustbloom.\(what)") ?? []) : []
    }
    private func markUsed(_ what: String, _ id: String) {
        var l = used(what)
        l.append(id)
        ud.set(today, forKey: "dustbloom.\(what).day")
        ud.set(l, forKey: "dustbloom.\(what)")
    }
    func liked(_ n: Neighbor) -> Bool { (ud.stringArray(forKey: "dustbloom.likedEver") ?? []).contains(n.id) }
    func gifted(_ n: Neighbor) -> Bool { used("gifts").contains(n.id) }
    var likesLeft: Int { Self.likesPerDay - used("likes").count }
    var giftsLeft: Int { Self.giftsPerDay - used("gifts").count }

    // MARK: - hide and report (App Review 1.2: nicknames come from other players)

    @Published private(set) var hidden: [String] = UserDefaults.standard.stringArray(forKey: "dustbloom.hidden") ?? []
    var visible: [Neighbor] { neighbors.filter { !hidden.contains($0.id) } }

    /// A hidden neighbour is not listed, and their likes and gifts are ignored.
    func hide(_ n: Neighbor, _ game: BloomGame) {
        guard !hidden.contains(n.id) else { return }
        hidden.append(n.id)
        ud.set(hidden, forKey: "dustbloom.hidden")
        Sfx.play(.select)
        game.showToast(BloomToast(title: tr("Сосед скрыт"), subtitle: n.name))
    }

    func unhideAll() {
        hidden = []
        ud.removeObject(forKey: "dustbloom.hidden")
    }

    /// Sends the island id and nickname to the developer and hides the neighbour at once.
    func report(_ n: Neighbor, _ game: BloomGame) {
        hide(n, game)
        Task {
            let ok = await FirebaseBridge.sendFeedback("REPORT \(n.id) \(n.name)", mood: "report", extra: [:])
            game.showToast(BloomToast(title: ok ? tr("Жалоба отправлена") : tr("Нет связи. Попробуй чуть позже"), subtitle: n.name))
        }
    }

    /// Record names are "like-<sender>-<target>" and "gift-<sender>-<target>-<day>".
    static func isFrom(_ senders: [String], record: String) -> Bool {
        senders.contains { record.hasPrefix("like-\($0)-") || record.hasPrefix("gift-\($0)-") }
    }

    // MARK: - publish my island

    func publish(_ game: BloomGame) {
        // at most once an hour, quietly; nothing happens without an iCloud account
        let last = ud.double(forKey: "dustbloom.published")
        guard Date().timeIntervalSince1970 - last > 3600 else { return }
        ud.set(Date().timeIntervalSince1970, forKey: "dustbloom.published")
        let r = CKRecord(recordType: "Island", recordID: CKRecord.ID(recordName: myID))
        let alias = GKLocalPlayer.local.isAuthenticated ? GKLocalPlayer.local.alias : ""
        r["name"] = alias
        r["level"] = game.bestLevel
        r["islands"] = game.owned.count
        r["buildings"] = game.s.buildings.count
        r["huts"] = game.hutCount
        r["springs"] = game.springs
        r["skin"] = game.s.skin ?? ""
        r["decor"] = Array(game.s.decor.map(\.kind).prefix(12))
        r["day"] = today
        let op = CKModifyRecordsOperation(recordsToSave: [r])
        op.savePolicy = .changedKeys
        op.qualityOfService = .utility
        db.add(op)
    }

    // MARK: - neighbours

    func load(_ game: BloomGame) {
        #if DEBUG
        // -bloomFakeNeighbors: a few sample islands for store screenshots (no iCloud on the simulator)
        if ProcessInfo.processInfo.arguments.contains("-bloomFakeNeighbors") {
            neighbors = [
                Neighbor(id: "f1", name: "Moss & Fern", level: 34, islands: 14, buildings: 11, huts: 9, springs: 2, skin: "sun", decor: ["fountain", "lamp", "bed", "statue", "flag"]),
                Neighbor(id: "f2", name: "Pixel Petal", level: 27, islands: 11, buildings: 9, huts: 6, springs: 1, skin: "sky", decor: ["bench", "lamp", "shroom", "bed"]),
                Neighbor(id: "f3", name: "Dewdrop", level: 19, islands: 8, buildings: 7, huts: 4, springs: 0, skin: "mint", decor: ["scarecrow", "flag", "bed"]),
            ]
            myLikes = 12
            loading = false; failed = false
            return
        }
        #endif
        guard !loading else { return }
        loading = true
        failed = false
        needsICloud = false
        let weekAgo = BloomChallenge.dayKey(Date().addingTimeInterval(-7 * 86_400))
        // CloudKit cannot compare strings with >=: take the freshest islands and drop the old ones here
        let q = CKQuery(recordType: "Island", predicate: NSPredicate(format: "level >= 1"))
        q.sortDescriptors = [NSSortDescriptor(key: "day", ascending: false)]
        let me = myID
        Task {
            do {
                let (res, _) = try await db.records(matching: q, resultsLimit: 60)
                let list = res.compactMap { id, r -> Neighbor? in
                    guard id.recordName != me, let rec = try? r.get(), (rec["day"] as? String ?? "") >= weekAgo else { return nil }
                    return Neighbor(id: id.recordName, name: (rec["name"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? tr("Садовник"),
                                    level: rec["level"] as? Int ?? 1, islands: rec["islands"] as? Int ?? 1,
                                    buildings: rec["buildings"] as? Int ?? 0, huts: rec["huts"] as? Int ?? 0,
                                    springs: rec["springs"] as? Int ?? 0, skin: (rec["skin"] as? String).flatMap { $0.isEmpty ? nil : $0 },
                                    decor: rec["decor"] as? [String] ?? [])
                }
                // a mix close to the player's own level, so the list feels like neighbours, not a top list
                let lv = game.level
                #if DEBUG
                fputs("[friends] loaded \(res.count) records, \(list.count) shown\n", stderr)
                #endif
                neighbors = Array(list.sorted { abs($0.level - lv) < abs($1.level - lv) }.prefix(20))
                loading = false
            } catch {
                #if DEBUG
                fputs("[friends] load failed: \(error as NSError)\n", stderr)
                #endif
                loading = false
                failed = true
                needsICloud = (error as? CKError)?.code == .notAuthenticated
            }
            checkInbox(game)
        }
    }

    func like(_ n: Neighbor, _ game: BloomGame) {
        guard !liked(n), likesLeft > 0 else { Sfx.play(.error); return }
        let r = CKRecord(recordType: "Like", recordID: CKRecord.ID(recordName: "like-\(myID)-\(n.id)"))
        r["target"] = n.id
        r["day"] = today
        db.save(r) { _, _ in }
        markUsed("likes", n.id)
        var ever = ud.stringArray(forKey: "dustbloom.likedEver") ?? []
        ever.append(n.id)
        ud.set(ever, forKey: "dustbloom.likedEver")
        Sfx.play(.select)
        game.bump("like")
        objectWillChange.send()
    }

    /// Sending is free (three a day); the neighbour gets a fixed coin gift.
    func gift(_ n: Neighbor, _ game: BloomGame) {
        guard !gifted(n), giftsLeft > 0 else { Sfx.play(.error); return }
        let r = CKRecord(recordType: "Gift", recordID: CKRecord.ID(recordName: "gift-\(myID)-\(n.id)-\(today)"))
        r["target"] = n.id
        r["from"] = GKLocalPlayer.local.isAuthenticated ? GKLocalPlayer.local.alias : ""
        r["day"] = today
        db.save(r) { _, _ in }
        markUsed("gifts", n.id)
        Sfx.play(.chest)
        game.bump("gift.sent")
        game.showToast(BloomToast(title: tr("Подарок отправлен"), subtitle: n.name))
        objectWillChange.send()
    }

    /// Likes and gifts that came to my island. Gifts pay once each; new likes give a little dew.
    /// The first CloudKit container is built off the main thread: this runs on its own during play.
    private nonisolated static func openDB() async -> CKDatabase {
        let id = containerID
        return await Task.detached(priority: .utility) { CKContainer(identifier: id).publicCloudDatabase }.value
    }

    func checkInbox(_ game: BloomGame) {
        let me = myID
        Task {
            let db = await Self.openDB()
            if let out = try? await db.records(matching: CKQuery(recordType: "Like", predicate: NSPredicate(format: "target == %@", me)), resultsLimit: 200) {
                let n = out.matchResults.filter { !Self.isFrom(hidden, record: $0.0.recordName) }.count
                myLikes = n
                let seen = ud.integer(forKey: "dustbloom.likesSeen")
                if n > seen {
                    let dew = min(5, n - seen)
                    game.s.gems += dew
                    ud.set(n, forKey: "dustbloom.likesSeen")
                    game.showToast(BloomToast(title: tr("Твой остров лайкнули: %@", n - seen), subtitle: tr("+%@ росинок", dew)))
                    game.save()
                }
            }
            let weekAgo = BloomChallenge.dayKey(Date().addingTimeInterval(-7 * 86_400))
            let gq = CKQuery(recordType: "Gift", predicate: NSPredicate(format: "target == %@", me))
            gq.sortDescriptors = [NSSortDescriptor(key: "day", ascending: false)]
            if let out = try? await db.records(matching: gq, resultsLimit: 100) {
                let res = out.matchResults.filter { id, r in
                    !Self.isFrom(hidden, record: id.recordName) && ((try? r.get())?["day"] as? String ?? "") >= weekAgo
                }
                var claimed = Set(ud.stringArray(forKey: "dustbloom.giftsClaimed") ?? [])
                let fresh = res.filter { !claimed.contains($0.0.recordName) }
                if !fresh.isEmpty {
                    let coins = game.coinUnit / 2 * fresh.count
                    game.s.coins += coins
                    for (id, _) in fresh { claimed.insert(id.recordName) }
                    ud.set(Array(claimed), forKey: "dustbloom.giftsClaimed")
                    Sfx.play(.chest)
                    game.showToast(BloomToast(title: tr("Подарки от соседей: %@", fresh.count), subtitle: tr("+%@ монет", coins)))
                    game.save()
                }
            }
        }
    }
}
