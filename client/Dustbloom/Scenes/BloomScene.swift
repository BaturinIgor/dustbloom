import SpriteKit
import UIKit

/// The Bloom island world: walk with a floating stick, auto-mine the nearest
/// thing, drops fly to the hero, buy dusty islands and watch them bloom.
/// World units are art pixels (y up); the camera zooms 3x so 1 art px = 3 pt.
final class BloomScene: SKScene {
    var game: BloomGame! { didSet { if oldValue == nil, view != nil { setUp() } } }

    private let zoom: CGFloat = 3
    private let T: CGFloat = 16
    private let world = SKNode()
    private let cam = SKCameraNode()
    private var built = false

    // textures
    private var texCache: [String: SKTexture] = [:]
    /// All bloom_* sprites come from one atlas texture, so SpriteKit can draw many of them in one batch.
    /// SKTexture(imageNamed:) loads asset-catalog images one by one, even inside a .spriteatlas.
    private static let atlas = SKTextureAtlas(named: "Bloom")
    private static let atlasNames = Set(atlas.textureNames)
    private func tex(_ n: String) -> SKTexture {
        if let t = texCache[n] { return t }
        let t = Self.atlasNames.contains(n) ? Self.atlas.textureNamed(n) : SKTexture(imageNamed: n)
        #if DEBUG
        if texCache.isEmpty, logFPS { print("[tex] atlas Bloom has \(Self.atlasNames.count) textures") }
        #endif
        t.filteringMode = .nearest
        texCache[n] = t
        #if DEBUG
        if logFPS && now > 1 { print("[tex] late \(n)") }
        #endif
        return t
    }

    // land
    private var islandNodes: [Int: SKSpriteNode] = [:]
    private var bridgeNodes: [Int: SKSpriteNode] = [:]
    private var signs: [Int: SKNode] = [:]          // bridge index -> sign
    private var land = Set<Cell>()
    private var cellIsland: [Cell: Int] = [:]
    private var bridgeCells = Set<Cell>()
    private var nearBridge = Set<Cell>()            // keep free so paths stay open

    // things
    private final class Res {
        let kind: GatherKind
        let cell: Cell
        let island: Int
        var hp: Int
        let node: SKSpriteNode
        let shadow: SKSpriteNode
        var bar: SKSpriteNode?
        var golden = false
        init(kind: GatherKind, cell: Cell, island: Int, node: SKSpriteNode, shadow: SKSpriteNode) {
            self.kind = kind; self.cell = cell; self.island = island; self.hp = kind.hp; self.node = node; self.shadow = shadow
        }
    }
    private var res: [Cell: Res] = [:]
    private var buildingNodes: [Cell: (PlacedBuilding, SKSpriteNode)] = [:]
    private var flowers: [Cell: SKSpriteNode] = [:]

    private final class DropNode {
        let node: SKSpriteNode
        let item: BItem?
        let amount: Int
        var readyAt: TimeInterval
        var speed: CGFloat = 0
        init(node: SKSpriteNode, item: BItem?, amount: Int, readyAt: TimeInterval) {
            self.node = node; self.item = item; self.amount = amount; self.readyAt = readyAt
        }
    }
    private var drops: [DropNode] = []

    // hero
    private let hero = SKNode()
    private let heroSprite = SKSpriteNode()
    private let pickNode = SKSpriteNode()
    private let heroShadow = SKSpriteNode()
    private var heroPos = CGPoint.zero
    private var facing: CGFloat = 1
    private var animClock: TimeInterval = 0
    private var dustClock: TimeInterval = 0
    private var hitTimer: TimeInterval = 0
    private var chestFreeAt: TimeInterval = 0
    private var swinging = false
    private var comboLabel: SKNode?

    // input
    private var stickTouch: UITouch?
    private var stickOrigin = CGPoint.zero
    private var stickStart: TimeInterval = 0
    private var stickMoved: CGFloat = 0
    private var stickVec = CGVector.zero
    private let stickBase = SKSpriteNode()
    private let stickKnob = SKSpriteNode()
    private let stickR: CGFloat = 56

    // timers
    private var last: TimeInterval = 0
    private var now: TimeInterval = 0
    private var spawnTimer: TimeInterval = 0
    private var flowerTimer: TimeInterval = 0
    private var nearbyTimer: TimeInterval = 0
    private var saveTimer: TimeInterval = 0
    private var hitHaptic: TimeInterval = 0
    private let light = UIImpactFeedbackGenerator(style: .light)
    private let medium = UIImpactFeedbackGenerator(style: .medium)
    private let heavy = UIImpactFeedbackGenerator(style: .heavy)
    private let demo = ProcessInfo.processInfo.arguments.contains("-bloomDemo")
    private let logFPS = ProcessInfo.processInfo.arguments.contains("-showFPS")
    private var fpsFrames = 0
    private var fpsClock: TimeInterval = 0
    private var fpsWorst: TimeInterval = 0
    private var fpsLong = 0
    private var fpsOver17 = 0
    private var freeze: TimeInterval = 0       // hit-stop: a few frames of stillness that sell a heavy blow
    private var facingUp = false
    private var vel = CGVector.zero            // hero velocity, eased so starts and stops feel soft

    private func buzz(_ g: UIImpactFeedbackGenerator, _ i: CGFloat = 1) { if Haptics.enabled { g.impactOccurred(intensity: i) } }

    // MARK: - setup

    override func didMove(to view: SKView) {
        backgroundColor = UIColor(red: 0x4f / 255, green: 0xc4 / 255, blue: 0xec / 255, alpha: 1)
        scaleMode = .resizeFill
        anchorPoint = CGPoint(x: 0.5, y: 0.5)
        view.ignoresSiblingOrder = true
        view.isMultipleTouchEnabled = false
        if game != nil { setUp() }
        NotificationCenter.default.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { Music.resume() }
        }
    }

    private func setUp() {
        guard !built else { return }
        built = true
        let burst = ["bloom_fx_puff", "bloom_fx_leaf", "bloom_fx_chip", "bloom_fx_spark", "bloom_fx_petal", "bloom_item_coin"]
            + BItem.allCases.map(\.sprite) + GatherKind.allCases.flatMap { $0.isTree ? [$0.stump] : [] }
        // everything a gather/break/pickup can show for the first time: a texture is sent to
        // the GPU on its first draw, which stalled the frame where a crack, stump or puff appeared
        let foeTex = ["slime", "beetle", "toad", "bat"].flatMap { ["bloom_foe_\($0)_0", "bloom_foe_\($0)_1"] }
        let fx = ["ash", "bee", "chip", "ember", "firefly", "fly", "leaf", "petal", "puff", "sand", "spark", "spore", "star"].map { "bloom_fx_" + $0 }
        let heroTex = ["idle_0", "idle_1", "run_0", "run_1", "run_2", "run_3", "back_idle_0", "back_run_0", "back_run_1", "back_run_2", "back_run_3"].map { game.heroPrefix + $0 }
        let helperTex = Set(game.helpers + (game.isFounder ? ["gold"] : [])).flatMap { c in
            ["idle_0", "idle_1", "run_0", "run_1"].map { "bloom_helper_\(c)_" + $0 }
        }
        let props = GatherKind.allCases.map(\.sprite) + ["bloom_crack_1", "bloom_crack_2", "bloom_chest_closed", "bloom_chest_open",
                     "bloom_shadow", "bloom_tuft", "bloom_flower_white", "bloom_flower_pink", "bloom_flower_yellow", "bloom_flower_blue"]
            + (0...5).map { "bloom_pick_\($0)" } + BloomAlbum.pages.flatMap { $0.finds.map { "bloom_find_" + $0.id } }
        SKTexture.preload(Array(Set(burst + fx + heroTex + helperTex + props + foeTex)).map(tex)) {}
        warmTextures()
        addChild(world)
        cam.setScale(1 / zoom)
        addChild(cam)
        camera = cam
        Sfx.prepare()

        // pre-drawn at 2x so the edges stay smooth on Retina (was two SKShapeNodes)
        let baseImg = UIGraphicsImageRenderer(size: CGSize(width: 116, height: 116)).image { ctx in
            let r = CGRect(x: 2, y: 2, width: 112, height: 112)
            UIColor(white: 1, alpha: 0.14).setFill(); ctx.cgContext.fillEllipse(in: r)
            UIColor(white: 1, alpha: 0.5).setStroke(); ctx.cgContext.setLineWidth(4); ctx.cgContext.strokeEllipse(in: r)
        }
        stickBase.texture = SKTexture(image: baseImg)
        stickBase.size = CGSize(width: 116, height: 116)
        stickKnob.texture = circleTexture(px: 104, line: 0, fill: 0.75)
        stickKnob.size = CGSize(width: 52, height: 52)
        stickBase.addChild(stickKnob)
        stickBase.isHidden = true
        stickBase.zPosition = 5000
        cam.addChild(stickBase)

        buildWater()
        buildClouds()
        for isl in game.world.islands {
            for c in isl.cells { cellIsland[Cell(x: c[0], y: c[1])] = isl.id }
            let owned = game.owned.contains(isl.id)
            let n = SKSpriteNode(texture: tex("bloom_isl_\(isl.id)" + (owned ? "" : "_dust")))
            n.anchorPoint = .zero
            n.position = CGPoint(x: isl.origin[0], y: isl.origin[1])
            n.zPosition = -1000
            world.addChild(n)
            islandNodes[isl.id] = n
            let sh = SKSpriteNode(texture: n.texture)
            sh.anchorPoint = .zero
            sh.color = UIColor(red: 0.05, green: 0.25, blue: 0.45, alpha: 1)
            sh.colorBlendFactor = 1
            sh.alpha = 0.22
            sh.position = CGPoint(x: n.position.x + 2, y: n.position.y - 3)
            sh.zPosition = -1050
            world.addChild(sh)
        }
        for (i, b) in game.world.bridges.enumerated() {
            let c = Cell(x: b.tile[0], y: b.tile[1])
            for d in [(-1, 0), (1, 0), (0, -1), (0, 1), (0, 0)] { nearBridge.insert(Cell(x: c.x + d.0, y: c.y + d.1)) }
            if b.vertical {
                for d in [(-1, -1), (1, -1), (-1, 1), (1, 1)] { nearBridge.insert(Cell(x: c.x + d.0, y: c.y + d.1)) }
            }
            refreshBridge(i)
        }
        rebuildLand()
        for b in game.buildings where land.contains(b.cell) { addBuildingNode(b, animated: false) }
        for id in game.owned.sorted() {
            decorate(id)
            fill(id)
        }

        heroShadow.texture = tex("bloom_shadow"); heroShadow.size = heroShadow.texture!.size()
        heroShadow.alpha = 0.9
        heroShadow.position = CGPoint(x: 0, y: 0)
        heroShadow.zPosition = -1300
        hero.addChild(heroShadow)
        heroSprite.texture = tex(game.heroPrefix + "idle_0"); heroSprite.size = heroSprite.texture!.size()
        heroSprite.anchorPoint = CGPoint(x: 0.5, y: 2 / 24)
        hero.addChild(heroSprite)
        pickNode.texture = tex("bloom_pick_\(game.pickTier)"); pickNode.size = pickNode.texture!.size()
        pickNode.anchorPoint = CGPoint(x: 0.5, y: 1 / 14)
        pickNode.position = CGPoint(x: 5, y: 4)
        pickNode.zRotation = -0.5
        pickNode.zPosition = 1
        heroSprite.addChild(pickNode)
        world.addChild(hero)
        heroPos = spawnPoint()
        hero.position = heroPos
        cam.position = heroPos

        game.placeBuilding = { [weak self] k in self?.findBuildCell() }
        game.onBuildingPlaced = { [weak self] b in self?.addBuildingNode(b, animated: true) }
        game.onIslandBought = { [weak self] id in self?.bloom(id) }
        game.onEnterDungeon = { [weak self] id in self?.enterDungeon(id) }
        game.onCarnival = { [weak self] go in if go { self?.enterCarnival() } else { self?.leaveCarnival() } }
        game.onStartMini = { [weak self] id in self?.startMini(id) }
        game.onDive = { [weak self] in self?.startDive() }
        game.onCrafted = { [weak self] k, item, lucky in self?.crafted(k, item, lucky) }
        game.onGoalClaimed = { [weak self] in self?.goalFX() }
        game.onHelperAdded = { [weak self] c in self?.addHelper(c, animated: true) }
        game.onTalentsChanged = { [weak self] in self?.talentsChanged() }
        game.onGoldenRequested = { [weak self] d in self?.startGolden(duration: d) }
        game.onFounder = { [weak self] in self?.addHelper("gold", animated: true) }
        goldenNext = demo ? 20 : GoldenHour.first
        goldOverlay.color = UIColor(red: 1, green: 0.78, blue: 0.3, alpha: 1)
        goldOverlay.size = CGSize(width: 3000, height: 3000)
        goldOverlay.blendMode = .add
        goldOverlay.alpha = 0
        goldOverlay.isHidden = true
        goldOverlay.zPosition = 4000
        cam.addChild(goldOverlay)
        setUpLife()
        placeCaves()
        placeFolk()
        placeIsles()
        for d in game.s.decor { addDecorNode(d, animated: false) }
        game.placeDecorCell = { [weak self] in self?.findBuildCell() }
        game.onDecorPlaced = { [weak self] d in self?.addDecorNode(d, animated: true) }
        game.onPetChanged = { [weak self] in self?.refreshPet() }
        game.onHutChanged = { [weak self] i in self?.refreshHut(i, pop: true) }
        game.onTeleport = { [weak self] i in self?.teleport(to: i) }
        game.onStartChallenge = { [weak self] in self?.startChallengeRun() }
        game.onLevelGift = { [weak self] in self?.celebrate(big: true) }
        game.onMastery = { [weak self] in self?.celebrate(big: false) }
        refreshPet()
        for c in game.helpers { addHelper(c, animated: false) }
        if game.isFounder { addHelper("gold", animated: false) }
        if ProcessInfo.processInfo.arguments.contains("-bloomDemo") {
            run(.sequence([.wait(forDuration: 6), .run { [weak self] in self?.spawnChest(near: true) }]))
        }
        #if DEBUG
        // -bloomHappening flock|golden|coins|wind|meteor|treasure: that one, 5 s after start
        if let h = UserDefaults.standard.string(forKey: "bloomHappening") {
            run(.sequence([.wait(forDuration: 5), .run { [weak self] in self?.fireHappening(h) }]))
        }
        // -bloomChallenge: a daily challenge run 3 s after start (a free try, or one more)
        if ProcessInfo.processInfo.arguments.contains("-bloomChallenge") {
            run(.sequence([.wait(forDuration: 3), .run { [weak self] in
                guard let self else { return }
                if !self.game.challengeFree { self.game.s.chTries = 0 }
                self.game.startChallenge(.free)
            }]))
        }
        // -bloomDig: two dig spots next to the hero right away
        if UserDefaults.standard.object(forKey: "bloomDig") != nil || ProcessInfo.processInfo.arguments.contains("-bloomDig") {
            run(.sequence([.wait(forDuration: 4), .run { [weak self] in self?.spawnDigSpot(near: true); self?.spawnDigSpot(near: true) }]))
        }
        // -bloomHP N: start with N half-hearts, to try hurt and faint
        let startHP = UserDefaults.standard.integer(forKey: "bloomHP")
        if startHP > 0 { game.hp = min(startHP, game.maxHP) }
        // -bloomDungeon burrow|cave|crypt|grotto|forge: walk into that cave 3 s after start
        if let dn = UserDefaults.standard.string(forKey: "bloomDungeon") {
            run(.sequence([.wait(forDuration: 3), .run { [weak self] in self?.enterDungeon(dn) }]))
        }
        // -bloomCarnival [tir|candy|race]: fly to the carnival 3 s after start, then play that booth
        if let cg = UserDefaults.standard.string(forKey: "bloomCarnival") {
            run(.sequence([.wait(forDuration: 3), .run { [weak self] in self?.enterCarnival() },
                           .wait(forDuration: 2), .run { [weak self] in if BloomCarnival.game(cg) != nil { self?.startMini(cg) } }]))
        }
        // -bloomIsle ice|dive|divego|cache|cloud: stand at that late-island sight (needs the island, e.g. -bloomAll)
        if let isle = UserDefaults.standard.string(forKey: "bloomIsle") {
            run(.sequence([.wait(forDuration: 2.5), .run { [weak self] in self?.debugIsle(isle) }]))
        }
        // -bloomGoTo npc:olha|puzzle:p1 : stand next to that islander or puzzle (needs its island, e.g. -bloomAll)
        if let to = UserDefaults.standard.string(forKey: "bloomGoTo") {
            run(.sequence([.wait(forDuration: 1.5), .run { [weak self] in self?.debugGoTo(to) }]))
        }
        // -bloomFoes N [-bloomFoeKind slime|beetle|toad|bat]: N foes near the hero after 3 s
        let nFoes = UserDefaults.standard.integer(forKey: "bloomFoes")
        if nFoes > 0 {
            let k = UserDefaults.standard.string(forKey: "bloomFoeKind")
            run(.sequence([.wait(forDuration: 3), .run { [weak self] in for _ in 0..<nFoes { self?.spawnFoe(kind: k, near: true) } }]))
        }
        // -bloomPanelCycle: open and close market, backpack and anvil in turn (panel-opening profiling)
        if ProcessInfo.processInfo.arguments.contains("-bloomPanelCycle") {
            let ps: [BloomPanel] = [.building(.market), .inventory, .building(.anvil), .build]
            var i = 0
            run(.repeatForever(.sequence([.wait(forDuration: 1.5), .run { [weak self] in
                guard let self else { return }
                if self.game.panel == nil {
                    if self.logFPS { print(String(format: "[panel] open %d at %.2f", i % ps.count, self.now)) }
                    self.game.panel = ps[i % ps.count]; i += 1
                } else { self.game.panel = nil }
            }])))
        }
        if let id = UserDefaults.standard.string(forKey: "bloomSolve") {
            run(.sequence([.wait(forDuration: 3), .run { [weak self] in self?.debugSolve(id) }]))
        }
        // -bloomMusicTour: hop meadow -> sand -> mushroom, then quick flips, to check music changes (log [music])
        if ProcessInfo.processInfo.arguments.contains("-bloomMusicTour") {
            let hops: [(Double, Int)] = [(4, 6), (4, 8), (0.5, 6), (0.5, 8), (4, 0), (4, 6), (0.6, 0), (4, 0)]
            run(.sequence(hops.map { d, i in .sequence([.wait(forDuration: d), .run { [weak self] in
                print(String(format: "[music] hero on island %d at %.1f s", i, self?.now ?? 0)); self?.game.teleport(to: i) }]) }))
        }
        // -bloomChests N: several chests at once, to check each one opens
        let nChests = UserDefaults.standard.integer(forKey: "bloomChests")
        if nChests > 0 {
            run(.sequence([.wait(forDuration: 4), .run { [weak self] in for _ in 0..<nChests { self?.spawnChest(near: true) } }]))
        }
        #endif
    }

    private func spawnPoint() -> CGPoint {
        // centre of the start island, nearest free cell
        var start = 0
        #if DEBUG
        // -bloomSpawn 10: start on another owned island (biome checks, screenshots)
        let forced = UserDefaults.standard.integer(forKey: "bloomSpawn")
        if forced > 0, game.owned.contains(forced) { start = forced }
        #endif
        let cs = cells(of: start)
        let cx = CGFloat(cs.map(\.x).reduce(0, +)) / CGFloat(cs.count)
        let cy = CGFloat(cs.map(\.y).reduce(0, +)) / CGFloat(cs.count)
        let best = cs.filter { res[$0] == nil && buildingNodes[$0] == nil }
            .min { hypot(CGFloat($0.x) - cx, CGFloat($0.y) - cy) < hypot(CGFloat($1.x) - cx, CGFloat($1.y) - cy) } ?? cs[0]
        return CGPoint(x: CGFloat(best.x) * T + 8, y: CGFloat(best.y) * T + 6)
    }

    /// Light glints on the water. Each one picks a new spot around the camera every cycle, so 40
    /// glints give the same sparkle on screen that 160 spread over the whole map did.
    private func buildWater() {
        for _ in 0..<40 {
            let w = CGFloat(Int.random(in: 3...5))
            let n = SKSpriteNode(color: UIColor(red: 0.62, green: 0.9, blue: 0.98, alpha: 1), size: CGSize(width: w, height: 1))
            n.zPosition = -1100
            n.alpha = 0
            world.addChild(n)
            let d = Double.random(in: 2.5...4.5)
            n.run(.repeatForever(.sequence([
                .run { [weak self, weak n] in
                    guard let self, let n else { return }
                    let hw = self.size.width / self.zoom / 2 + 10, hh = self.size.height / self.zoom / 2 + 10
                    n.position = CGPoint(x: self.cam.position.x + CGFloat.random(in: -hw...hw),
                                         y: self.cam.position.y + CGFloat.random(in: -hh...hh)).rounded
                },
                .wait(forDuration: Double.random(in: 0...3)),
                .group([.sequence([.fadeAlpha(to: 0.7, duration: d / 2), .fadeAlpha(to: 0, duration: d / 2)]),
                        .moveBy(x: 3, y: 0, duration: d)]),
            ])))
        }
    }

    private func buildClouds() {
        for i in 0..<4 {
            let c = SKSpriteNode(texture: tex("bloom_cloud"))
            c.alpha = 0.09
            c.setScale(CGFloat.random(in: 1.2...1.8))
            c.zPosition = 1950
            let y = CGFloat(-60 + i * 120) + CGFloat.random(in: -20...20)
            let x0 = CGFloat.random(in: -150...550)
            c.position = CGPoint(x: x0, y: y)
            world.addChild(c)
            let speed = CGFloat.random(in: 3...5)
            let first = (650 - x0) / speed
            c.run(.sequence([.moveTo(x: 650, duration: Double(first)), .moveTo(x: -200, duration: 0),
                             .repeatForever(.sequence([.moveTo(x: 650, duration: Double(850 / speed)), .moveTo(x: -200, duration: 0)]))]))
        }
    }

    private func rebuildLand() {
        land.removeAll()
        bridgeCells.removeAll()
        for isl in game.world.islands where game.owned.contains(isl.id) {
            for c in isl.cells { land.insert(Cell(x: c[0], y: c[1])) }
        }
        for b in game.world.bridges where game.owned.contains(b.a) && game.owned.contains(b.b) {
            let c = Cell(x: b.tile[0], y: b.tile[1])
            land.insert(c)
            bridgeCells.insert(c)
        }
    }

    private func refreshBridge(_ i: Int, animated: Bool = false) {
        let b = game.world.bridges[i]
        let oa = game.owned.contains(b.a), ob = game.owned.contains(b.b)
        let c = CGPoint(x: CGFloat(b.tile[0]) * T, y: CGFloat(b.tile[1]) * T)
        if oa && ob {
            if let s = signs[i] { s.removeFromParent(); signs[i] = nil }
            if bridgeNodes[i] == nil {
                let n = SKSpriteNode(texture: tex(b.vertical ? "bloom_bridge_v" : "bloom_bridge_h"))
                n.anchorPoint = .zero
                n.position = b.vertical ? CGPoint(x: c.x, y: c.y - 1) : CGPoint(x: c.x - 1, y: c.y)
                n.zPosition = -990
                world.addChild(n)
                bridgeNodes[i] = n
                if animated {
                    n.setScale(0.2); n.alpha = 0
                    n.run(.group([.fadeIn(withDuration: 0.25), .scale(to: 1, duration: 0.35)]))
                }
            }
        } else if oa != ob {
            guard signs[i] == nil else { return }
            let locked = oa ? b.b : b.a
            let s = SKNode()
            s.position = CGPoint(x: c.x + 8, y: c.y + 2)
            s.zPosition = 900
            let sp = SKSpriteNode(texture: tex("bloom_sign"))
            sp.anchorPoint = CGPoint(x: 0.5, y: 0)
            s.addChild(sp)
            let coin = SKSpriteNode(texture: tex("bloom_item_coin"))
            coin.setScale(0.6)
            coin.position = CGPoint(x: -5, y: 11)
            s.addChild(coin)
            let l = textSprite(game.islandPrice(locked).compact, size: 6, color: UIColor(red: 0.17, green: 0.14, blue: 0.25, alpha: 1),
                               alignLeft: true, outline: false)
            // coin + number centred on the board; a long price ("110K") shrinks instead of spilling over the edge
            let coinW = coin.size.width, lw = l.calculateAccumulatedFrame().width
            let room = sp.size.width - 5 - coinW - 1
            if lw > room { l.setScale(l.xScale * room / lw) }   // the frame already includes the label's own 1/zoom scale
            let total = coinW + 1 + min(lw, room)
            coin.position.x = -total / 2 + coinW / 2
            l.position = CGPoint(x: -total / 2 + coinW + 1, y: 8.5)
            s.addChild(l)
            s.run(.repeatForever(.sequence([.moveBy(x: 0, y: 1.5, duration: 0.8), .moveBy(x: 0, y: -1.5, duration: 0.8)])))
            world.addChild(s)
            signs[i] = s
        }
    }

    // MARK: - decor & spawning

    private func cells(of id: Int) -> [Cell] { game.island(id).cells.map { Cell(x: $0[0], y: $0[1]) } }

    private func decorate(_ id: Int, delay: Double = 0) {
        var rng = SystemRandomNumberGenerator()
        for c in cells(of: id) {
            for _ in 0..<(Int.random(in: 0...2, using: &rng) == 0 ? 1 : 0) {
                let names = ["bloom_tuft", "bloom_tuft", "bloom_flower_white", "bloom_flower_pink", "bloom_flower_yellow", "bloom_flower_blue"]
                let n = SKSpriteNode(texture: tex(names.randomElement()!))
                n.anchorPoint = CGPoint(x: 0.5, y: 0)
                n.position = CGPoint(x: CGFloat(c.x) * T + CGFloat.random(in: 2...14), y: CGFloat(c.y) * T + CGFloat.random(in: 2...13)).rounded
                n.zPosition = -900
                world.addChild(n)
                if delay > 0 { pop(n, delay: delay + Double.random(in: 0...0.6)) }
                sway(n, phase: CGFloat(c.x) * 0.35 + CGFloat(c.y) * 0.15)
            }
        }
        for _ in 0..<2 { addButterfly(id, delay: delay) }
    }

    private func addButterfly(_ id: Int, delay: Double) {
        let cs = cells(of: id)
        guard let c = cs.randomElement() else { return }
        let n = SKSpriteNode(texture: tex("bloom_fx_fly"))
        n.position = CGPoint(x: CGFloat(c.x) * T + 8, y: CGFloat(c.y) * T + 14)
        n.zPosition = 1900
        n.alpha = 0
        world.addChild(n)
        var steps: [SKAction] = []
        for _ in 0..<8 {
            let t = cs.randomElement()!
            let p = CGPoint(x: CGFloat(t.x) * T + 8, y: CGFloat(t.y) * T + 14)
            steps.append(.move(to: p, duration: Double.random(in: 2.5...4.5)))
        }
        n.run(.sequence([.wait(forDuration: delay), .fadeIn(withDuration: 0.4), .repeatForever(.sequence(steps))]))
        n.run(.repeatForever(.sequence([.scaleX(to: 0.4, duration: 0.12), .scaleX(to: 1, duration: 0.12)])))
    }

    private func freeCell(_ c: Cell) -> Bool {
        res[c] == nil && buildingNodes[c] == nil && flowers[c] == nil && !chests.contains(where: { $0.cell == c }) && !digSpots.contains(where: { $0.cell == c }) && !caveCells.contains(c) && !propCells.contains(c) && !folkCells.contains(c) && decorNodes[c] == nil && !nearBridge.contains(c) && land.contains(c) && !bridgeCells.contains(c)
    }

    private func randomKind(_ id: Int) -> GatherKind {
        let sp = game.island(id).spawn
        let total = sp.values.reduce(0, +)
        var r = Int.random(in: 0..<max(1, total))
        for (k, n) in sp.sorted(by: { $0.key < $1.key }) {
            if r < n { return GatherKind(rawValue: k) ?? .rock }
            r -= n
        }
        return .rock
    }

    private func fill(_ id: Int, animated: Bool = false, delay: Double = 0) {
        let cap = game.island(id).cap
        var free = cells(of: id).filter(freeCell).shuffled()
        var count = res.values.filter { $0.island == id }.count
        var k = 0
        while count < cap, let c = free.popLast() {
            if heroCell == c { continue }
            spawn(randomKind(id), at: c, island: id, delay: animated ? delay + Double(k) * 0.07 : -1)
            count += 1; k += 1
        }
        let fl = cells(of: id).filter(freeCell).shuffled().prefix(2 * game.flowerFactor)
        for c in fl { addFlower(c, delay: animated ? delay + 0.5 : -1) }
    }

    private var heroCell: Cell { Cell(x: Int(floor(heroPos.x / T)), y: Int(floor(heroPos.y / T))) }

    private func basePoint(_ c: Cell) -> CGPoint { CGPoint(x: CGFloat(c.x) * T + 8, y: CGFloat(c.y) * T + 5) }

    private func spawn(_ k: GatherKind, at c: Cell, island: Int, delay: Double) {
        let t = tex(k.sprite)
        let n = SKSpriteNode(texture: t)
        n.anchorPoint = CGPoint(x: 0.5, y: 2 / t.size().height)
        let p = basePoint(c)
        n.position = p
        n.zPosition = 500 - p.y
        let sh = SKSpriteNode(texture: tex("bloom_shadow"))
        sh.position = CGPoint(x: p.x, y: p.y - 0.5)
        sh.zPosition = -800
        sh.xScale = k.isTree ? 0.9 : 1
        world.addChild(sh)
        world.addChild(n)
        res[c] = Res(kind: k, cell: c, island: island, node: n, shadow: sh)
        if k.isTree || (k.isSoft && !k.isStill) {
            sway(n, phase: CGFloat.random(in: 0...(2 * .pi)), amp: k.isSoft ? 0.03 : 0.022, period: CGFloat.random(in: 2.8...3.8))
        }
        if delay >= 0 { pop(n, delay: delay); pop(sh, delay: delay) }
    }

    private func addFlower(_ c: Cell, delay: Double) {
        let n = SKSpriteNode(texture: tex("bloom_item_flower"))
        n.position = CGPoint(x: CGFloat(c.x) * T + 8, y: CGFloat(c.y) * T + 8)
        n.setScale(0.8)
        n.zPosition = 500 - n.position.y
        world.addChild(n)
        sway(n, phase: CGFloat.random(in: 0...(2 * .pi)), amp: 0.15, period: 3.6)
        flowers[c] = n
        if delay >= 0 { pop(n, delay: delay, to: 0.8) }
    }

    private func pop(_ n: SKNode, delay: Double, to s: CGFloat = 1) {
        n.setScale(0.01)
        n.run(.sequence([.wait(forDuration: delay),
                         .scale(to: s * 1.25, duration: 0.14),
                         .scale(to: s * 0.92, duration: 0.08),
                         .scale(to: s, duration: 0.08)]))
    }

    // MARK: - buildings

    private func findBuildCell() -> Cell? {
        let ahead = CGPoint(x: heroPos.x + facing * 14, y: heroPos.y)
        let candidates = land.filter { freeCell($0) && $0 != heroCell }
        return candidates.min { a, b in
            let pa = basePoint(a), pb = basePoint(b)
            return hypot(pa.x - ahead.x, pa.y - ahead.y) < hypot(pb.x - ahead.x, pb.y - ahead.y)
        }
    }

    private func addBuildingNode(_ b: PlacedBuilding, animated: Bool) {
        if let r = res[b.cell] { r.node.removeFromParent(); r.shadow.removeFromParent(); res[b.cell] = nil }
        if let f = flowers[b.cell] { f.removeFromParent(); flowers[b.cell] = nil }
        let t = tex(b.kind.sprite)
        let n = SKSpriteNode(texture: t)
        n.anchorPoint = CGPoint(x: 0.5, y: 2 / t.size().height)
        let p = basePoint(b.cell)
        n.position = p
        n.zPosition = 500 - p.y
        world.addChild(n)
        let sh = SKSpriteNode(texture: tex("bloom_shadow"))
        sh.position = CGPoint(x: p.x, y: p.y - 0.5)
        sh.xScale = 1.4
        sh.zPosition = -800
        world.addChild(sh)
        if b.kind == .furnace {
            n.run(.repeatForever(.animate(with: [tex("bloom_furnace_0"), tex("bloom_furnace_1")], timePerFrame: 0.18)))
        }
        buildingNodes[b.cell] = (b, n)
        if b.kind == .furnace || b.kind == .smokehouse || b.kind == .cauldron || b.kind == .observatory || b.kind == .bakery || b.kind == .jeweler {
            let g = SKSpriteNode(texture: glowTexture)
            g.blendMode = .add
            g.color = b.kind == .observatory || b.kind == .jeweler ? UIColor(red: 0.6, green: 0.7, blue: 1, alpha: 1) : UIColor(red: 1, green: 0.62, blue: 0.25, alpha: 1)
            g.colorBlendFactor = 1
            g.setScale(b.kind == .observatory || b.kind == .jeweler ? 0.7 : 0.9)
            g.position = CGPoint(x: p.x, y: p.y + 8)
            g.zPosition = 3950
            g.alpha = nightLevel * 0.8
            world.addChild(g)
            nightLights.append(g)
        }
        if animated {
            n.position.y += 30
            n.alpha = 0
            n.run(.sequence([.group([.fadeIn(withDuration: 0.1), .moveBy(x: 0, y: -30, duration: 0.22)]),
                             .run { [weak self] in self?.puff(at: p, n: 8); self?.shake(2.5) },
                             .scaleX(to: 1.25, y: 0.8, duration: 0.07), .scale(to: 1, duration: 0.12)]))
            buzz(heavy)
            Sfx.play(.fence)
        }
    }

    private func crafted(_ k: BuildKind, _ item: BItem, _ lucky: Bool) {
        happeningMeter += 2
        if k == .anvil {
            heldTool = "bloom_pick_\(game.pickTier)"
            pickNode.texture = tex(heldTool)
            for _ in 0..<(lucky ? 26 : 12) { spark(at: CGPoint(x: heroPos.x, y: heroPos.y + 10), spread: lucky ? 22 : 12, gold: true) }
            buzz(heavy)
            return
        }
        guard let (_, node) = buildingNodes.values.first(where: { $0.0.kind == k }) else { return }
        if lucky { floatText("×2!", at: CGPoint(x: node.position.x, y: node.position.y + 26), color: UIColor(red: 1, green: 0.85, blue: 0.3, alpha: 1)) }
        let ic = SKSpriteNode(texture: tex(item.sprite))
        ic.position = CGPoint(x: node.position.x, y: node.position.y + 14)
        ic.zPosition = 2000
        ic.setScale(0.7)
        world.addChild(ic)
        ic.run(.sequence([.group([.moveBy(x: 0, y: 10, duration: 0.5), .sequence([.wait(forDuration: 0.3), .fadeOut(withDuration: 0.2)])]), .removeFromParent()]))
        Sfx.playThrottled(.harvest, gap: 0.3, volume: 0.5)
        Sfx.playThrottled(.craft, gap: 0.6, volume: 0.6)   // a soft chime when something is done
    }

    // MARK: - bloom wave

    private func bloom(_ id: Int) {
        happeningMeter += 8
        run(.sequence([.wait(forDuration: 0.8), .run { [weak self] in self?.coinRain() }]))
        run(.sequence([.wait(forDuration: 1.6), .run { [weak self] in self?.placeCaves(); self?.placeFolk(); self?.placeIsles() }]))
        guard let dust = islandNodes[id] else { return }
        // wave starts at the bridge the hero is next to
        var start = heroPos
        var bestD: CGFloat = 60
        for (i, b) in game.world.bridges.enumerated() where (b.a == id || b.b == id) && signs[i] != nil {
            let p = CGPoint(x: CGFloat(b.tile[0]) * T + 8, y: CGFloat(b.tile[1]) * T + 8)
            let d = hypot(p.x - heroPos.x, p.y - heroPos.y)
            if d < bestD { bestD = d; start = p }
        }
        let green = SKSpriteNode(texture: tex("bloom_isl_\(id)"))
        green.anchorPoint = .zero
        let crop = SKCropNode()
        crop.position = dust.position
        crop.zPosition = -999.5
        green.position = .zero
        crop.addChild(green)
        let mask = SKShapeNode(circleOfRadius: 100)
        mask.fillColor = .white
        mask.strokeColor = .clear
        mask.position = CGPoint(x: start.x - dust.position.x, y: start.y - dust.position.y)
        mask.setScale(0.01)
        crop.maskNode = mask
        world.addChild(crop)
        let dur = 1.5
        let cs = cells(of: id)
        mask.run(.customAction(withDuration: dur) { [weak self] _, t in
            guard let self else { return }
            let k = t / CGFloat(dur)
            let r = 100 * (1 - pow(1 - k, 2)) * 1.25
            mask.setScale(max(0.01, r / 100))
            if Int(t * 60) % 2 == 0 {
                let a = CGFloat.random(in: 0..<(2 * .pi))
                let p = CGPoint(x: start.x + cos(a) * r, y: start.y + sin(a) * r)
                let cell = Cell(x: Int(floor(p.x / self.T)), y: Int(floor(p.y / self.T)))
                if cs.contains(cell) { self.petal(at: p) }
            }
        })
        run(.sequence([.wait(forDuration: dur), .run { [weak self] in
            dust.texture = self?.tex("bloom_isl_\(id)")
            crop.removeFromParent()
        }]))
        for (i, b) in game.world.bridges.enumerated() where b.a == id || b.b == id {
            if let s = signs[i], game.owned.contains(b.a) && game.owned.contains(b.b) {
                puff(at: s.position, n: 10)
                s.removeFromParent()
                signs[i] = nil
            }
            refreshBridge(i, animated: true)
        }
        rebuildLand()
        decorate(id, delay: 0.5)
        fill(id, animated: true, delay: 0.6)
        if game.hasT("b5") { run(.sequence([.wait(forDuration: 1.6), .run { [weak self] in self?.spawnChest(near: true) }])) }
        shake(3)
        buzz(heavy)
        Sfx.play(.sparkle)
        Sfx.play(.levelUp, after: 0.3)
    }

    // MARK: - fx

    private func label(_ s: String, size: CGFloat, color: UIColor, stroke: UIColor? = UIColor(red: 0.17, green: 0.14, blue: 0.25, alpha: 1)) -> SKLabelNode {
        let l = SKLabelNode()
        let f = UIFont(name: "Rubik-Bold", size: size * zoom) ?? .boldSystemFont(ofSize: size * zoom)
        var attrs: [NSAttributedString.Key: Any] = [.font: f, .foregroundColor: color]
        if let stroke {
            attrs[.strokeColor] = stroke
            attrs[.strokeWidth] = -5
        }
        l.attributedText = NSAttributedString(string: s, attributes: attrs)
        l.setScale(1 / zoom)
        return l
    }

    /// Text drawn once into a texture and reused. An SKLabelNode rasterizes and uploads a
    /// new texture for every string it shows, which stalled the frame of every pickup,
    /// combo and crit; these keep a small cache, so play shows only textures already on the GPU.
    private var textCache: [String: SKTexture] = [:]

    private func textTexture(_ s: String, size: CGFloat, color: UIColor, outline: Bool = true) -> SKTexture {
        let key = "\(s)|\(size)|\(color.hashValue)|\(outline)"
        if let t = textCache[key] { return t }
        let f = UIFont(name: "Rubik-Bold", size: size * zoom) ?? .boldSystemFont(ofSize: size * zoom)
        var attrs: [NSAttributedString.Key: Any] = [.font: f, .foregroundColor: color]
        if outline { attrs[.strokeColor] = UIColor(red: 0.17, green: 0.14, blue: 0.25, alpha: 1); attrs[.strokeWidth] = -5 }
        let str = NSAttributedString(string: s, attributes: attrs)
        let pad: CGFloat = 2
        let w = ceil(str.size().width) + pad * 2, h = ceil(f.ascender - f.descender) + pad * 2
        let fmt = UIGraphicsImageRendererFormat()
        fmt.scale = 2
        let img = UIGraphicsImageRenderer(size: CGSize(width: w, height: h), format: fmt).image { _ in
            str.draw(at: CGPoint(x: pad, y: pad))
        }
        let t = SKTexture(image: img)
        t.filteringMode = .linear
        textCache[key] = t
        #if DEBUG
        if logFPS && now > 1 { print("[tex] late text \(s)") }
        #endif
        return t
    }

    /// Same look as `label`, baseline at y = 0. Digits and signs are separate cached glyphs,
    /// so "+17" after "+16" needs no new texture.
    private func textSprite(_ s: String, size: CGFloat, color: UIColor, alignLeft: Bool = false, glyphs: Bool = false, outline: Bool = true) -> SKNode {
        let f = UIFont(name: "Rubik-Bold", size: size * zoom) ?? .boldSystemFont(ofSize: size * zoom)
        let parts = glyphs ? s.map(String.init) : [s]
        let node = SKNode()
        var x: CGFloat = 0
        var sprites: [SKSpriteNode] = []
        for part in parts {
            let t = textTexture(part, size: size, color: color, outline: outline)
            let sp = SKSpriteNode(texture: t)
            // the 2 pt padding sits on every side; glyphs overlap by it so the outline joins up
            sp.anchorPoint = CGPoint(x: 0, y: (2 - f.descender) / t.size().height)
            sp.position = CGPoint(x: x - 2, y: 0)
            x += t.size().width - 4
            sprites.append(sp)
            node.addChild(sp)
        }
        if !alignLeft { for sp in sprites { sp.position.x -= x / 2 } }
        node.setScale(1 / zoom)
        return node
    }

    /// Glyphs and words that show up mid-play, drawn at load so the first pickup or crit is smooth too.
    private func warmTextures() {
        let colors = [UIColor.white, UIColor(red: 1, green: 0.9, blue: 0.5, alpha: 1), UIColor(red: 1, green: 0.85, blue: 0.3, alpha: 1),
                      UIColor(red: 1, green: 0.7, blue: 0.8, alpha: 1)]
        var ts: [SKTexture] = []
        for c in colors { for ch in "+0123456789" { ts.append(textTexture(String(ch), size: 5.5, color: c)) } }
        let gold = UIColor(red: 1, green: 0.82, blue: 0.25, alpha: 1)
        for ch in "×0123456789" { ts.append(textTexture(String(ch), size: 7, color: gold)) }
        ts.append(textTexture(tr("КРИТ!"), size: 7, color: UIColor(red: 1, green: 0.85, blue: 0.2, alpha: 1)))
        SKTexture.preload(ts) {}
    }

    private func floatText(_ s: String, at p: CGPoint, color: UIColor = .white, size: CGFloat = 6, rise: CGFloat = 12) {
        let l = textSprite(s, size: size, color: color)
        l.position = p
        l.zPosition = 3000
        world.addChild(l)
        let s0 = l.xScale
        l.setScale(s0 * 0.4)
        l.run(.sequence([.scale(to: s0 * 1.2, duration: 0.08), .scale(to: s0, duration: 0.08),
                         .group([.moveBy(x: 0, y: rise, duration: 0.7), .sequence([.wait(forDuration: 0.45), .fadeOut(withDuration: 0.25)])]),
                         .removeFromParent()]))
    }

    /// Live short-lived particles. A busy moment (combo + coin rain + meteor + wind) could pile up
    /// hundreds of per-frame custom actions; past the cap new ones are simply skipped.
    private var liveParticles = 0
    private let particleCap = 90

    private func particle(_ name: String, at p: CGPoint, v: CGVector, life: Double, z: CGFloat = 2500, gravity: Bool = true) {
        guard liveParticles < particleCap else { return }
        liveParticles += 1
        let n = SKSpriteNode(texture: tex(name))
        n.name = "pt"
        n.position = p
        n.zPosition = z
        n.zRotation = CGFloat.random(in: -1...1)
        world.addChild(n)
        let fall = gravity ? -18.0 : 0
        n.run(.sequence([
            .group([.customAction(withDuration: life) { node, t in
                let tt = Double(t)
                node.position = CGPoint(x: p.x + v.dx * CGFloat(tt), y: p.y + v.dy * CGFloat(tt) + CGFloat(fall * tt * tt * 3))
            }, .sequence([.wait(forDuration: life * 0.6), .fadeOut(withDuration: life * 0.4)]),
                    .rotate(byAngle: CGFloat.random(in: -4...4), duration: life)]),
            .run { [weak self] in self?.liveParticles -= 1 },
            .removeFromParent()]))
    }

    private func spark(at p: CGPoint, spread: CGFloat = 10, gold: Bool = false) {
        let a = CGFloat.random(in: 0..<(2 * .pi))
        let sp = CGFloat.random(in: spread * 0.6...spread * 1.6)
        particle(gold ? "bloom_item_coin" : "bloom_fx_spark", at: p, v: CGVector(dx: cos(a) * sp, dy: sin(a) * sp + 10), life: 0.4)
    }

    private func petal(at p: CGPoint) {
        particle(Bool.random() ? "bloom_fx_petal" : "bloom_fx_leaf", at: p,
                 v: CGVector(dx: CGFloat.random(in: -10...10), dy: CGFloat.random(in: 8...22)), life: 0.9, gravity: false)
    }

    private func puff(at p: CGPoint, n: Int) {
        for i in 0..<n {
            let a = CGFloat(i) / CGFloat(n) * 2 * .pi
            let s = SKSpriteNode(texture: tex("bloom_fx_puff"))
            s.position = CGPoint(x: p.x, y: p.y + 3)
            s.zPosition = 2400
            world.addChild(s)
            s.run(.sequence([.group([.moveBy(x: cos(a) * 9, y: sin(a) * 6 + 3, duration: 0.35),
                                     .scale(to: 0.2, duration: 0.35), .fadeOut(withDuration: 0.35)]), .removeFromParent()]))
        }
    }

    private var shakeAmp: CGFloat = 0
    private func shake(_ a: CGFloat) { shakeAmp = max(shakeAmp, a) }

    // MARK: - event pickups: falling stars (Starfall) and golden blossoms (Festival)

    private var eventPicks: [SKSpriteNode] = []
    private var eventPickTimer: TimeInterval = 10

    // the week's event changes once a week: work it out (a calendar calculation) once a second, not twice a frame
    private var eventIdCache = ""
    private var eventIdAt: TimeInterval = -1

    private func updateEventPickups(_ dt: TimeInterval) {
        if now - eventIdAt > 1 { eventIdAt = now; eventIdCache = game.event.id }
        let starfall = eventIdCache == "starfall", festival = eventIdCache == "festival"
        guard starfall || festival else { return }
        for n in eventPicks where hypot(n.position.x - heroPos.x, n.position.y - heroPos.y - 3) < 9 {
            collectEventPick(n)
        }
        eventPickTimer -= dt
        guard eventPickTimer <= 0, eventPicks.count < 3 else { return }
        eventPickTimer = Double.random(in: 14...22)
        let hc = heroCell
        var cell: Cell?
        for _ in 0..<24 {
            let c = Cell(x: hc.x + Int.random(in: -5...5), y: hc.y + Int.random(in: -4...4))
            if let id = cellIsland[c], game.owned.contains(id), freeCell(c), c != hc { cell = c; break }
        }
        guard let c = cell else { return }
        let p = basePoint(c)
        let n = SKSpriteNode(texture: tex(starfall ? "bloom_fx_star" : "bloom_item_flower"))
        n.anchorPoint = CGPoint(x: 0.5, y: 0.2)
        n.zPosition = 500 - p.y
        world.addChild(n)
        eventPicks.append(n)
        let glow = SKSpriteNode(texture: tex("bloom_fx_puff"))
        glow.color = starfall ? UIColor(red: 1, green: 0.9, blue: 0.4, alpha: 1) : UIColor(red: 1, green: 0.8, blue: 0.3, alpha: 1)
        glow.colorBlendFactor = 1
        glow.alpha = 0.55
        glow.setScale(2.2)
        glow.zPosition = -1
        glow.run(.repeatForever(.sequence([.fadeAlpha(to: 0.25, duration: 0.6), .fadeAlpha(to: 0.6, duration: 0.6)])))
        n.addChild(glow)
        let bob = SKAction.repeatForever(.sequence([.moveBy(x: 0, y: 1.5, duration: 0.5), .moveBy(x: 0, y: -1.5, duration: 0.5)]))
        if starfall {
            // streaks in from the upper right, lands with a puff
            n.setScale(1.6)
            n.position = CGPoint(x: p.x + 90, y: p.y + 110)
            n.run(.sequence([.move(to: p, duration: 0.7), .run { [weak self] in
                self?.puff(at: p, n: 6)
                self?.shake(0.8)
            }, bob]))
            for i in 0..<8 {
                run(.sequence([.wait(forDuration: Double(i) * 0.08), .run { [weak self, weak n] in
                    guard let self, let n else { return }
                    self.particle("bloom_fx_spark", at: n.position, v: CGVector(dx: 6, dy: 8), life: 0.4, gravity: false)
                }]))
            }
            Sfx.play(.sparkle, volume: 0.5)
        } else {
            n.position = p
            n.setScale(0.1)
            n.color = UIColor(red: 1, green: 0.85, blue: 0.3, alpha: 1)
            n.colorBlendFactor = 0.6
            n.run(.sequence([.scale(to: 1.5, duration: 0.25), .scale(to: 1.3, duration: 0.1), bob]))
            for _ in 0..<5 { petal(at: p) }
        }
        // a pickup nobody takes fades after a minute
        n.run(.sequence([.wait(forDuration: 60), .run { [weak self, weak n] in
            guard let self, let n else { return }
            self.eventPicks.removeAll { $0 === n }
            n.run(.sequence([.fadeOut(withDuration: 0.4), .removeFromParent()]))
        }]), withKey: "expire")
    }

    private func collectEventPick(_ n: SKSpriteNode) {
        eventPicks.removeAll { $0 === n }
        n.removeAllActions()
        n.run(.sequence([.group([.moveBy(x: 0, y: 10, duration: 0.2), .fadeOut(withDuration: 0.2)]), .removeFromParent()]))
        for _ in 0..<8 { spark(at: n.position, spread: 12, gold: true) }
        let (item, amount) = game.eventPickup()
        if let item {
            showPickup(item.rawValue, sprite: item.sprite, amount: amount, color: UIColor(red: 1, green: 0.9, blue: 0.5, alpha: 1))
        } else {
            showPickup("coin", sprite: "bloom_item_coin", amount: amount, color: UIColor(red: 1, green: 0.85, blue: 0.3, alpha: 1))
        }
        floatText(tr("+20 звёзд события"), at: CGPoint(x: heroPos.x, y: heroPos.y + 26), color: UIColor(red: 1, green: 0.85, blue: 0.2, alpha: 1), size: 5)
        Sfx.play(.chest, volume: 0.7)
        buzz(medium)
    }

    // MARK: - fishing: a timing bar instead of hitting

    private final class Fishing {
        let r: Res
        let bar = SKNode()
        let marker = SKSpriteNode(color: .white, size: CGSize(width: 1.5, height: 9))
        let bobber = SKSpriteNode(color: UIColor(red: 0.93, green: 0.25, blue: 0.3, alpha: 1), size: CGSize(width: 3, height: 3))
        var zone: ClosedRange<CGFloat> = -6...6
        var center: CGFloat = 0
        var t: TimeInterval = 0
        var speed: Double = 1
        init(_ r: Res) { self.r = r }
    }
    private var fishing: Fishing?
    private var fishCooldown: TimeInterval = 0
    private let barW: CGFloat = 64

    private func startFishing(_ r: Res) {
        let f = Fishing(r)
        fishing = f
        if abs(r.node.position.x - heroPos.x) > 2 { facing = r.node.position.x > heroPos.x ? 1 : -1 }
        heroSprite.xScale = facing
        let half = barW / 2
        let w = CGFloat.random(in: 12...16) - CGFloat(min(4, game.owned.count / 3))
        f.center = CGFloat.random(in: (-half + w / 2 + 2)...(half - w / 2 - 2))
        f.zone = (f.center - w / 2)...(f.center + w / 2)
        f.speed = Double.random(in: 0.9...1.2)
        let ink = UIColor(red: 0.17, green: 0.14, blue: 0.25, alpha: 1)
        let frame = SKSpriteNode(color: ink, size: CGSize(width: barW + 4, height: 9))
        let back = SKSpriteNode(color: UIColor(red: 0.24, green: 0.42, blue: 0.66, alpha: 1), size: CGSize(width: barW, height: 5))
        let zone = SKSpriteNode(color: UIColor(red: 0.42, green: 0.82, blue: 0.4, alpha: 1), size: CGSize(width: w, height: 5))
        zone.position.x = f.center
        let gold = SKSpriteNode(color: UIColor(red: 1, green: 0.82, blue: 0.25, alpha: 1), size: CGSize(width: 5, height: 5))
        gold.position.x = f.center
        let fish = SKSpriteNode(texture: tex("bloom_item_fish"))
        fish.position = CGPoint(x: -half - 10, y: 0)
        for n in [frame, back, zone, gold, fish, f.marker] as [SKNode] { f.bar.addChild(n) }
        if game.life("gather.pond") < 8 {
            let hint = textSprite(tr("Жми, когда стрелка в зелёном"), size: 4.5, color: .white)
            hint.position = CGPoint(x: 0, y: 7)
            f.bar.addChild(hint)
        }
        f.bar.position = CGPoint(x: heroPos.x, y: heroPos.y + 30)
        f.bar.zPosition = 3100
        f.bar.setScale(0.2)
        world.addChild(f.bar)
        f.bar.run(.scale(to: 1, duration: 0.15))
        // the bobber sits on the pond and dips now and then
        f.bobber.position = CGPoint(x: r.node.position.x + CGFloat.random(in: -3...3), y: r.node.position.y + 4)
        f.bobber.zPosition = 2400
        world.addChild(f.bobber)
        f.bobber.run(.repeatForever(.sequence([.moveBy(x: 0, y: -1, duration: 0.4), .moveBy(x: 0, y: 1, duration: 0.4)])))
        pickNode.run(.rotate(toAngle: 0.6, duration: 0.1))
        Sfx.play(.plant, volume: 0.6)
        buzz(light)
    }

    private func updateFishing(_ dt: TimeInterval) {
        guard let f = fishing else { return }
        if (!demo && stickVec != .zero) || res[f.r.cell] !== f.r || game.panel != nil { endFishing(); return }
        f.t += dt
        // ping-pong across the bar, a little faster the longer you wait
        let ph = f.t * f.speed * (1 + min(0.6, f.t * 0.06))
        let u = abs(ph.truncatingRemainder(dividingBy: 2) - 1)
        f.marker.position.x = (CGFloat(u) - 0.5) * barW
        if demo, f.t > 0.9, abs(f.marker.position.x - f.center) < (Int(f.t * 10) % 3 == 0 ? 2 : 5) { reelIn() }
    }

    private func reelIn() {
        guard let f = fishing else { return }
        let x = f.marker.position.x
        let p = f.r.node.position
        let at = CGPoint(x: heroPos.x, y: heroPos.y + 26)
        endFishing()
        if abs(x - f.center) <= 2.5 {
            floatText(tr("Идеально!"), at: at, color: UIColor(red: 1, green: 0.85, blue: 0.2, alpha: 1), size: 7)
            for _ in 0..<10 { spark(at: p, spread: 14) }
            destroy(f.r, mult: game.registerHit(now: now) * 2)
            game.bump("fish.perfect")
            if Int.random(in: 0..<5) == 0 { spawnChest(near: true) }
            Sfx.play(.sparkle)
            buzz(heavy)
        } else if f.zone.contains(x) {
            floatText(tr("Поймал!"), at: at, color: UIColor(red: 0.6, green: 1, blue: 0.55, alpha: 1), size: 6)
            destroy(f.r, mult: game.registerHit(now: now))
            buzz(medium)
        } else {
            floatText(tr("Сорвалась!"), at: at, color: UIColor(red: 1, green: 0.55, blue: 0.5, alpha: 1), size: 6)
            for _ in 0..<6 {
                particle("bloom_fx_spark", at: CGPoint(x: p.x, y: p.y + 4),
                         v: CGVector(dx: CGFloat.random(in: -14...14), dy: CGFloat.random(in: 10...24)), life: 0.5)
            }
            Sfx.play(.error, volume: 0.6)
            fishCooldown = now + 0.8
        }
    }

    private func endFishing() {
        guard let f = fishing else { return }
        fishing = nil
        f.bar.run(.sequence([.scale(to: 0.1, duration: 0.1), .removeFromParent()]))
        f.bobber.removeAllActions()
        f.bobber.run(.sequence([.fadeOut(withDuration: 0.15), .removeFromParent()]))
        pickNode.run(.rotate(toAngle: -0.5, duration: 0.1))
    }

    // MARK: - biome ambience: weather particles and music follow the island under the hero

    private var biomeIsland = -2
    private var musicDwell: TimeInterval = 0
    private var ambientTimer: TimeInterval = 0
    private var ambientCount = 0

    private func updateBiome(_ dt: TimeInterval) {
        let id = cellIsland[Cell(x: Int(floor(heroPos.x / T)), y: Int(floor(heroPos.y / T)))] ?? biomeIsland
        if id != biomeIsland {
            musicDwell = biomeIsland == -2 ? 9 : 0   // first island after launch: start at once
            biomeIsland = id
        }
        // the tune changes only after a moment on the new island, so running along a border never flips it back and forth
        if musicDwell >= 0 {
            musicDwell += dt
            if musicDwell > 1.2 {
                musicDwell = -1
                if !demo { Music.play(Music.track(forIsland: id)) }
            }
        }
        guard game.owned.contains(id) else { return }
        let rate: TimeInterval
        switch id {
        case 6: rate = 0.07
        case 7, 8, 9, 10: rate = 0.3
        case 11: rate = 0.18
        case 12: rate = 0.09
        case 13, 14: rate = 0.32
        case 15: rate = 0.45
        default: return
        }
        ambientTimer += dt
        guard ambientTimer > rate, ambientCount < 40 else { return }
        ambientTimer = 0
        let hw = size.width / zoom / 2 + 10, hh = size.height / zoom / 2 + 10
        let c = cam.position
        let p = CGPoint(x: c.x + CGFloat.random(in: -hw...hw), y: c.y + CGFloat.random(in: -hh...hh))
        switch id {
        case 6:  // wind carries sand from the left
            ambient("bloom_fx_sand", at: CGPoint(x: c.x - hw, y: p.y), alpha: 0.8, life: 2.4, fadeIn: 0.1,
                    move: .moveBy(x: hw * 2 + 20, y: CGFloat.random(in: -8...8), duration: 2.4), wobble: 2)
        case 7:  // fireflies over the backwater
            ambient("bloom_fx_firefly", at: p, alpha: 1, life: 4, fadeIn: 0.8,
                    move: .moveBy(x: CGFloat.random(in: -14...14), y: CGFloat.random(in: -6...10), duration: 4), wobble: 4, pulse: true)
        case 8:  // spores drift up
            ambient("bloom_fx_spore", at: p, alpha: 0.9, life: 4, fadeIn: 0.8,
                    move: .moveBy(x: CGFloat.random(in: -6...6), y: 26, duration: 4), wobble: 3, pulse: true)
        case 9:  // bees buzz around the hero
            let q = CGPoint(x: heroPos.x + CGFloat.random(in: -60...60), y: heroPos.y + CGFloat.random(in: -40...50))
            ambient("bloom_fx_bee", at: q, alpha: 1, life: 3.5, fadeIn: 0.3,
                    move: .moveBy(x: CGFloat.random(in: -40...40), y: CGFloat.random(in: -10...10), duration: 3.5), wobble: 3, flip: true)
        case 10:  // ash falls, embers rise
            if Bool.random() {
                ambient("bloom_fx_ash", at: CGPoint(x: p.x, y: c.y + hh), alpha: 0.85, life: 4, fadeIn: 0.3,
                        move: .moveBy(x: 18, y: -hh * 2, duration: 4), wobble: 4)
            } else {
                ambient("bloom_fx_ember", at: CGPoint(x: p.x, y: c.y - hh * 0.6 + CGFloat.random(in: 0...hh)), alpha: 1, life: 2.2, fadeIn: 0.2,
                        move: .moveBy(x: CGFloat.random(in: -6...6), y: 30, duration: 2.2), wobble: 2)
            }
        case 11:  // stars twinkle, now and then one falls
            if Int.random(in: 0..<14) == 0 {
                ambient("bloom_fx_star", at: CGPoint(x: p.x, y: c.y + hh), alpha: 1, life: 1.4, fadeIn: 0.05,
                        move: .moveBy(x: -60, y: -50, duration: 1.4), wobble: 0)
            } else {
                ambient("bloom_fx_star", at: p, alpha: 1, life: 1.6, fadeIn: 0.5, move: .moveBy(x: 0, y: 2, duration: 1.6),
                        wobble: 0, pulse: true, small: true)
            }
        case 12:  // snow drifts down and a little sideways
            ambient("bloom_fx_snow", at: CGPoint(x: p.x, y: c.y + hh), alpha: 0.95, life: 5, fadeIn: 0.3,
                    move: .moveBy(x: CGFloat.random(in: -24...8), y: -hh * 2, duration: 5), wobble: 5, small: true)
        case 13:  // bubbles rise from the tide pools
            ambient("bloom_fx_bubble", at: p, alpha: 0.9, life: 3, fadeIn: 0.4,
                    move: .moveBy(x: CGFloat.random(in: -4...4), y: 22, duration: 3), wobble: 2, small: true)
        case 14:  // golden dust motes hang in the old air
            ambient("bloom_fx_mote", at: p, alpha: 0.9, life: 4.5, fadeIn: 1,
                    move: .moveBy(x: CGFloat.random(in: -10...10), y: CGFloat.random(in: -4...8), duration: 4.5), wobble: 3, pulse: true)
        case 15:  // little wisps of cloud float past
            ambient("bloom_fx_wisp", at: CGPoint(x: c.x + hw, y: p.y), alpha: 0.75, life: 7, fadeIn: 0.8,
                    move: .moveBy(x: -hw * 2 - 20, y: CGFloat.random(in: -6...6), duration: 7), wobble: 2)
        default: break
        }
    }

    private func ambient(_ name: String, at p: CGPoint, alpha: CGFloat, life: Double, fadeIn: Double, move: SKAction,
                         wobble: CGFloat, pulse: Bool = false, flip: Bool = false, small: Bool = false, glow: CGFloat = 0) {
        let n = SKSpriteNode(texture: tex(name))
        n.position = p
        n.zPosition = glow > 0 ? 3960 : 2600   // night lights sit above the night tint
        n.alpha = 0
        if small { n.setScale(CGFloat.random(in: 0.5...1)) }
        if glow > 0 { n.setScale(glow); n.blendMode = .add }
        world.addChild(n)
        ambientCount += 1
        var acts: [SKAction] = [move,
                                .sequence([.fadeAlpha(to: alpha, duration: fadeIn), .wait(forDuration: max(0, life - fadeIn - 0.5)),
                                           .fadeOut(withDuration: 0.5)])]
        if wobble > 0 {
            let w = SKAction.sequence([.moveBy(x: 0, y: wobble, duration: 0.5), .moveBy(x: 0, y: -wobble, duration: 0.5)])
            w.timingMode = .easeInEaseOut
            acts.append(.repeat(w, count: Int(life) + 1))
        }
        if pulse {
            acts.append(.repeat(.sequence([.scale(by: 1.4, duration: 0.4), .scale(by: 1 / 1.4, duration: 0.4)]), count: Int(life / 0.8) + 1))
        }
        if flip {
            acts.append(.repeat(.sequence([.scaleX(to: -1, duration: 0), .wait(forDuration: 0.6), .scaleX(to: 1, duration: 0),
                                           .wait(forDuration: 0.6)]), count: Int(life / 1.2) + 1))
        }
        n.run(.sequence([.group(acts), .run { [weak self] in self?.ambientCount -= 1 }, .removeFromParent()]))
    }

    // MARK: - input

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        if miniLayer != nil {
            for t in touches { tapMini(t.location(in: cam)) }
            return
        }
        guard stickTouch == nil, let t = touches.first else { return }
        stickTouch = t
        stickOrigin = t.location(in: cam)
        stickStart = t.timestamp
        stickMoved = 0
        stickBase.position = stickOrigin
        stickKnob.position = .zero
        stickBase.isHidden = false
        stickBase.alpha = 0
        stickBase.run(.fadeIn(withDuration: 0.08))
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let t = stickTouch, touches.contains(t) else { return }
        let p = t.location(in: cam)
        var v = CGVector(dx: p.x - stickOrigin.x, dy: p.y - stickOrigin.y)
        let len = hypot(v.dx, v.dy)
        stickMoved = max(stickMoved, len)
        if len > stickR {
            // the base follows the thumb, so the stick never runs out
            let k = (len - stickR) / len
            stickOrigin.x += v.dx * k
            stickOrigin.y += v.dy * k
            stickBase.position = stickOrigin
            v = CGVector(dx: v.dx * stickR / len, dy: v.dy * stickR / len)
        }
        stickKnob.position = CGPoint(x: v.dx, y: v.dy)
        stickVec = CGVector(dx: v.dx / stickR, dy: v.dy / stickR)
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let t = stickTouch, touches.contains(t) else { return }
        if stickMoved < 10 && t.timestamp - stickStart < 0.35 { tap(t.location(in: world)) }
        else if stickMoved > 26 && t.timestamp - stickStart < 0.24 {
            // a quick flick: dash that way
            let k = stickKnob.position, l = max(0.01, hypot(k.x, k.y))
            dash(CGVector(dx: k.x / l, dy: k.y / l))
        }
        endStick()
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) { endStick() }

    private func endStick() {
        stickTouch = nil
        stickVec = .zero
        stickBase.run(.sequence([.fadeOut(withDuration: 0.1), .hide()]))
    }

    private func tap(_ p: CGPoint) {
        if fishing != nil { reelIn(); return }
        if tapWeakSpot(p) { return }
        // a tapped chest opens if the hero is close; otherwise say where to go
        if let i = chests.firstIndex(where: { hypot($0.node.position.x - p.x, $0.node.position.y + 6 - p.y) < 14 }) {
            let c = chests[i].node.position
            if hypot(c.x - heroPos.x, c.y - heroPos.y) < 40 { openChest(at: i) }
            else { floatText(tr("Подойди к сундуку"), at: CGPoint(x: c.x, y: c.y + 20), size: 6) }
            return
        }
        for (b, n) in buildingNodes.values where hypot(n.position.x - p.x, n.position.y + 7 - p.y) < 12 {
            game.panel = .building(b.kind)
            Sfx.play(.select)
            return
        }
        for (i, s) in signs where hypot(s.position.x - p.x, s.position.y + 8 - p.y) < 14 {
            let b = game.world.bridges[i]
            game.panel = .buy(game.owned.contains(b.a) ? b.b : b.a)
            Sfx.play(.select)
            return
        }
    }

    // MARK: - loop

    override func update(_ currentTime: TimeInterval) {
        guard built else { return }
        #if DEBUG
        qaFrameStart = CACurrentMediaTime()
        #endif
        let raw = last == 0 ? 1 / 60 : currentTime - last
        let dt = min(1 / 20, raw)
        last = currentTime
        now += dt
        if logFPS {
            // worst frame and frames over 25 ms show hitches the 2 s average hides
            fpsFrames += 1; fpsClock += raw; fpsWorst = max(fpsWorst, raw); if raw > 0.025 { fpsLong += 1 }; if raw > 0.0175 { fpsOver17 += 1 }
            if raw > 0.06 { print(String(format: "[slow] %.0f ms at %.1f s", raw * 1000, now)) }
            if fpsClock >= 2 {
                print(String(format: "[bloom] fps %.1f worst %.0f ms long %d nodes %d over17 %d", Double(fpsFrames) / fpsClock, fpsWorst * 1000, fpsLong, world.children.count, fpsOver17))
                fpsFrames = 0; fpsClock = 0; fpsWorst = 0; fpsLong = 0; fpsOver17 = 0
            }
        }
        // behind an open panel the world only idles: half the frame rate keeps the phone cool
        if let v = view {
            let fps = game.panel != nil ? 30 : 60
            if v.preferredFramesPerSecond != fps { v.preferredFramesPerSecond = fps }
        }
        if freeze > 0 {
            freeze -= dt
            if freeze <= 0 { world.speed = 1 }
            updateCamera(dt)
            return
        }
        if demo && fishing == nil { autopilot() }
        #if DEBUG
        qaTick(raw)
        defer { qaUpdateEnd = CACurrentMediaTime() }
        #endif
        updateFishing(dt)
        if flight != nil { updateFlight(dt) } else if miniLayer != nil { stickVec = .zero; vel = .zero } else { moveHero(dt) }
        mine(dt)
        updateDrops(dt)
        updateGolden(dt)
        updateHelpers(dt)
        checkChest()
        updateDig(dt)
        updateFoes(dt)
        updateDungeon(dt)
        updateChallenge(dt)
        updateFolk(dt)
        updatePet(dt)
        game.tick(dt: dt)
        game.tickCombo(now: now)
        updateCombo()
        updateGuide(dt)
        updateBiome(dt)
        updateEventPickups(dt)
        updateHappenings(dt)
        updateLife(dt)
        updatePlay(dt)
        updateIsles(dt)
        updateMini(dt)

        spawnTimer += dt
        if spawnTimer > game.respawnInterval {
            spawnTimer = 0
            respawnOne()
        }
        nearbyTimer += dt
        if nearbyTimer > 0.15 { nearbyTimer = 0; updateNearby() }
        saveTimer += dt
        if saveTimer > 10 {
            saveTimer = 0; game.save()
            // re-sync the particle count in case a node left without running its last action
            liveParticles = world.children.reduce(0) { $0 + ($1.name == "pt" ? 1 : 0) }
        }
        if game.tutorialIndex < 99, Int(saveTimer * 2) != Int((saveTimer - dt) * 2) { game.advanceTutorial() }

        updateCamera(dt)
    }

    private func hitStop(_ t: TimeInterval) {
        // only while standing and chopping: a stop under a moving finger reads as lag
        guard hypot(stickVec.dx, stickVec.dy) < 0.1 else { return }
        freeze = max(freeze, t)
        world.speed = 0
    }

    private func updateCamera(_ dt: TimeInterval) {
        let k = 1 - exp(-dt * 7)
        // in a boss fight look between the hero and the boss, so the slam ring stays on screen
        var target = CGPoint(x: heroPos.x, y: heroPos.y + 6)
        if let b = bossFoe, b.hp > 0 {
            target = CGPoint(x: heroPos.x + (b.pos.x - heroPos.x) * 0.45, y: heroPos.y + 6 + (b.pos.y - heroPos.y) * 0.3)
        }
        // the plaza is smaller than the screen: keep it framed instead of showing empty sky under it
        if carnival { target = carnCamTarget() }
        var c = CGPoint(x: cam.position.x + (target.x - cam.position.x) * k,
                        y: cam.position.y + (target.y - cam.position.y) * k)
        if shakeAmp > 0.05 {
            c.x += CGFloat.random(in: -shakeAmp...shakeAmp)
            c.y += CGFloat.random(in: -shakeAmp...shakeAmp)
            shakeAmp *= 0.85
        }
        cam.position = CGPoint(x: (c.x * zoom).rounded() / zoom, y: (c.y * zoom).rounded() / zoom)
    }

    private func moveHero(_ dt: TimeInterval) {
        let len = fainted ? 0 : hypot(stickVec.dx, stickVec.dy)
        // ease towards the stick: quick to start (about 0.1 s), a touch softer to stop
        let speed: CGFloat = 54 * game.runSpeed * windBoost * (riding ? 1.45 : 1) * min(1, len * 1.35)
        let want = len > 0.15 ? CGVector(dx: stickVec.dx / len * speed, dy: stickVec.dy / len * speed) : .zero
        // tundra ice: the hero keeps sliding and turns slowly
        let onIce = !iceCells.isEmpty && iceCells.contains(heroCell) && !riding
        let ease = 1 - exp(-CGFloat(dt) * (onIce ? 2.4 : (len > 0.15 ? 22 : 16)))
        if dashLeft > 0 {
            dashLeft -= dt
            vel = CGVector(dx: dashDir.dx * 175, dy: dashDir.dy * 175)
            dashTrail(dt)
        } else {
            vel.dx += (want.dx - vel.dx) * ease
            vel.dy += (want.dy - vel.dy) * ease
        }
        if len <= 0.15, hypot(vel.dx, vel.dy) < (onIce ? 0.6 : 2) { vel = .zero }
        if onIce { iceTrail(dt) }
        if dashLeft > 0 { dashIntoIce() }
        let moving = hypot(vel.dx, vel.dy) > 6
        animClock += dt
        // a slight lean into the run, back upright when standing
        let lean: CGFloat = moving ? -facing * min(1, hypot(vel.dx, vel.dy) / 60) * 0.08 : 0
        heroSprite.zRotation += (lean - heroSprite.zRotation) * min(1, CGFloat(dt) * 14)
        if moving {
            Sfx.footstep()
            let d = CGVector(dx: vel.dx * CGFloat(dt), dy: vel.dy * CGFloat(dt))
            var p = heroPos
            let px = CGPoint(x: p.x + d.dx, y: p.y)
            if canStand(px) { p = px }
            let py = CGPoint(x: p.x, y: p.y + d.dy)
            if canStand(py) { p = py }
            heroPos = p
            if abs(stickVec.dx) > 0.2 { facing = stickVec.dx > 0 ? 1 : -1 }
            else if len <= 0.15, abs(vel.dx) > 4 { facing = vel.dx > 0 ? 1 : -1 }
            // walking up the screen shows the hero's back
            if vel.dy > abs(vel.dx) * 0.9 { facingUp = true } else if vel.dy < 0 || abs(vel.dx) > vel.dy * 1.2 { facingUp = false }
            pickNode.zPosition = facingUp ? -1 : 1
            let f = Int(animClock * 10) % 4
            heroSprite.texture = tex(game.heroPrefix + (facingUp ? "back_" : "") + (riding ? "idle_0" : "run_\(f)"))
            if riding { mountNode.texture = tex("bloom_mount_run_\(Int(animClock * 12) % 4)") }
            collectFlowers()
            dustClock += dt
            if dustClock > 0.17 {
                dustClock = 0
                let d = SKSpriteNode(texture: tex("bloom_fx_puff"))
                d.position = CGPoint(x: heroPos.x - facing * 3, y: heroPos.y)
                d.zPosition = 500 - heroPos.y + 1
                d.setScale(0.5)
                d.alpha = 0.7
                world.addChild(d)
                d.run(.sequence([.group([.moveBy(x: -facing * 3, y: 2, duration: 0.3), .scale(to: 0.15, duration: 0.3),
                                         .fadeOut(withDuration: 0.3)]), .removeFromParent()]))
            }
        } else {
            // working (swing or dig) turns the hero to face the camera, so the tool shows in front
            let working = swinging || digging
            heroSprite.texture = tex(game.heroPrefix + (facingUp && !working ? "back_idle_0" : (Int(animClock * 2) % 2 == 0 ? "idle_0" : "idle_1")))
            if working { facingUp = false; pickNode.zPosition = 1 }
        }
        heroSprite.xScale = facing
        updateRide(dt, moving: moving)
        hero.position = CGPoint(x: (heroPos.x * zoom).rounded() / zoom, y: (heroPos.y * zoom).rounded() / zoom)
        hero.zPosition = 500 - heroPos.y
    }

    private func canStand(_ p: CGPoint) -> Bool {
        for o in [CGPoint(x: -3.5, y: 0), CGPoint(x: 3.5, y: 0), CGPoint(x: 0, y: -1.5), CGPoint(x: 0, y: 3)] {
            let c = Cell(x: Int(floor((p.x + o.x) / T)), y: Int(floor((p.y + o.y) / T)))
            if !land.contains(c) { return false }
        }
        let hc = Cell(x: Int(floor(p.x / T)), y: Int(floor(p.y / T)))
        for dx in -1...1 {
            for dy in -1...1 {
                let c = Cell(x: hc.x + dx, y: hc.y + dy)
                if res[c] != nil || buildingNodes[c] != nil {
                    let b = basePoint(c)
                    let r: CGFloat = buildingNodes[c] != nil ? 7 : 5.5
                    let dNew = hypot(p.x - b.x, (p.y - b.y - 1) * 1.4)
                    let dOld = hypot(heroPos.x - b.x, (heroPos.y - b.y - 1) * 1.4)
                    // never trap the hero inside something that popped up on top of them
                    if dNew < r && dNew <= dOld { return false }
                }
            }
        }
        return true
    }

    private func collectFlowers() {
        let hc = heroCell
        for dx in -1...1 {
            for dy in -1...1 {
                let c = Cell(x: hc.x + dx, y: hc.y + dy)
                guard let f = flowers[c], hypot(f.position.x - heroPos.x, f.position.y - heroPos.y - 4) < 8 else { continue }
                flowers[c] = nil
                f.removeAllActions()
                f.run(.sequence([.group([.moveTo(y: f.position.y + 8, duration: 0.2), .fadeOut(withDuration: 0.2)]), .removeFromParent()]))
                for _ in 0..<5 { petal(at: f.position) }
                game.add(.flower, 1)
                game.gainXP(game.hasT("b3") ? 6 : 1)
                showPickup("flower", sprite: BItem.flower.sprite, amount: 1, color: UIColor(red: 1, green: 0.7, blue: 0.8, alpha: 1))
                Sfx.playThrottled(.sparkle, gap: 0.1, volume: 0.6)
                buzz(light)
            }
        }
    }

    private func target() -> Res? {
        var best: Res?
        var bestScore = CGFloat.greatestFiniteMagnitude
        let hc = heroCell
        for dx in -2...2 {
            for dy in -2...2 {
                guard let r = res[Cell(x: hc.x + dx, y: hc.y + dy)] else { continue }
                let b = r.node.position
                let d = hypot(b.x - heroPos.x, b.y - heroPos.y)
                guard d < 17 else { continue }
                let ahead = (b.x - heroPos.x) * facing > 0 ? -3 : 0
                let score = d + CGFloat(ahead)
                if score < bestScore { bestScore = score; best = r }
            }
        }
        return best
    }

    private func mine(_ dt: TimeInterval) {
        hitTimer += dt
        if fishing != nil { return }
        guard !swinging, !digging, hitTimer >= 0.3, !fainted else { return }
        if let f = nearestFoe(within: 17) { swingAt(f); return }
        guard let r = target() else { return }
        if r.kind == .pond {
            // ponds are fished, not hit: stand still next to one and the cast starts
            if stickVec == .zero, now > fishCooldown { startFishing(r) }
            return
        }
        hitTimer = 0
        swinging = true
        // the right tool for the job: an axe on trees once you have one
        let tool = r.kind.isTree && game.axeTier > 0 ? "bloom_axe_\(game.axeTier)" : "bloom_pick_\(game.pickTier)"
        if heldTool != tool { heldTool = tool; pickNode.texture = tex(tool); pickNode.size = pickNode.texture!.size() }
        if abs(r.node.position.x - heroPos.x) > 2 { facing = r.node.position.x > heroPos.x ? 1 : -1 }
        heroSprite.xScale = facing
        pickNode.run(.sequence([
            .rotate(toAngle: 0.9, duration: 0.07),
            .rotate(toAngle: -1.5, duration: 0.06),
            .run { [weak self] in self?.hit(r) },
            .rotate(toAngle: -0.5, duration: 0.12),
            .run { [weak self] in self?.swinging = false },
        ]))
        heroSprite.run(.sequence([.scaleY(to: 0.9, duration: 0.06), .scaleY(to: 1, duration: 0.1)]))
    }

    private func hit(_ r: Res) {
        guard res[r.cell] === r else { return }
        let mult = game.registerHit(now: now)
        // the daily challenge: the same hit for everyone, so the board measures skill, not upgrades
        let crit = Double.random(in: 0..<1) < (chActive ? 0.1 : game.critChance) + 0.02 * Double(mult - 1)
        let base = chActive ? BloomChallenge.damage : game.damage + (r.kind.isTree ? game.axeBonus : 0)
        let dmg = crit ? base * 2 + 1 : base
        if crit { critFX(r) }
        heroHits += 1
        if game.hasT("d5"), !chActive, heroHits % 15 == 0 { quake(dmg: dmg, mult: mult) }
        applyHit(r, dmg: dmg, mult: mult, dir: facing)
        if res[r.cell] === r { maybeWeakSpot(r, dmg: dmg) }
    }

    private var heroHits = 0
    private var lastCollectFX: TimeInterval = 0

    /// Talent "Землетряс": a ring that hits everything around the hero.
    private func quake(dmg: Int, mult: Int) {
        let ring = ringSprite(diameter: 8, color: UIColor(red: 1, green: 0.8, blue: 0.4, alpha: 0.9))
        ring.position = CGPoint(x: heroPos.x, y: heroPos.y + 2)
        ring.zPosition = 2600
        world.addChild(ring)
        ring.run(.sequence([.group([.scale(to: 7, duration: 0.3), .fadeOut(withDuration: 0.3)]), .removeFromParent()]))
        shake(3.5)
        buzz(heavy)
        Sfx.play(.boss, volume: 0.5)
        let hc = heroCell
        var hits: [Res] = []
        for dx in -2...2 {
            for dy in -2...2 {
                if let r = res[Cell(x: hc.x + dx, y: hc.y + dy)],
                   hypot(r.node.position.x - heroPos.x, r.node.position.y - heroPos.y) < 28 { hits.append(r) }
            }
        }
        for r in hits { applyHit(r, dmg: dmg, mult: mult, dir: r.node.position.x > heroPos.x ? 1 : -1) }
    }

    private func critFX(_ r: Res) {
        let p = CGPoint(x: r.node.position.x, y: r.node.position.y + r.node.size.height * 0.6)
        let l = textSprite(tr("КРИТ!"), size: 7, color: UIColor(red: 1, green: 0.85, blue: 0.2, alpha: 1))
        l.position = CGPoint(x: p.x, y: p.y + 6)
        l.zPosition = 3200
        world.addChild(l)
        let s0 = l.xScale
        l.setScale(s0 * 2.2)
        l.zRotation = CGFloat.random(in: -0.15...0.15)
        l.run(.sequence([.scale(to: s0 * 0.9, duration: 0.09), .scale(to: s0, duration: 0.06),
                         .group([.moveBy(x: 0, y: 10, duration: 0.5), .sequence([.wait(forDuration: 0.3), .fadeOut(withDuration: 0.2)])]),
                         .removeFromParent()]))
        let flash = SKSpriteNode(texture: tex("bloom_fx_puff"))
        flash.position = p
        flash.zPosition = 3150
        flash.color = UIColor(red: 1, green: 0.95, blue: 0.6, alpha: 1)
        flash.colorBlendFactor = 1
        world.addChild(flash)
        flash.run(.sequence([.group([.scale(to: 5, duration: 0.16), .fadeOut(withDuration: 0.16)]), .removeFromParent()]))
        for _ in 0..<10 { spark(at: p, spread: 22) }
        shake(2.6)
        hitStop(0.03)
        buzz(heavy)
        Sfx.play(.skill, volume: 0.7)
    }

    private func applyHit(_ r: Res, dmg: Int, mult: Int, dir: CGFloat) {
        guard res[r.cell] === r else { return }
        let facing = dir
        r.hp -= dmg
        let hp = CGPoint(x: r.node.position.x - facing * 3, y: r.node.position.y + r.node.size.height * 0.45)
        r.node.removeAction(forKey: "hit")
        r.node.run(.sequence([
            .group([.scaleX(to: 1.2, y: 0.84, duration: 0.045), .moveBy(x: facing * 1.6, y: 0, duration: 0.045)]),
            .group([.scaleX(to: 0.94, y: 1.08, duration: 0.07), .moveBy(x: -facing * 1.6, y: 0, duration: 0.07)]),
            .scale(to: 1, duration: 0.08),
        ]), withKey: "hit")
        // one bright frame on every hit: the eye reads it as contact
        r.node.run(.sequence([.colorize(with: .white, colorBlendFactor: r.golden ? 0.4 : 0.75, duration: 0),
                              .colorize(with: r.golden ? Self.goldTint : .white, colorBlendFactor: r.golden ? 0.55 : 0, duration: 0.1)]), withKey: "flash")
        for _ in 0..<3 { spark(at: hp) }
        for _ in 0..<3 {
            particle(r.kind.isStone ? "bloom_fx_chip" : "bloom_fx_leaf", at: hp,
                     v: CGVector(dx: CGFloat.random(in: -16...16), dy: CGFloat.random(in: 6...20)), life: 0.5)
        }
        if now - hitHaptic > 0.08 { buzz(light, 0.6); hitHaptic = now }
        Sfx.playThrottled(Sfx.gatherSound(r.kind), gap: 0.06, volume: 0.6)
        if r.hp <= 0 {
            destroy(r, mult: mult, dir: dir)
        } else {
            showBar(r)
        }
    }

    private func showBar(_ r: Res) {
        let w: CGFloat = 12
        if r.bar == nil {
            let bg = SKSpriteNode(color: UIColor(red: 0.17, green: 0.14, blue: 0.25, alpha: 1), size: CGSize(width: w + 2, height: 3))
            bg.anchorPoint = CGPoint(x: 0, y: 0.5)
            bg.position = CGPoint(x: -w / 2 - 1, y: r.node.size.height - 1)
            bg.zPosition = 10
            let fill = SKSpriteNode(color: UIColor(red: 1, green: 0.42, blue: 0.29, alpha: 1), size: CGSize(width: w, height: 1))
            fill.anchorPoint = CGPoint(x: 0, y: 0.5)
            fill.position = CGPoint(x: 1, y: 0)
            fill.name = "fill"
            bg.addChild(fill)
            r.node.addChild(bg)
            r.bar = bg
        }
        if r.kind.isStone {
            let ratio = CGFloat(r.hp) / CGFloat(r.kind.hp)
            let stage = ratio < 0.34 ? 2 : (ratio < 0.67 ? 1 : 0)
            if stage > 0, r.node.childNode(withName: "crack\(stage)") == nil {
                r.node.childNode(withName: "crack\(stage - 1)")?.removeFromParent()
                let ck = SKSpriteNode(texture: tex("bloom_crack_\(stage)"))
                ck.anchorPoint = r.node.anchorPoint
                ck.name = "crack\(stage)"
                ck.zPosition = 1
                r.node.addChild(ck)
            }
        }
        if let f = r.bar?.childNode(withName: "fill") as? SKSpriteNode {
            f.run(.resize(toWidth: max(1, w * CGFloat(r.hp) / CGFloat(r.kind.hp)), duration: 0.08))
        }
    }

    private func destroy(_ r: Res, mult: Int, dir: CGFloat = 1) {
        res[r.cell] = nil
        let p = r.node.position
        r.node.removeAllActions()
        r.bar?.removeFromParent()
        if r.kind.isTree {
            // trees tip over away from the hero and land with a thump
            r.node.zPosition = 500 - p.y + 1
            let fall = SKAction.rotate(toAngle: -dir * 1.5, duration: 0.3)
            fall.timingMode = .easeIn
            r.node.run(.sequence([fall,
                                  .run { [weak self] in
                                      guard let self else { return }
                                      self.puff(at: CGPoint(x: p.x + dir * 14, y: p.y), n: 7)
                                      self.shake(1.6)
                                      self.buzz(self.light, 0.7)
                                      self.toppleInto(from: r.cell, dir: dir)
                                  },
                                  .group([.fadeOut(withDuration: 0.25), .moveBy(x: 0, y: -2, duration: 0.25)]),
                                  .removeFromParent()]))
        } else {
            // stones and bushes swell for a frame, then burst
            r.node.run(.sequence([.scale(to: 1.18, duration: 0.04),
                                  .group([.scale(to: 0.1, duration: 0.1), .fadeOut(withDuration: 0.1)]), .removeFromParent()]))
        }
        r.shadow.run(.sequence([.fadeOut(withDuration: 0.2), .removeFromParent()]))
        puff(at: p, n: 9)
        shake(r.golden ? 3 : 1.8)
        hitStop(r.golden ? 0.05 : 0.025)
        if r.kind.isTree {
            let st = SKSpriteNode(texture: tex(r.kind.stump))
            st.anchorPoint = CGPoint(x: 0.5, y: 2 / 10)
            st.position = p
            st.zPosition = 500 - p.y - 0.5
            world.addChild(st)
            st.run(.sequence([.wait(forDuration: 6), .fadeOut(withDuration: 0.6), .removeFromParent()]))
            for _ in 0..<10 {
                particle("bloom_fx_leaf", at: CGPoint(x: p.x, y: p.y + 14),
                         v: CGVector(dx: CGFloat.random(in: -26...26), dy: CGFloat.random(in: 4...26)), life: 0.8)
            }
        } else if r.kind.isStone {
            for _ in 0..<8 {
                particle("bloom_fx_chip", at: CGPoint(x: p.x, y: p.y + 5),
                         v: CGVector(dx: CGFloat.random(in: -28...28), dy: CGFloat.random(in: 8...30)), life: 0.6)
            }
        }
        buzz(medium)
        Sfx.playThrottled(r.kind.isTree ? .fall : .poof, gap: 0.08, volume: 0.7)
        if r.island == Self.challengeIsland { challengeScored(r, mult: mult, at: p); return }
        let bonus = r.golden ? 5 : 1
        for (item, n) in game.roll(r.kind, mult: mult) { emit(item, n * bonus, from: p, maxPieces: r.golden ? 8 : 4, spread: r.golden ? 20 : 12) }
        let c = game.rollCoins(r.kind, mult: mult) * bonus + (r.golden ? 10 : 0)
        if c > 0 { emit(nil, c, from: p, maxPieces: r.golden ? 8 : 4, spread: r.golden ? 20 : 12) }
        if r.golden {
            for _ in 0..<16 { spark(at: CGPoint(x: p.x, y: p.y + 8), spread: 26, gold: true) }
            Sfx.play(.victory, volume: 0.6)
        }
        happeningMeter += 1
        game.gainXP(r.kind.xp)
        game.gathered(r.kind)
        if let (f, isNew) = game.rollFind(r.kind) { findFX(f, isNew: isNew, at: p) }
    }

    private func emit(_ item: BItem?, _ total: Int, from p: CGPoint, maxPieces: Int = 4, spread: CGFloat = 12) {
        let pieces = min(total, maxPieces)
        var left = total
        for i in 0..<pieces {
            let amount = i == pieces - 1 ? left : max(1, total / pieces)
            left -= amount
            let n = SKSpriteNode(texture: tex(item?.sprite ?? "bloom_item_coin"))
            n.setScale(0.75)
            n.zPosition = 2200
            n.position = p
            world.addChild(n)
            let a = CGFloat.random(in: 0..<(2 * .pi))
            let dist = CGFloat.random(in: 5...spread)
            let dest = CGPoint(x: p.x + cos(a) * dist, y: p.y + sin(a) * dist * 0.6)
            let up = CGFloat.random(in: 10...16)
            let dur = 0.38
            n.run(.customAction(withDuration: dur) { node, t in
                let k = t / CGFloat(dur)
                node.position = CGPoint(x: p.x + (dest.x - p.x) * k, y: p.y + (dest.y - p.y) * k + up * 4 * k * (1 - k))
            })
            let hop = up * 0.3
            n.run(.sequence([.wait(forDuration: dur), .scaleX(to: 0.95, y: 0.55, duration: 0.04), .scale(to: 0.75, duration: 0.06),
                             .moveBy(x: 0, y: hop, duration: 0.09), .moveBy(x: 0, y: -hop, duration: 0.09),
                             .scaleX(to: 0.85, y: 0.65, duration: 0.03), .scale(to: 0.75, duration: 0.05)]))
            drops.append(DropNode(node: n, item: item, amount: amount, readyAt: now + dur + 0.32))
        }
    }

    private func updateDrops(_ dt: TimeInterval) {
        guard !drops.isEmpty else { return }
        var keep: [DropNode] = []
        for d in drops {
            if now < d.readyAt { keep.append(d); continue }
            let dx = heroPos.x - d.node.position.x, dy = heroPos.y + 6 - d.node.position.y
            let dist = hypot(dx, dy)
            if dist < 4 {
                collect(d)
                continue
            }
            if dist < 110 {
                d.speed = min(260, d.speed + 520 * CGFloat(dt))
                let step = min(dist, d.speed * CGFloat(dt))
                d.node.position.x += dx / dist * step
                d.node.position.y += dy / dist * step
            }
            keep.append(d)
        }
        drops = keep
    }

    /// One rolling "+N [icon]" per item kind above the hero, so fast pickups
    /// add up instead of piling labels on top of each other.
    private var pickupLabels: [String: (node: SKNode, total: Int, at: TimeInterval)] = [:]

    private func showPickup(_ key: String, sprite: String, amount: Int, color: UIColor) {
        // still on screen: bump the number in place instead of building a new label
        if let old = pickupLabels[key], now - old.at < 0.6, old.node.parent != nil,
           let l = old.node.childNode(withName: "n") {
            let total = old.total + amount
            let fresh = textSprite("+\(total)", size: 5.5, color: color, alignLeft: true, glyphs: true)
            fresh.name = "n"
            fresh.position = l.position
            l.removeFromParent()
            old.node.addChild(fresh)
            old.node.removeAllActions()
            old.node.alpha = 1
            old.node.setScale(1)
            old.node.run(.sequence([.scale(to: 1.12, duration: 0.05), .scale(to: 1, duration: 0.05),
                                    .wait(forDuration: 0.45),
                                    .group([.moveBy(x: 0, y: 6, duration: 0.25), .fadeOut(withDuration: 0.25)]), .removeFromParent()]))
            pickupLabels[key] = (old.node, total, now)
            return
        }
        let total = amount
        let slot = CGFloat(pickupLabels.filter { $0.key != key && now - $0.value.at < 0.6 }.count)
        let n = SKNode()
        n.position = CGPoint(x: 0, y: 37 + slot * 9)   // above the combo "×N" at y 26, never on it
        n.zPosition = 3000
        let ic = SKSpriteNode(texture: tex(sprite))
        ic.setScale(0.6)
        ic.position = CGPoint(x: -6, y: 2.5)
        n.addChild(ic)
        let l = textSprite("+\(total)", size: 5.5, color: color, alignLeft: true, glyphs: true)
        l.name = "n"
        l.position = CGPoint(x: -1.5, y: 0)
        n.addChild(l)
        hero.addChild(n)
        n.setScale(0.6)
        n.run(.sequence([.scale(to: 1.15, duration: 0.07), .scale(to: 1, duration: 0.07),
                         .wait(forDuration: 0.45),
                         .group([.moveBy(x: 0, y: 6, duration: 0.25), .fadeOut(withDuration: 0.25)]), .removeFromParent()]))
        pickupLabels[key] = (n, total, now)
    }

    private func collect(_ d: DropNode) {
        d.node.removeFromParent()
        if let i = d.item {
            game.add(i, d.amount)
            showPickup(i.rawValue, sprite: i.sprite, amount: d.amount, color: .white)
        } else {
            game.addCoins(d.amount)
            showPickup("coin", sprite: "bloom_item_coin", amount: d.amount, color: UIColor(red: 1, green: 0.85, blue: 0.3, alpha: 1))
        }
        if d.item != nil { Sfx.playThrottled(Sfx.pickup(combo: game.comboStep), gap: 0.05, volume: 0.6) }
        else { Sfx.playThrottled(.coin, gap: 0.05, volume: 0.45) }
        if now - lastCollectFX > 0.08 {
            lastCollectFX = now
            particle("bloom_fx_spark", at: CGPoint(x: heroPos.x + CGFloat.random(in: -3...3), y: heroPos.y + 10),
                     v: CGVector(dx: CGFloat.random(in: -8...8), dy: 14), life: 0.35, gravity: false)
        }
        heroSprite.run(.sequence([.scaleY(to: 1.1, duration: 0.04), .scaleY(to: 1, duration: 0.06)]))
    }

    private func updateCombo() {
        let step = game.comboStep
        if game.combo >= BloomContent.hitsPerStep {
            let text = "×\(step)"
            if comboLabel == nil || comboLabel?.name != text {
                comboLabel?.removeFromParent()
                let l = textSprite(text, size: 7, color: UIColor(red: 1, green: 0.82, blue: 0.25, alpha: 1), glyphs: true)
                l.name = text
                l.zPosition = 3100
                hero.addChild(l)
                comboLabel = l
                let s0 = 1 / zoom
                l.setScale(s0 * 0.3)
                l.run(.sequence([.scale(to: s0 * 1.5, duration: 0.1), .scale(to: s0, duration: 0.1)]))
                if step > 1 {
                    for _ in 0..<8 { spark(at: CGPoint(x: heroPos.x, y: heroPos.y + 24), spread: 14) }
                    Sfx.play(.speedup, volume: 0.6)
                }
            }
            comboLabel?.position = CGPoint(x: 0, y: 26)
        } else if let l = comboLabel {
            comboLabel = nil
            l.run(.sequence([.fadeOut(withDuration: 0.2), .removeFromParent()]))
        }
    }

    private func respawnOne() {
        if chests.isEmpty, now >= chestFreeAt, Double.random(in: 0..<1) < game.chestChance {
            chestFreeAt = now + BloomBalance.shared.chestCooldown
            spawnChest()
        }
        let owned = game.owned.sorted()
        let counts = Dictionary(grouping: res.values, by: { $0.island }).mapValues(\.count)
        let candidates = owned.filter { (counts[$0] ?? 0) < game.island($0).cap }
        guard let id = candidates.randomElement() else { return }
        let free = cells(of: id).filter { freeCell($0) && hypot(basePoint($0).x - heroPos.x, basePoint($0).y - heroPos.y) > 20 }
        guard let c = free.randomElement() else { return }
        spawn(randomKind(id), at: c, island: id, delay: 0)
        // now and then a golden one grows back on its own: a little jackpot to spot
        if Double.random(in: 0..<1) < 0.012, let r = res[c], r.kind != .pond { makeGolden(r) }
        for _ in 0..<4 { petal(at: basePoint(c)) }
        flowerTimer += 1
        if flowerTimer >= 4, let f = cells(of: id).filter(freeCell).randomElement() {
            flowerTimer = 0
            if flowers.count < game.owned.count * 3 * game.flowerFactor { addFlower(f, delay: 0) }
        }
    }

    private func updateNearby() {
        if carnival || miniId != nil {
            let n = miniId != nil ? nil : carnivalNearby()
            if n != game.nearby { game.nearby = n }
            return
        }
        var n: BloomGame.Nearby?
        var best: CGFloat = 22
        if let b = homeBalloon, hypot(b.position.x - heroPos.x, b.position.y - heroPos.y) < 24 { n = .balloon; best = 20 }
        // the dive wins over whatever stands farther away than the bubbles (a waystone on the reef shore)
        if let d = diveSpots.filter({ now >= $0.readyAt }).map({ hypot($0.node.position.x - heroPos.x, $0.node.position.y - heroPos.y) }).min(), d < 24 {
            n = .dive; best = d
        }
        for (b, node) in buildingNodes.values {
            let d = hypot(node.position.x - heroPos.x, node.position.y - heroPos.y)
            if d < best { best = d; n = .building(b.kind) }
        }
        if let c = nearestCave(within: min(best, 24)) {
            best = 24
            n = .dungeon(c)
        }
        if let f = nearestFolk(within: min(best, 22)) {
            best = 22
            n = .islander(f)
        }
        for (i, h) in hutNodes where !h.node.isHidden {
            let d = hypot(h.node.position.x - heroPos.x, h.node.position.y - heroPos.y)
            if d < min(best, 22) { best = d; n = .hut(i) }
        }
        if game.waystonesUnlocked {
            for (i, w) in stoneNodes {
                let d = hypot(w.node.position.x - heroPos.x, w.node.position.y - heroPos.y)
                if d < min(best, 20) { best = d; n = .waystone(i) }
            }
        }
        if let m = merchant, hypot(m.node.position.x - heroPos.x, m.node.position.y - heroPos.y) < min(best, 24) {
            best = hypot(m.node.position.x - heroPos.x, m.node.position.y - heroPos.y); n = .merchant
        }
        // an island sign wins when it is closer than the building (or the building is a bit far)
        best = n == nil ? 26 : min(26, best + 6)
        do {
            for (i, s) in signs {
                let d = hypot(s.position.x - heroPos.x, s.position.y - heroPos.y)
                if d < best {
                    best = d
                    let b = game.world.bridges[i]
                    n = .island(game.owned.contains(b.a) ? b.b : b.a)
                }
            }
        }
        if n != game.nearby {
            game.nearby = n
            if case .island(let id) = n, game.level >= 6, game.coins * 2 < game.islandPrice(id) { game.triggerOffer("island") }
        }
    }

    // MARK: - treasure chests

    /// Several can be out at once (talent, rewards, random spawn); each opens on its own.
    private var chests: [(cell: Cell, node: SKSpriteNode)] = []

    private func spawnChest(near: Bool = false) {
        let owned = game.owned.sorted()
        var cands: [Cell] = []
        for id in owned { cands += cells(of: id).filter(freeCell) }
        cands = cands.filter { hypot(basePoint($0).x - heroPos.x, basePoint($0).y - heroPos.y) > (near ? 16 : 30) }
        if near { cands = cands.filter { hypot(basePoint($0).x - heroPos.x, basePoint($0).y - heroPos.y) < 70 } }
        // keep it off the HUD: under the top bar, the right-hand buttons or the hotbar a tap
        // lands on the button instead of the chest
        let clear = cands.filter { !underHUD(basePoint($0)) }
        guard let c = (clear.isEmpty ? cands : clear).randomElement() else { return }
        let n = SKSpriteNode(texture: tex("bloom_chest_closed"))
        n.anchorPoint = CGPoint(x: 0.5, y: 2 / 16)
        let p = basePoint(c)
        n.position = p
        n.zPosition = 500 - p.y
        world.addChild(n)
        pop(n, delay: 0)
        n.run(.repeatForever(.sequence([.wait(forDuration: 1.2), .scaleX(to: 1.12, y: 0.9, duration: 0.08),
                                        .scaleX(to: 0.95, y: 1.1, duration: 0.08), .scale(to: 1, duration: 0.1)])), withKey: "wiggle")
        n.run(.repeatForever(.sequence([.run { [weak self] in
            self?.particle("bloom_fx_spark", at: CGPoint(x: p.x + CGFloat.random(in: -6...6), y: p.y + CGFloat.random(in: 4...12)),
                           v: CGVector(dx: 0, dy: 8), life: 0.6, gravity: false)
        }, .wait(forDuration: 0.25)])))
        chests.append((c, n))
        #if DEBUG
        print("[chest] spawned, \(chests.count) out")
        #endif
        for _ in 0..<8 { spark(at: CGPoint(x: p.x, y: p.y + 6), spread: 16, gold: false) }
        Sfx.play(.sparkle, volume: 0.6)
    }

    /// True when a world point shows under the SwiftUI HUD (top bar and goal, the right
    /// column of round buttons, the build button and hotbar) with the camera where it is now.
    private func underHUD(_ p: CGPoint) -> Bool {
        guard let v = view else { return false }
        let q = convertPoint(toView: world.convert(CGPoint(x: p.x, y: p.y + 8), to: self))
        let w = v.bounds.width, h = v.bounds.height
        return q.y < 210 || q.y > h - 220 || q.x < 28 || q.x > w - 28 || (q.x > w - 120 && q.y < 440)
    }

    private func checkChest() {
        guard let i = chests.firstIndex(where: { hypot($0.node.position.x - heroPos.x, $0.node.position.y - heroPos.y) < 14 }) else { return }
        openChest(at: i)
    }

    private func openChest(at i: Int) {
        let ch = chests.remove(at: i)
        #if DEBUG
        print("[chest] opened, \(chests.count) left")
        #endif
        let n = ch.node
        let p = n.position
        n.removeAllActions()
        n.run(.sequence([
            .scaleX(to: 1.3, y: 0.75, duration: 0.08), .scaleX(to: 0.9, y: 1.2, duration: 0.08),
            .run { [weak self] in
                guard let self else { return }
                n.texture = self.tex("bloom_chest_open")
                let loot = self.game.openChest()
                self.emit(nil, loot.coins, from: CGPoint(x: p.x, y: p.y + 6), maxPieces: 12, spread: 22)
                for (i, k) in loot.items { self.emit(i, k, from: CGPoint(x: p.x, y: p.y + 6), maxPieces: 3, spread: 20) }
                for _ in 0..<24 { self.spark(at: CGPoint(x: p.x, y: p.y + 10), spread: 30, gold: true) }
                self.shake(3)
                self.buzz(self.heavy)
                self.floatText(tr("Сундук!"), at: CGPoint(x: p.x, y: p.y + 22), color: UIColor(red: 1, green: 0.85, blue: 0.3, alpha: 1), size: 7, rise: 14)
            },
            .scale(to: 1, duration: 0.12),
            .wait(forDuration: 2.5), .fadeOut(withDuration: 0.4), .removeFromParent(),
        ]))
    }

    // MARK: - album finds

    private func findFX(_ id: String, isNew: Bool, at p: CGPoint) {
        let n = SKSpriteNode(texture: tex("bloom_find_" + id))
        n.position = CGPoint(x: p.x, y: p.y + 8)
        n.zPosition = 3300
        world.addChild(n)
        let glow = SKSpriteNode(texture: tex("bloom_fx_puff"))
        glow.color = isNew ? UIColor(red: 0.8, green: 0.5, blue: 1, alpha: 1) : UIColor(red: 1, green: 0.85, blue: 0.4, alpha: 1)
        glow.colorBlendFactor = 1
        glow.setScale(3)
        glow.alpha = 0.6
        glow.zPosition = -1
        n.addChild(glow)
        glow.run(.repeatForever(.sequence([.scale(to: 3.8, duration: 0.3), .scale(to: 3, duration: 0.3)])))
        n.setScale(0.2)
        n.run(.sequence([
            .group([.moveBy(x: 0, y: 18, duration: 0.35), .scale(to: 1.6, duration: 0.35)]),
            .wait(forDuration: 0.7),
            .group([.move(to: CGPoint(x: heroPos.x, y: heroPos.y + 10), duration: 0.3), .scale(to: 0.4, duration: 0.3)]),
            .removeFromParent(),
        ]))
        floatText(isNew ? tr("НАХОДКА!") : "+\(BloomAlbum.duplicateCoins)", at: CGPoint(x: p.x, y: p.y + 34),
                  color: isNew ? UIColor(red: 0.85, green: 0.65, blue: 1, alpha: 1) : UIColor(red: 1, green: 0.85, blue: 0.3, alpha: 1), size: 6.5, rise: 10)
        for _ in 0..<16 { spark(at: CGPoint(x: p.x, y: p.y + 20), spread: 24) }
        buzz(heavy)
        Sfx.play(isNew ? .chest : .coin)
    }

    // MARK: - happenings: small events that the farm's own work sets off
    // Every break, craft and new island fills a meter; when it tips over, something
    // happens by itself near the hero. No buttons, nothing to accept: just a reward.

    private static let goldTint = UIColor(red: 1, green: 0.82, blue: 0.25, alpha: 1)
    private var happeningMeter = 0
    private var happeningAt = Int.random(in: 14...22)
    private var windLeft: TimeInterval = 0
    private var windBoost: CGFloat { windLeft > 0 ? 1.4 : 1 }
    private var windClock: TimeInterval = 0
    private var lastHappening = ""

    private func updateHappenings(_ dt: TimeInterval) {
        guard !chActive else { return }
        if windLeft > 0 {
            windLeft -= dt
            windClock += dt
            if windClock > 0.12 {
                windClock = 0
                particle("bloom_fx_leaf", at: CGPoint(x: heroPos.x - facing * 6, y: heroPos.y + CGFloat.random(in: 2...14)),
                         v: CGVector(dx: -facing * CGFloat.random(in: 20...34), dy: CGFloat.random(in: -4...6)), life: 0.5, gravity: false)
            }
        }
        guard !away else { return }
        guard happeningMeter >= happeningAt, fishing == nil, goldenLeft <= 0, !away else { return }
        happeningMeter = 0
        happeningAt = Int.random(in: 18...30)
        var pool = ["flock", "golden", "coins", "wind", "meteor", "treasure", "thief", "thief", "merchant"]
        if thief != nil { pool.removeAll { $0 == "thief" } }
        if merchant != nil || game.level < 3 { pool.removeAll { $0 == "merchant" } }
        pool.removeAll { $0 == lastHappening }
        if !chests.isEmpty { pool.removeAll { $0 == "treasure" } }
        fireHappening(pool.randomElement() ?? "coins")
    }

    private func fireHappening(_ pick: String) {
        lastHappening = pick
        if logFPS { print(String(format: "[event] happening %@ at %.1f s", pick, now)) }
        switch pick {
        case "flock": flock()
        case "golden": goldenThing()
        case "wind": wind()
        case "meteor": meteor()
        case "thief": spawnThief()
        case "merchant": spawnMerchant()
        case "treasure":
            spawnChest(near: true)
            game.showToast(BloomToast(title: tr("Клад!"), subtitle: tr("Рядом появился сундук")))
        default: coinRain()
        }
        Analytics.shared.track("bloom_happening", ["kind": pick])
        game.bump("happening")
    }

    /// Free cells near the hero on owned islands, nearest first.
    private func cellsNearHero(_ maxDist: CGFloat, minDist: CGFloat = 12) -> [(Cell, Int)] {
        var out: [(Cell, Int, CGFloat)] = []
        for id in game.owned {
            for c in cells(of: id) where freeCell(c) {
                let d = hypot(basePoint(c).x - heroPos.x, basePoint(c).y - heroPos.y)
                if d >= minDist && d <= maxDist && !underHUD(basePoint(c)) { out.append((c, id, d)) }
            }
        }
        return out.sorted { $0.2 < $1.2 }.map { ($0.0, $0.1) }
    }

    /// A flock flies over and sows: a handful of things sprout around the hero.
    private func flock() {
        let y0 = heroPos.y + CGFloat.random(in: 10...30)
        let from = heroPos.x - 120 * facing
        for i in 0..<6 {
            let b = SKSpriteNode(texture: tex("bloom_fx_bird_0"))
            b.xScale = facing
            b.position = CGPoint(x: from - facing * CGFloat(i % 3) * 10, y: y0 + CGFloat(i) * 5 + CGFloat(i % 2) * 4)
            b.zPosition = 3800
            world.addChild(b)
            b.run(.repeatForever(.animate(with: [tex("bloom_fx_bird_0"), tex("bloom_fx_bird_1")], timePerFrame: 0.12)))
            b.run(.sequence([.wait(forDuration: Double(i) * 0.06), .moveBy(x: facing * 260, y: 14, duration: 2.6), .removeFromParent()]))
        }
        let spots = Array(cellsNearHero(60).shuffled().prefix(5))
        for (k, (c, id)) in spots.enumerated() {
            run(.sequence([.wait(forDuration: 0.8 + Double(k) * 0.18), .run { [weak self] in
                guard let self, self.freeCell(c) else { return }
                self.spawn(self.randomKind(id), at: c, island: id, delay: 0)
                for _ in 0..<5 { self.petal(at: self.basePoint(c)) }
                Sfx.playThrottled(.harvest, gap: 0.1, volume: 0.35)
            }]))
        }
        Sfx.play(.sparkle, volume: 0.5)
        game.showToast(BloomToast(title: tr("Стая птиц"), subtitle: tr("Птицы посеяли семена вокруг")))
    }

    /// The nearest tree or stone turns golden: five times the loot.
    private func goldenThing() {
        let near = res.values.filter { !$0.golden && $0.kind != .pond }
            .sorted { hypot($0.node.position.x - heroPos.x, $0.node.position.y - heroPos.y) <
                      hypot($1.node.position.x - heroPos.x, $1.node.position.y - heroPos.y) }
        guard let r = near.first(where: { !underHUD($0.node.position) }) ?? near.first else { coinRain(); return }
        makeGolden(r)
        game.showToast(BloomToast(title: tr("Золотая находка"), subtitle: tr("Разбей сияющий ресурс: добыча ×5")))
    }

    /// A golden one: sparkles, and its drops are worth five times as much.
    private func makeGolden(_ r: Res) {
        r.golden = true
        r.node.run(.colorize(with: Self.goldTint, colorBlendFactor: 0.55, duration: 0.3))
        let p = r.node.position
        r.node.run(.repeatForever(.sequence([.run { [weak self] in
            self?.particle("bloom_fx_spark", at: CGPoint(x: p.x + CGFloat.random(in: -6...6), y: p.y + CGFloat.random(in: 2...18)),
                           v: CGVector(dx: 0, dy: 10), life: 0.6, gravity: false)
        }, .wait(forDuration: 0.18)])), withKey: "glow")
        for _ in 0..<12 { spark(at: CGPoint(x: p.x, y: p.y + 8), spread: 18, gold: true) }
        Sfx.play(.sparkle, volume: 0.7)
    }

    /// Coins rain down around the hero for a few seconds; they land as normal drops.
    private func coinRain() {
        let total = max(8, 4 + game.level * 2)
        let pieces = 12
        for i in 0..<pieces {
            run(.sequence([.wait(forDuration: Double(i) * 0.15), .run { [weak self] in
                guard let self else { return }
                let p = CGPoint(x: self.heroPos.x + CGFloat.random(in: -40...40), y: self.heroPos.y + CGFloat.random(in: -24...24))
                let n = SKSpriteNode(texture: self.tex("bloom_item_coin"))
                n.setScale(0.75)
                n.zPosition = 2200
                n.position = CGPoint(x: p.x, y: p.y + 110)
                self.world.addChild(n)
                let fall = SKAction.move(to: p, duration: 0.45)
                fall.timingMode = .easeIn
                n.run(.sequence([fall, .scaleX(to: 0.95, y: 0.55, duration: 0.04), .scale(to: 0.75, duration: 0.06)]))
                self.drops.append(DropNode(node: n, item: nil, amount: max(1, total / pieces), readyAt: self.now + 0.6))
                Sfx.playThrottled(.coin, gap: 0.08, volume: 0.3)
            }]))
        }
        game.showToast(BloomToast(title: tr("Монетный дождь"), subtitle: tr("Собирай, пока падают")))
    }

    /// A tail wind: the hero runs faster for a while.
    private func wind() {
        windLeft = 20
        for _ in 0..<14 {
            particle("bloom_fx_leaf", at: CGPoint(x: heroPos.x + CGFloat.random(in: -20...20), y: heroPos.y + CGFloat.random(in: 0...20)),
                     v: CGVector(dx: CGFloat.random(in: 30...60), dy: CGFloat.random(in: -6...10)), life: 0.8, gravity: false)
        }
        Sfx.play(.speedup, volume: 0.6)
        game.showToast(BloomToast(title: tr("Попутный ветер"), subtitle: tr("20 секунд бегаешь быстрее")))
    }

    /// A small meteor falls close by and leaves a rare stone to break.
    private func meteor() {
        guard let spot = cellsNearHero(55, minDist: 18).first else { coinRain(); return }
        let (c, id) = spot
        let rare: [GatherKind] = game.level >= 12 ? [.starstone, .obsidian, .crystal, .rock_gold] : [.crystal, .rock_gold, .rock_iron]
        let k = rare.randomElement() ?? .crystal
        let p = basePoint(c)
        let star = SKSpriteNode(texture: tex("bloom_fx_spark"))
        star.setScale(2.5)
        star.color = UIColor(red: 1, green: 0.7, blue: 0.3, alpha: 1)
        star.colorBlendFactor = 0.6
        star.position = CGPoint(x: p.x - 70, y: p.y + 140)
        star.zPosition = 3900
        world.addChild(star)
        let fall = SKAction.move(to: CGPoint(x: p.x, y: p.y + 4), duration: 0.55)
        fall.timingMode = .easeIn
        star.run(.repeatForever(.sequence([.run { [weak self, weak star] in
            guard let self, let star else { return }
            self.particle("bloom_fx_puff", at: star.position, v: CGVector(dx: 0, dy: 0), life: 0.3, z: 3850, gravity: false)
        }, .wait(forDuration: 0.03)])))
        star.run(.sequence([fall, .run { [weak self] in
            guard let self else { return }
            self.puff(at: p, n: 12)
            for _ in 0..<12 { self.spark(at: CGPoint(x: p.x, y: p.y + 4), spread: 24) }
            self.shake(4)
            self.buzz(self.heavy)
            Sfx.play(.boss, volume: 0.5)
            if self.freeCell(c) { self.spawn(k, at: c, island: id, delay: 0) }
        }, .removeFromParent()]))
        game.showToast(BloomToast(title: tr("Метеорит"), subtitle: tr("Упал редкий камень, разбей его")))
    }

    // MARK: - living world: day and night, swaying grass, birds, jumping fish, falling leaves
    // Everything here is decoration: cheap, capped in number, and never in the way.

    private let nightOverlay = SKSpriteNode()
    private let heroLight = SKSpriteNode()
    private var nightLights: [SKSpriteNode] = []
    private var dayClock: TimeInterval = 0.12     // 0..1 through one day
    private let dayLength: TimeInterval = 420      // seven minutes: a dusk or a night in almost every session
    private var nightLevel: CGFloat = 0
    private var lifeTimer: TimeInterval = 0
    private var fishTimer: TimeInterval = 5
    private var leafTimer: TimeInterval = 0
    private var groundBirds: [SKSpriteNode] = []

    /// A soft round light, drawn once.
    private lazy var glowTexture: SKTexture = {
        let size = CGSize(width: 64, height: 64)
        let img = UIGraphicsImageRenderer(size: size).image { ctx in
            let cs = CGColorSpaceCreateDeviceRGB()
            let colors = [UIColor(white: 1, alpha: 0.55).cgColor, UIColor(white: 1, alpha: 0.18).cgColor, UIColor(white: 1, alpha: 0).cgColor] as CFArray
            if let g = CGGradient(colorsSpace: cs, colors: colors, locations: [0, 0.45, 1]) {
                ctx.cgContext.drawRadialGradient(g, startCenter: CGPoint(x: 32, y: 32), startRadius: 0,
                                                 endCenter: CGPoint(x: 32, y: 32), endRadius: 32, options: [])
            }
        }
        return SKTexture(image: img)
    }()

    private func setUpLife() {
        nightOverlay.color = UIColor(red: 0.12, green: 0.14, blue: 0.38, alpha: 1)
        nightOverlay.size = CGSize(width: 3000, height: 3000)
        nightOverlay.alpha = 0
        nightOverlay.zPosition = 3940
        cam.addChild(nightOverlay)
        heroLight.texture = glowTexture
        heroLight.size = CGSize(width: 64, height: 64)
        heroLight.setScale(1.3)
        heroLight.blendMode = .add
        heroLight.color = UIColor(red: 1, green: 0.85, blue: 0.55, alpha: 1)
        heroLight.colorBlendFactor = 1
        heroLight.alpha = 0
        heroLight.zPosition = 3945
        world.addChild(heroLight)
        #if DEBUG
        if let d = UserDefaults.standard.string(forKey: "bloomDay"), let v = Double(d) { dayClock = v }   // -bloomDay 0.75 = night
        #endif
        applyDayLight()
    }

    /// Night strength 0...1 and the tint for the time of day.
    private func applyDayLight() {
        if carnival {
            nightOverlay.color = UIColor(red: 0.22, green: 0.1, blue: 0.4, alpha: 1)
            nightOverlay.alpha = 0.2
            nightOverlay.isHidden = false
            heroLight.alpha = 0.5
            heroLight.isHidden = false
            nightLevel = 0
            return
        }
        if dungeon != nil {
            nightOverlay.color = UIColor(red: 0.1, green: 0.06, blue: 0.2, alpha: 1)
            nightOverlay.alpha = 0.24
            heroLight.alpha = 0.55
            nightLevel = 0
            return
        }
        let t = dayClock
        var night: CGFloat = 0
        var tint = UIColor(red: 0.12, green: 0.14, blue: 0.38, alpha: 1)
        switch t {
        case 0.55..<0.65:   // dusk: warm, then cooling
            let k = CGFloat((t - 0.55) / 0.1)
            night = k
            tint = UIColor(red: 0.12 + 0.5 * (1 - k), green: 0.14 + 0.1 * (1 - k), blue: 0.38 - 0.1 * (1 - k), alpha: 1)
        case 0.65..<0.88: night = 1
        case 0.88..<1:      // dawn: pink, fading out
            let k = CGFloat((t - 0.88) / 0.12)
            night = 1 - k
            tint = UIColor(red: 0.12 + 0.55 * k, green: 0.14 + 0.1 * k, blue: 0.38, alpha: 1)
        default: night = 0
        }
        nightLevel = night
        nightOverlay.color = tint
        nightOverlay.alpha = night * 0.3          // never dark enough to hide what you are doing
        heroLight.alpha = night * 0.55
        for g in nightLights { g.alpha = night * 0.8; g.isHidden = night < 0.01 }
        // a screen-sized sprite still costs a full-screen blend at alpha 0: skip it by day
        nightOverlay.isHidden = night < 0.01
        heroLight.isHidden = night < 0.01
    }

    /// Grass and flowers that lean in the wind. One loop moves only those inside the camera,
    /// instead of a forever-action on every tuft of every island (that cost frames on big farms).
    private var swayers: [(node: SKNode, phase: CGFloat, amp: CGFloat, speed: CGFloat)] = []
    private var swayClock: TimeInterval = 0

    /// Grass, flowers, bushes and trees lean in the wind from one loop that only touches what the
    /// camera sees. A forever-rotate action on every one of them on every island cost frame time
    /// for hundreds of nodes nobody was looking at. `period` is a full lean there and back.
    private func sway(_ n: SKNode, phase: CGFloat, amp: CGFloat = 0.09, period: CGFloat = 3.2) {
        swayers.append((n, phase, amp, 2 * .pi / period))
    }

    /// Indexes into `swayers` near the camera, rebuilt a few times a second: the full list holds every
    /// tuft, flower, bush and tree on all islands, and walking all of it each frame was the scene's
    /// biggest per-frame cost on a big farm.
    private var swayNear: [Int] = []
    private var swayScan: TimeInterval = 0
    private var swayScanAt = CGPoint(x: -1e6, y: -1e6)

    private func updateSway(_ dt: TimeInterval) {
        swayClock += dt
        swayScan -= dt
        let c = cam.position
        if swayScan <= 0 || hypot(c.x - swayScanAt.x, c.y - swayScanAt.y) > 40 {
            swayScan = 0.4
            swayScanAt = c
            // margin covers what the camera can reach before the next scan
            let hw = size.width / zoom / 2 + 64, hh = size.height / zoom / 2 + 80
            var i = 0
            while i < swayers.count {
                if swayers[i].node.parent == nil { swayers.swapAt(i, swayers.count - 1); swayers.removeLast(); continue }
                i += 1
            }
            swayNear = swayers.indices.filter {
                abs(swayers[$0].node.position.x - c.x) < hw && abs(swayers[$0].node.position.y - c.y) < hh
            }
        }
        let t = CGFloat(swayClock)
        for i in swayNear where i < swayers.count {
            let e = swayers[i]
            // a node busy with its own actions (a hit shake, a fall, a pop-in) is left alone
            if e.node.parent != nil, !e.node.hasActions() {
                e.node.zRotation = e.amp * sin(t * e.speed + e.phase)
            }
        }
    }

    private func updateLife(_ dt: TimeInterval) {
        updateSway(dt)
        dayClock += dt / dayLength
        if dayClock >= 1 { dayClock -= 1 }
        lifeTimer += dt
        if lifeTimer > 0.5 { lifeTimer = 0; applyDayLight() }
        heroLight.position = CGPoint(x: hero.position.x, y: hero.position.y + 8)
        guard !away else { return }   // no birds, fish or fireflies in a cave or at the carnival
        let hw = size.width / zoom / 2, hh = size.height / zoom / 2
        let c = cam.position

        // fireflies around the hero at night
        if nightLevel > 0.6, ambientCount < 40, Int.random(in: 0..<6) == 0 {
            let p = CGPoint(x: heroPos.x + CGFloat.random(in: -70...70), y: heroPos.y + CGFloat.random(in: -50...60))
            ambient("bloom_fx_firefly", at: p, alpha: 1, life: 4, fadeIn: 0.8,
                    move: .moveBy(x: CGFloat.random(in: -14...14), y: CGFloat.random(in: -6...10), duration: 4), wobble: 4, pulse: true,
                    glow: 1.6)
        }

        // a leaf drifts down from a tree on screen
        leafTimer += dt
        if leafTimer > 0.9 {
            leafTimer = 0
            if let r = res.values.first(where: { $0.kind.isTree && abs($0.node.position.x - c.x) < hw && abs($0.node.position.y - c.y) < hh }) {
                let p = CGPoint(x: r.node.position.x + CGFloat.random(in: -5...5), y: r.node.position.y + CGFloat.random(in: 12...20))
                particle("bloom_fx_leaf", at: p, v: CGVector(dx: CGFloat.random(in: -6...6), dy: -6), life: 2.2, z: 1800, gravity: false)
            }
        }

        // a fish jumps out of the water now and then
        fishTimer -= dt
        if fishTimer <= 0 {
            fishTimer = Double.random(in: 5...9)
            for _ in 0..<8 {
                let p = CGPoint(x: c.x + CGFloat.random(in: -hw...hw) * 0.85, y: c.y + CGFloat.random(in: -hh...hh) * 0.6)
                let cell = Cell(x: Int(floor(p.x / T)), y: Int(floor(p.y / T)))
                guard cellIsland[cell] == nil, !land.contains(cell), !bridgeCells.contains(cell) else { continue }
                // keep clear of shores so it never jumps out of the sand
                let shore = [(-1, 0), (1, 0), (0, -1), (0, 1)].contains { cellIsland[Cell(x: cell.x + $0.0, y: cell.y + $0.1)] != nil }
                if shore || underHUD(p) { continue }
                fishJump(at: p)
                break
            }
        }

        // birds land near the hero, peck, and fly off when you come close
        if groundBirds.count < 2, Int.random(in: 0..<600) == 0, nightLevel < 0.4 { landBird() }
        for b in groundBirds {
            if hypot(b.position.x - heroPos.x, b.position.y - heroPos.y) < 22 { flyOff(b) }
        }
    }

    private func fishJump(at p: CGPoint) {
        let f = SKSpriteNode(texture: tex("bloom_item_fish"))
        f.setScale(0.7)
        f.position = p
        f.zPosition = -950
        let dir: CGFloat = Bool.random() ? 1 : -1
        f.xScale = 0.7 * dir
        world.addChild(f)
        let dur = 0.7
        f.run(.sequence([.group([.customAction(withDuration: dur) { node, t in
            let k = t / CGFloat(dur)
            node.position = CGPoint(x: p.x + dir * 12 * k, y: p.y + 14 * 4 * k * (1 - k))
            node.zRotation = dir * (0.9 - 1.8 * k)
        }]), .removeFromParent()]))
        splash(at: p)
        run(.sequence([.wait(forDuration: dur), .run { [weak self] in self?.splash(at: CGPoint(x: p.x + dir * 12, y: p.y)) }]))
    }

    private func splash(at p: CGPoint) {
        let ring = ringSprite(diameter: 6, color: UIColor(white: 1, alpha: 0.8))
        ring.yScale = 0.5
        ring.position = p
        ring.zPosition = -960
        world.addChild(ring)
        ring.run(.sequence([.group([.scaleX(to: 2.4, y: 1.2, duration: 0.5), .fadeOut(withDuration: 0.5)]), .removeFromParent()]))
        for _ in 0..<4 {
            particle("bloom_fx_spark", at: p, v: CGVector(dx: CGFloat.random(in: -10...10), dy: CGFloat.random(in: 10...18)), life: 0.35, z: -955)
        }
    }

    private func landBird() {
        let cells = cellsNearHero(70, minDist: 34)
        guard let spot = cells.randomElement() else { return }
        let cell = spot.0
        let p = CGPoint(x: basePoint(cell).x + CGFloat.random(in: -4...4), y: basePoint(cell).y + CGFloat.random(in: -2...4))
        let b = SKSpriteNode(texture: tex("bloom_fx_bird_0"))
        let dir: CGFloat = p.x > heroPos.x ? -1 : 1
        b.xScale = dir
        b.anchorPoint = CGPoint(x: 0.5, y: 0)
        b.position = CGPoint(x: p.x - dir * 80, y: p.y + 60)
        b.zPosition = 3800
        b.userData = NSMutableDictionary()
        world.addChild(b)
        groundBirds.append(b)
        let flap = SKAction.repeatForever(.animate(with: [tex("bloom_fx_bird_0"), tex("bloom_fx_bird_1")], timePerFrame: 0.1))
        b.run(flap, withKey: "flap")
        let land = SKAction.move(to: p, duration: 1.4)
        land.timingMode = .easeOut
        let perched = tex("bloom_fx_bird_1")
        b.run(.sequence([land, .run { [weak b] in
            guard let b else { return }
            b.removeAction(forKey: "flap")
            b.texture = perched   // cached: a fresh SKTexture uploaded to the GPU on every landing
            b.zPosition = 500 - p.y
            // peck and hop about
            b.run(.repeatForever(.sequence([
                .wait(forDuration: Double.random(in: 0.6...1.4)),
                .rotate(toAngle: -0.35 * b.xScale, duration: 0.06), .rotate(toAngle: 0, duration: 0.08),
                .wait(forDuration: Double.random(in: 0.3...0.9)),
                .moveBy(x: CGFloat.random(in: -3...3), y: 1.5, duration: 0.08), .moveBy(x: 0, y: -1.5, duration: 0.08),
            ])), withKey: "peck")
        }]))
        // it leaves by itself after a while
        b.run(.sequence([.wait(forDuration: 18), .run { [weak self, weak b] in if let b { self?.flyOff(b) } }]), withKey: "timer")
    }

    private func flyOff(_ b: SKSpriteNode) {
        guard b.userData?["leaving"] == nil else { return }
        b.userData?["leaving"] = true
        b.removeAllActions()
        b.zPosition = 3800
        let dir: CGFloat = b.position.x > heroPos.x ? 1 : -1
        b.xScale = dir
        b.run(.repeatForever(.animate(with: [tex("bloom_fx_bird_0"), tex("bloom_fx_bird_1")], timePerFrame: 0.08)))
        let away = SKAction.moveBy(x: dir * 120, y: 90, duration: 1.6)
        away.timingMode = .easeIn
        groundBirds.removeAll { $0 === b }
        b.run(.sequence([away, .removeFromParent()]))
        Sfx.playThrottled(.select, gap: 0.3, volume: 0.25)
    }

    // MARK: - dig spots: buried treasure for the shovel

    private var heldTool = ""
    private var digSpots: [(cell: Cell, node: SKSpriteNode)] = []
    private var digTimer: TimeInterval = 20
    private var digHintAt: TimeInterval = 0
    private var digging = false

    private func updateDig(_ dt: TimeInterval) {
        guard !away else { return }
        digTimer -= dt
        if digTimer <= 0 {
            digTimer = BloomBalance.shared.digEvery * Double.random(in: 0.8...1.3)
            if digSpots.count < BloomBalance.shared.digMax, game.level >= 3 { spawnDigSpot() }
        }
        guard !digging, !swinging, fishing == nil, stickVec == .zero,
              let i = digSpots.firstIndex(where: { hypot($0.node.position.x - heroPos.x, $0.node.position.y - heroPos.y) < 13 }) else { return }
        if !game.hasShovel {
            if now > digHintAt {
                #if DEBUG
                print("[dig] hint: no shovel")
                #endif
                digHintAt = now + 5
                floatText(tr("Нужна лопата: наковальня"), at: CGPoint(x: heroPos.x, y: heroPos.y + 28), color: UIColor(red: 1, green: 0.85, blue: 0.3, alpha: 1), size: 5.5)
            }
            return
        }
        dig(at: i)
    }

    private func spawnDigSpot(near: Bool = false) {
        let cands = game.owned.flatMap { id in cells(of: id).filter(freeCell).map { ($0, id) } }
            .filter {
                let d = hypot(basePoint($0.0).x - heroPos.x, basePoint($0.0).y - heroPos.y)
                return !underHUD(basePoint($0.0)) && d > (near ? 14 : 30) && (!near || d < 50)
            }
        guard let pick = cands.randomElement() else { return }
        let c = pick.0
        let n = SKSpriteNode(texture: tex("bloom_dig"))
        n.anchorPoint = CGPoint(x: 0.5, y: 0.2)
        let p = basePoint(c)
        n.position = p
        n.zPosition = -850
        n.userData = ["island": pick.1]
        world.addChild(n)
        pop(n, delay: 0)
        n.run(.repeatForever(.sequence([.wait(forDuration: 1.6), .run { [weak self] in
            self?.particle("bloom_fx_spark", at: CGPoint(x: p.x + CGFloat.random(in: -5...5), y: p.y + 4), v: CGVector(dx: 0, dy: 9), life: 0.5, gravity: false)
        }])))
        digSpots.append((c, n))
    }

    private func dig(at i: Int) {
        #if DEBUG
        print("[dig] start")
        #endif
        digging = true
        let spot = digSpots[i]
        let p = spot.node.position
        facing = p.x >= heroPos.x ? 1 : -1
        heroSprite.xScale = facing
        heldTool = "bloom_shovel"
        pickNode.texture = tex(heldTool)
        pickNode.size = pickNode.texture!.size()
        var acts: [SKAction] = []
        for k in 0..<3 {
            acts += [.rotate(toAngle: 0.7, duration: 0.08), .rotate(toAngle: -1.4, duration: 0.07),
                     .run { [weak self] in
                         guard let self else { return }
                         self.puff(at: p, n: 4)
                         for _ in 0..<3 {
                             self.particle("bloom_fx_chip", at: CGPoint(x: p.x, y: p.y + 2),
                                           v: CGVector(dx: CGFloat.random(in: -14...14), dy: CGFloat.random(in: 10...22)), life: 0.45)
                         }
                         spot.node.run(.sequence([.scaleX(to: 1.15, y: 0.8, duration: 0.05), .scale(to: 1 - CGFloat(k) * 0.2, duration: 0.08)]))
                         self.buzz(self.light, 0.6)
                         Sfx.playThrottled(.till, gap: 0.05, volume: 0.6)
                     },
                     .rotate(toAngle: -0.5, duration: 0.1)]
        }
        acts.append(.run { [weak self] in self?.finishDig(spot) })
        pickNode.run(.sequence(acts))
    }

    private func finishDig(_ spot: (cell: Cell, node: SKSpriteNode)) {
        digging = false
        digSpots.removeAll { $0.cell == spot.cell }
        let p = spot.node.position
        spot.node.removeAllActions()
        spot.node.run(.sequence([.fadeOut(withDuration: 0.2), .removeFromParent()]))
        let id = (spot.node.userData?["island"] as? Int) ?? 0
        let kind = randomKind(id)
        let r = game.digReward(kind)
        #if DEBUG
        print("[dig] done: \(r.coins) coins, items \(r.items.map { "\($0.0.rawValue)×\($0.1)" }), gem \(r.gem)")
        #endif
        emit(nil, r.coins, from: p, maxPieces: 6, spread: 16)
        for (item, n) in r.items { emit(item, n, from: p, maxPieces: 4, spread: 16) }
        if r.gem { showPickup("gem", sprite: "bloom_item_gem", amount: 1, color: UIColor(red: 0.6, green: 0.9, blue: 1, alpha: 1)) }
        if let (f, isNew) = game.rollFind(kind) { findFX(f, isNew: isNew, at: p) }
        for _ in 0..<10 { spark(at: CGPoint(x: p.x, y: p.y + 6), spread: 20, gold: true) }
        shake(1.8)
        buzz(medium)
        Sfx.play(.chest, volume: 0.7)
        happeningMeter += 2
        heldTool = ""
    }

    // MARK: - foes: dust creatures that roam the islands
    // They walk up to the hero; the hero fights them the same way it gathers: stand
    // close and the swings come by themselves. Losing all hearts costs nothing but a walk home.

    private struct FoeKind {
        let id: String, hp: Int, speed: CGFloat, dmg: Int, xp: Int, flies: Bool, frame: Double
    }
    private static let foeKinds: [String: FoeKind] = [
        "slime": FoeKind(id: "slime", hp: 4, speed: 20, dmg: 1, xp: 3, flies: false, frame: 0.28),
        "beetle": FoeKind(id: "beetle", hp: 12, speed: 17, dmg: 2, xp: 5, flies: false, frame: 0.16),
        "toad": FoeKind(id: "toad", hp: 16, speed: 28, dmg: 2, xp: 7, flies: false, frame: 0.35),
        "bat": FoeKind(id: "bat", hp: 10, speed: 34, dmg: 2, xp: 6, flies: true, frame: 0.12),
    ]
    private func foeKind(forIsland id: Int) -> String {
        if nightLevel > 0.6, game.level >= 8, Int.random(in: 0..<3) == 0 { return "bat" }
        switch id {
        case 2, 4, 5: return "beetle"
        case 7, 8, 9: return "toad"
        case 10, 11, 15: return "bat"
        case 12, 14: return "beetle"
        case 13: return "toad"
        default: return "slime"
        }
    }

    private final class Foe {
        let kind: FoeKind
        let node: SKSpriteNode
        let shadow: SKSpriteNode
        let island: Int
        var hp: Int
        var pos: CGPoint
        let home: CGPoint
        var wander: CGPoint
        var wanderAt: TimeInterval = 0
        var knock = CGVector.zero
        var stunUntil: TimeInterval = 0
        var arena = false
        var boss = false
        var scale: CGFloat = 1
        var speedMul: CGFloat = 1
        init(kind: FoeKind, node: SKSpriteNode, shadow: SKSpriteNode, island: Int, hp: Int, pos: CGPoint) {
            self.kind = kind; self.node = node; self.shadow = shadow; self.island = island
            self.hp = hp; self.pos = pos; self.home = pos; self.wander = pos
        }
    }

    private var foes: [Foe] = []
    private var foeTimer: TimeInterval = 12
    private var hurtUntil: TimeInterval = 0
    private var lastHurt: TimeInterval = -100
    private var regenClock: TimeInterval = 0
    private var fainted = false
    private var foeIntroShown = UserDefaults.standard.bool(forKey: "dustbloom.foeIntro")

    private func updateFoes(_ dt: TimeInterval) {
        // health comes back on its own when nothing has hit you for a while
        if game.hp < game.maxHP, now - lastHurt > 8, !fainted {
            regenClock += dt
            if regenClock > 3 { regenClock = 0; game.hp += 1 }
        }
        guard game.foesOn || !foes.isEmpty, !chActive else { return }
        foeTimer -= dt
        let cap = min(6, 1 + game.owned.count / 2)
        if foeTimer <= 0 {
            foeTimer = (nightLevel > 0.6 ? 14 : 28) * Double.random(in: 0.8...1.2)
            if foes.count < cap, game.foesOn, !fainted, !away { spawnFoe() }
        }
        for f in foes { moveFoe(f, dt) }
    }

    private func spawnFoe(kind forced: String? = nil, near: Bool = false) {
        let cands = game.owned.flatMap { id in cells(of: id).filter(freeCell).map { ($0, id) } }.filter {
            let d = hypot(basePoint($0.0).x - heroPos.x, basePoint($0.0).y - heroPos.y)
            return near ? (d > 30 && d < 70) : (d > 50 && d < 120)
        }
        guard let pick = cands.randomElement(), let kind = Self.foeKinds[forced ?? foeKind(forIsland: pick.1)] else { return }
        let p = basePoint(pick.0)
        let t0 = tex("bloom_foe_\(kind.id)_0")
        let n = SKSpriteNode(texture: t0)
        n.anchorPoint = CGPoint(x: 0.5, y: kind.flies ? 0 : 1 / t0.size().height)
        n.position = p
        n.zPosition = 500 - p.y
        let sh = SKSpriteNode(texture: tex("bloom_shadow"))
        sh.position = CGPoint(x: p.x, y: p.y - 0.5)
        sh.zPosition = -800
        sh.setScale(0.8)
        world.addChild(sh)
        world.addChild(n)
        n.run(.repeatForever(.animate(with: [t0, tex("bloom_foe_\(kind.id)_1")], timePerFrame: kind.frame)), withKey: "anim")
        // tougher on later islands
        let hp = Int((Double(kind.hp) * (1 + Double(pick.1) * 0.4)).rounded())
        foes.append(Foe(kind: kind, node: n, shadow: sh, island: pick.1, hp: hp, pos: p))
        // rises out of the dust
        n.setScale(0.1); n.alpha = 0
        n.run(.group([.fadeIn(withDuration: 0.25), .sequence([.scale(to: 1.2, duration: 0.18), .scale(to: 1, duration: 0.1)])]))
        puff(at: p, n: 6)
        if !foeIntroShown {
            foeIntroShown = true
            UserDefaults.standard.set(true, forKey: "dustbloom.foeIntro")
            game.showToast(BloomToast(title: tr("Пыльные создания!"), subtitle: tr("Подойди и бей их, как ресурсы")))
        }
    }

    private func moveFoe(_ f: Foe, _ dt: TimeInterval) {
        let dx = heroPos.x - f.pos.x, dy = heroPos.y - f.pos.y
        let d = hypot(dx, dy)
        var v = CGVector.zero
        if now >= f.stunUntil {
            if f.boss && d < 15 {
                // the boss plants itself in reach of the hero's swing: only its slam hurts
            } else if d < 75 || f.arena, !fainted {
                v = CGVector(dx: dx / max(d, 0.1) * f.kind.speed * f.speedMul, dy: dy / max(d, 0.1) * f.kind.speed * f.speedMul)
            } else {
                if now > f.wanderAt || hypot(f.wander.x - f.pos.x, f.wander.y - f.pos.y) < 2 {
                    f.wanderAt = now + Double.random(in: 2...4)
                    f.wander = CGPoint(x: f.home.x + CGFloat.random(in: -24...24), y: f.home.y + CGFloat.random(in: -16...16))
                }
                let wx = f.wander.x - f.pos.x, wy = f.wander.y - f.pos.y, wd = max(0.1, hypot(wx, wy))
                v = CGVector(dx: wx / wd * f.kind.speed * 0.45, dy: wy / wd * f.kind.speed * 0.45)
            }
        }
        v.dx += f.knock.dx; v.dy += f.knock.dy
        f.knock.dx *= 0.82; f.knock.dy *= 0.82
        let step = CGPoint(x: f.pos.x + v.dx * CGFloat(dt), y: f.pos.y + v.dy * CGFloat(dt))
        if f.kind.flies {
            f.pos = step
        } else {
            if canStand(CGPoint(x: step.x, y: f.pos.y)) { f.pos.x = step.x }
            if canStand(CGPoint(x: f.pos.x, y: step.y)) { f.pos.y = step.y }
        }
        if abs(v.dx) > 2 { f.node.xScale = abs(f.node.xScale) * (v.dx > 0 ? 1 : -1) }
        let bob: CGFloat = f.kind.flies ? 8 + sin(CGFloat(now) * 6 + f.home.x) * 2 : 0
        f.node.position = CGPoint(x: (f.pos.x * zoom).rounded() / zoom, y: ((f.pos.y + bob) * zoom).rounded() / zoom)
        f.node.zPosition = 500 - f.pos.y
        f.shadow.position = CGPoint(x: f.pos.x, y: f.pos.y - 0.5)
        // touch hurts the hero
        // the boss hurts only with its telegraphed slam, never by bumping into you
        if d < 7 * f.scale, !f.boss, now >= f.stunUntil, now >= hurtUntil, dashLeft <= 0, !fainted { hurtHero(f) }
    }

    private func nearestFoe(within r: CGFloat) -> Foe? {
        foes.filter { $0.hp > 0 && hypot($0.pos.x - heroPos.x, $0.pos.y - heroPos.y) < r }
            .min { hypot($0.pos.x - heroPos.x, $0.pos.y - heroPos.y) < hypot($1.pos.x - heroPos.x, $1.pos.y - heroPos.y) }
    }

    private func swingAt(_ f: Foe) {
        hitTimer = 0
        swinging = true
        let tool = "bloom_pick_\(game.pickTier)"
        if heldTool != tool { heldTool = tool; pickNode.texture = tex(tool) }
        if abs(f.pos.x - heroPos.x) > 1 { facing = f.pos.x > heroPos.x ? 1 : -1 }
        heroSprite.xScale = facing
        pickNode.run(.sequence([
            .rotate(toAngle: 0.9, duration: 0.06),
            .rotate(toAngle: -1.5, duration: 0.05),
            .run { [weak self] in self?.hitFoe(f) },
            .rotate(toAngle: -0.5, duration: 0.1),
            .run { [weak self] in self?.swinging = false },
        ]))
        heroSprite.run(.sequence([.scaleY(to: 0.9, duration: 0.05), .scaleY(to: 1, duration: 0.09)]))
    }

    private func hitFoe(_ f: Foe) {
        guard f.hp > 0, foes.contains(where: { $0 === f }) else { return }
        let crit = Double.random(in: 0..<1) < game.critChance
        let dmg = crit ? game.damage * 2 + 1 : game.damage
        f.hp -= dmg
        if logFPS { print("[foe] hit \(f.kind.id) for \(dmg)\(crit ? " crit" : ""), hp left \(f.hp)") }
        let dx = f.pos.x - heroPos.x, dy = f.pos.y - heroPos.y, d = max(0.1, hypot(dx, dy))
        f.knock = CGVector(dx: dx / d * (f.boss ? 20 : 140 / f.scale), dy: dy / d * (f.boss ? 20 : 140 / f.scale))
        f.stunUntil = now + 0.35
        f.node.run(.sequence([.colorize(with: .white, colorBlendFactor: 0.85, duration: 0),
                              .colorize(with: f.boss ? UIColor(red: 0.55, green: 0.2, blue: 0.35, alpha: 1) : .white,
                                        colorBlendFactor: f.boss ? 0.25 : 0, duration: 0.12)]), withKey: "flash")
        let sx: CGFloat = (f.node.xScale < 0 ? -1 : 1) * f.scale
        if !f.boss || f.node.action(forKey: "squash") == nil {
            f.node.run(.sequence([.scaleX(to: 1.25 * sx, y: 0.8 * f.scale, duration: 0.05), .scaleX(to: sx, y: f.scale, duration: 0.1)]), withKey: "squash")
        }
        floatText("\(dmg)", at: CGPoint(x: f.pos.x, y: f.pos.y + 16), color: crit ? UIColor(red: 1, green: 0.85, blue: 0.2, alpha: 1) : .white,
                  size: crit ? 7 : 5.5, rise: 10)
        for _ in 0..<4 { spark(at: CGPoint(x: f.pos.x, y: f.pos.y + 6), spread: 14) }
        shake(crit ? 2.4 : 1.2)
        buzz(light, 0.7)
        Sfx.playThrottled(.foeHit, gap: 0.05, volume: 0.7)
        if f.hp <= 0 { killFoe(f) }
    }

    private func killFoe(_ f: Foe) {
        if logFPS { print("[foe] killed \(f.kind.id)") }
        foes.removeAll { $0 === f }
        let p = f.pos
        f.node.removeAllActions()
        f.node.run(.sequence([.group([.scale(to: 1.4, duration: 0.08), .fadeAlpha(to: 0.6, duration: 0.08)]),
                              .group([.scale(to: 0.1, duration: 0.12), .fadeOut(withDuration: 0.12)]), .removeFromParent()]))
        f.shadow.run(.sequence([.fadeOut(withDuration: 0.2), .removeFromParent()]))
        puff(at: p, n: 10)
        for _ in 0..<8 { spark(at: CGPoint(x: p.x, y: p.y + 6), spread: 20, gold: true) }
        shake(2.2)
        buzz(medium)
        Sfx.play(.poof, volume: 0.8)
        emit(nil, Int.random(in: 2...4) + f.island * 2, from: p, maxPieces: 4, spread: 14)
        for (item, n) in game.roll(randomKind(f.island), mult: 1) { emit(item, n, from: p) }
        _ = game.gainXP(f.kind.xp + f.island)
        game.bump("kill")
        happeningMeter += 1
        if f.boss { bossDefeated(p) }
    }

    private func hurtHero(_ f: Foe) {
        hurtUntil = now + (dungeon != nil ? 1.6 : 1.1)   // a crowded cave gives a little more grace
        lastHurt = now
        regenClock = 0
        // in a crowded cave, only the boss's slam takes a whole heart
        game.hp = max(0, game.hp - (f.arena && !f.boss ? 1 : f.kind.dmg))
        if logFPS { print("[foe] \(f.boss ? "BOSS" : f.kind.id) \(now < slamRingUntil + 0.3 && f.boss ? "slam" : "touch") hurts hero: hp \(game.hp)/\(game.maxHP) at \(String(format: "%.1f", now))") }
        // push the hero back and the foe away
        let dx = heroPos.x - f.pos.x, dy = heroPos.y - f.pos.y, d = max(0.1, hypot(dx, dy))
        vel = CGVector(dx: dx / d * 120, dy: dy / d * 120)
        f.knock = CGVector(dx: -dx / d * 80, dy: -dy / d * 80)
        f.stunUntil = now + 0.5
        heroSprite.run(.sequence([.colorize(with: UIColor(red: 1, green: 0.25, blue: 0.25, alpha: 1), colorBlendFactor: 0.8, duration: 0),
                                  .colorize(withColorBlendFactor: 0, duration: 0.25)]), withKey: "hurt")
        hero.run(.repeat(.sequence([.fadeAlpha(to: 0.35, duration: 0.09), .fadeAlpha(to: 1, duration: 0.09)]), count: 5), withKey: "blink")
        shake(3)
        buzz(heavy)
        Sfx.play(.defeat, volume: 0.35)
        if game.hp <= 0 { faint() }
    }

    /// Out of hearts: the hero flops, then wakes up at home with full health. Nothing is lost.
    private func faint() {
        if logFPS { print("[foe] hero fainted") }
        Sfx.play(.faint, volume: 0.8)
        fainted = true
        vel = .zero
        hero.removeAction(forKey: "blink")
        // in a cave, once per run: offer to get up on the spot (dew or a video) instead of going home
        if dungeon != nil && !revivedThisRun && !demo {
            hero.run(.group([.rotate(toAngle: -facing * 1.3, duration: 0.25), .fadeAlpha(to: 0.5, duration: 0.25)]))
            game.onRevive = { [weak self] yes in
                guard let self else { return }
                if yes { self.getUp() } else { self.goHome(fallen: true) }
            }
            game.reviveAsk = true
            return
        }
        goHome(fallen: false)
    }

    private func getUp() {
        revivedThisRun = true
        hero.removeAllActions()
        hero.run(.group([.rotate(toAngle: 0, duration: 0.2), .fadeIn(withDuration: 0.2)]))
        game.hp = game.maxHP
        fainted = false
        hurtUntil = now + 3
        // push the nearest foes back so the hero is not knocked down again at once
        for f in foes where hypot(f.pos.x - heroPos.x, f.pos.y - heroPos.y) < 40 {
            let a = atan2(f.pos.y - heroPos.y, f.pos.x - heroPos.x)
            f.pos = CGPoint(x: f.pos.x + cos(a) * 24, y: f.pos.y + sin(a) * 24)
        }
        for _ in 0..<14 { spark(at: CGPoint(x: heroPos.x, y: heroPos.y + 8), spread: 16, gold: true) }
        Sfx.play(.levelUp, volume: 0.7)
        game.bump("revive")
    }

    private func goHome(fallen: Bool) {
        hero.run(.sequence([
            .group([.rotate(toAngle: -facing * 1.3, duration: fallen ? 0.01 : 0.25), .fadeAlpha(to: 0.5, duration: fallen ? 0.01 : 0.25)]),
            .wait(forDuration: fallen ? 0.2 : 0.8),
            .fadeOut(withDuration: 0.2),
            .run { [weak self] in
                guard let self else { return }
                if self.dungeon != nil { self.teardownDungeon(); self.game.triggerOffer("brave") }
                self.heroPos = self.spawnPoint()
                self.hero.position = self.heroPos
                self.cam.position = self.heroPos
                self.hero.zRotation = 0
                self.game.hp = self.game.maxHP
                // wake up in peace: anything waiting at home crumbles back into dust
                for f in self.foes where hypot(f.pos.x - self.heroPos.x, f.pos.y - self.heroPos.y) < 90 {
                    self.foes.removeAll { $0 === f }
                    self.puff(at: f.pos, n: 6)
                    f.node.run(.sequence([.group([.scale(to: 0.1, duration: 0.15), .fadeOut(withDuration: 0.15)]), .removeFromParent()]))
                    f.shadow.run(.sequence([.fadeOut(withDuration: 0.15), .removeFromParent()]))
                }
                self.foeTimer = max(self.foeTimer, 20)
                self.fainted = false
                self.hurtUntil = self.now + 2
                self.puff(at: self.heroPos, n: 8)
            },
            .fadeIn(withDuration: 0.3),
        ]))
        game.showToast(BloomToast(title: tr("Ты устал"), subtitle: tr("Отдохнул дома, все сердца снова целы")))
        game.bump("faint")
    }

    private var revivedThisRun = false

    // MARK: - dungeons: a cave on some islands leads to an arena with two waves and a boss

    private var caves: [String: (cell: Cell, node: SKSpriteNode)] = [:]
    private var caveCells = Set<Cell>()
    private var dungeon: Dungeon?
    private var arena: SKNode?
    private var arenaCells: [Cell] = []
    private var dungeonWave = 0
    private var waveDelay: TimeInterval = 0
    private var returnPos = CGPoint.zero
    private var bossFoe: Foe?
    private var bossSlamAt: TimeInterval = 0
    private var bossSummonAt: TimeInterval = 0
    private var bossMaxHP = 1
    private var exitPortal: SKSpriteNode?
    private let bossBar = SKSpriteNode(color: UIColor(red: 0.17, green: 0.14, blue: 0.25, alpha: 1), size: CGSize(width: 210, height: 16))
    private let bossFill = SKSpriteNode(color: UIColor(red: 1, green: 0.32, blue: 0.3, alpha: 1), size: CGSize(width: 202, height: 8))
    // far right and below the islands: depth sort is 500 - y, so a high arena would draw every
    // creature under its floor
    private let arenaOrigin = Cell(x: 300, y: -60)
    private let arenaW = 13, arenaH = 9

    /// One cave mouth per owned dungeon island, on a fixed cell so it never moves between launches.
    private func placeCaves() {
        for d in BloomDungeons.all where game.owned.contains(d.island) && caves[d.id] == nil {
            let cs = cells(of: d.island)
            let set = Set(cs)
            let cands = cs.filter { c in
                set.contains(Cell(x: c.x, y: c.y - 1)) && set.contains(Cell(x: c.x - 1, y: c.y)) && set.contains(Cell(x: c.x + 1, y: c.y))
                    && !nearBridge.contains(c) && buildingNodes[c] == nil && !bridgeCells.contains(c)
            }.sorted { ($0.y, -$0.x) > ($1.y, -$1.x) }
            guard let c = cands.first else { continue }
            if let r = res[c] { r.node.removeFromParent(); r.shadow.removeFromParent(); res[c] = nil }
            if let f = flowers[c] { f.removeFromParent(); flowers[c] = nil }
            let n = SKSpriteNode(texture: tex("bloom_cave"))
            n.anchorPoint = CGPoint(x: 0.5, y: 2 / 20)
            let p = basePoint(c)
            n.position = p
            n.zPosition = 500 - p.y
            world.addChild(n)
            caves[d.id] = (c, n)
            caveCells.insert(c)
        }
    }

    private func nearestCave(within r: CGFloat) -> String? {
        var best = r, id: String?
        for (k, v) in caves {
            let d = hypot(v.node.position.x - heroPos.x, v.node.position.y - heroPos.y)
            if d < best { best = d; id = k }
        }
        return id
    }

    private func enterDungeon(_ id: String) {
        guard !away, let d = BloomDungeons.byId(id), !fainted else { return }
        dungeon = d
        revivedThisRun = false
        game.inDungeon = true
        SKTexture.preload([slamRingTexture, tex("bloom_dfloor_0"), tex("bloom_dfloor_1"), tex("bloom_dwall"), tex("bloom_portal_0"),
                           tex("bloom_portal_1"), tex("bloom_relic_" + d.relic)]) {}
        returnPos = heroPos
        veil {
            self.buildArena()
            self.dungeonWave = 0
            self.waveDelay = 1.2
            self.game.showToast(BloomToast(title: tr(d.title), subtitle: tr("Волна %@ из %@", 1, 2)))
        }
        Sfx.play(.chest, volume: 0.6)
        game.bump("dungeon.enter")
    }

    /// Black fade over the screen; `mid` runs while it is fully dark.
    private func veil(_ mid: @escaping () -> Void) {
        let v = SKSpriteNode(color: .black, size: CGSize(width: 3000, height: 3000))
        v.alpha = 0
        v.zPosition = 4800
        cam.addChild(v)
        v.run(.sequence([.fadeIn(withDuration: 0.25), .run(mid), .wait(forDuration: 0.1), .fadeOut(withDuration: 0.35), .removeFromParent()]))
    }

    private func buildArena() {
        let a = SKNode()
        world.addChild(a)
        arena = a
        let ox = CGFloat(arenaOrigin.x) * T, oy = CGFloat(arenaOrigin.y) * T
        let bg = SKSpriteNode(color: UIColor(red: 0.07, green: 0.05, blue: 0.11, alpha: 1), size: CGSize(width: 1600, height: 1400))
        bg.position = CGPoint(x: ox + CGFloat(arenaW) * T / 2, y: oy + CGFloat(arenaH) * T / 2)
        bg.zPosition = -1095
        a.addChild(bg)
        for x in 0..<arenaW {
            for y in 0..<arenaH {
                let c = Cell(x: arenaOrigin.x + x, y: arenaOrigin.y + y)
                let f = SKSpriteNode(texture: tex((x * 7 + y * 3) % 5 == 0 ? "bloom_dfloor_1" : "bloom_dfloor_0"))
                f.anchorPoint = .zero
                f.position = CGPoint(x: CGFloat(c.x) * T, y: CGFloat(c.y) * T)
                f.zPosition = -1000
                a.addChild(f)
                land.insert(c)
                arenaCells.append(c)
            }
        }
        // walls all round; the top row is taller so the room reads as a cave
        for x in -1...arenaW {
            for y in [-1, arenaH, arenaH + 1] {
                let w = SKSpriteNode(texture: tex("bloom_dwall"))
                w.anchorPoint = .zero
                w.position = CGPoint(x: ox + CGFloat(x) * T, y: oy + CGFloat(y) * T)
                w.zPosition = y < 0 ? 900 : -990
                if y == arenaH + 1 { w.color = .black; w.colorBlendFactor = 0.35 }
                a.addChild(w)
            }
        }
        for y in 0..<arenaH {
            for x in [-1, arenaW] {
                let w = SKSpriteNode(texture: tex("bloom_dwall"))
                w.anchorPoint = .zero
                w.position = CGPoint(x: ox + CGFloat(x) * T, y: oy + CGFloat(y) * T)
                w.zPosition = -990
                a.addChild(w)
            }
        }
        // torches: warm light in the corners
        for (x, y) in [(0, arenaH - 1), (arenaW - 1, arenaH - 1), (0, 0), (arenaW - 1, 0)] {
            let g = SKSpriteNode(texture: glowTexture)
            g.blendMode = .add
            g.color = UIColor(red: 1, green: 0.6, blue: 0.25, alpha: 1)
            g.colorBlendFactor = 1
            g.alpha = 0.7
            g.setScale(1.1)
            g.position = CGPoint(x: ox + CGFloat(x) * T + 8, y: oy + CGFloat(y) * T + 10)
            g.zPosition = 3950
            g.run(.repeatForever(.sequence([.fadeAlpha(to: 0.5, duration: 0.4), .fadeAlpha(to: 0.75, duration: 0.5)])))
            a.addChild(g)
        }
        heroPos = CGPoint(x: ox + CGFloat(arenaW / 2) * T + 8, y: oy + T + 6)
        hero.position = heroPos
        cam.position = heroPos
        vel = .zero
        applyDayLight()
    }

    private func arenaPoint(margin: Int = 1) -> CGPoint {
        let x = Int.random(in: margin..<(arenaW - margin)), y = Int.random(in: max(margin, 3)..<(arenaH - margin))
        return CGPoint(x: CGFloat(arenaOrigin.x + x) * T + 8, y: CGFloat(arenaOrigin.y + y) * T + 6)
    }

    @discardableResult
    private func spawnArenaFoe(_ kindId: String, at p: CGPoint, hpMul: Double, scale: CGFloat = 1) -> Foe? {
        guard let d = dungeon, let kind = Self.foeKinds[kindId] else { return nil }
        let t0 = tex("bloom_foe_\(kind.id)_0")
        let n = SKSpriteNode(texture: t0)
        n.anchorPoint = CGPoint(x: 0.5, y: kind.flies ? 0 : 1 / t0.size().height)
        n.position = p
        n.zPosition = 500 - p.y
        let sh = SKSpriteNode(texture: tex("bloom_shadow"))
        sh.position = CGPoint(x: p.x, y: p.y - 0.5)
        sh.zPosition = -800
        sh.setScale(0.8 * scale)
        world.addChild(sh)
        world.addChild(n)
        n.run(.repeatForever(.animate(with: [t0, tex("bloom_foe_\(kind.id)_1")], timePerFrame: kind.frame / Double(scale))), withKey: "anim")
        // caves are sized by their crowd, not by island: foes grow slowly with the island
        let hp = Int((Double(kind.hp) * (1 + Double(d.island) * 0.15) * hpMul).rounded())
        let f = Foe(kind: kind, node: n, shadow: sh, island: d.island, hp: hp, pos: p)
        f.arena = true
        f.speedMul = 0.85
        f.scale = scale
        foes.append(f)
        n.setScale(0.1 * scale); n.alpha = 0
        n.run(.group([.fadeIn(withDuration: 0.25), .sequence([.scale(to: 1.2 * scale, duration: 0.18), .scale(to: scale, duration: 0.1)])]))
        puff(at: p, n: 6)
        return f
    }

    private func updateDungeon(_ dt: TimeInterval) {
        guard let d = dungeon, arena != nil else { return }
        if let portal = exitPortal {
            if hypot(portal.position.x - heroPos.x, portal.position.y - heroPos.y) < 9 { leaveDungeon() }
            return
        }
        if let b = bossFoe, b.hp > 0 {
            bossFill.xScale = max(0, CGFloat(b.hp) / CGFloat(bossMaxHP))
            if now > bossSlamAt { bossSlamAt = now + 4.2; bossSlam(b) }
            if now > bossSummonAt {
                bossSummonAt = now + 11
                for _ in 0..<2 {
                    let p = CGPoint(x: b.pos.x + CGFloat.random(in: -24...24), y: b.pos.y + CGFloat.random(in: -14...14))
                    if land.contains(Cell(x: Int(floor(p.x / T)), y: Int(floor(p.y / T)))) { spawnArenaFoe(d.foe, at: p, hpMul: 0.6) }
                }
            }
            return
        }
        guard !foes.contains(where: { $0.arena }), bossFoe == nil else { return }
        waveDelay -= dt
        guard waveDelay <= 0 else { return }
        waveDelay = 1.5
        dungeonWave += 1
        if logFPS { print(String(format: "[dungeon] wave %d at %.1f s", dungeonWave, now)) }
        switch dungeonWave {
        case 1:
            for _ in 0..<4 { spawnArenaFoe(d.foe, at: arenaPoint(), hpMul: 1) }
        case 2:
            game.hp = min(game.maxHP, game.hp + 2)   // a heart back between waves
            game.showToast(BloomToast(title: tr(d.title), subtitle: tr("Волна %@ из %@", 2, 2)))
            for i in 0..<6 { spawnArenaFoe(i % 3 == 2 && d.foe != "bat" && d.island >= 6 ? "bat" : d.foe, at: arenaPoint(), hpMul: 1.1) }
        case 3:
            let p = CGPoint(x: CGFloat(arenaOrigin.x + arenaW / 2) * T + 8, y: CGFloat(arenaOrigin.y + arenaH - 3) * T + 6)
            guard let b = spawnArenaFoe(d.foe, at: p, hpMul: 60, scale: 2.4) else { return }
            b.boss = true
            b.speedMul = 0.6
            game.hp = game.maxHP   // the boss is the real test: start it with full hearts
            b.node.color = UIColor(red: 0.55, green: 0.2, blue: 0.35, alpha: 1)
            b.node.colorBlendFactor = 0.25
            // about 70 swings at the cave's advised damage: a minute or so of dodging and hitting
            b.hp = d.advisedDamage * 70
            bossFoe = b
            bossMaxHP = b.hp
            bossSlamAt = now + 3
            bossSummonAt = now + 7
            bossBar.position = CGPoint(x: 0, y: -size.height / 2 + 64)
            bossBar.zPosition = 4700
            bossFill.anchorPoint = CGPoint(x: 0, y: 0.5)
            bossFill.position = CGPoint(x: -101, y: 0)
            bossFill.xScale = 1
            if bossFill.parent == nil { bossBar.addChild(bossFill) }
            if bossBar.parent == nil { cam.addChild(bossBar) }
            bossBar.alpha = 0
            bossBar.run(.fadeIn(withDuration: 0.3))
            shake(4)
            buzz(heavy)
            Sfx.play(.boss, volume: 0.8)
            game.showToast(BloomToast(title: tr("Хозяин пещеры!"), subtitle: tr("Отходи, когда вокруг него краснеет земля")))
        default: break
        }
    }

    /// Pre-drawn white ring/disc textures (tinted with color + colorBlendFactor). SKShapeNodes cost a
    /// tessellation and a draw call of their own every frame and break sprite batching.
    private var circleCache: [String: SKTexture] = [:]
    private func circleTexture(px: CGFloat, line: CGFloat, fill: CGFloat) -> SKTexture {
        let key = "\(px)-\(line)-\(fill)"
        if let t = circleCache[key] { return t }
        let img = UIGraphicsImageRenderer(size: CGSize(width: px, height: px)).image { ctx in
            let rect = CGRect(x: line / 2 + 1, y: line / 2 + 1, width: px - line - 2, height: px - line - 2)
            if fill > 0 { UIColor(white: 1, alpha: fill).setFill(); ctx.cgContext.fillEllipse(in: rect) }
            if line > 0 { UIColor.white.setStroke(); ctx.cgContext.setLineWidth(line); ctx.cgContext.strokeEllipse(in: rect) }
        }
        let t = SKTexture(image: img)
        circleCache[key] = t
        return t
    }

    /// A thin expanding ring (splashes, quake) as a sprite.
    private func ringSprite(diameter: CGFloat, color: UIColor) -> SKSpriteNode {
        let n = SKSpriteNode(texture: circleTexture(px: 64, line: 3, fill: 0))
        n.size = CGSize(width: diameter, height: diameter)
        n.color = color
        n.colorBlendFactor = 1
        n.alpha = color.cgColor.alpha
        return n
    }

    private lazy var slamRingTexture: SKTexture = {
        let px: CGFloat = 128
        let img = UIGraphicsImageRenderer(size: CGSize(width: px, height: px)).image { ctx in
            let rect = CGRect(x: 2, y: 2, width: px - 4, height: px - 4)
            UIColor(red: 1, green: 0.2, blue: 0.2, alpha: 0.22).setFill()
            ctx.cgContext.fillEllipse(in: rect)
            UIColor(red: 1, green: 0.35, blue: 0.3, alpha: 0.9).setStroke()
            ctx.cgContext.setLineWidth(4)
            ctx.cgContext.strokeEllipse(in: rect)
        }
        return SKTexture(image: img)
    }()

    /// Demo autopilot inside a cave: walk out of a slam ring, else close in on the nearest foe,
    /// then take the portal. Plays like a careful player, for balance checks and the store video.
    private var slamRingUntil: TimeInterval = 0
    private func dungeonPilot() {
        if let portal = exitPortal {
            let d = CGVector(dx: portal.position.x - heroPos.x, dy: portal.position.y - heroPos.y), l = hypot(d.dx, d.dy)
            stickVec = l < 2 ? .zero : CGVector(dx: d.dx / l, dy: d.dy / l)
            return
        }
        if let b = bossFoe, now < slamRingUntil {
            let dx = heroPos.x - b.pos.x, dy = (heroPos.y - b.pos.y) / 0.6, l = max(0.1, hypot(dx, dy))
            stickVec = l < 40 ? CGVector(dx: dx / l, dy: dy / l * 0.6) : .zero
            return
        }
        guard let f = foes.filter({ $0.arena && $0.hp > 0 })
            .min(by: { hypot($0.pos.x - heroPos.x, $0.pos.y - heroPos.y) < hypot($1.pos.x - heroPos.x, $1.pos.y - heroPos.y) }) else {
            stickVec = .zero; return
        }
        let d = CGVector(dx: f.pos.x - heroPos.x, dy: f.pos.y - heroPos.y), l = hypot(d.dx, d.dy)
        stickVec = l < (f.boss ? 14 : 10) ? .zero : CGVector(dx: d.dx / l, dy: d.dy / l)
    }

    /// Wind-up ring, then a ground slam: stand outside the ring.
    private func bossSlam(_ b: Foe) {
        slamRingUntil = now + 0.95
        b.stunUntil = now + 1.1
        // wide enough that anyone in melee reach is inside: at 30 a hero standing at the boss sat right
        // on the edge (26-31) and was hit only half the time
        let r: CGFloat = 38
        // a pre-drawn sprite: the first SKShapeNode stalled the frame for ~1 s building its pipeline
        let ring = SKSpriteNode(texture: slamRingTexture)
        ring.size = CGSize(width: r * 2, height: r * 2)
        ring.position = b.pos
        ring.yScale = 0.6
        ring.zPosition = -700
        ring.setScale(0.15)
        world.addChild(ring)
        b.node.run(.sequence([.scaleX(to: (b.node.xScale < 0 ? -1 : 1) * b.scale * 0.85, y: b.scale * 1.2, duration: 0.85),
                              .scaleX(to: (b.node.xScale < 0 ? -1 : 1) * b.scale * 1.25, y: b.scale * 0.75, duration: 0.06),
                              .scale(to: b.scale, duration: 0.15)]), withKey: "squash")
        ring.run(.sequence([.group([.scaleX(to: 1, duration: 0.9), .scaleY(to: 0.6, duration: 0.9)]),
                            .run { [weak self, weak b] in
                                guard let self, let b, b.hp > 0 else { return }
                                self.puff(at: b.pos, n: 14)
                                for _ in 0..<10 {
                                    self.particle("bloom_fx_chip", at: b.pos, v: CGVector(dx: CGFloat.random(in: -40...40), dy: CGFloat.random(in: 10...30)), life: 0.5)
                                }
                                self.shake(4.5)
                                self.buzz(self.heavy)
                                Sfx.play(.slam, volume: 0.8)
                                // judged where the ring was drawn: the boss gets nudged by hits during the
                                // wind-up, and judging from it let a hero standing in the ring go unhurt
                                let dx = self.heroPos.x - ring.position.x, dy = (self.heroPos.y - ring.position.y) / 0.6
                                if self.logFPS { print(String(format: "[foe] slam: hero at %.0f (ring %.0f), grace %.1f s", hypot(dx, dy), r, max(0, self.hurtUntil - self.now))) }
                                if hypot(dx, dy) < r, self.now >= self.hurtUntil, !self.fainted { self.hurtHero(b) }
                            },
                            .fadeOut(withDuration: 0.2), .removeFromParent()]))
    }

    private func bossDefeated(_ p: CGPoint) {
        guard let d = dungeon else { return }
        if logFPS { print(String(format: "[dungeon] boss down at %.1f s", now)) }
        bossFoe = nil
        bossBar.run(.sequence([.fadeOut(withDuration: 0.3), .removeFromParent()]))
        // the minions crumble with their master
        for f in foes where f.arena {
            foes.removeAll { $0 === f }
            puff(at: f.pos, n: 5)
            f.node.run(.sequence([.group([.scale(to: 0.1, duration: 0.15), .fadeOut(withDuration: 0.15)]), .removeFromParent()]))
            f.shadow.run(.sequence([.fadeOut(withDuration: 0.15), .removeFromParent()]))
        }
        let r = game.dungeonCleared(d)
        for _ in 0..<30 { spark(at: CGPoint(x: p.x, y: p.y + 10), spread: 40, gold: true) }
        hitStop(0.08)
        shake(5)
        Sfx.play(.victory)
        if r.relic {
            let icon = SKSpriteNode(texture: tex("bloom_relic_" + d.relic))
            icon.position = CGPoint(x: p.x, y: p.y + 10)
            icon.zPosition = 3300
            icon.setScale(0.2)
            world.addChild(icon)
            icon.run(.sequence([.group([.scale(to: 1.6, duration: 0.35), .moveBy(x: 0, y: 18, duration: 0.35)]), .wait(forDuration: 1.2),
                                .group([.move(to: CGPoint(x: heroPos.x, y: heroPos.y + 12), duration: 0.35), .scale(to: 0.3, duration: 0.35)]),
                                .removeFromParent()]))
            game.showToast(BloomToast(title: tr("Реликвия: %@", tr(d.relicTitle)), subtitle: tr(d.relicText)))
        } else {
            game.showToast(BloomToast(title: tr("Пещера пройдена"), subtitle: tr("+%@ монет", r.coins)))
        }
        emit(nil, max(8, r.coins / 4), from: p, maxPieces: 8, spread: 22)
        // the way out
        let portal = SKSpriteNode(texture: tex("bloom_portal_0"))
        portal.position = CGPoint(x: CGFloat(arenaOrigin.x + arenaW / 2) * T + 8, y: CGFloat(arenaOrigin.y + arenaH / 2) * T + 8)
        portal.zPosition = -850
        portal.setScale(0.1)
        arena?.addChild(portal)
        portal.run(.sequence([.wait(forDuration: 1), .scale(to: 1.2, duration: 0.3),
                              .repeatForever(.animate(with: [tex("bloom_portal_0"), tex("bloom_portal_1")], timePerFrame: 0.2))]))
        exitPortal = portal
    }

    private func leaveDungeon() {
        guard dungeon != nil else { return }
        exitPortal = nil
        veil {
            self.teardownDungeon()
            self.heroPos = self.returnPos
            self.hero.position = self.heroPos
            self.cam.position = self.heroPos
        }
    }

    /// Removes the arena and its foes; the hero is placed by the caller.
    private func teardownDungeon() {
        for f in foes where f.arena {
            f.node.removeFromParent(); f.shadow.removeFromParent()
        }
        foes.removeAll { $0.arena }
        for c in arenaCells { land.remove(c) }
        arenaCells = []
        arena?.removeFromParent()
        arena = nil
        exitPortal = nil
        bossFoe = nil
        bossBar.removeFromParent()
        dungeon = nil
        game.inDungeon = false
        vel = .zero
        applyDayLight()
    }

    // MARK: - pets and decorations (donate 2)

    private var decorNodes: [Cell: SKSpriteNode] = [:]
    private var petNode: SKSpriteNode?
    private var petPos = CGPoint.zero
    private var petKind: String?

    private func addDecorNode(_ d: PlacedDecor, animated: Bool) {
        guard decorNodes[d.cell] == nil, land.contains(d.cell) else { return }
        clearCell(d.cell)
        let t = tex("bloom_decor_" + d.kind)
        let n = SKSpriteNode(texture: t)
        n.anchorPoint = CGPoint(x: 0.5, y: 2 / t.size().height)
        let p = basePoint(d.cell)
        n.position = p
        n.zPosition = 500 - p.y
        world.addChild(n)
        decorNodes[d.cell] = n
        if d.kind == "lamp" || d.kind == "shroom" {
            let g = SKSpriteNode(texture: glowTexture)
            g.blendMode = .add
            g.color = d.kind == "lamp" ? UIColor(red: 1, green: 0.8, blue: 0.4, alpha: 1) : UIColor(red: 0.45, green: 0.75, blue: 1, alpha: 1)
            g.colorBlendFactor = 1
            g.setScale(0.6)
            g.position = CGPoint(x: p.x, y: p.y + (d.kind == "lamp" ? 18 : 8))
            g.zPosition = 3950
            g.alpha = nightLevel * 0.8
            world.addChild(g)
            nightLights.append(g)
        }
        if animated {
            n.setScale(0.2)
            n.run(.sequence([.scale(to: 1.2, duration: 0.12), .scale(to: 1, duration: 0.1)]))
            for _ in 0..<10 { spark(at: CGPoint(x: p.x, y: p.y + 6), spread: 12, gold: true) }
            Sfx.play(.chest, volume: 0.7)
            buzz(light)
        }
    }

    private func refreshPet() {
        guard game.s.pet != petKind else { return }
        petKind = game.s.pet
        petNode?.removeFromParent()
        petNode = nil
        guard let k = petKind else { return }
        let n = SKSpriteNode(texture: tex("bloom_pet_\(k)_0"))
        n.anchorPoint = CGPoint(x: 0.5, y: 0.1)
        n.run(.repeatForever(.animate(with: [tex("bloom_pet_\(k)_0"), tex("bloom_pet_\(k)_1")], timePerFrame: k == "bee" ? 0.12 : 0.3)))
        petPos = CGPoint(x: heroPos.x - 14, y: heroPos.y)
        n.position = petPos
        world.addChild(n)
        petNode = n
        puff(at: petPos, n: 5)
    }

    /// The companion trots a little behind the hero; the bee hovers a bit higher.
    /// The pet runs off to pick flowers near the hero and brings them back.
    private var petFlower: Cell?
    private var petLook: TimeInterval = 0

    private func updatePet(_ dt: TimeInterval) {
        guard let n = petNode else { return }
        var target = CGPoint(x: heroPos.x - facing * 13, y: heroPos.y - 2)
        petLook -= dt
        if petFlower == nil, petLook <= 0, !away {
            petLook = 0.6
            let hc = heroCell
            var best: (Cell, CGFloat)?
            for dx in -4...4 {
                for dy in -3...3 {
                    let c = Cell(x: hc.x + dx, y: hc.y + dy)
                    guard let f = flowers[c] else { continue }
                    let d = hypot(f.position.x - petPos.x, f.position.y - petPos.y)
                    if d < (best?.1 ?? 70) { best = (c, d) }
                }
            }
            petFlower = best?.0
        }
        if let c = petFlower {
            if let f = flowers[c], hypot(f.position.x - heroPos.x, f.position.y - heroPos.y) < 90 {
                target = f.position
                if hypot(f.position.x - petPos.x, f.position.y - petPos.y) < 5 {
                    flowers[c] = nil
                    petFlower = nil
                    f.removeAllActions()
                    f.run(.sequence([.group([.moveTo(y: f.position.y + 8, duration: 0.2), .fadeOut(withDuration: 0.2)]), .removeFromParent()]))
                    for _ in 0..<4 { petal(at: f.position) }
                    game.add(.flower, game.flowerFactor)
                    game.gainXP(1)
                    showPickup("flower", sprite: BItem.flower.sprite, amount: game.flowerFactor, color: UIColor(red: 1, green: 0.7, blue: 0.8, alpha: 1))
                    Sfx.playThrottled(.sparkle, gap: 0.1, volume: 0.4)
                    game.bump("petflower")
                }
            } else { petFlower = nil }
        }
        let walks = petKind != "bee"
        if walks, flight == nil {
            if !onLand(target) { target = heroPos }        // no spot behind the hero over the water's edge
            if !onLand(petPos) { petPos = heroPos; petFlower = nil }   // left behind by a flight
        }
        let d = hypot(target.x - petPos.x, target.y - petPos.y)
        if d > 200 { petPos = target } else if d > 3 {
            let k = min(1, CGFloat(dt) * (d > 30 ? 7 : 4))
            let np = CGPoint(x: petPos.x + (target.x - petPos.x) * k, y: petPos.y + (target.y - petPos.y) * k)
            if !walks || flight != nil || onLand(np) { petPos = np }
            else if onLand(CGPoint(x: np.x, y: petPos.y)) { petPos.x = np.x }
            else if onLand(CGPoint(x: petPos.x, y: np.y)) { petPos.y = np.y }
            else { petFlower = nil; petLook = 2; if d > 60 { petPos = heroPos } }   // water in the way: come back
        }
        let lift: CGFloat = petKind == "bee" ? 9 + sin(CGFloat(now) * 5) * 2 : 0
        n.position = CGPoint(x: petPos.x, y: petPos.y + lift)
        n.zPosition = 500 - petPos.y + 0.5
        if abs(target.x - petPos.x) > 2 { n.xScale = target.x > petPos.x ? 1 : -1 }
    }

    // MARK: - islanders and floor puzzles

    private var folkNodes: [String: (cell: Cell, node: SKSpriteNode, bubble: SKSpriteNode)] = [:]
    private var folkCells = Set<Cell>()
    private final class Puzzle {
        let def: FloorPuzzle
        var tiles: [(cell: Cell, node: SKSpriteNode)] = []
        var lit: [Bool] = []
        var on: Int?                  // tile the hero stands on
        var timer: Double = 0         // plates: time left; runes: showing / input pause
        var order: [Int] = []         // runes: the order to repeat
        var step = 0                  // runes: how far the hero got (-1 = showing)
        var solved = false
        init(_ d: FloorPuzzle) { def = d }
    }
    private var puzzles: [String: Puzzle] = [:]
    private var folkTimer: Double = 0
    private let runeColors: [UIColor] = [UIColor(red: 1, green: 0.45, blue: 0.5, alpha: 1), UIColor(red: 0.45, green: 0.75, blue: 1, alpha: 1),
                                         UIColor(red: 1, green: 0.85, blue: 0.3, alpha: 1), UIColor(red: 0.55, green: 0.9, blue: 0.45, alpha: 1),
                                         UIColor(red: 0.8, green: 0.55, blue: 1, alpha: 1), UIColor(red: 1, green: 0.65, blue: 0.3, alpha: 1)]

    private func roomy(_ c: Cell, _ set: Set<Cell>) -> Bool {
        set.contains(c) && !nearBridge.contains(c) && !bridgeCells.contains(c) && buildingNodes[c] == nil && !caveCells.contains(c) && !propCells.contains(c) && !folkCells.contains(c)
            && !caves.values.contains { abs($0.cell.x - c.x) <= 1 && abs($0.cell.y - c.y) <= 1 }
    }

    private func clearCell(_ c: Cell) {
        if let r = res[c] { r.node.removeFromParent(); r.shadow.removeFromParent(); res[c] = nil }
        if let f = flowers[c] { f.removeFromParent(); flowers[c] = nil }
        if let i = digSpots.firstIndex(where: { $0.cell == c }) { digSpots[i].node.removeFromParent(); digSpots.remove(at: i) }
    }

    /// Islanders and puzzles take fixed cells on owned islands, so they stand in the same place every launch.
    private func placeFolk() {
        for n in BloomQuests.islanders where game.owned.contains(n.island) && folkNodes[n.id] == nil {
            let cs = cells(of: n.island)
            let set = Set(cs)
            let mid = CGPoint(x: CGFloat(cs.map(\.x).reduce(0, +)) / CGFloat(max(1, cs.count)), y: CGFloat(cs.map(\.y).reduce(0, +)) / CGFloat(max(1, cs.count)))
            // close to the middle, with open ground around so the hero can walk up from any side
            let cands = cs.filter { c in roomy(c, set) && roomy(Cell(x: c.x, y: c.y - 1), set) && roomy(Cell(x: c.x - 1, y: c.y), set) && roomy(Cell(x: c.x + 1, y: c.y), set) }
                .sorted { a, b in
                    let da = hypot(CGFloat(a.x) - mid.x + 1.5, CGFloat(a.y) - mid.y), db = hypot(CGFloat(b.x) - mid.x + 1.5, CGFloat(b.y) - mid.y)
                    return da != db ? da < db : (a.x, a.y) < (b.x, b.y)
                }
            guard let c = cands.first else { continue }
            clearCell(c)
            let node = SKSpriteNode(texture: tex("bloom_npc_\(n.id)_0"))
            node.anchorPoint = CGPoint(x: 0.5, y: 3 / 26)
            let p = basePoint(c)
            node.position = p
            node.zPosition = 500 - p.y
            node.run(.repeatForever(.animate(with: [tex("bloom_npc_\(n.id)_0"), tex("bloom_npc_\(n.id)_1")], timePerFrame: 0.55 + Double(n.island % 3) * 0.07)))
            world.addChild(node)
            let bubble = SKSpriteNode(texture: tex("bloom_bubble_quest"))
            bubble.anchorPoint = CGPoint(x: 0.5, y: 0)
            bubble.position = CGPoint(x: 0, y: 23)
            bubble.run(.repeatForever(.sequence([.moveBy(x: 0, y: 2, duration: 0.5), .moveBy(x: 0, y: -2, duration: 0.5)])))
            node.addChild(bubble)
            folkNodes[n.id] = (c, node, bubble)
            folkCells.insert(c)
            refreshBubble(n)
        }
        for d in BloomQuests.puzzles where game.owned.contains(d.island) && puzzles[d.id] == nil { placePuzzle(d) }
        placeAutomation()
    }

    private func refreshBubble(_ n: Islander) {
        guard let f = folkNodes[n.id] else { return }
        if game.isFriend(n) {
            f.bubble.texture = tex("bloom_bubble_gift")
            f.bubble.isHidden = !game.giftReady(n)
        } else {
            f.bubble.texture = tex("bloom_bubble_quest")
            f.bubble.isHidden = false
            f.bubble.alpha = game.canHandIn(n.steps[game.questStep(n.id)]) ? 1 : 0.55
        }
    }

    private func placePuzzle(_ d: FloorPuzzle) {
        let cs = cells(of: d.island)
        let set = Set(cs)
        // shapes: a row for lanterns, a 2-wide block for runes, a loose ring for plates
        let w = d.kind == .runes ? (d.size + 1) / 2 : d.size
        let h = d.kind == .runes ? 2 : 1
        var spots: [Cell] = []
        if d.kind == .plates {
            let ok = cs.filter { roomy($0, set) }.sorted { ($0.y, $0.x) < ($1.y, $1.x) }
            guard ok.count >= d.size * 3 else { return }
            // spread over the island: every k-th open cell, never two side by side
            let k = ok.count / d.size
            for i in 0..<d.size {
                if let c = ok[(i * k + k / 2)...].first(where: { c in !spots.contains { abs($0.x - c.x) + abs($0.y - c.y) < 2 } }) { spots.append(c) }
            }
            guard spots.count == d.size else { return }
        } else {
            let starts = cs.sorted { ($0.y, $0.x) > ($1.y, $1.x) }
            // lying across first; standing up on narrow islands (island 4 is a thin diamond)
            search: for (bw, bh) in [(w, h), (h, w)] {
                for st in starts {
                    var block: [Cell] = []
                    // row by row (or column by column) so neighbouring lanterns stay next to each other
                    if bw >= bh { for yy in 0..<bh { for xx in 0..<bw { block.append(Cell(x: st.x + xx, y: st.y - yy)) } } }
                    else { for xx in 0..<bw { for yy in 0..<bh { block.append(Cell(x: st.x + xx, y: st.y - yy)) } } }
                    // a free ring around the block keeps it readable and reachable
                    let ring = (-1...bw).flatMap { xx in (-bh...1).map { yy in Cell(x: st.x + xx, y: st.y + yy) } }
                    if block.allSatisfy({ roomy($0, set) }) && ring.filter({ !set.contains($0) }).count <= max(bw, bh) {
                        spots = Array(block.prefix(d.kind == .runes ? d.size : max(bw, bh))); break search
                    }
                }
            }
            #if DEBUG
            if spots.isEmpty {
                let free = cs.filter { roomy($0, set) }
                let xs = cs.map(\.x), ys = cs.map(\.y)
                print("[bloom] puzzle \(d.id) on island \(d.island): no \(w)x\(h) block; \(cs.count) cells, \(free.count) roomy, x \(xs.min() ?? 0)...\(xs.max() ?? 0), y \(ys.min() ?? 0)...\(ys.max() ?? 0)")
                for y in stride(from: (ys.max() ?? 0), through: (ys.min() ?? 0), by: -1) {
                    print("[bloom]   " + String(((xs.min() ?? 0)...(xs.max() ?? 0)).map { x in
                        let c = Cell(x: x, y: y)
                        return !set.contains(c) ? " " : (roomy(c, set) ? "." : (buildingNodes[c] != nil ? "B" : (folkCells.contains(c) ? "N" : "x")))
                    }))
                }
            }
            #endif
            guard !spots.isEmpty else { return }
        }
        let pz = Puzzle(d)
        pz.solved = game.puzzleSolved(d.id)
        for c in spots {
            clearCell(c)
            let n = SKSpriteNode(texture: tex(tileTex(d.kind, lit: pz.solved)))
            let p = CGPoint(x: CGFloat(c.x) * T + 8, y: CGFloat(c.y) * T + 8)
            n.position = p
            n.zPosition = -860
            world.addChild(n)
            pz.tiles.append((c, n))
            folkCells.insert(c)
        }
        pz.lit = Array(repeating: pz.solved, count: spots.count)
        if d.kind == .runes { for (i, t) in pz.tiles.enumerated() { tint(t.node, i, bright: pz.solved) } }
        if d.kind == .lanterns && !pz.solved { scramble(pz) }
        puzzles[d.id] = pz
    }

    private func tileTex(_ k: FloorPuzzle.Kind, lit: Bool) -> String {
        switch k {
        case .plates: return lit ? "bloom_plate_1" : "bloom_plate_0"
        case .runes: return lit ? "bloom_rune_1" : "bloom_rune_0"
        case .lanterns: return lit ? "bloom_lamp_1" : "bloom_lamp_0"
        }
    }

    private func tint(_ n: SKSpriteNode, _ i: Int, bright: Bool) {
        n.texture = tex(bright ? "bloom_rune_1" : "bloom_rune_0")
        n.color = runeColors[i % runeColors.count]
        n.colorBlendFactor = bright ? 0.55 : 0.35
    }

    /// Lanterns start from all-dark and get a few random presses, so a solution always exists.
    private func scramble(_ pz: Puzzle) {
        let n = pz.lit.count
        pz.lit = Array(repeating: true, count: n)
        repeat {
            for _ in 0..<(n + 2) { flip(pz, Int.random(in: 0..<n), fx: false) }
        } while pz.lit.allSatisfy { $0 } || pz.lit.filter { $0 }.count > n - 2
        for (i, t) in pz.tiles.enumerated() { t.node.texture = tex(tileTex(.lanterns, lit: pz.lit[i])) }
    }

    private func flip(_ pz: Puzzle, _ i: Int, fx: Bool) {
        for j in [i - 1, i, i + 1] where j >= 0 && j < pz.lit.count {
            pz.lit[j].toggle()
            if fx {
                pz.tiles[j].node.texture = tex(tileTex(.lanterns, lit: pz.lit[j]))
                if pz.lit[j] { spark(at: CGPoint(x: pz.tiles[j].node.position.x, y: pz.tiles[j].node.position.y + 6), spread: 6) }
                else { puff(at: pz.tiles[j].node.position, n: 2) }
            }
        }
    }

    private func updateFolk(_ dt: TimeInterval) {
        guard !away else { return }
        folkTimer += dt
        if folkTimer > 1 {
            folkTimer = 0
            for n in BloomQuests.islanders where folkNodes[n.id] != nil { refreshBubble(n) }
            for i in hutNodes.keys { refreshHut(i, pop: false) }
            for w in stoneNodes.values { w.node.isHidden = !game.waystonesUnlocked }
        }
        let hc = heroCell
        for pz in puzzles.values where !pz.solved {
            // only puzzles near the hero do any work
            guard let first = pz.tiles.first, abs(first.cell.x - hc.x) < 14, abs(first.cell.y - hc.y) < 14 else { continue }
            let idx = pz.tiles.firstIndex { $0.cell == hc }
            let entered = idx != nil && idx != pz.on
            pz.on = idx
            switch pz.def.kind {
            case .plates:
                if pz.lit.contains(true) {
                    pz.timer -= dt
                    if pz.timer <= 0 { resetPlates(pz) }
                }
                if entered, let i = idx, !pz.lit[i] {
                    if !pz.lit.contains(true) {
                        pz.timer = pz.def.seconds
                        game.showToast(BloomToast(title: tr("Загадка острова"), subtitle: BloomQuests.rule(pz.def)))
                    }
                    pz.lit[i] = true
                    pz.tiles[i].node.texture = tex("bloom_plate_1")
                    pz.tiles[i].node.run(.sequence([.scale(to: 1.15, duration: 0.06), .scale(to: 1, duration: 0.1)]))
                    spark(at: CGPoint(x: pz.tiles[i].node.position.x, y: pz.tiles[i].node.position.y + 6), spread: 6, gold: true)
                    Sfx.play(.select, volume: 0.6)
                    buzz(light)
                    floatText("\(pz.lit.filter { $0 }.count)/\(pz.lit.count)", at: CGPoint(x: heroPos.x, y: heroPos.y + 22), color: UIColor(red: 1, green: 0.85, blue: 0.3, alpha: 1))
                    if pz.lit.allSatisfy({ $0 }) { solve(pz) }
                }
            case .lanterns:
                if entered, let i = idx {
                    if pz.timer == 0 {
                        pz.timer = 1
                        game.showToast(BloomToast(title: tr("Загадка острова"), subtitle: BloomQuests.rule(pz.def)))
                    }
                    flip(pz, i, fx: true)
                    Sfx.play(.select, volume: 0.6)
                    buzz(light)
                    if pz.lit.allSatisfy({ $0 }) { solve(pz) }
                }
            case .runes:
                updateRunes(pz, entered: entered ? idx : nil, dt)
            }
        }
    }

    private func resetPlates(_ pz: Puzzle) {
        pz.lit = pz.lit.map { _ in false }
        for t in pz.tiles { t.node.texture = tex("bloom_plate_0"); puff(at: t.node.position, n: 2) }
        Sfx.play(.error, volume: 0.5)
        floatText(tr("Время вышло!"), at: CGPoint(x: heroPos.x, y: heroPos.y + 22), color: UIColor(red: 1, green: 0.5, blue: 0.5, alpha: 1))
    }

    /// Runes: step on any rune to see the order, then walk it. A wrong rune shows the order again.
    private func updateRunes(_ pz: Puzzle, entered: Int?, _ dt: TimeInterval) {
        if pz.step < 0 {
            pz.timer -= dt
            if pz.timer <= 0 { pz.step = 0 }
            return
        }
        guard let i = entered else { return }
        #if DEBUG
        print("[puzzle] rune \(i) entered, step \(pz.step) of \(pz.order)")
        #endif
        if pz.order.isEmpty {
            pz.order = (0..<pz.def.size).map { _ in Int.random(in: 0..<pz.tiles.count) }
            // no rune twice in a row: stepping again on the tile you stand on is awkward
            for k in 1..<pz.order.count where pz.order[k] == pz.order[k - 1] { pz.order[k] = (pz.order[k] + 1) % pz.tiles.count }
            game.showToast(BloomToast(title: tr("Загадка острова"), subtitle: BloomQuests.rule(pz.def)))
            showOrder(pz)
            return
        }
        let t = pz.tiles[i].node
        if pz.order[pz.step] == i {
            pz.step += 1
            tint(t, i, bright: true)
            t.run(.sequence([.wait(forDuration: 0.3), .run { [weak self] in if pz.solved == false { self?.tint(t, i, bright: false) } }]))
            Sfx.play(.select, volume: 0.6)
            buzz(light)
            spark(at: CGPoint(x: t.position.x, y: t.position.y + 6), spread: 6)
            if pz.step >= pz.order.count { solve(pz) }
        } else {
            Sfx.play(.error, volume: 0.5)
            buzz(heavy)
            shake(1.5)
            floatText(tr("Не тот порядок"), at: CGPoint(x: heroPos.x, y: heroPos.y + 22), color: UIColor(red: 1, green: 0.5, blue: 0.5, alpha: 1))
            showOrder(pz)
        }
    }

    private func showOrder(_ pz: Puzzle) {
        pz.step = -1
        let beat = 0.55
        pz.timer = 0.6 + beat * Double(pz.order.count)
        for (k, i) in pz.order.enumerated() {
            let t = pz.tiles[i].node
            t.run(.sequence([.wait(forDuration: 0.6 + beat * Double(k)), .run { [weak self] in
                self?.tint(t, i, bright: true)
                Sfx.play(.select, volume: 0.35)
            }, .scale(to: 1.12, duration: 0.08), .scale(to: 1, duration: 0.12), .wait(forDuration: beat - 0.25), .run { [weak self] in
                self?.tint(t, i, bright: false)
            }]))
        }
    }

    private func solve(_ pz: Puzzle) {
        pz.solved = true
        let r = game.puzzleSolvedReward(pz.def)
        let c = pz.tiles.reduce(CGPoint.zero) { CGPoint(x: $0.x + $1.node.position.x, y: $0.y + $1.node.position.y) }
        let mid = CGPoint(x: c.x / CGFloat(pz.tiles.count), y: c.y / CGFloat(pz.tiles.count))
        for (i, t) in pz.tiles.enumerated() {
            t.node.run(.sequence([.wait(forDuration: 0.08 * Double(i)), .run { [weak self] in
                guard let self else { return }
                if pz.def.kind == .runes { self.tint(t.node, i, bright: true) } else { t.node.texture = self.tex(self.tileTex(pz.def.kind, lit: true)) }
                self.spark(at: CGPoint(x: t.node.position.x, y: t.node.position.y + 6), spread: 10, gold: true)
            }, .scale(to: 1.2, duration: 0.08), .scale(to: 1, duration: 0.12)]))
        }
        for _ in 0..<20 { spark(at: CGPoint(x: mid.x, y: mid.y + 8), spread: 30, gold: true) }
        hitStop(0.06)
        shake(3)
        Sfx.play(.victory)
        buzz(heavy)
        emit(nil, max(6, r.coins / 4), from: mid, maxPieces: 8, spread: 20)
        game.showToast(BloomToast(title: tr("Загадка решена!"), subtitle: tr("+%@ монет, +%@ росинок", r.coins, r.gems)))
    }

    /// Level-up gift taken (big) or a mastery level reached: a burst of confetti around the hero.
    private func celebrate(big: Bool) {
        let colors: [UIColor] = [UIColor(red: 1, green: 0.82, blue: 0.25, alpha: 1), UIColor(red: 1, green: 0.45, blue: 0.5, alpha: 1),
                                 UIColor(red: 0.45, green: 0.75, blue: 1, alpha: 1), UIColor(red: 0.55, green: 0.9, blue: 0.45, alpha: 1)]
        let n = big ? 36 : 16
        for i in 0..<n {
            let c = SKSpriteNode(color: colors[i % colors.count], size: CGSize(width: 2, height: 3))
            c.position = CGPoint(x: heroPos.x, y: heroPos.y + 14)
            c.zPosition = 3100
            c.zRotation = CGFloat.random(in: 0...(2 * .pi))
            world.addChild(c)
            let a = CGFloat.random(in: 0.3...(.pi - 0.3)), v = CGFloat.random(in: big ? 40...80 : 25...50)
            let dx = cos(a) * v, dy = sin(a) * v
            c.run(.sequence([
                .group([.moveBy(x: dx, y: dy, duration: 0.35), .rotate(byAngle: 6, duration: 0.9)]),
                .group([.moveBy(x: dx * 0.2, y: -40, duration: 0.8), .fadeOut(withDuration: 0.8)]),
                .removeFromParent()]))
        }
        for _ in 0..<(big ? 14 : 6) { spark(at: CGPoint(x: heroPos.x, y: heroPos.y + 12), spread: 24, gold: true) }
        if big { shake(2.5); buzz(heavy); coinRain() } else { buzz(medium) }
    }

    // MARK: - daily challenge: a seeded arena, 2 minutes, points instead of loot (BloomChallenge.swift)

    private static let challengeIsland = -1
    private var chActive = false
    private var chRNG = SeededRNG(0)
    private var chGoldenAt: TimeInterval = 0

    private func startChallengeRun() {
        guard !away, !chActive else { return }
        if fishing != nil { endFishing() }
        chActive = true
        chRNG = SeededRNG(game.challengeSeed)
        returnPos = heroPos
        game.inDungeon = true
        veil {
            self.buildArena()
            for _ in 0..<20 { self.chPlace(delay: Double.random(in: 0...0.3)) }
            self.chGoldenAt = self.now + 15
            self.petPos = self.heroPos
            // the clock starts when the arena is on screen
            self.game.challenge?.endsAt = Date().addingTimeInterval(BloomChallenge.seconds)
            self.game.showToast(BloomToast(title: tr("Испытание дня"), subtitle: tr("Набери как можно больше очков за 2 минуты")))
            Sfx.play(.start, volume: 0.9)
        }
        Sfx.play(.chest, volume: 0.6)
    }

    /// The next thing in today's sequence, on a free floor cell. Same kinds in the same order for everyone.
    private func chPlace(delay: Double) {
        let hc = heroCell
        let free = arenaCells.filter { res[$0] == nil && abs($0.x - hc.x) + abs($0.y - hc.y) > 1 }
        guard !free.isEmpty else { return }
        let c = free[Int(chRNG.next() % UInt64(free.count))]
        let k = BloomChallenge.kinds[Int(chRNG.next() % UInt64(BloomChallenge.kinds.count))]
        spawn(k, at: c, island: Self.challengeIsland, delay: delay)
    }

    private func challengeScored(_ r: Res, mult: Int, at p: CGPoint) {
        let base = BloomChallenge.points[r.kind] ?? 5
        let pts = Int((Double(base) * (1 + 0.2 * Double(mult - 1))).rounded()) * (r.golden ? 5 : 1)
        game.addChallengePoints(pts)
        floatText("+\(pts)", at: CGPoint(x: p.x, y: p.y + 18), color: UIColor(red: 1, green: 0.85, blue: 0.3, alpha: 1), size: r.golden ? 9 : 7, rise: 16)
        if r.golden {
            for _ in 0..<16 { spark(at: CGPoint(x: p.x, y: p.y + 8), spread: 26, gold: true) }
            Sfx.play(.victory, volume: 0.6)
        }
        run(.sequence([.wait(forDuration: 0.5), .run { [weak self] in self?.chPlace(delay: 0) }]))
    }

    private var chTickShown = 0
    private func updateChallenge(_ dt: TimeInterval) {
        guard chActive, arena != nil else { return }
        guard let c = game.challenge else { endChallengeRun(); return }
        if now >= chGoldenAt {
            // a golden one every 20 s: worth five times the points
            chGoldenAt = now + 20
            let list = res.values.filter { $0.island == Self.challengeIsland && !$0.golden }.sorted { ($0.cell.x, $0.cell.y) < ($1.cell.x, $1.cell.y) }
            if !list.isEmpty {
                let r = list[Int(chRNG.next() % UInt64(list.count))]
                r.golden = true
                r.node.run(.colorize(with: Self.goldTint, colorBlendFactor: 0.55, duration: 0.3))
                for _ in 0..<10 { spark(at: CGPoint(x: r.node.position.x, y: r.node.position.y + 8), spread: 16, gold: true) }
                Sfx.play(.sparkle, volume: 0.6)
            }
        }
        let left = Int(c.endsAt.timeIntervalSinceNow.rounded(.up))
        if left <= 5, left > 0, left != chTickShown { chTickShown = left; Sfx.play(.tick, volume: 0.8) }
        if Date() >= c.endsAt { endChallengeRun() }
    }

    private func endChallengeRun() {
        guard chActive else { return }
        chActive = false
        Sfx.play(.end, volume: 0.9)
        buzz(heavy)
        veil {
            for r in self.res.values where r.island == Self.challengeIsland {
                r.node.removeFromParent(); r.shadow.removeFromParent(); self.res[r.cell] = nil
            }
            self.teardownDungeon()
            self.heroPos = self.returnPos
            self.hero.position = self.heroPos
            self.cam.position = self.heroPos
            self.petPos = self.heroPos
            self.game.finishChallenge()
        }
    }

    // MARK: - automation: a garden hut plot and a waystone on every owned island (BloomAutomation.swift)

    private var hutNodes: [Int: (cell: Cell, node: SKSpriteNode, bubble: SKSpriteNode)] = [:]
    private var stoneNodes: [Int: (cell: Cell, node: SKSpriteNode)] = [:]
    private var hutShown: [Int: Int] = [:]

    /// Fixed cells, chosen the same way every launch: the hut a bit below-left of the island's middle,
    /// the waystone a bit above-right, both with open ground around and clear of islanders and puzzles.
    private func placeAutomation() {
        for id in game.owned.sorted() where hutNodes[id] == nil || stoneNodes[id] == nil {
            let cs = cells(of: id)
            let set = Set(cs)
            let mid = CGPoint(x: CGFloat(cs.map(\.x).reduce(0, +)) / CGFloat(max(1, cs.count)), y: CGFloat(cs.map(\.y).reduce(0, +)) / CGFloat(max(1, cs.count)))
            func clear(_ c: Cell) -> Bool {
                guard roomy(c, set), roomy(Cell(x: c.x, y: c.y - 1), set), roomy(Cell(x: c.x - 1, y: c.y), set), roomy(Cell(x: c.x + 1, y: c.y), set) else { return false }
                for dx in -1...1 { for dy in -1...1 where folkCells.contains(Cell(x: c.x + dx, y: c.y + dy)) { return false } }
                return true
            }
            // small or crowded islands (4: a thin diamond with an islander and lanterns) have no cell with
            // open ground on three sides; there, one free cell to walk up to from below is enough
            func loose(_ c: Cell) -> Bool {
                guard roomy(c, set), roomy(Cell(x: c.x, y: c.y - 1), set) else { return false }
                return ![(0, 1), (-1, 0), (1, 0)].contains { folkCells.contains(Cell(x: c.x + $0.0, y: c.y + $0.1)) }
            }
            func pick(_ ox: CGFloat, _ oy: CGFloat) -> Cell? {
                let strict = cs.filter(clear)
                return (strict.isEmpty ? cs.filter(loose) : strict).min { a, b in
                    let da = hypot(CGFloat(a.x) - mid.x - ox, CGFloat(a.y) - mid.y - oy), db = hypot(CGFloat(b.x) - mid.x - ox, CGFloat(b.y) - mid.y - oy)
                    return da != db ? da < db : (a.x, a.y) < (b.x, b.y)
                }
            }
            if hutNodes[id] == nil, let c = pick(-3, -2) {
                clearCell(c)
                let node = SKSpriteNode(texture: tex("bloom_hut_\(game.hut(id)?.level ?? 0)"))
                node.anchorPoint = CGPoint(x: 0.5, y: 2 / 26)
                let p = basePoint(c)
                node.position = p
                node.zPosition = 500 - p.y
                world.addChild(node)
                let bubble = SKSpriteNode(texture: tex("bloom_bubble_gift"))
                bubble.anchorPoint = CGPoint(x: 0.5, y: 0)
                bubble.position = CGPoint(x: 0, y: 25)
                bubble.isHidden = true
                bubble.run(.repeatForever(.sequence([.moveBy(x: 0, y: 2, duration: 0.5), .moveBy(x: 0, y: -2, duration: 0.5)])))
                node.addChild(bubble)
                hutNodes[id] = (c, node, bubble)
                folkCells.insert(c)
                refreshHut(id, pop: false)
            }
            if stoneNodes[id] == nil, let c = pick(3, 2) {
                clearCell(c)
                let node = SKSpriteNode(texture: tex("bloom_waystone_0"))
                node.anchorPoint = CGPoint(x: 0.5, y: 2 / 24)
                let p = basePoint(c)
                node.position = p
                node.zPosition = 500 - p.y
                node.run(.repeatForever(.animate(with: [tex("bloom_waystone_0"), tex("bloom_waystone_1")], timePerFrame: 0.7)))
                world.addChild(node)
                node.isHidden = !game.waystonesUnlocked
                stoneNodes[id] = (c, node)
                folkCells.insert(c)
            }
            #if DEBUG
            if logFPS {
                let h = hutNodes[id]?.cell, st = stoneNodes[id]?.cell
                print("[auto] island \(id): hut \(h.map { "\($0.x),\($0.y)" } ?? "NONE") stone \(st.map { "\($0.x),\($0.y)" } ?? "NONE")")
            }
            #endif
        }
    }

    private func refreshHut(_ id: Int, pop: Bool) {
        guard let h = hutNodes[id] else { return }
        let lv = game.hut(id)?.level ?? 0
        if hutShown[id] != lv {
            hutShown[id] = lv
            h.node.texture = tex("bloom_hut_\(lv)")
            h.node.size = h.node.texture!.size()
        }
        // the plot shows only once huts can be built; a hut shows its bubble when half full
        h.node.isHidden = lv == 0 && !game.hutsUnlocked
        let fill = game.hutFill(id)
        h.bubble.isHidden = lv == 0 || fill < 0.5
        h.bubble.alpha = fill >= 1 ? 1 : 0.6
        if pop {
            h.node.run(.sequence([.scale(to: 1.15, duration: 0.08), .scale(to: 1, duration: 0.12)]))
            spark(at: CGPoint(x: h.node.position.x, y: h.node.position.y + 10), spread: 10, gold: true)
            puff(at: h.node.position, n: 6)
        }
    }

    private func teleport(to id: Int) {
        guard let w = stoneNodes[id], !away, !fainted else { return }
        Sfx.play(.chest, volume: 0.6)
        buzz(light)
        veil {
            self.heroPos = CGPoint(x: CGFloat(w.cell.x) * self.T + 8, y: CGFloat(w.cell.y - 1) * self.T + 8)
            self.hero.position = self.heroPos
            self.cam.position = self.heroPos
            for h in self.helpers { h.pos = CGPoint(x: self.heroPos.x + CGFloat.random(in: -10...10), y: self.heroPos.y - 6); h.target = nil }
            self.petPos = CGPoint(x: self.heroPos.x - 10, y: self.heroPos.y)
            self.spark(at: CGPoint(x: self.heroPos.x, y: self.heroPos.y + 8), spread: 12, gold: false)
        }
    }


    private func debugGoTo(_ to: String) {
        var c: Cell?
        if to.hasPrefix("npc:") { c = folkNodes[String(to.dropFirst(4))]?.cell }
        if to.hasPrefix("puzzle:"), let pz = puzzles[String(to.dropFirst(7))] { c = pz.tiles.first?.cell }
        if to.hasPrefix("hut:"), let i = Int(to.dropFirst(4)) { c = hutNodes[i]?.cell }
        if to.hasPrefix("stone:"), let i = Int(to.dropFirst(6)) { c = stoneNodes[i]?.cell }
        if to.hasPrefix("tile:") {   // tile:45,11
            let xy = to.dropFirst(5).split(separator: ",").compactMap { Int($0) }
            if xy.count == 2 { c = Cell(x: xy[0], y: xy[1] + 1) }
        }
        guard let c else { print("[bloom] goTo \(to): not placed"); return }
        heroPos = CGPoint(x: CGFloat(c.x) * T + 8, y: CGFloat(c.y - 1) * T + 8)
        print("[bloom] goTo \(to) at \(c.x),\(c.y)")
    }

    #if DEBUG
    /// -bloomSolve p1: steps the hero across the puzzle's tiles the way a player would (plates: each
    /// once, quickly; runes: one wrong rune first, then the shown order; lanterns: a solving set of
    /// presses found by trying every combination). Exercises the real puzzle logic, timers and reward.
    private func debugSolve(_ id: String) {
        guard let pz = puzzles[id] else { print("[puzzle] \(id): not placed"); return }
        let off = CGPoint(x: CGFloat(pz.tiles[0].cell.x) * T + 8, y: CGFloat(pz.tiles[0].cell.y - 2) * T + 8)
        func at(_ i: Int) -> CGPoint { CGPoint(x: CGFloat(pz.tiles[i].cell.x) * T + 8, y: CGFloat(pz.tiles[i].cell.y) * T + 8) }
        var steps: [SKAction] = []
        func stand(_ p: CGPoint, _ wait: Double) { steps += [.run { [weak self] in self?.heroPos = p }, .wait(forDuration: wait)] }
        print("[puzzle] \(id) \(pz.def.kind) \(pz.tiles.count) tiles, solved=\(pz.solved)")
        switch pz.def.kind {
        case .plates:
            for i in pz.tiles.indices { stand(at(i), 0.4); stand(off, 0.15) }
        case .lanterns:
            let n = pz.lit.count
            var presses: [Int] = []
            for mask in 0..<(1 << n) {
                var l = pz.lit
                for i in 0..<n where mask & (1 << i) != 0 { for j in [i - 1, i, i + 1] where j >= 0 && j < n { l[j].toggle() } }
                if l.allSatisfy({ $0 }) { presses = (0..<n).filter { mask & (1 << $0) != 0 }; break }
            }
            print("[puzzle] \(id) lanterns \(pz.lit.map { $0 ? 1 : 0 }) -> press \(presses)")
            for i in presses { stand(at(i), 0.35); stand(off, 0.2) }
        case .runes:
            stand(at(0), 0.3)                                   // shows the order
            steps.append(.wait(forDuration: 0.8 + 0.55 * Double(pz.def.size)))
            steps.append(.run { [weak self] in
                guard let self else { return }
                print("[puzzle] \(id) order \(pz.order)")
                var more: [SKAction] = []
                func go(_ p: CGPoint, _ w: Double) { more += [.run { [weak self] in self?.heroPos = p }, .wait(forDuration: w)] }
                // one wrong rune first: it must replay the order and accept it afterwards
                let wrong = (pz.order[0] + 1) % pz.tiles.count
                go(off, 0.2); go(at(wrong), 0.3); go(off, 0.6 + 0.55 * Double(pz.order.count) + 0.4)
                for (k, i) in pz.order.enumerated() {
                    if k > 0, pz.order[k - 1] == i { go(off, 0.2) }
                    go(at(i), 0.3); go(off, 0.15)
                }
                self.run(.sequence(more))
            })
        }
        steps.append(.wait(forDuration: pz.def.kind == .runes ? 9 : 1))   // runes queue their own steps after the replay
        steps.append(.run { [weak self] in
            guard let self else { return }
            print("[puzzle] \(id) solved=\(pz.solved) saved=\(self.game.puzzleSolved(id)) coins=\(self.game.coins)")
        })
        run(.sequence([.wait(forDuration: 1.5), .sequence(steps)]))
    }
    #endif

    private func nearestFolk(within r: CGFloat) -> String? {
        var best = r, id: String?
        for (k, v) in folkNodes {
            let d = hypot(v.node.position.x - heroPos.x, v.node.position.y - heroPos.y)
            if d < best { best = d; id = k }
        }
        return id
    }

    // MARK: - golden hour (our own event: everything turns gold, drops double)

    private let goldOverlay = SKSpriteNode()
    private var goldenNext: TimeInterval = 75
    private var goldenLeft: TimeInterval = 0
    private var petalClock: TimeInterval = 0

    private func updateGolden(_ dt: TimeInterval) {
        if goldenLeft > 0 {
            goldenLeft -= dt
            petalClock += dt
            while petalClock > 0.06 {
                petalClock -= 0.06
                let p = CGPoint(x: cam.position.x + CGFloat.random(in: -70...70), y: cam.position.y + 150)
                let coin = Int.random(in: 0..<3) == 0
                let n = SKSpriteNode(texture: tex(coin ? "bloom_item_coin" : "bloom_fx_petal"))
                n.setScale(coin ? 0.45 : 1)
                n.position = p
                n.zPosition = 3900
                world.addChild(n)
                let fall = CGFloat.random(in: 40...60)
                n.run(.sequence([.group([.moveBy(x: CGFloat.random(in: -30...30), y: -300, duration: Double(300 / fall)),
                                         .rotate(byAngle: CGFloat.random(in: -6...6), duration: Double(300 / fall))]),
                                 .removeFromParent()]))
            }
            if goldenLeft <= 0 { endGolden() }
            return
        }
        goldenNext -= dt
        if goldenNext <= 0, !away { startGolden() }
    }

    // MARK: - guide arrow (show, don't tell: points at what the current goal needs)

    private let guide = SKSpriteNode()
    private let guideHolder = SKNode()
    private var guideClock: TimeInterval = 0
    private var lastHeroHits = 0
    private var idleTime: TimeInterval = 0

    private func updateGuide(_ dt: TimeInterval) {
        if guide.parent == nil {
            guide.texture = tex("bloom_ui_arrow")
            guide.size = guide.texture!.size()
            guideHolder.zPosition = 3500
            guideHolder.alpha = 0
            world.addChild(guideHolder)
            guideHolder.addChild(guide)
            guide.run(.repeatForever(.sequence([.moveBy(x: 0, y: 3, duration: 0.35), .moveBy(x: 0, y: -3, duration: 0.35)])))
        }
        // only while learning (first goals) or when the player seems stuck
        idleTime = heroHits == lastHeroHits ? idleTime + dt : 0
        lastHeroHits = heroHits
        guideClock += dt
        guard guideClock > 0.4 else { return }
        guideClock = 0
        let show = game.panel == nil && (game.goalIndex < 8 || idleTime > 8)
        let p = show ? guideTarget() : nil
        if let p {
            if guideHolder.alpha == 0 { guideHolder.position = p } else {
                guideHolder.run(.move(to: p, duration: 0.25), withKey: "move")
            }
            guideHolder.run(.fadeAlpha(to: 1, duration: 0.2), withKey: "fade")
        } else if guideHolder.alpha > 0 {
            guideHolder.run(.fadeAlpha(to: 0, duration: 0.25), withKey: "fade")
        }
    }

    private func guideTarget() -> CGPoint? {
        guard let g = game.goal, !game.goalDone else { return nil }
        let kinds: [GatherKind]
        if g.key == "gather.tree" { kinds = [.tree, .pine, .palm, .snowpine, .skytree] }
        else if g.key == "gather.rock" { kinds = [.rock, .rock_iron, .rock_gold] }
        else if g.key.hasPrefix("item."), let it = BItem(rawValue: String(g.key.dropFirst(5))) {
            kinds = GatherKind.allCases.filter { $0.drops.contains { $0.item == it } }
        } else if g.key == "islands" {
            let near = signs.values.min { hypot($0.position.x - heroPos.x, $0.position.y - heroPos.y) < hypot($1.position.x - heroPos.x, $1.position.y - heroPos.y) }
            return near.map { CGPoint(x: $0.position.x, y: $0.position.y + 26) }
        } else if g.key == "friends" || g.key == "puzzles" {
            // the nearest islander still asking, or the nearest unsolved puzzle
            let pts: [CGPoint] = g.key == "friends"
                ? BloomQuests.islanders.filter { !game.isFriend($0) }.compactMap { folkNodes[$0.id].map { CGPoint(x: $0.node.position.x, y: $0.node.position.y + 34) } }
                : puzzles.values.filter { !$0.solved }.compactMap { $0.tiles.first.map { CGPoint(x: $0.node.position.x, y: $0.node.position.y + 14) } }
            guard let p = pts.min(by: { hypot($0.x - heroPos.x, $0.y - heroPos.y) < hypot($1.x - heroPos.x, $1.y - heroPos.y) }),
                  hypot(p.x - heroPos.x, p.y - heroPos.y) > 30 else { return nil }
            return p
        } else if g.key == "huts" {
            let pts = hutNodes.filter { game.hut($0.key) == nil }.map { CGPoint(x: $0.value.node.position.x, y: $0.value.node.position.y + 22) }
            guard let p = pts.min(by: { hypot($0.x - heroPos.x, $0.y - heroPos.y) < hypot($1.x - heroPos.x, $1.y - heroPos.y) }),
                  hypot(p.x - heroPos.x, p.y - heroPos.y) > 30 else { return nil }
            return p
        } else { return nil }
        let best = res.values.filter { kinds.contains($0.kind) }
            .min { hypot($0.node.position.x - heroPos.x, $0.node.position.y - heroPos.y) < hypot($1.node.position.x - heroPos.x, $1.node.position.y - heroPos.y) }
        guard let b = best, hypot(b.node.position.x - heroPos.x, b.node.position.y - heroPos.y) > 14 else { return nil }
        return CGPoint(x: b.node.position.x, y: b.node.position.y + b.node.size.height + 2)
    }

    private func startGolden(duration: Double? = nil) {
        let d = duration ?? game.goldenDuration
        if goldenLeft > 0 {  // already golden: just make it last longer
            goldenLeft += d
            game.goldenUntil = Date().addingTimeInterval(goldenLeft)
            Sfx.play(.sparkle)
            return
        }
        goldenLeft = d
        game.goldenUntil = Date().addingTimeInterval(d)
        goldOverlay.isHidden = false
        goldOverlay.run(.fadeAlpha(to: 0.16, duration: 0.8))
        world.run(.sequence([.wait(forDuration: 0.2), .run { [weak self] in self?.spawnChest(near: true) }]))
        shake(2)
        buzz(heavy)
        Sfx.play(.victory)
        Sfx.play(.sparkle, after: 0.4)
    }

    private func endGolden() {
        goldenLeft = 0
        goldenNext = GoldenHour.every
        game.goldenUntil = nil
        goldOverlay.run(.sequence([.fadeAlpha(to: 0, duration: 1.2), .hide()]))
    }

    private func talentsChanged() {
        for (_, s) in signs { s.removeFromParent() }
        signs.removeAll()
        for i in game.world.bridges.indices { refreshBridge(i) }
        for _ in 0..<20 { petal(at: CGPoint(x: heroPos.x + CGFloat.random(in: -10...10), y: heroPos.y + 6)) }
    }

    // MARK: - goals

    private func goalFX() {
        for i in 0..<28 {
            let a = CGFloat(i) / 28 * 2 * .pi
            particle(i % 2 == 0 ? "bloom_fx_petal" : "bloom_fx_spark", at: CGPoint(x: heroPos.x, y: heroPos.y + 10),
                     v: CGVector(dx: cos(a) * 34, dy: sin(a) * 34 + 14), life: 0.8)
        }
        shake(2)
        buzz(heavy)
    }

    // MARK: - helpers (Bloomlings)

    private final class Helper {
        let color: String
        let node = SKSpriteNode()
        let shadow = SKSpriteNode()
        var pos: CGPoint
        weak var target: Res?
        var hitTimer: TimeInterval = 0
        var clock: TimeInterval = 0
        init(color: String, pos: CGPoint) { self.color = color; self.pos = pos }
    }
    private var helpers: [Helper] = []

    private func addHelper(_ color: String, animated: Bool) {
        let h = Helper(color: color, pos: CGPoint(x: heroPos.x + CGFloat.random(in: -10...10), y: heroPos.y - 6))
        h.node.texture = tex("bloom_helper_\(color)_idle_0")
        h.node.size = h.node.texture!.size()
        h.node.anchorPoint = CGPoint(x: 0.5, y: 2 / 16)
        h.shadow.texture = tex("bloom_shadow")
        h.shadow.size = CGSize(width: 9, height: 3)
        h.shadow.zPosition = -800
        world.addChild(h.shadow)
        world.addChild(h.node)
        helpers.append(h)
        if animated {
            pop(h.node, delay: 0)
            for _ in 0..<14 { petal(at: CGPoint(x: h.pos.x, y: h.pos.y + 6)) }
            shake(2)
        }
    }

    private func onLand(_ p: CGPoint) -> Bool { land.contains(Cell(x: Int(floor(p.x / T)), y: Int(floor(p.y / T)))) }

    private func updateHelpers(_ dt: TimeInterval) {
        guard !chActive else { return }   // the challenge is the hero's alone
        let heroTarget = target()
        for (i, h) in helpers.enumerated() {
            h.clock += dt
            h.hitTimer += dt
            if let t = h.target, res[t.cell] !== t { h.target = nil }
            if h.target == nil {
                var best: Res?
                var bd: CGFloat = 70
                let taken = Set(helpers.compactMap { $0.target.map { ObjectIdentifier($0) } })
                for r in res.values where r !== heroTarget && !taken.contains(ObjectIdentifier(r)) {
                    let d = hypot(r.node.position.x - heroPos.x, r.node.position.y - heroPos.y)
                    if d < bd { bd = d; best = r }
                }
                h.target = best
            }
            var goal: CGPoint
            var working = false
            if let t = h.target {
                let side: CGFloat = h.pos.x < t.node.position.x ? -7 : 7
                goal = CGPoint(x: t.node.position.x + side, y: t.node.position.y)
                working = hypot(goal.x - h.pos.x, goal.y - h.pos.y) < 2.5
            } else {
                let a = CGFloat(i) * 2.1 + 2.4
                goal = CGPoint(x: heroPos.x + cos(a) * 14, y: heroPos.y + sin(a) * 9)
            }
            let d = CGVector(dx: goal.x - h.pos.x, dy: goal.y - h.pos.y)
            let l = hypot(d.dx, d.dy)
            let moving = l > 2.5
            if moving {
                let sp: CGFloat = min(l * 4, 46 * game.helperSpeed) * CGFloat(dt)
                let np = CGPoint(x: h.pos.x + d.dx / l * sp, y: h.pos.y + d.dy / l * sp)
                let c = Cell(x: Int(floor(np.x / T)), y: Int(floor(np.y / T)))
                if land.contains(c) { h.pos = np } else { h.target = nil }
                if abs(d.dx) > 0.5 { h.node.xScale = d.dx > 0 ? 1 : -1 }
                h.node.texture = tex("bloom_helper_\(h.color)_run_\(Int(h.clock * 8) % 2)")
            } else {
                h.node.texture = tex("bloom_helper_\(h.color)_idle_\(Int(h.clock * 2) % 2)")
            }
            let golden = h.color == "gold"
            if working, let t = h.target, h.hitTimer > (golden ? 0.6 : 0.9) {
                h.hitTimer = 0
                h.node.xScale = t.node.position.x > h.pos.x ? 1 : -1
                h.node.run(.sequence([.moveBy(x: 0, y: 2, duration: 0.06), .moveBy(x: 0, y: -2, duration: 0.08)]))
                var dmg = game.helperDamage * (golden ? 2 : 1)
                if game.hasT("h5"), Double.random(in: 0..<1) < 0.12 {
                    dmg *= 2
                    floatText(tr("крит"), at: CGPoint(x: t.node.position.x, y: t.node.position.y + 16), color: UIColor(red: 1, green: 0.85, blue: 0.3, alpha: 1), size: 4.5, rise: 8)
                }
                applyHit(t, dmg: dmg, mult: 1, dir: h.node.xScale)
            }
            // lost behind water (or left standing on it): hop back to the hero with a puff. Never while the hero
            // is in the air, and only onto land: a helper dropped on water could not take a step again
            if flight == nil, hypot(h.pos.x - heroPos.x, h.pos.y - heroPos.y) > 90 || !onLand(h.pos) {
                puff(at: h.pos, n: 5)
                let by = CGPoint(x: heroPos.x + CGFloat.random(in: -6...6), y: heroPos.y - 4)
                h.pos = onLand(by) ? by : heroPos
                h.target = nil
                puff(at: h.pos, n: 5)
            }
            h.node.position = CGPoint(x: (h.pos.x * zoom).rounded() / zoom, y: (h.pos.y * zoom).rounded() / zoom)
            h.node.zPosition = 500 - h.pos.y
            h.shadow.position = CGPoint(x: h.node.position.x, y: h.node.position.y - 0.5)
        }
    }

    // MARK: - demo autopilot (video capture without touching the screen)

    private var demoPause: TimeInterval = 0
    private var demoCheckAt: TimeInterval = 0
    private var demoCheckPos = CGPoint.zero
    private var demoDetour = CGVector.zero
    private var demoDetourUntil: TimeInterval = 0
    private var demoDetourSign: CGFloat = 1
    private var demoSign: Int?                       // sign the autopilot is walking to
    private var demoBestDist: CGFloat = .infinity
    private var demoBestAt: TimeInterval = 0
    private var demoSkip: [Int: TimeInterval] = [:]  // signs it couldn't reach, ignored until the time
    private var demoMarketAt: TimeInterval = 0
    private func autopilot() {
        if dungeon != nil { dungeonPilot(); return }
        if carnival { carnivalPilot(); return }
        if game.panel != nil { stickVec = .zero; return }
        if now < demoPause { stickVec = .zero; return }
        if game.goalDone { game.claimGoal(); demoPause = now + 1.2; return }
        for k in [BuildKind.furnace, .market, .anvil, .nursery] where !game.isBuilt(k) && game.canBuild(k) {
            game.build(k); demoPause = now + 1; return
        }
        if game.isBuilt(.nursery) && game.canGrowHelper {
            game.panel = .building(.nursery)
            demoPause = now + 1.8
            run(.sequence([.wait(forDuration: 0.8), .run { [weak self] in self?.game.growHelper() }]))
            return
        }
        if !game.isBuilt(.market) && game.canBuild(.market) {
            game.build(.market); demoPause = now + 1; return
        }
        // keep what the nursery and the next Bloomling need, sell the rest
        let saving = game.s.level >= BuildKind.nursery.unlockLevel
        let keepWood = saving && !game.isBuilt(.nursery) ? 28 : 8
        let keepBerry = saving ? 12 + game.helpers.count * 10 + 10 : 0
        let keepFlower = saving ? 4 + game.helpers.count * 4 : 0
        if game.isBuilt(.market), now > demoMarketAt, !ProcessInfo.processInfo.arguments.contains("-bloomShowcase"), game.count(.wood) - keepWood + game.count(.berry) - keepBerry > 16 {
            demoMarketAt = now + 20
            game.panel = .building(.market)
            demoPause = now + 1.6
            run(.sequence([.wait(forDuration: 0.7), .run { [weak self] in
                guard let g = self?.game else { return }
                for (item, keep) in [(BItem.berry, keepBerry), (.flower, keepFlower), (.wood, keepWood)] where g.count(item) > keep {
                    for _ in 0..<(g.count(item) - keep) { g.sell(item, all: false) }
                }
            }, .wait(forDuration: 0.8), .run { [weak self] in self?.game.panel = nil }]))
            return
        }
        if game.isBuilt(.furnace), game.queue(for: .furnace)?.left ?? 0 == 0, game.count(.stone) >= 9,
           let r = BuildKind.furnace.recipes.first {
            game.craft(.furnace, r, times: 3)
        }
        // go buy the cheapest island we can afford
        var goal: CGPoint?
        var sign: Int?
        var bestPrice = Int.max
        for (i, s) in signs where (demoSkip[i] ?? 0) < now {
            let b = game.world.bridges[i]
            let id = game.owned.contains(b.a) ? b.b : b.a
            let price = game.islandPrice(id)
            guard game.canBuyIsland(id), price < bestPrice else { continue }
            if hypot(s.position.x - heroPos.x, s.position.y - heroPos.y) < 26 {  // same reach as the context button
                game.buy(id); demoPause = now + 2.5; return
            }
            bestPrice = price; goal = s.position; sign = i
        }
        if sign != demoSign { demoSign = sign; demoBestDist = .infinity; demoBestAt = now }
        if let i = sign, let g = goal {
            // a sign across the water can't be reached in a straight line: give up on it for a while
            let dist = hypot(g.x - heroPos.x, g.y - heroPos.y)
            if dist < demoBestDist - 4 { demoBestDist = dist; demoBestAt = now }
            else if now - demoBestAt > 4 { demoSkip[i] = now + 25; demoSign = nil; return }
        }
        if let t = thief { goal = t.pos }   // a demo player chases the thief first
        if goal == nil, let ch = chests.first { goal = ch.node.position }
        if goal == nil, game.hasShovel, let d = digSpots.first { goal = d.node.position }
        // show off fishing: walk to a pond nearby and stand next to it
        if goal == nil, now > fishCooldown {
            let hc = heroCell
            if let pond = res.values.filter({ $0.kind == .pond && abs($0.cell.x - hc.x) + abs($0.cell.y - hc.y) <= 8 })
                .min(by: { hypot($0.node.position.x - heroPos.x, $0.node.position.y - heroPos.y)
                    < hypot($1.node.position.x - heroPos.x, $1.node.position.y - heroPos.y) }) {
                let d = hypot(pond.node.position.x - heroPos.x, pond.node.position.y - heroPos.y)
                if d < 14 { stickVec = .zero; startFishing(pond); return }
                goal = pond.node.position
            }
        }
        if goal == nil, target() == nil {
            let hc = heroCell
            goal = res.values.min { a, b in
                hypot(CGFloat(a.cell.x - hc.x), CGFloat(a.cell.y - hc.y)) < hypot(CGFloat(b.cell.x - hc.x), CGFloat(b.cell.y - hc.y))
            }?.node.position
        }
        guard let g = goal else { stickVec = .zero; return }
        // straight-line walking can pin the hero against a building: sidestep when stuck
        if now < demoDetourUntil { stickVec = demoDetour; return }
        let d = CGVector(dx: g.x - heroPos.x, dy: g.y - heroPos.y)
        let l = hypot(d.dx, d.dy)
        stickVec = l < 8 ? .zero : CGVector(dx: d.dx / l, dy: d.dy / l)
        if now - demoCheckAt > 0.5 {
            let moved = hypot(heroPos.x - demoCheckPos.x, heroPos.y - demoCheckPos.y)
            if stickVec != .zero, moved < 3 {
                demoDetourSign = -demoDetourSign
                demoDetour = CGVector(dx: -stickVec.dy * demoDetourSign, dy: stickVec.dx * demoDetourSign)
                demoDetourUntil = now + 0.7
            }
            demoCheckAt = now
            demoCheckPos = heroPos
        }
    }

    // MARK: - living play: weak spots, falling trees, dash, the dust-strider, the thief, the merchant

    private var weakSpot: (r: Res, node: SKSpriteNode, until: TimeInterval)?

    /// Now and then a glint shows on something that needs a few more hits: tap it for a big blow.
    private func maybeWeakSpot(_ r: Res, dmg: Int) {
        guard weakSpot == nil, !chActive, r.kind != .pond, r.hp > dmg * 2, Double.random(in: 0..<1) < 0.22 else { return }
        let n = SKSpriteNode(texture: tex("bloom_fx_star"))
        n.position = CGPoint(x: CGFloat.random(in: -4...4), y: r.node.size.height * CGFloat.random(in: 0.35...0.7))
        n.zPosition = 5
        n.setScale(0.1)
        r.node.addChild(n)
        n.run(.sequence([.scale(to: 1.6, duration: 0.12),
                         .repeatForever(.group([.sequence([.scale(to: 2.1, duration: 0.25), .scale(to: 1.5, duration: 0.25)]),
                                                .rotate(byAngle: 1.2, duration: 0.5)]))]))
        weakSpot = (r, n, now + 1.6)
        Sfx.playThrottled(.sparkle, gap: 0.3, volume: 0.5)
    }

    private func clearWeakSpot() {
        guard let w = weakSpot else { return }
        w.node.removeAllActions()
        w.node.run(.sequence([.group([.scale(to: 0.1, duration: 0.1), .fadeOut(withDuration: 0.1)]), .removeFromParent()]))
        weakSpot = nil
    }

    private func tapWeakSpot(_ p: CGPoint) -> Bool {
        guard let w = weakSpot, res[w.r.cell] === w.r, w.node.parent != nil else { return false }
        let at = w.r.node.convert(w.node.position, to: world)
        guard hypot(at.x - p.x, at.y - p.y) < 16, hypot(at.x - heroPos.x, at.y - heroPos.y) < 48 else { return false }
        let r = w.r
        clearWeakSpot()
        let base = game.damage + (r.kind.isTree ? game.axeBonus : 0)
        critFX(r)
        floatText(tr("Точно!"), at: CGPoint(x: at.x, y: at.y + 10), color: UIColor(red: 1, green: 0.9, blue: 0.4, alpha: 1), size: 8)
        for _ in 0..<10 { spark(at: at, spread: 18, gold: false) }
        shake(2.6)
        buzz(heavy, 0.8)
        Sfx.play(.skill, volume: 0.7)
        game.bump("weak")
        applyHit(r, dmg: base * 4 + 2, mult: game.registerHit(now: now), dir: facing)
        return true
    }

    /// A felled tree crashes into the next tree in its way.
    private func toppleInto(from c: Cell, dir: CGFloat) {
        let step = dir > 0 ? 1 : -1
        for dy in [0, 1, -1] {
            let nc = Cell(x: c.x + step, y: c.y + dy)
            guard let n = res[nc], n.kind.isTree else { continue }
            floatText(tr("Бах!"), at: CGPoint(x: n.node.position.x, y: n.node.position.y + 22), size: 7)
            game.bump("topple")
            applyHit(n, dmg: max(1, n.hp / 2 + 1), mult: 1, dir: dir)
            return
        }
    }

    // dash: a quick flick of the stick
    private var dashLeft: TimeInterval = 0
    private var dashDir = CGVector.zero
    private var dashReady: TimeInterval = 0
    private var dashGhost: TimeInterval = 0

    private func dash(_ d: CGVector) {
        guard now >= dashReady, !fainted, fishing == nil, !swinging, !digging, freeze <= 0 else { return }
        dashDir = d
        dashLeft = 0.2
        dashReady = now + 0.75
        if abs(d.dx) > 0.2 { facing = d.dx > 0 ? 1 : -1 }
        puff(at: heroPos, n: 5)
        Sfx.play(.speedup, volume: 0.35)
        buzz(light, 0.5)
        game.bump("dash")
    }

    private func dashTrail(_ dt: TimeInterval) {
        dashGhost -= dt
        guard dashGhost <= 0 else { return }
        dashGhost = 0.035
        let g = SKSpriteNode(texture: heroSprite.texture)
        g.anchorPoint = heroSprite.anchorPoint
        g.xScale = facing
        g.position = CGPoint(x: hero.position.x, y: hero.position.y + heroSprite.position.y)
        g.zPosition = hero.zPosition - 0.2
        g.alpha = 0.45
        g.color = UIColor(red: 1, green: 0.85, blue: 0.95, alpha: 1)
        g.colorBlendFactor = 0.6
        world.addChild(g)
        g.run(.sequence([.fadeOut(withDuration: 0.18), .removeFromParent()]))
    }

    // the dust-strider: after a moment of running the hero hops on and rides faster
    private let mountNode = SKSpriteNode()
    private var riding = false
    private var runFor: TimeInterval = 0
    private var stillFor: TimeInterval = 0
    static let mountLevel = 7

    private func updateRide(_ dt: TimeInterval, moving: Bool) {
        let canRide = game.level >= Self.mountLevel && !away && !chActive && fishing == nil && !fainted
        if moving { runFor += dt; stillFor = 0 } else { stillFor += dt; runFor = 0 }
        if !riding, canRide, runFor > 0.9 { mount(true) }
        else if riding, !canRide || swinging || digging || stillFor > 0.45 { mount(false) }
        if riding {
            mountNode.xScale = facing
            // the strider's head sits at its front edge: lead with it so the rider does not hide it
            mountNode.position.x = facing * 3
            if !moving { mountNode.texture = tex("bloom_mount_idle") }
        }
    }

    private func mount(_ on: Bool) {
        riding = on
        if mountNode.parent == nil {
            mountNode.texture = tex("bloom_mount_idle")
            mountNode.size = mountNode.texture!.size()
            mountNode.anchorPoint = CGPoint(x: 0.5, y: 2 / 18)
            mountNode.zPosition = -0.5
            mountNode.position = CGPoint(x: -1, y: 0)
            hero.addChild(mountNode)
        }
        mountNode.removeAllActions()
        heroSprite.removeAction(forKey: "ride")
        if on {
            mountNode.isHidden = false
            mountNode.alpha = 1
            mountNode.setScale(1)
            mountNode.xScale = facing
            mountNode.position.x = facing * 3
            heroSprite.run(.sequence([.moveTo(y: 13, duration: 0.08), .moveTo(y: 9, duration: 0.08)]), withKey: "ride")
            heroShadow.run(.scaleX(to: 1.6, y: 1.2, duration: 0.1))
            puff(at: heroPos, n: 6)
            Sfx.playThrottled(.plop, gap: 0.5, volume: 0.5)
            if game.stat("ride") == 0 { game.showToast(BloomToast(title: tr("Пылеход"), subtitle: tr("Беги, и он сам подхватит. Встань, и ты спрыгнешь"))) }
            game.bump("ride")
        } else {
            mountNode.isHidden = true
            heroSprite.run(.sequence([.moveTo(y: 3, duration: 0.06), .moveTo(y: 0, duration: 0.06)]), withKey: "ride")
            heroShadow.run(.scale(to: 1, duration: 0.1))
        }
    }

    // the thief: a masked mole with a sack runs off; catch it before it digs away
    private final class Thief {
        let node: SKSpriteNode
        var pos: CGPoint
        var dir = CGVector(dx: 1, dy: 0)
        var left: TimeInterval = 24
        var restIn: TimeInterval = 3.5
        var rest: TimeInterval = 0
        var clock: TimeInterval = 0
        init(node: SKSpriteNode, pos: CGPoint) { self.node = node; self.pos = pos }
    }
    private var thief: Thief?

    private func spawnThief() {
        if logFPS { print(String(format: "[play] thief appears at %.1f s", now)) }
        guard let c = cellsNearHero(80, minDist: 36).dropFirst(3).first?.0 else { coinRain(); return }
        let p = basePoint(c)
        let n = SKSpriteNode(texture: tex("bloom_thief_0"))
        n.anchorPoint = CGPoint(x: 0.5, y: 2 / 16)
        n.position = p
        n.setScale(0.1)
        world.addChild(n)
        n.run(.scale(to: 1, duration: 0.2))
        puff(at: p, n: 6)
        thief = Thief(node: n, pos: p)
        game.showToast(BloomToast(title: tr("Воришка!"), subtitle: tr("Догони его, пока не закопался")))
        Sfx.play(.poof, volume: 0.6)
    }

    private func updateThief(_ dt: TimeInterval) {
        guard let t = thief else { return }
        t.left -= dt
        t.clock += dt
        let dx = t.pos.x - heroPos.x, dy = t.pos.y - heroPos.y
        let d = hypot(dx, dy)
        if d < 9 { catchThief(t); return }
        if t.left <= 0 || away {
            // digs away
            thief = nil
            puff(at: t.pos, n: 8)
            t.node.run(.sequence([.group([.scaleY(to: 0.1, duration: 0.25), .fadeOut(withDuration: 0.25)]), .removeFromParent()]))
            if dungeon == nil { floatText(tr("Сбежал!"), at: CGPoint(x: t.pos.x, y: t.pos.y + 16), size: 6) }
            return
        }
        // runs a few seconds, then catches its breath
        var speed: CGFloat = 0
        if t.rest > 0 {
            t.rest -= dt
            if t.rest <= 0 { t.restIn = Double.random(in: 2.5...4) }
        } else {
            t.restIn -= dt
            if t.restIn <= 0 { t.rest = 0.9 }
            speed = d < 70 ? 46 : 18
            // away from the hero, with a little zig-zag
            let away = CGVector(dx: dx / max(0.1, d), dy: dy / max(0.1, d))
            let wob = sin(CGFloat(t.clock) * 3) * 0.5
            let want = CGVector(dx: away.dx - away.dy * wob, dy: away.dy + away.dx * wob)
            t.dir = CGVector(dx: t.dir.dx + (want.dx - t.dir.dx) * min(1, CGFloat(dt) * 6), dy: t.dir.dy + (want.dy - t.dir.dy) * min(1, CGFloat(dt) * 6))
        }
        if speed > 0 {
            let l = max(0.01, hypot(t.dir.dx, t.dir.dy))
            // try straight, then turn left or right along the shore
            for turn in [0.0, 0.9, -0.9, 1.6, -1.6] as [CGFloat] {
                let cs = cos(turn), sn = sin(turn)
                let v = CGVector(dx: (t.dir.dx * cs - t.dir.dy * sn) / l, dy: (t.dir.dx * sn + t.dir.dy * cs) / l)
                let np = CGPoint(x: t.pos.x + v.dx * speed * CGFloat(dt), y: t.pos.y + v.dy * speed * CGFloat(dt))
                let c = Cell(x: Int(floor(np.x / T)), y: Int(floor(np.y / T)))
                if land.contains(c), res[c] == nil || turn == 1.6 || turn == -1.6 {
                    t.pos = np
                    if turn != 0 { t.dir = v }
                    break
                }
            }
            if abs(t.dir.dx) > 0.1 { t.node.xScale = t.dir.dx > 0 ? 1 : -1 }
            t.node.texture = tex("bloom_thief_\(Int(t.clock * 10) % 2)")
        } else {
            t.node.texture = tex("bloom_thief_0")
        }
        t.node.position = t.pos
        t.node.zPosition = 500 - t.pos.y
    }

    private func catchThief(_ t: Thief) {
        if logFPS { print(String(format: "[play] thief caught at %.1f s", now)) }
        thief = nil
        t.node.texture = tex("bloom_thief_dizzy")
        t.node.run(.sequence([.wait(forDuration: 0.9), .group([.scaleY(to: 0.1, duration: 0.25), .fadeOut(withDuration: 0.25)]), .removeFromParent()]))
        let p = CGPoint(x: t.pos.x, y: t.pos.y + 4)
        emit(nil, game.thiefCoins, from: p, maxPieces: 8, spread: 22)
        // a handful of the island's goods spill from the sack too
        let id = cellIsland[Cell(x: Int(floor(t.pos.x / T)), y: Int(floor(t.pos.y / T)))] ?? 0
        if let k = game.island(id).spawn.keys.compactMap({ GatherKind(rawValue: $0) }).randomElement() {
            for (it, n) in game.roll(k, mult: 3) { emit(it, n * 2, from: p, maxPieces: 3, spread: 18) }
        }
        floatText(tr("Попался!"), at: CGPoint(x: p.x, y: p.y + 18), color: UIColor(red: 1, green: 0.9, blue: 0.4, alpha: 1), size: 8)
        shake(2.4)
        hitStop(0.05)
        buzz(heavy, 0.8)
        Sfx.play(.victory, volume: 0.6)
        game.bump("thief")
        Analytics.shared.track("bloom_thief", ["level": game.level])
    }

    // the wandering merchant: stays a minute and a half with three deals
    private var merchant: (node: SKSpriteNode, until: TimeInterval)?

    private func spawnMerchant() {
        guard let c = cellsNearHero(60, minDist: 22).first(where: { res[$0.0] == nil })?.0 else { coinRain(); return }
        let p = basePoint(c)
        let n = SKSpriteNode(texture: tex("bloom_merchant_0"))
        n.anchorPoint = CGPoint(x: 0.5, y: 2 / 32)
        n.position = p
        n.zPosition = 500 - p.y
        n.alpha = 0
        world.addChild(n)
        n.run(.fadeIn(withDuration: 0.4))
        n.run(.repeatForever(.animate(with: [tex("bloom_merchant_0"), tex("bloom_merchant_1")], timePerFrame: 0.5)), withKey: "idle")
        puff(at: p, n: 6)
        merchant = (n, now + 90)
        game.makeMerchantDeals()
        game.showToast(BloomToast(title: tr("Бродячий торговец"), subtitle: tr("Заглянул на полторы минуты. Подойди к нему")))
        Sfx.play(.gift, volume: 0.6)
    }

    private func updateMerchant() {
        guard let m = merchant, now > m.until || away else { return }
        merchant = nil
        if game.panel == .merchant { game.panel = nil }
        game.merchantDeals = []
        m.node.removeAllActions()
        m.node.run(.sequence([.fadeOut(withDuration: 0.5), .removeFromParent()]))
        puff(at: m.node.position, n: 5)
    }

    private func updatePlay(_ dt: TimeInterval) {
        if let w = weakSpot, now > w.until || res[w.r.cell] !== w.r { clearWeakSpot() }
        updateThief(dt)
        updateMerchant()
        if game.level >= 4, !game.ownsPet("hog"), game.toast == nil { game.grantStarterPet() }
        // one hint about the dash, early on
        if game.level >= 2, game.stat("dashtip") == 0, game.panel == nil, game.toast == nil {
            game.bump("dashtip")
            game.showToast(BloomToast(title: tr("Рывок"), subtitle: tr("Резко смахни пальцем, и герой рванёт в ту сторону")))
        }
    }


    // MARK: - late islands: tundra ice, reef dives, ruin traps and caches, cloud updraft (BloomIsles.swift)

    /// Cells taken by fixed props (balloon, dive marks, traps, pads): nothing else spawns there.
    private var propCells = Set<Cell>()
    private var carnival = false
    private var away: Bool { dungeon != nil || carnival }
    private var islesPlaced = Set<Int>()

    private var iceCells = Set<Cell>()
    private var iceBlocks: [(cell: Cell, node: SKSpriteNode)] = []
    private var iceBlockAt: TimeInterval = 8
    private var iceTrailClock: TimeInterval = 0
    private var diveSpots: [(cell: Cell, node: SKSpriteNode, readyAt: TimeInterval)] = []
    private var traps: [(cell: Cell, node: SKSpriteNode, phase: TimeInterval, state: Int)] = []
    private var cacheCell: Cell?
    private var cacheAt: TimeInterval = 20
    private var pingAt: TimeInterval = 0
    private var updraft: (from: SKSpriteNode, back: SKSpriteNode, chest: SKSpriteNode)?
    private var skyCells: [Cell] = []
    private var skyChestAt: TimeInterval = 0
    private var flight: (from: CGPoint, to: CGPoint, t: TimeInterval, dur: TimeInterval)?
    private var flightReady: TimeInterval = 0
    private var homeBalloon: SKSpriteNode?

    private func placeIsles() {
        placeBalloon()
        for id in [BloomIsles.tundra, BloomIsles.reef, BloomIsles.ruins, BloomIsles.clouds]
        where game.owned.contains(id) && !islesPlaced.contains(id) && id < game.world.islands.count {
            islesPlaced.insert(id)
            switch id {
            case BloomIsles.tundra: placeIce()
            case BloomIsles.reef: placeDiveSpots()
            case BloomIsles.ruins: placeTraps()
            default: placeUpdraft()
            }
        }
    }

    /// Island cells sorted the same way every launch, so props never move between sessions.
    private func stableCells(_ id: Int) -> [Cell] { cells(of: id).sorted { ($0.y, $0.x) < ($1.y, $1.x) } }

    private func groundSprite(_ name: String, at c: Cell, z: CGFloat = -995) -> SKSpriteNode {
        let n = SKSpriteNode(texture: tex(name))
        n.anchorPoint = .zero
        n.position = CGPoint(x: CGFloat(c.x) * T, y: CGFloat(c.y) * T)
        n.zPosition = z
        world.addChild(n)
        return n
    }

    // tundra: two patches of ice and blocks that only a dash breaks
    private func placeIce() {
        let cs = stableCells(BloomIsles.tundra)
        let set = Set(cs)
        guard cs.count > 12 else { return }
        for center in [cs[cs.count / 3], cs[cs.count * 2 / 3]] {
            for c in cs where abs(c.x - center.x) + abs(c.y - center.y) <= 2 && !nearBridge.contains(c) && !bridgeCells.contains(c) && set.contains(c) {
                guard !iceCells.contains(c) else { continue }
                iceCells.insert(c)
                let n = groundSprite("bloom_icefloor", at: c)
                n.alpha = 0.92
            }
        }
        for _ in 0..<2 { spawnIceBlock() }
    }

    private func spawnIceBlock() {
        guard iceBlocks.count < 3 else { return }
        let cands = cells(of: BloomIsles.tundra).filter { freeCell($0) && hypot(basePoint($0).x - heroPos.x, basePoint($0).y - heroPos.y) > 30 }
        guard let c = cands.randomElement() else { return }
        clearCell(c)
        let n = SKSpriteNode(texture: tex("bloom_iceblock"))
        n.anchorPoint = CGPoint(x: 0.5, y: 2 / n.size.height)
        let p = basePoint(c)
        n.position = p
        n.zPosition = 500 - p.y
        n.setScale(0.2)
        world.addChild(n)
        n.run(.scale(to: 1, duration: 0.25))
        n.run(.repeatForever(.sequence([.wait(forDuration: Double.random(in: 2...4)), .colorize(with: .white, colorBlendFactor: 0.35, duration: 0.12),
                                         .colorize(withColorBlendFactor: 0, duration: 0.3)])))
        propCells.insert(c)
        iceBlocks.append((c, n))
    }

    private func iceTrail(_ dt: TimeInterval) {
        iceTrailClock -= dt
        guard iceTrailClock <= 0, hypot(vel.dx, vel.dy) > 20 else { return }
        iceTrailClock = 0.09
        particle("bloom_fx_spark", at: CGPoint(x: heroPos.x + CGFloat.random(in: -3...3), y: heroPos.y), v: CGVector(dx: -vel.dx * 0.1, dy: 4), life: 0.35, gravity: false)
    }

    private func dashIntoIce() {
        guard let i = iceBlocks.firstIndex(where: { hypot($0.node.position.x - heroPos.x, $0.node.position.y + 4 - heroPos.y) < 11 }) else { return }
        let b = iceBlocks.remove(at: i)
        propCells.remove(b.cell)
        let p = b.node.position
        b.node.removeAllActions()
        b.node.run(.sequence([.group([.scale(to: 1.4, duration: 0.08), .fadeOut(withDuration: 0.12)]), .removeFromParent()]))
        for _ in 0..<14 {
            particle("bloom_fx_chip", at: CGPoint(x: p.x, y: p.y + 8), v: CGVector(dx: CGFloat.random(in: -50...50), dy: CGFloat.random(in: 10...45)), life: 0.55)
        }
        floatText(tr("Дзынь!"), at: CGPoint(x: p.x, y: p.y + 22), color: UIColor(red: 0.7, green: 0.92, blue: 1, alpha: 1), size: 8)
        for (it, n) in game.iceBlockLoot() { emit(it, n, from: CGPoint(x: p.x, y: p.y + 4), maxPieces: 4, spread: 16) }
        shake(3)
        hitStop(0.05)
        buzz(heavy)
        Sfx.play(.slam, volume: 0.5)
        Sfx.play(.sparkle, volume: 0.6)
    }

    // reef: bubbling spots in the water by the shore
    private func placeDiveSpots() {
        let cs = stableCells(BloomIsles.reef)
        var picked: [Cell] = []
        for c in cs.reversed() {
            for d in [Cell(x: 0, y: 1), Cell(x: 1, y: 0), Cell(x: -1, y: 0), Cell(x: 0, y: -1)] {
                let w = Cell(x: c.x + d.x, y: c.y + d.y)
                guard !land.contains(w), !bridgeCells.contains(w), !nearBridge.contains(c),
                      !picked.contains(where: { abs($0.x - w.x) + abs($0.y - w.y) < 6 }) else { continue }
                // open water around it: no other island right there
                let clear = (-1...1).allSatisfy { dx in (-1...1).allSatisfy { dy in
                    let q = Cell(x: w.x + dx, y: w.y + dy)
                    return !land.contains(q) || cellIsland[q] == BloomIsles.reef
                } }
                if clear { picked.append(w); break }
            }
            if picked.count == 2 { break }
        }
        for w in picked {
            let n = SKSpriteNode(texture: tex("bloom_bubbles_0"))
            n.position = CGPoint(x: CGFloat(w.x) * T + 8, y: CGFloat(w.y) * T + 7)
            n.zPosition = -900
            world.addChild(n)
            n.run(.repeatForever(.animate(with: [tex("bloom_bubbles_0"), tex("bloom_bubbles_1")], timePerFrame: 0.35)))
            diveSpots.append((w, n, 0))
        }
    }

    private func diveReady(within r: CGFloat) -> Bool {
        diveSpots.contains { now >= $0.readyAt && hypot($0.node.position.x - heroPos.x, $0.node.position.y - heroPos.y) < r }
    }

    // ruins: spikes that rise in turn, and one hidden cache at a time
    private func placeTraps() {
        let cs = stableCells(BloomIsles.ruins)
        let set = Set(cs)
        var rows: [[Cell]] = []
        // runs of three cells side by side make little corridors of spikes
        for c in cs where rows.count < 3 {
            let run = [c, Cell(x: c.x + 1, y: c.y), Cell(x: c.x + 2, y: c.y)]
            guard run.allSatisfy({ set.contains($0) && freeCell($0) }),
                  !rows.joined().contains(where: { abs($0.x - c.x) + abs($0.y - c.y) < 5 }) else { continue }
            rows.append(run)
        }
        for (k, run) in rows.enumerated() {
            for (j, c) in run.enumerated() {
                clearCell(c)
                let n = groundSprite("bloom_spikes_0", at: c, z: -980)
                propCells.insert(c)
                traps.append((c, n, Double(k) * 0.9 + Double(j) * 0.25, 0))
            }
        }
    }

    private func updateTraps() {
        guard !traps.isEmpty, cellIsland[heroCell] == BloomIsles.ruins || traps.contains(where: { $0.state != 0 }) else { return }
        let period = 2.8
        for i in traps.indices {
            let ph = (now + traps[i].phase).truncatingRemainder(dividingBy: period)
            let st = ph > 2.0 ? 2 : (ph > 1.55 ? 1 : 0)
            if st != traps[i].state {
                traps[i].state = st
                traps[i].node.texture = tex("bloom_spikes_\(st)")
                if st == 2, hypot(basePoint(traps[i].cell).x - heroPos.x, basePoint(traps[i].cell).y - heroPos.y) < 60 {
                    Sfx.playThrottled(.fence, gap: 0.3, volume: 0.35)
                }
            }
            if st == 2, dashLeft <= 0, !fainted, now >= hurtUntil, flight == nil {
                let p = basePoint(traps[i].cell)
                if abs(p.x - heroPos.x) < 7, abs(p.y - heroPos.y) < 6 { hurtByTrap(at: p) }
            }
        }
    }

    private func hurtByTrap(at p: CGPoint) {
        hurtUntil = now + 1.2
        lastHurt = now
        regenClock = 0
        game.hp = max(0, game.hp - 1)
        let dx = heroPos.x - p.x, dy = heroPos.y - p.y, d = max(0.1, hypot(dx, dy))
        vel = CGVector(dx: dx / d * 110, dy: dy / d * 110 + 20)
        heroSprite.run(.sequence([.colorize(with: UIColor(red: 1, green: 0.25, blue: 0.25, alpha: 1), colorBlendFactor: 0.8, duration: 0),
                                  .colorize(withColorBlendFactor: 0, duration: 0.25)]), withKey: "hurt")
        hero.run(.repeat(.sequence([.fadeAlpha(to: 0.35, duration: 0.09), .fadeAlpha(to: 1, duration: 0.09)]), count: 4), withKey: "blink")
        floatText(tr("Ай!"), at: CGPoint(x: heroPos.x, y: heroPos.y + 22), color: UIColor(red: 1, green: 0.5, blue: 0.5, alpha: 1), size: 7)
        shake(2.5)
        buzz(heavy)
        Sfx.play(.defeat, volume: 0.3)
        game.bump("isle.trap")
        if game.stat("traptip") == 0 {
            game.bump("traptip")
            game.showToast(BloomToast(title: tr("Ловушки руин"), subtitle: tr("Шипы встают по очереди. Проскочи рывком")))
        }
        if game.hp <= 0 { faint() }
    }

    private func updateCache(_ dt: TimeInterval) {
        guard game.owned.contains(BloomIsles.ruins) else { return }
        guard let c = cacheCell else {
            cacheAt -= dt
            if cacheAt <= 0 {
                cacheAt = BloomIsles.cacheEvery
                cacheCell = cells(of: BloomIsles.ruins).filter { freeCell($0) && hypot(basePoint($0).x - heroPos.x, basePoint($0).y - heroPos.y) > 50 }.randomElement()
            }
            return
        }
        guard cellIsland[heroCell] == BloomIsles.ruins, flight == nil else { return }
        if game.stat("cachetip") == 0, game.toast == nil {
            game.bump("cachetip")
            game.showToast(BloomToast(title: tr("Древний тайник"), subtitle: tr("Он где-то здесь. Чем ближе, тем чаще кольца")))
        }
        let p = basePoint(c)
        let d = hypot(p.x - heroPos.x, p.y - heroPos.y)
        if d < 8 {
            cacheCell = nil
            puff(at: p, n: 10)
            for _ in 0..<16 { spark(at: CGPoint(x: p.x, y: p.y + 4), spread: 20, gold: true) }
            floatText(tr("Тайник!"), at: CGPoint(x: p.x, y: p.y + 20), color: UIColor(red: 1, green: 0.9, blue: 0.4, alpha: 1), size: 8)
            for (it, n) in game.cacheLoot() { emit(it, n, from: CGPoint(x: p.x, y: p.y + 4), maxPieces: 4, spread: 18) }
            shake(3)
            buzz(heavy)
            Sfx.play(.chest)
            return
        }
        guard now >= pingAt else { return }
        // warmer, colder: the rings come faster and turn gold as you close in
        let k = min(1, max(0, (d - 8) / 140))
        pingAt = now + 0.25 + Double(k) * 1.35
        let ring = ringSprite(diameter: 10, color: UIColor(red: 1 - 0.55 * k, green: 0.85 - 0.1 * k, blue: 0.3 + 0.6 * k, alpha: 0.9))
        ring.position = CGPoint(x: heroPos.x, y: heroPos.y + 1)
        ring.yScale = 0.6
        ring.zPosition = -700
        world.addChild(ring)
        ring.run(.sequence([.group([.scaleX(to: 4 - 2 * k, y: (4 - 2 * k) * 0.6, duration: 0.6), .fadeOut(withDuration: 0.6)]), .removeFromParent()]))
        if k < 0.35 { Sfx.playThrottled(.tick, gap: 0.2, volume: 0.25) }
    }

    // cloud garden: an updraft pad throws you to a floating cloud and back
    private func placeUpdraft() {
        let cs = stableCells(BloomIsles.clouds)
        let set = Set(cs)
        var all = Set<Cell>()
        for isl in game.world.islands { for c in isl.cells { all.insert(Cell(x: c[0], y: c[1])) } }
        let dirs = [Cell(x: 1, y: 0), Cell(x: -1, y: 0), Cell(x: 0, y: 1), Cell(x: 0, y: -1), Cell(x: 1, y: 1), Cell(x: -1, y: 1), Cell(x: 1, y: -1), Cell(x: -1, y: -1)]
        for c in cs.reversed() where !nearBridge.contains(c) && !bridgeCells.contains(c) && freeCell(c) {
            for d in dirs where !set.contains(Cell(x: c.x + d.x, y: c.y + d.y)) {
                for k in 6...9 {
                    let mid = Cell(x: c.x + d.x * k, y: c.y + d.y * k)
                    // a 3x3 cloud with a ring of open sky around it
                    let free = (-3...3).allSatisfy { dx in (-3...3).allSatisfy { dy in
                        let q = Cell(x: mid.x + dx, y: mid.y + dy)
                        return !all.contains(q) && !bridgeCells.contains(q) && !land.contains(q)
                    } }
                    guard free else { continue }
                    buildCloud(pad: c, mid: mid, dir: d)
                    return
                }
            }
        }
        if logFPS { print("[isle] no room for a cloud next to island 15") }
    }

    private func buildCloud(pad: Cell, mid: Cell, dir: Cell) {
        clearCell(pad)
        propCells.insert(pad)
        let from = groundSprite("bloom_updraft_0", at: pad, z: -980)
        from.run(.repeatForever(.animate(with: [tex("bloom_updraft_0"), tex("bloom_updraft_1")], timePerFrame: 0.25)))
        for dx in -1...1 {
            for dy in -1...1 {
                let c = Cell(x: mid.x + dx, y: mid.y + dy)
                let n = groundSprite("bloom_cloudfloor", at: c, z: -1000)
                n.run(.repeatForever(.sequence([.moveBy(x: 0, y: 1, duration: 1.6), .moveBy(x: 0, y: -1, duration: 1.6)])))
                land.insert(c)
                cellIsland[c] = BloomIsles.clouds
                skyCells.append(c)
            }
        }
        // the way back sits on the cloud's edge nearest the island
        let backCell = Cell(x: mid.x - dir.x, y: mid.y - dir.y)
        let back = groundSprite("bloom_updraft_0", at: backCell, z: -979)
        back.run(.repeatForever(.animate(with: [tex("bloom_updraft_0"), tex("bloom_updraft_1")], timePerFrame: 0.25)))
        let chestCell = Cell(x: mid.x + dir.x, y: mid.y + dir.y)
        let chest = SKSpriteNode(texture: tex("bloom_chest_closed"))
        chest.anchorPoint = CGPoint(x: 0.5, y: 0.15)
        chest.position = basePoint(chestCell)
        chest.zPosition = 500 - chest.position.y
        world.addChild(chest)
        let g = SKSpriteNode(texture: glowTexture)
        g.blendMode = .add
        g.color = UIColor(red: 0.7, green: 0.85, blue: 1, alpha: 1)
        g.colorBlendFactor = 1
        g.alpha = 0.5
        g.setScale(0.6)
        g.position = CGPoint(x: chest.position.x, y: chest.position.y + 6)
        g.zPosition = 3950
        g.name = "skyglow"
        world.addChild(g)
        updraft = (from, back, chest)
    }

    private func updateUpdraft() {
        guard let u = updraft, flight == nil, !fainted, now >= flightReady else { return }
        let fromP = CGPoint(x: u.from.position.x + 8, y: u.from.position.y + 6)
        let backP = CGPoint(x: u.back.position.x + 8, y: u.back.position.y + 6)
        if hypot(fromP.x - heroPos.x, fromP.y - heroPos.y) < 6 {
            launch(from: fromP, to: backP)
        } else if hypot(backP.x - heroPos.x, backP.y - heroPos.y) < 6 {
            launch(from: backP, to: fromP)
        }
        // the sky chest: walk up to it
        let cp = u.chest.position
        if now >= skyChestAt, hypot(cp.x - heroPos.x, cp.y - heroPos.y) < 15 {
            skyChestAt = now + BloomIsles.skyChestEvery
            u.chest.texture = tex("bloom_chest_open")
            world.childNode(withName: "skyglow")?.isHidden = true
            for _ in 0..<14 { spark(at: CGPoint(x: cp.x, y: cp.y + 8), spread: 18, gold: true) }
            for (it, n) in game.skyChestLoot() { emit(it, n, from: CGPoint(x: cp.x, y: cp.y + 6), maxPieces: 4, spread: 16) }
            Sfx.play(.chest)
            buzz(medium)
            run(.sequence([.wait(forDuration: BloomIsles.skyChestEvery), .run { [weak self] in
                self?.updraft?.chest.texture = self?.tex("bloom_chest_closed")
                self?.world.childNode(withName: "skyglow")?.isHidden = false
            }]))
        }
    }

    /// The updraft: a high arc over the water, the shadow stays on the ground line below.
    private func launch(from a: CGPoint, to b: CGPoint) {
        // land a step past the pad, so you do not bounce straight back
        let d = CGVector(dx: b.x - a.x, dy: b.y - a.y), l = max(1, hypot(d.dx, d.dy))
        // the furthest of these spots the hero can stand on, so a landing is never in the water
        let target = [10, 7, 4].map { (k: CGFloat) in CGPoint(x: b.x + d.dx / l * k, y: b.y + d.dy / l * k) }.first(where: canStand) ?? b
        flight = (a, target, 0, 0.95)
        if riding { mount(false) }
        vel = .zero
        puff(at: a, n: 8)
        Sfx.play(.speedup, volume: 0.6)
        buzz(medium)
        game.bump("isle.fly")
        if game.stat("isle.fly") == 1 { game.showToast(BloomToast(title: tr("Восходящий ветер"), subtitle: tr("На облаке ждёт небесный сундук"))) }
    }

    private func updateFlight(_ dt: TimeInterval) {
        guard var f = flight else { return }
        f.t += dt
        let k = min(1, f.t / f.dur)
        let e = CGFloat(k)
        heroPos = CGPoint(x: f.from.x + (f.to.x - f.from.x) * e, y: f.from.y + (f.to.y - f.from.y) * e)
        heroSprite.position.y = sin(e * .pi) * 34
        heroSprite.zRotation = sin(e * .pi * 2) * 0.25
        if abs(f.to.x - f.from.x) > 2 { facing = f.to.x > f.from.x ? 1 : -1; heroSprite.xScale = facing }
        heroSprite.texture = tex(game.heroPrefix + "run_1")
        hero.position = heroPos
        hero.zPosition = 500 - heroPos.y + 40
        if Int(f.t * 30) % 2 == 0 { particle("bloom_fx_puff", at: CGPoint(x: heroPos.x, y: heroPos.y + heroSprite.position.y), v: CGVector(dx: 0, dy: -6), life: 0.3, gravity: false) }
        if k >= 1 {
            flight = nil
            flightReady = now + 0.8
            heroSprite.position.y = 0
            heroSprite.zRotation = 0
            puff(at: heroPos, n: 6)
            Sfx.play(.plop, volume: 0.6)
            buzz(light)
        } else {
            flight = f
        }
    }

    private func updateIsles(_ dt: TimeInterval) {
        guard !away else { return }
        if !iceBlocks.isEmpty || game.owned.contains(BloomIsles.tundra) {
            iceBlockAt -= dt
            if iceBlockAt <= 0 { iceBlockAt = BloomIsles.blockEvery; spawnIceBlock() }
            if game.stat("icetip") == 0, game.toast == nil,
               iceBlocks.contains(where: { hypot($0.node.position.x - heroPos.x, $0.node.position.y - heroPos.y) < 30 }) {
                game.bump("icetip")
                game.showToast(BloomToast(title: tr("Ледяная глыба"), subtitle: tr("Кирка её не берёт. Разбей рывком")))
            }
        }
        for i in diveSpots.indices {
            let hidden = now < diveSpots[i].readyAt
            if diveSpots[i].node.isHidden != hidden { diveSpots[i].node.isHidden = hidden }
        }
        updateTraps()
        updateCache(dt)
        updateUpdraft()
        if homeBalloon == nil, game.carnivalUnlocked, Int(now * 2) != Int((now - dt) * 2) { placeBalloon() }
    }

    #if DEBUG
    // -bloomQA ice|cloud|ruins|dive|candy|race : plays that feature through the real stick, dash and taps and
    // logs what happened. Frame cost is split into update / actions / the rest (render and everything outside).
    private var qaFrameStart = 0.0, qaUpdateEnd = 0.0, qaActionsEnd = 0.0
    private let qa = UserDefaults.standard.string(forKey: "bloomQA")
    private var qaT = 0.0, qaStep = 0, qaMark = 0.0, qaFrames: [Double] = []
    private var qaNotes: [String: Int] = [:]
    private var qaLast = CGPoint.zero, qaWas = 0
    private func qaNote(_ k: String) { qaNotes[k, default: 0] += 1 }

    override func didEvaluateActions() { qaActionsEnd = CACurrentMediaTime() }

    private func qaTick(_ raw: TimeInterval) {
        guard let qa else { return }
        // the previous frame: its update and actions, and what is left of the interval
        let up = (qaUpdateEnd - qaPrevStart) * 1000, act = (qaActionsEnd - qaUpdateEnd) * 1000
        qaPrevStart = qaFrameStart
        guard now > 8 else { return }          // loading is measured separately
        if qaT == 0 { debugIsle(qa == "ruins" ? "cache" : qa); print("[qa] start \(qa) at \(Int(now))") }
        qaT += raw
        qaFrames.append(raw * 1000)
        if raw > 0.034 { print(String(format: "[qa] HITCH %.0f ms at %.1f (update %.1f, actions %.1f) hero %d,%d nodes %d", raw * 1000, qaT, up, act, Int(heroPos.x), Int(heroPos.y), world.children.count)) }
        if qaT > 120, qaStep >= 0 {
            qaStep = -1
            let f = qaFrames.sorted(), n = f.count
            print(String(format: "[qa] DONE %@ frames %d p50 %.1f p99 %.1f p999 %.1f worst %.1f over25 %d over40 %d", qa, n, f[n / 2], f[n * 99 / 100], f[n * 999 / 1000], f[n - 1], f.filter { $0 > 25 }.count, f.filter { $0 > 40 }.count))
            print("[qa] notes \(qaNotes.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: " "))")
            stickVec = .zero
        }
        guard qaStep >= 0 else { return }
        if game.panel != nil { game.panel = nil; qaNote("panelClosed") }
        func go(_ p: CGPoint, _ k: CGFloat = 1) {
            let dx = p.x - heroPos.x, dy = p.y - heroPos.y, l = max(0.01, hypot(dx, dy))
            stickVec = l < 1.5 ? .zero : CGVector(dx: dx / l * k, dy: dy / l * k)
        }
        func wander(_ cs: [Cell], every: Double = 1.3) {
            if qaT > qaMark, let c = cs.randomElement() { qaMark = qaT + every; qaGoal = basePoint(c) }
            go(qaGoal)
        }
        if land.contains(heroCell) == false, flight == nil, !carnival { qaNote("heroOffLand") }
        if !canStand(heroPos), flight == nil, !carnival { qaNote("heroCannotStand") }
        if petNode != nil, flight == nil, !carnival, !onLand(petPos) { qaNote("petOnWater_\(petKind ?? "?")") }
        for h in helpers where flight == nil && !carnival && !land.contains(Cell(x: Int(floor(h.pos.x / T)), y: Int(floor(h.pos.y / T)))) { qaNote("helperOnWater") }
        switch qa {
        case "ice":
            let n = iceBlocks.count
            if n < qaWas { qaNote("blockBroken"); let was = game.count(.ice), drops = drops.count; run(.sequence([.wait(forDuration: 3), .run { [weak self] in if let self { print("[qa] block: drops now \(drops), ice \(was) -> \(self.game.count(.ice)) after 3 s, loot calls \(self.game.stat("isle.ice"))") } }])) }
            qaWas = n
            if iceCells.contains(heroCell) { qaNote("framesOnIce") }
            if stickVec == .zero, hypot(vel.dx, vel.dy) > 8, iceCells.contains(heroCell) { qaNote("framesSliding") }
            // thirds: walk about on the ice, let go and slide, dash at the nearest block
            switch Int(qaT / 4) % 3 {
            case 0: wander(Array(iceCells))
            case 1: if Int(qaT * 2) % 2 == 0 { wander(Array(iceCells)) } else { stickVec = .zero }
            default:
                if let b = iceBlocks.min(by: { hypot($0.node.position.x - heroPos.x, $0.node.position.y - heroPos.y) < hypot($1.node.position.x - heroPos.x, $1.node.position.y - heroPos.y) }) {
                    let d = CGVector(dx: b.node.position.x - heroPos.x, dy: b.node.position.y - heroPos.y), l = max(0.01, hypot(d.dx, d.dy))
                    go(b.node.position)
                    if l < 26, now >= dashReady { qaNote("dashTried"); dash(CGVector(dx: d.dx / l, dy: d.dy / l)); if dashLeft > 0.19 { qaNote("dashStarted") } }
                } else { wander(Array(iceCells)) }
            }
        case "cloud":
            guard let u = updraft else { qaNote("noUpdraft"); return }
            let onCloud = skyCells.contains(heroCell)
            if flight != nil { if qaWas == 0 { qaNote("flights"); qaWas = 1 }; return }
            if qaWas == 1 { qaWas = 0; qaNote(onCloud ? "landedCloud" : "landedIsle"); qaMark = qaT + 8 }
            let pad = onCloud ? u.back : u.from
            if onCloud, qaT < qaMark { // push hard in every direction, so the hero leans on every edge
                let a = Double(Int(qaT * 1.6)) * .pi / 4
                stickVec = CGVector(dx: cos(a), dy: sin(a))
                let c = skyCells.map { CGFloat($0.x) * T }, y = skyCells.map { CGFloat($0.y) * T }
                let over = max(c.min()! - heroPos.x, heroPos.x - c.max()! - T, y.min()! - heroPos.y, heroPos.y - y.max()! - T)
                qaNotes["edge_x10"] = max(qaNotes["edge_x10"] ?? -999, Int(over * 10))
                if hypot(u.chest.position.x - heroPos.x, u.chest.position.y - heroPos.y) < 15 { qaNote("framesAtChest") }
            } else {
                go(CGPoint(x: pad.position.x + 8, y: pad.position.y + 6))
                if qaT > qaMark + 14 { qaNote("STUCK_\(onCloud ? "cloud" : "isle")"); print("[qa] stuck hero \(heroPos) onCloud \(onCloud) canStand \(canStand(heroPos))"); qaMark = qaT; debugIsle("cloud") }
            }
        case "ruins":
            if game.stat("isle.trap") > qaWas { qaWas = game.stat("isle.trap"); qaNote("trapHit") }
            if game.hp <= 1 { game.hp = game.maxHP; qaNote("healed") }
            if let c = cacheCell, qaT > 30 { qaGoal = basePoint(c); go(qaGoal); qaHunting = true }
            else {
                if qaHunting { qaHunting = false; qaNote("cacheFound") }
                if cacheCell == nil, qaT > 30 { cacheAt = min(cacheAt, 3) }
                if let t = traps.min(by: { hypot(basePoint($0.cell).x - heroPos.x, basePoint($0.cell).y - heroPos.y) < hypot(basePoint($1.cell).x - heroPos.x, basePoint($1.cell).y - heroPos.y) }) { go(basePoint(t.cell)) }
            }
        case "dive", "tir":
            if qaStep == 0 { qaStep = 1; if qa == "dive" { startDive() }; print("[qa] mini \(miniId ?? "none")") }
            if miniId != nil, qaT > qaMark, let t = targets.first(where: { !$0.hit && $0.kind != 2 && abs($0.node.position.x) < size.width / 2 - 20 }) {
                qaMark = qaT + 0.3
                let before = miniScore; tapMini(t.node.position)
                qaNote(miniScore > before ? "tapScored" : "tapMissed")
            }
            if qaStep == 1, miniId == nil { qaStep = 2; let t0 = qaT; run(.sequence([.wait(forDuration: 1), .run { [weak self] in print("[qa] card 1 s later: \(self?.game.miniResult.map { "\($0)" } ?? "none") from \(t0)") }])); print("[qa] mini over, score \(miniScore) result shown \(game.miniResult != nil)") }
        case "candy", "race":
            if qaStep == 0 { qaStep = 1; enterCarnival(); qaMark = qaT + 3; return }
            if qaStep == 1, qaT > qaMark { qaStep = 2; startMini(qa); print("[qa] mini \(miniId ?? "none")") }
            if qaStep == 2, miniId != nil {
                if miniScore > qaWas { qaWas = miniScore; qaNote("scored") }
                if qa == "race", let s = sparkTarget { go(CGPoint(x: s.position.x, y: s.position.y - 6)) }
                if qa == "candy" {
                    if now < slowUntil { qaNote("framesSlowed") }
                    let sweet = candies.filter { !$0.bad }.min { hypot($0.at.x - heroPos.x, $0.at.y - heroPos.y) < hypot($1.at.x - heroPos.x, $1.at.y - heroPos.y) }
                    if let c = sweet { go(c.at) } else { stickVec = .zero }
                }
            }
            if qaStep == 2, miniId == nil, qaT > qaMark + 2 { qaStep = 3; run(.sequence([.wait(forDuration: 1), .run { [weak self] in print("[qa] card 1 s later: \(self?.game.miniResult.map { "\($0)" } ?? "none")") }])); print("[qa] mini over, score \(miniScore) result shown \(game.miniResult != nil)") }
        default: break
        }
    }
    private var qaGoal = CGPoint.zero, qaHunting = false, qaPrevStart = 0.0
    #endif

    private func debugIsle(_ what: String) {
        var p: CGPoint?
        switch what {
        case "ice": p = iceCells.first.map { basePoint($0) }
        case "dive", "divego": p = diveSpots.first.map { CGPoint(x: $0.node.position.x, y: $0.node.position.y - 14) }
        case "cache": cacheAt = 0; p = traps.first.map { basePoint($0.cell) }
        case "cloud": p = updraft.map { CGPoint(x: $0.from.position.x + 8, y: $0.from.position.y - 10) }
        default: break
        }
        guard let to = p else { return }
        heroPos = to
        hero.position = to
        cam.position = to
        // divego: also jump in, for the store shot of the pearl dive
        if what == "divego" { run(.sequence([.wait(forDuration: 1.5), .run { [weak self] in self?.startDive() }])) }
    }

    // MARK: - the carnival isle (BloomCarnival.swift)

    private func placeBalloon() {
        guard homeBalloon == nil, game.carnivalUnlocked else { return }
        let cs = stableCells(0)
        let set = Set(cs)
        guard let c = cs.filter({ c in
            freeCell(c) && set.contains(Cell(x: c.x - 1, y: c.y)) && set.contains(Cell(x: c.x + 1, y: c.y)) && set.contains(Cell(x: c.x, y: c.y + 1))
        }).max(by: { ($0.x, -$0.y) < ($1.x, -$1.y) }) else { return }
        clearCell(c)
        propCells.insert(c)
        let n = SKSpriteNode(texture: tex("bloom_balloon"))
        n.anchorPoint = CGPoint(x: 0.5, y: 2 / n.size.height)
        n.position = basePoint(c)
        n.zPosition = 500 - n.position.y
        world.addChild(n)
        n.run(.repeatForever(.sequence([.moveBy(x: 0, y: 1.5, duration: 1.2), .moveBy(x: 0, y: -1.5, duration: 1.2)])))
        homeBalloon = n
        if game.stat("carnballoon") == 0 {
            game.bump("carnballoon")
            game.showToast(BloomToast(title: tr("Прилетел карнавал!"), subtitle: tr("Шар у дома отвезёт тебя на остров игр")))
        }
    }

    private var carnNode: SKNode?
    private var carnCells: [Cell] = []
    private var booths: [String: SKSpriteNode] = [:]
    private var carnBalloon: SKSpriteNode?
    private var carnReturn = CGPoint.zero
    private let carnOrigin = Cell(x: 340, y: -60)
    private let carnW = 15, carnH = 11

    private func carnPoint(_ x: Int, _ y: Int) -> CGPoint { basePoint(Cell(x: carnOrigin.x + x, y: carnOrigin.y + y)) }

    private func enterCarnival() {
        guard !away, !chActive, fishing == nil, !fainted, flight == nil, game.carnivalUnlocked else { Sfx.play(.error); return }
        carnival = true
        game.inCarnival = true
        game.inDungeon = true
        game.refreshCarnival()
        carnReturn = heroPos
        if riding { mount(false) }
        SKTexture.preload(["bloom_cfloor_0", "bloom_cfloor_1", "bloom_cfence", "bloom_booth_tir", "bloom_booth_candy", "bloom_booth_race",
                           "bloom_balloon", "bloom_bunting"].map { tex($0) }) {}
        Sfx.play(.speedup, volume: 0.6)
        veil {
            self.buildCarnival()
            self.game.showToast(BloomToast(title: tr("Карнавальный остров"), subtitle: tr("Подходи к палаткам и играй")))
        }
        game.bump("carnival.visit")
        Analytics.shared.track("bloom_carnival_enter", ["level": game.level, "lamps": game.s.carn.lamps, "tickets": game.s.carn.tickets])
    }

    private func leaveCarnival() {
        guard carnival, miniId == nil else { return }
        Sfx.play(.speedup, volume: 0.5)
        veil {
            for c in self.carnCells { self.land.remove(c) }
            self.carnCells = []
            self.carnNode?.removeFromParent()
            self.carnNode = nil
            self.booths = [:]
            self.carnBalloon = nil
            self.carnival = false
            self.game.inCarnival = false
            self.game.inDungeon = false
            self.game.nearby = nil
            self.heroPos = self.carnReturn
            self.hero.position = self.heroPos
            self.cam.position = self.heroPos
            self.vel = .zero
            self.applyDayLight()
        }
    }

    private func buildCarnival() {
        let a = SKNode()
        world.addChild(a)
        carnNode = a
        let ox = CGFloat(carnOrigin.x) * T, oy = CGFloat(carnOrigin.y) * T
        // evening sky with a few stars
        let bg = SKSpriteNode(color: UIColor(red: 0.16, green: 0.1, blue: 0.3, alpha: 1), size: CGSize(width: 1600, height: 1400))
        bg.position = CGPoint(x: ox + CGFloat(carnW) * T / 2, y: oy + CGFloat(carnH) * T / 2)
        bg.zPosition = -1095
        a.addChild(bg)
        for _ in 0..<40 {
            let st = SKSpriteNode(texture: tex("bloom_fx_spark"))
            st.position = CGPoint(x: ox + CGFloat.random(in: -140...(CGFloat(carnW) * T + 140)), y: oy + CGFloat.random(in: -120...(CGFloat(carnH) * T + 160)))
            st.zPosition = -1090
            st.alpha = CGFloat.random(in: 0.3...0.8)
            st.setScale(CGFloat.random(in: 0.4...0.8))
            a.addChild(st)
        }
        for x in 0..<carnW {
            for y in 0..<carnH {
                let c = Cell(x: carnOrigin.x + x, y: carnOrigin.y + y)
                let f = SKSpriteNode(texture: tex((x + y) % 2 == 0 ? "bloom_cfloor_0" : "bloom_cfloor_1"))
                f.anchorPoint = .zero
                f.position = CGPoint(x: CGFloat(c.x) * T, y: CGFloat(c.y) * T)
                f.zPosition = -1000
                a.addChild(f)
                land.insert(c)
                carnCells.append(c)
            }
        }
        // a low fence all round; the far side carries strings of flags
        for x in -1...carnW {
            for y in [-1, carnH] {
                let w = SKSpriteNode(texture: tex("bloom_cfence"))
                w.anchorPoint = .zero
                w.position = CGPoint(x: ox + CGFloat(x) * T, y: oy + CGFloat(y) * T)
                w.zPosition = y < 0 ? 900 : -990
                a.addChild(w)
                if y == carnH, x >= 0, x < carnW {
                    let b = SKSpriteNode(texture: tex("bloom_bunting"))
                    b.anchorPoint = .zero
                    b.position = CGPoint(x: ox + CGFloat(x) * T, y: oy + CGFloat(y) * T + 18)
                    b.zPosition = -985
                    b.run(.repeatForever(.sequence([.moveBy(x: 0, y: 0.8, duration: 0.7 + Double(x % 3) * 0.1), .moveBy(x: 0, y: -0.8, duration: 0.7)])))
                    a.addChild(b)
                }
            }
        }
        for y in 0..<carnH {
            for x in [-1, carnW] {
                let w = SKSpriteNode(texture: tex("bloom_cfence"))
                w.anchorPoint = .zero
                w.position = CGPoint(x: ox + CGFloat(x) * T, y: oy + CGFloat(y) * T)
                w.zPosition = -990
                a.addChild(w)
            }
        }
        // three booths along the back, evenly spaced
        let colors = [UIColor(red: 1, green: 0.45, blue: 0.5, alpha: 1), UIColor(red: 1, green: 0.8, blue: 0.4, alpha: 1), UIColor(red: 0.5, green: 0.8, blue: 1, alpha: 1)]
        for (i, g) in BloomCarnival.games.enumerated() {
            let p = carnPoint(2 + i * 5, carnH - 3)
            let n = SKSpriteNode(texture: tex(g.icon))
            n.anchorPoint = CGPoint(x: 0.5, y: 2 / n.size.height)
            n.position = p
            n.zPosition = 500 - p.y
            a.addChild(n)
            booths[g.id] = n
            let glow = SKSpriteNode(texture: glowTexture)
            glow.blendMode = .add
            glow.color = colors[i]
            glow.colorBlendFactor = 1
            glow.alpha = 0.55
            glow.setScale(1.3)
            glow.position = CGPoint(x: p.x, y: p.y + 14)
            glow.zPosition = 3950
            glow.run(.repeatForever(.sequence([.fadeAlpha(to: 0.4, duration: 0.6 + Double(i) * 0.1), .fadeAlpha(to: 0.6, duration: 0.6)])))
            a.addChild(glow)
        }
        // the balloon home, front and centre, and a carousel of the week's prize in the middle
        let bp = carnPoint(carnW / 2, 1)
        let bal = SKSpriteNode(texture: tex("bloom_balloon"))
        bal.anchorPoint = CGPoint(x: 0.5, y: 2 / bal.size.height)
        bal.position = bp
        bal.zPosition = 500 - bp.y
        bal.run(.repeatForever(.sequence([.moveBy(x: 0, y: 1.5, duration: 1.2), .moveBy(x: 0, y: -1.5, duration: 1.2)])))
        a.addChild(bal)
        carnBalloon = bal
        let mid = carnPoint(carnW / 2, carnH / 2 + 1)
        let car = SKSpriteNode(texture: tex("bloom_decor_carousel"))
        car.anchorPoint = CGPoint(x: 0.5, y: 2 / car.size.height)
        car.position = mid
        car.zPosition = 500 - mid.y
        a.addChild(car)
        for (dx, col) in [(-4, colors[0]), (4, colors[2])] {
            let l = SKSpriteNode(texture: tex("bloom_decor_lamp"))
            l.anchorPoint = CGPoint(x: 0.5, y: 2 / l.size.height)
            l.position = carnPoint(carnW / 2 + dx, 2)
            l.zPosition = 500 - l.position.y
            a.addChild(l)
            let g = SKSpriteNode(texture: glowTexture)
            g.blendMode = .add
            g.color = col
            g.colorBlendFactor = 1
            g.alpha = 0.6
            g.setScale(0.8)
            g.position = CGPoint(x: l.position.x, y: l.position.y + 18)
            g.zPosition = 3950
            a.addChild(g)
        }
        // in front of the balloon, not hidden behind its basket
        heroPos = CGPoint(x: bp.x, y: bp.y - 12)
        hero.position = heroPos
        cam.position = carnCamTarget()
        vel = .zero
        applyDayLight()
    }

    private func carnCamTarget() -> CGPoint {
        let ox = CGFloat(carnOrigin.x) * T, oy = CGFloat(carnOrigin.y) * T
        let pw = CGFloat(carnW) * T, ph = CGFloat(carnH) * T
        let hw = size.width / zoom / 2, hh = size.height / zoom / 2
        func fit(_ v: CGFloat, _ lo: CGFloat, _ span: CGFloat, _ half: CGFloat) -> CGFloat {
            // a margin of one tile so the fence stays in view; centre when the plaza fits whole
            span + 2 * T <= 2 * half ? lo + span / 2 : min(max(v, lo - T + half), lo + span + T - half)
        }
        return CGPoint(x: fit(heroPos.x, ox, pw, hw), y: fit(heroPos.y + 6, oy, ph + 20, hh))
    }

    private func carnivalNearby() -> BloomGame.Nearby? {
        var best: CGFloat = 26, n: BloomGame.Nearby?
        for (id, b) in booths {
            let d = hypot(b.position.x - heroPos.x, b.position.y - heroPos.y)
            if d < best { best = d; n = .booth(id) }
        }
        if let b = carnBalloon, hypot(b.position.x - heroPos.x, b.position.y - heroPos.y) < min(best, 24) { n = .balloon }
        return n
    }

    // MARK: booth games and the reef dive

    private var miniId: String?
    private var miniEnd: TimeInterval = 0
    private var miniScore = 0
    private var miniSpawn: TimeInterval = 0
    private var miniLayer: SKNode?
    private var miniNodes: [SKNode] = []
    /// Tap games: what floats on the overlay, its points, and how it moves.
    private final class Target {
        let node: SKSpriteNode
        let kind: Int          // 0 plain, 1 gold, 2 bad
        var v: CGVector
        var phase: CGFloat
        var hit = false
        init(node: SKSpriteNode, kind: Int, v: CGVector) { self.node = node; self.kind = kind; self.v = v; phase = CGFloat.random(in: 0...6) }
    }
    private var targets: [Target] = []
    private var candies: [(node: SKSpriteNode, shadow: SKSpriteNode, at: CGPoint, landAt: TimeInterval, bad: Bool)] = []
    private var sparkTarget: SKSpriteNode?
    private var slowUntil: TimeInterval = 0
    private var divePearls = 0
    private var diveCorals = 0

    private func startMini(_ id: String) {
        guard miniId == nil, let g = BloomCarnival.game(id), carnival else { return }
        beginMini(id, title: g.title, icon: id == "tir" ? "bloom_target_0" : (id == "candy" ? "bloom_candy_0" : "bloom_spark_0"), seconds: g.seconds)
        if id == "tir" { buildTapLayer(dive: false) }
        if id == "race" { spawnSpark() }
        if id == "candy" || id == "race" {
            // start from the middle of the square
            heroPos = carnPoint(carnW / 2, carnH / 2 - 1)
            hero.position = heroPos
        }
    }

    private func startDive() {
        guard miniId == nil, !away, fishing == nil, !fainted, flight == nil,
              let i = diveSpots.firstIndex(where: { now >= $0.readyAt && hypot($0.node.position.x - heroPos.x, $0.node.position.y - heroPos.y) < 26 }) else { return }
        diveSpots[i].readyAt = now + BloomIsles.diveCooldown
        if riding { mount(false) }
        divePearls = 0
        diveCorals = 0
        beginMini("dive", title: "Ныряние", icon: "bloom_icon_pearl", seconds: BloomIsles.diveSeconds)
        puff(at: diveSpots[i].node.position, n: 8)
        Sfx.play(.splash)
        buildTapLayer(dive: true)
        if game.stat("isle.dive") == 0 { game.showToast(BloomToast(title: tr("Ныряние"), subtitle: tr("Жми на жемчуг и кораллы, медуз не трогай"))) }
    }

    private func beginMini(_ id: String, title: String, icon: String, seconds: Double) {
        miniId = id
        miniEnd = now + seconds
        miniScore = 0
        miniSpawn = 0.4
        slowUntil = 0
        game.nearby = nil
        game.mini = MiniLive(game: id, title: tr(title), icon: icon, score: 0, endsAt: Date().addingTimeInterval(seconds))
        Sfx.play(.start)
        buzz(medium)
    }

    private func addScore(_ n: Int) {
        miniScore = max(0, miniScore + n)
        game.mini?.score = miniScore
    }

    /// The overlay the tap games are played on: a shooting gallery or the sea under the reef.
    private func buildTapLayer(dive: Bool) {
        let l = SKNode()
        l.zPosition = 4600
        cam.addChild(l)
        miniLayer = l
        let w = size.width, h = size.height
        let bg = SKSpriteNode(color: dive ? UIColor(red: 0.1, green: 0.38, blue: 0.6, alpha: 0.96) : UIColor(red: 0.35, green: 0.14, blue: 0.2, alpha: 0.96), size: CGSize(width: w + 40, height: h + 40))
        l.addChild(bg)
        if dive {
            let top = SKSpriteNode(color: UIColor(red: 0.3, green: 0.65, blue: 0.85, alpha: 0.6), size: CGSize(width: w + 40, height: h * 0.35))
            top.position = CGPoint(x: 0, y: h * 0.35)
            l.addChild(top)
            for _ in 0..<14 {
                let b = SKSpriteNode(texture: tex("bloom_bubbles_0"))
                b.setScale(zoom * 0.7)
                b.alpha = 0.5
                b.position = CGPoint(x: CGFloat.random(in: -w / 2...w / 2), y: CGFloat.random(in: -h / 2...h / 2))
                b.run(.repeatForever(.sequence([.moveBy(x: 0, y: h, duration: Double.random(in: 5...9)), .moveBy(x: 0, y: -h, duration: 0)])))
                l.addChild(b)
            }
            let sand = SKSpriteNode(color: UIColor(red: 0.9, green: 0.78, blue: 0.5, alpha: 1), size: CGSize(width: w + 40, height: 70))
            sand.position = CGPoint(x: 0, y: -h / 2 + 15)
            l.addChild(sand)
        } else {
            // three shelves with a striped awning on top
            for k in 0..<3 {
                let shelf = SKSpriteNode(color: UIColor(red: 0.62, green: 0.38, blue: 0.22, alpha: 1), size: CGSize(width: w + 40, height: 12))
                shelf.position = CGPoint(x: 0, y: tirRowY(k) - 30)
                l.addChild(shelf)
            }
            let stripes = Int(w / 40) + 2
            for k in 0..<stripes {
                let s = SKSpriteNode(color: k % 2 == 0 ? UIColor(red: 0.94, green: 0.36, blue: 0.36, alpha: 1) : UIColor(red: 1, green: 0.96, blue: 0.88, alpha: 1), size: CGSize(width: 40, height: 60))
                s.position = CGPoint(x: -w / 2 + CGFloat(k) * 40 + 20, y: h / 2 - 30)
                l.addChild(s)
            }
        }
        l.alpha = 0
        l.run(.fadeIn(withDuration: 0.2))
    }

    private func tirRowY(_ k: Int) -> CGFloat { [size.height * 0.17, -size.height * 0.03, -size.height * 0.23][k] }

    private func spawnTarget(dive: Bool) {
        guard let l = miniLayer else { return }
        let w = size.width, h = size.height
        let r = Double.random(in: 0..<1)
        let kind = r < (dive ? 0.18 : 0.14) ? 1 : (r < (dive ? 0.36 : 0.3) ? 2 : 0)
        let name: String
        if dive { name = kind == 1 ? "bloom_icon_pearl" : (kind == 2 ? "bloom_jelly_0" : (Bool.random() ? "bloom_icon_coral" : "bloom_shell")) }
        else { name = kind == 1 ? "bloom_target_gold" : (kind == 2 ? "bloom_bomb" : "bloom_target_0") }
        let n = SKSpriteNode(texture: tex(name))
        n.setScale(zoom * (dive && kind == 1 ? 1.2 : 1.1))
        let t: Target
        if dive {
            // things drift up from the sand, swaying
            n.position = CGPoint(x: CGFloat.random(in: -w / 2 + 40...w / 2 - 40), y: -h / 2 + 40)
            t = Target(node: n, kind: kind, v: CGVector(dx: 0, dy: CGFloat.random(in: 120...190) * (kind == 1 ? 1.25 : 1)))
            if kind == 2 { n.run(.repeatForever(.animate(with: [tex("bloom_jelly_0"), tex("bloom_jelly_1")], timePerFrame: 0.3))) }
        } else {
            let row = Int.random(in: 0..<3)
            let dir: CGFloat = row == 1 ? -1 : 1
            n.position = CGPoint(x: -dir * (w / 2 + 30), y: tirRowY(row))
            if dir < 0 { n.xScale = -n.xScale }
            let speed = CGFloat.random(in: 110...170) + CGFloat(miniScore) * 3
            t = Target(node: n, kind: kind, v: CGVector(dx: dir * speed * (kind == 1 ? 1.35 : 1), dy: 0))
        }
        l.addChild(n)
        targets.append(t)
    }

    private func tapMini(_ p: CGPoint) {
        guard let l = miniLayer, miniId != nil else { return }
        let dive = miniId == "dive"
        guard let t = targets.filter({ !$0.hit && hypot($0.node.position.x - p.x, $0.node.position.y - p.y) < 40 })
            .min(by: { hypot($0.node.position.x - p.x, $0.node.position.y - p.y) < hypot($1.node.position.x - p.x, $1.node.position.y - p.y) }) else {
            Sfx.playThrottled(.tap, gap: 0.08, volume: 0.3)
            return
        }
        t.hit = true
        let pts = t.kind == 1 ? 3 : (t.kind == 2 ? -2 : 1)
        addScore(pts)
        if dive {
            if t.kind == 1 { divePearls += 1 } else if t.kind == 0 { diveCorals += 1 }
        }
        let label = SKLabelNode(fontNamed: "Rubik-Bold")
        label.text = pts > 0 ? "+\(pts)" : "\(pts)"
        label.fontSize = 26
        label.fontColor = pts > 0 ? (t.kind == 1 ? UIColor(red: 1, green: 0.88, blue: 0.3, alpha: 1) : .white) : UIColor(red: 1, green: 0.4, blue: 0.4, alpha: 1)
        label.position = CGPoint(x: t.node.position.x, y: t.node.position.y + 30)
        l.addChild(label)
        label.run(.sequence([.group([.moveBy(x: 0, y: 30, duration: 0.5), .fadeOut(withDuration: 0.5)]), .removeFromParent()]))
        if t.kind == 2 {
            let flash = SKSpriteNode(color: UIColor(red: 1, green: 0.2, blue: 0.2, alpha: 0.35), size: CGSize(width: size.width + 40, height: size.height + 40))
            l.addChild(flash)
            flash.run(.sequence([.fadeOut(withDuration: 0.3), .removeFromParent()]))
            buzz(heavy)
            Sfx.play(.poof, volume: 0.6)
            t.node.run(.sequence([.group([.scale(to: zoom * 1.8, duration: 0.12), .fadeOut(withDuration: 0.12)]), .removeFromParent()]))
        } else {
            buzz(light, t.kind == 1 ? 1 : 0.6)
            Sfx.play(t.kind == 1 ? .sparkle : (dive ? .plop : .hit), volume: 0.6)
            if dive {
                t.node.run(.sequence([.group([.move(to: CGPoint(x: 0, y: size.height / 2 - 70), duration: 0.3), .scale(to: zoom * 0.5, duration: 0.3)]), .removeFromParent()]))
            } else {
                // the duck flips back on its shelf
                t.node.run(.sequence([.scaleY(to: 0.1, duration: 0.1), .group([.moveBy(x: 0, y: -18, duration: 0.15), .fadeOut(withDuration: 0.15)]), .removeFromParent()]))
            }
        }
    }

    private func updateTapTargets(_ dt: TimeInterval) {
        let dive = miniId == "dive"
        miniSpawn -= dt
        if miniSpawn <= 0 {
            miniSpawn = dive ? Double.random(in: 0.35...0.6) : Double.random(in: 0.4...0.65)
            spawnTarget(dive: dive)
        }
        let w = size.width, h = size.height
        targets.removeAll { t in
            if t.hit { return true }
            t.phase += CGFloat(dt) * 3
            t.node.position.x += t.v.dx * CGFloat(dt) + (dive ? cos(t.phase) * 30 * CGFloat(dt) : 0)
            t.node.position.y += t.v.dy * CGFloat(dt) + (dive ? 0 : sin(t.phase * 2) * 6 * CGFloat(dt))
            let gone = abs(t.node.position.x) > w / 2 + 40 || t.node.position.y > h / 2 + 30
            if gone { t.node.removeFromParent() }
            return gone
        }
    }

    // candy rain: shadows grow where a sweet will land; stand there to catch it
    private func updateCandy(_ dt: TimeInterval) {
        guard let a = carnNode else { return }
        miniSpawn -= dt
        if miniSpawn <= 0 {
            let left = max(0, miniEnd - now)
            miniSpawn = 0.28 + 0.32 * left / 25
            let bad = Double.random(in: 0..<1) < 0.2
            // mostly near the hero, so there is always something worth running for
            let x = Int.random(in: 0..<carnW), y = Int.random(in: 0..<(carnH - 4))
            var at = carnPoint(x, y)
            if Double.random(in: 0..<1) < 0.55 {
                at = CGPoint(x: min(max(heroPos.x + CGFloat.random(in: -50...50), carnPoint(0, 0).x), carnPoint(carnW - 1, 0).x),
                             y: min(max(heroPos.y + CGFloat.random(in: -36...36), carnPoint(0, 0).y), carnPoint(0, carnH - 5).y))
            }
            let sh = SKSpriteNode(texture: tex("bloom_shadow"))
            sh.position = at
            sh.zPosition = -800
            sh.setScale(0.2)
            sh.alpha = 0.7
            a.addChild(sh)
            let fall = 1.0
            sh.run(.scale(to: 1, duration: fall))
            let n = SKSpriteNode(texture: tex(bad ? "bloom_candy_bad" : "bloom_candy_\(Int.random(in: 0...2))"))
            n.position = CGPoint(x: at.x, y: at.y + 110)
            n.zPosition = 3000
            n.run(.repeatForever(.rotate(byAngle: 3, duration: 0.6)))
            n.run(.move(to: CGPoint(x: at.x, y: at.y + 4), duration: fall))
            a.addChild(n)
            candies.append((n, sh, at, now + fall, bad))
        }
        candies.removeAll { c in
            guard now >= c.landAt else { return false }
            c.shadow.removeFromParent()
            if hypot(c.at.x - heroPos.x, c.at.y - heroPos.y) < 11 {
                if c.bad {
                    slowUntil = now + 1.5
                    floatText(tr("Горько!"), at: CGPoint(x: heroPos.x, y: heroPos.y + 22), color: UIColor(red: 0.7, green: 0.5, blue: 0.9, alpha: 1), size: 7)
                    Sfx.play(.poof, volume: 0.5)
                    buzz(medium)
                } else {
                    addScore(1)
                    for _ in 0..<5 { spark(at: CGPoint(x: c.at.x, y: c.at.y + 8), spread: 10, gold: true) }
                    Sfx.playThrottled(.pickup2, gap: 0.05, volume: 0.6)
                    buzz(light, 0.5)
                }
                c.node.removeFromParent()
            } else {
                c.node.removeAllActions()
                c.node.run(.sequence([.group([.scaleY(to: 0.4, duration: 0.1), .fadeOut(withDuration: 0.35)]), .removeFromParent()]))
            }
            return true
        }
    }

    // spark race: one spark at a time, always a run away
    private func spawnSpark() {
        guard let a = carnNode else { return }
        var p = carnPoint(Int.random(in: 0..<carnW), Int.random(in: 0..<(carnH - 4)))
        for _ in 0..<10 where hypot(p.x - heroPos.x, p.y - heroPos.y) < 50 {
            p = carnPoint(Int.random(in: 0..<carnW), Int.random(in: 0..<(carnH - 4)))
        }
        let n = SKSpriteNode(texture: tex("bloom_spark_0"))
        n.position = CGPoint(x: p.x, y: p.y + 6)
        n.zPosition = 3000
        n.setScale(0.1)
        n.run(.scale(to: 1, duration: 0.15))
        n.run(.repeatForever(.animate(with: [tex("bloom_spark_0"), tex("bloom_spark_1")], timePerFrame: 0.15)))
        a.addChild(n)
        sparkTarget = n
    }

    private func updateRace() {
        guard let s = sparkTarget else { return }
        if hypot(s.position.x - heroPos.x, s.position.y - 6 - heroPos.y) < 10 {
            addScore(1)
            for _ in 0..<8 { spark(at: s.position, spread: 14, gold: true) }
            Sfx.playThrottled(.pickup3, gap: 0.05, volume: 0.7)
            buzz(light, 0.6)
            s.removeFromParent()
            sparkTarget = nil
            spawnSpark()
        }
    }

    private func updateMini(_ dt: TimeInterval) {
        guard let id = miniId else { return }
        if now >= miniEnd { endMini(); return }
        switch id {
        case "tir", "dive": updateTapTargets(dt)
        case "candy": updateCandy(dt)
        case "race": updateRace()
        default: break
        }
        // bitter candy slows the hero for a moment
        if now < slowUntil { vel = CGVector(dx: vel.dx * 0.9, dy: vel.dy * 0.9) }
    }

    private func endMini() {
        guard let id = miniId else { return }
        miniId = nil
        for t in targets { t.node.removeFromParent() }
        targets = []
        for c in candies { c.node.removeFromParent(); c.shadow.removeFromParent() }
        candies = []
        sparkTarget?.removeFromParent()
        sparkTarget = nil
        if let l = miniLayer {
            miniLayer = nil
            l.run(.sequence([.fadeOut(withDuration: 0.2), .removeFromParent()]))
        }
        game.mini = nil
        Sfx.play(.end)
        buzz(medium)
        let r: MiniResult? = id == "dive" ? Optional(game.finishDive(score: miniScore, pearls: divePearls, corals: diveCorals)) : game.finishMini(id, score: miniScore)
        if let r { run(.sequence([.wait(forDuration: 0.35), .run { [weak self] in self?.game.miniResult = r }])) }
        if miniScore > 0 { celebrate(big: false) }
    }

    /// Demo autopilot on the carnival isle: chase the spark or the nearest good candy, else stand.
    private func carnivalPilot() {
        var goal: CGPoint?
        if let s = sparkTarget { goal = CGPoint(x: s.position.x, y: s.position.y - 6) }
        if miniId == "candy" { goal = candies.filter { !$0.bad }.min { $0.landAt < $1.landAt }?.at }
        guard let g = goal else { stickVec = .zero; return }
        let d = CGVector(dx: g.x - heroPos.x, dy: g.y - heroPos.y), l = hypot(d.dx, d.dy)
        stickVec = l < 3 ? .zero : CGVector(dx: d.dx / l, dy: d.dy / l)
    }

}

private extension CGPoint {
    var rounded: CGPoint { CGPoint(x: x.rounded(), y: y.rounded()) }
}
