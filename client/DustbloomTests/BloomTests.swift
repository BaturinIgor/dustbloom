import XCTest
@testable import Dustbloom

@MainActor
final class BloomTests: XCTestCase {
    // tests run inside the app host: start every BloomGame from a clean save,
    // not from whatever the last simulator session left behind
    override func setUp() {
        super.setUp()
        UserDefaults.standard.removeObject(forKey: "bloom.save.v2")
    }

    func testPassEndStacksRenewals() {
        let day: TimeInterval = 86400
        let t = Date(timeIntervalSince1970: 1_000_000)
        XCTAssertNil(BloomStore.passEnd([]))
        XCTAssertEqual(BloomStore.passEnd([t]), t.addingTimeInterval(28 * day))
        // renewed early, given out of order: the days add up
        XCTAssertEqual(BloomStore.passEnd([t.addingTimeInterval(10 * day), t]), t.addingTimeInterval(56 * day))
        // a gap: the second pass starts when it was bought
        XCTAssertEqual(BloomStore.passEnd([t, t.addingTimeInterval(100 * day)]), t.addingTimeInterval(128 * day))
    }

    func testHiddenNeighbourRecords() {
        XCTAssertTrue(BloomFriends.isFrom(["isl-a"], record: "like-isl-a-isl-b"))
        XCTAssertTrue(BloomFriends.isFrom(["isl-a"], record: "gift-isl-a-isl-b-2026-11-29"))
        XCTAssertFalse(BloomFriends.isFrom(["isl-b"], record: "like-isl-a-isl-b"))
        XCTAssertFalse(BloomFriends.isFrom([], record: "like-isl-a-isl-b"))
    }

    func testWorldLoadsAndStartIslandIsFree() {
        let w = BloomWorld.load()
        XCTAssertEqual(w.islands.count, 16)
        XCTAssertEqual(w.islands[0].price, 0)
        XCTAssertTrue(w.islands.dropFirst().allSatisfy { $0.price > 0 })
        for b in w.bridges {
            XCTAssertNotEqual(b.a, b.b)
        }
    }

    func testComboGrowsAndBreaks() {
        let g = BloomGame()
        var t: TimeInterval = 100
        for _ in 0..<(BloomContent.hitsPerStep * 2) { _ = g.registerHit(now: t); t += 0.3 }
        XCTAssertEqual(g.comboStep, 3)
        _ = g.registerHit(now: t + 5)
        XCTAssertEqual(g.combo, 1)
        XCTAssertEqual(g.comboStep, 1)
    }

    func testComboAddsDrops() {
        let g = BloomGame()
        let base = g.roll(.rock, mult: 1).first!.1
        let boosted = g.roll(.rock, mult: 5).first!.1
        let minDrop = GatherKind.rock.drops[0].min
        XCTAssertGreaterThanOrEqual(base, minDrop)
        XCTAssertGreaterThanOrEqual(boosted, minDrop + 4 / BloomBalance.shared.comboBonusDiv)
    }

    func testBalanceFileLoads() {
        let b = BloomBalance.shared
        XCTAssertEqual(b.islandPrices.count, 16)
        XCTAssertEqual(b.islandLevels.count, 16)
        XCTAssertEqual(b.islandCosts.count, 16)
        XCTAssertEqual(b.islandLevels, b.islandLevels.sorted(), "island levels never go down")
        XCTAssertEqual(b.goals.count, 95)
        XCTAssertEqual(BloomContent.picks.count, 7)
        XCTAssertTrue(GatherKind.allCases.allSatisfy { b.gather[$0] != nil })
        XCTAssertFalse(BuildKind.furnace.recipes.isEmpty)
        XCTAssertEqual(BuildKind.loom.recipes.map(\.id), ["cloth", "cloud_silk"])
    }

    func testMarketNeverEatsItemsForNothing() {
        let g = BloomGame()
        g.add(.wood, 1)
        let coins = g.coins
        g.sell(.wood, all: true)
        if g.coins == coins { XCTAssertEqual(g.count(.wood), 1) }
    }

    func testFurnaceCraftsOverTime() {
        let g = BloomGame()
        g.add(.stone, 6)
        let r = BuildKind.furnace.recipes[0]
        let before = g.count(.brick)
        g.craft(.furnace, r, times: 2)
        XCTAssertEqual(g.count(.stone), 0)
        g.tick(dt: r.seconds + 0.01)
        XCTAssertEqual(g.count(.brick), before + 1)
        g.tick(dt: r.seconds + 0.01)
        XCTAssertEqual(g.count(.brick), before + 2)
    }

    func testLevelUp() {
        let g = BloomGame()
        let l = g.level
        g.gainXP(BloomContent.xpToNext(l))
        XCTAssertEqual(g.level, l + 1)
    }

    func testCarnivalLampsTicketsAndTrack() {
        let g = BloomGame()
        g.refreshCarnival()
        XCTAssertEqual(g.s.carn.lamps, BloomCarnival.lampMax)
        XCTAssertTrue(g.useLamp("tir"))
        XCTAssertEqual(g.s.carn.lamps, BloomCarnival.lampMax - 1)
        // a lantern comes back after its time
        g.refillLamps(Date().addingTimeInterval(BloomCarnival.lampMinutes * 60 + 5))
        XCTAssertEqual(g.s.carn.lamps, BloomCarnival.lampMax)
        let r = g.finishMini("tir", score: 10)
        XCTAssertEqual(r?.tickets, BloomCarnival.game("tir")!.base + 10 * BloomCarnival.game("tir")!.perPoint)
        XCTAssertEqual(g.carnEarned, r?.tickets)
        XCTAssertEqual(BloomCarnival.steps.count, BloomCarnival.free.count)
        XCTAssertEqual(BloomCarnival.steps.count, BloomCarnival.premium.count)
        XCTAssertEqual(BloomCarnival.steps, BloomCarnival.steps.sorted())
        // the pass adds half again
        g.grantCarnivalPass()
        let r2 = g.finishMini("tir", score: 10)
        XCTAssertEqual(r2?.bonus, r!.tickets / 2)
        // the first step can be claimed once, not twice
        g.s.carn.earned = BloomCarnival.steps[0]
        let gems = g.s.gems
        g.claimCarnival(0, premium: true)
        XCTAssertEqual(g.s.gems, gems + BloomCarnival.premium[0].gems)
        g.claimCarnival(0, premium: true)
        XCTAssertEqual(g.s.gems, gems + BloomCarnival.premium[0].gems)
    }
}
