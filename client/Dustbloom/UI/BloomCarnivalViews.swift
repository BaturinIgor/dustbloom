import SwiftUI

// MARK: - the carnival isle (BloomCarnival.swift)

/// Tickets and lanterns: the two numbers the carnival runs on, in one even row.
struct CarnivalCounters: View {
    @EnvironmentObject private var game: BloomGame
    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { _ in
            HStack(spacing: 0) {
                HStack(spacing: 6) {
                    PixelIcon(name: "bloom_icon_ticket", size: 24)
                    OutlinedText(text: "\(game.s.carn.tickets)", size: 17, color: BUI.gold)
                }
                .frame(width: 130)
                Rectangle().fill(BUI.cream.opacity(0.3)).frame(width: 2, height: 24)
                HStack(spacing: 6) {
                    PixelIcon(name: "bloom_icon_lamp", size: 24)
                    OutlinedText(text: "\(game.s.carn.lamps)/\(game.carnLampMax)", size: 17)
                    if let l = game.lampLeft { OutlinedText(text: l, size: 11, color: BUI.muted) }
                }
                .frame(width: 130)
            }
            .frame(height: 40)
            .background(Capsule().fill(BUI.ink.opacity(0.88)))
            .overlay(Capsule().stroke(BUI.gold.opacity(0.7), lineWidth: 2))
            .onAppear { game.refillLamps() }
        }
    }
}

/// The carnival panel: what it is, the lanterns, the week's track and the ticket shop.
struct CarnivalView: View {
    @EnvironmentObject private var game: BloomGame

    var body: some View {
        let pts = game.carnEarned
        let last = BloomCarnival.steps.last ?? 1
        VStack(spacing: 10) {
            Card {
                HStack(spacing: 10) {
                    PixelIcon(name: "bloom_balloon", size: 40)
                        .frame(width: 52, height: 52)
                        .background(RoundedRectangle(cornerRadius: 12).fill(BUI.ink.opacity(0.4)))
                    VStack(alignment: .leading, spacing: 3) {
                        OutlinedText(text: tr("Три палатки с играми. Играй за билетики, меняй их на призы"), size: 12, fixed: false, lines: 2, align: .leading)
                        TimelineView(.periodic(from: .now, by: 30)) { _ in
                            OutlinedText(text: tr("Новый сезон через %@", game.eventLeft), size: 11, color: BUI.gold)
                        }
                    }
                    Spacer(minLength: 0)
                }
            }
            CarnivalCounters()
            lampButtons
            if !game.inCarnival {
                Button {
                    game.panel = nil
                    game.onCarnival?(true)
                } label: {
                    HStack(spacing: 6) {
                        PixelIcon(name: "bloom_balloon", size: 24)
                        OutlinedText(text: tr("Полететь на карнавал"), size: 16)
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(BloomButtonStyle(color: BUI.orange, edge: BUI.orangeEdge))
            }
            OutlinedText(text: tr("Призы недели"), size: 15, color: BUI.gold).padding(.top, 4)
            VStack(spacing: 4) {
                HStack(spacing: 6) {
                    PixelIcon(name: "bloom_icon_ticket", size: 18)
                    OutlinedText(text: "\(min(pts, last)) / \(last)", size: 14)
                }
                ZStack(alignment: .leading) {
                    Capsule().fill(BUI.ink).frame(width: 300, height: 12)
                    Capsule().fill(BUI.gold).frame(width: max(12, 300 * CGFloat(min(pts, last)) / CGFloat(last)), height: 12)
                }
            }
            HStack(spacing: 0) {
                OutlinedText(text: tr("Бесплатно"), size: 12, color: BUI.cream).frame(width: 120)
                Spacer(minLength: 0)
                OutlinedText(text: tr("Пропуск"), size: 12, color: BUI.gold).frame(width: 120)
            }
            .frame(width: 300)
            ForEach(BloomCarnival.steps.indices, id: \.self) { i in row(i, pts) }
            if !game.carnPassActive {
                VStack(spacing: 6) {
                    OutlinedText(text: tr("Пропуск: правый ряд наград, +50% билетиков, до 8 фонариков, и они зажигаются быстрее. В конце Карнавальный облик"),
                                 size: 11, color: BUI.cream, fixed: false, lines: 3)
                    BuyButton(product: .carnival, wide: true)
                }
                .padding(.top, 4)
            }
            OutlinedText(text: tr("Лавка билетиков"), size: 15, color: BUI.gold).padding(.top, 6)
            LazyVGrid(columns: [GridItem(.fixed(150), spacing: 12), GridItem(.fixed(150), spacing: 12)], spacing: 12) {
                ForEach(BloomCarnival.shop) { item in shopTile(item) }
            }
        }
        .onAppear { game.refreshCarnival() }
    }

    @ViewBuilder private var lampButtons: some View {
        if game.s.carn.lamps < game.carnLampMax {
            HStack(spacing: 10) {
                Button { game.buyLamps() } label: {
                    // no lamp icon here: the counter above already shows lamps, and long words (de) need the room
                    HStack(spacing: 4) {
                        OutlinedText(text: tr("Зажечь все"), size: 12, fixed: false)
                        PixelIcon(name: "bloom_item_gem", size: 14)
                        OutlinedText(text: "\(BloomCarnival.lampRefillGems)", size: 12)
                    }
                    .frame(width: 128)
                }
                .buttonStyle(BloomButtonStyle(color: BUI.orange, edge: BUI.orangeEdge))
                Button { game.adLamps() } label: {
                    HStack(spacing: 4) {
                        PixelIcon(name: "bloom_ui_ad", size: 18)
                        OutlinedText(text: tr("+%@ за видео", BloomCarnival.adLamps), size: 12, fixed: false)
                    }
                    .frame(width: 128)
                }
                .buttonStyle(BloomButtonStyle(color: game.adLampsLeft > 0 ? BUI.green : BUI.panel, edge: game.adLampsLeft > 0 ? BUI.greenEdge : BUI.ink))
                .disabled(game.adLampsLeft == 0)
            }
        }
    }

    private func row(_ i: Int, _ pts: Int) -> some View {
        let need = BloomCarnival.steps[i]
        let open = pts >= need
        return HStack(spacing: 0) {
            cell(game.carnReward(i, premium: false), open: open, claimed: game.carnFreeClaimed(i), locked: false) { game.claimCarnival(i, premium: false) }
            Spacer(minLength: 0)
            ZStack {
                Circle().fill(open ? BUI.gold : BUI.ink).frame(width: 40, height: 40)
                    .overlay(Circle().stroke(BUI.ink, lineWidth: 2))
                OutlinedText(text: "\(need)", size: need >= 1000 ? 10 : 11)
            }
            Spacer(minLength: 0)
            cell(game.carnReward(i, premium: true), open: open, claimed: game.carnPremClaimed(i), locked: !game.carnPassActive) { game.claimCarnival(i, premium: true) }
        }
        .frame(width: 300)
    }

    static func look(_ r: CarnivalReward, unit: Int) -> (icon: String, label: String) {
        if let s = r.skin { return ("bloom_hero_\(s)_idle_0", tr("Облик")) }
        if let p = r.pet { return ("bloom_pet_\(p)_0", tr(BloomOffers.pets.first { $0.id == p }?.title ?? "")) }
        if let d = r.decor { return ("bloom_decor_" + d, tr(BloomCarnival.decor.first { $0.id == d }?.title ?? "")) }
        if r.golden { return ("bloom_fx_star", tr("Золотой час")) }
        if r.lamps > 0 { return ("bloom_icon_lamp", "×\(r.lamps)") }
        if r.gems > 0 { return ("bloom_item_gem", "\(r.gems)") }
        return ("bloom_item_coin", (r.coins * unit).short)
    }

    private func cell(_ r: CarnivalReward, open: Bool, claimed: Bool, locked: Bool, _ claim: @escaping () -> Void) -> some View {
        let l = Self.look(r, unit: game.coinUnit)
        let big = r.skin != nil || r.pet != nil || r.decor != nil
        let ready = open && !claimed && !locked
        return Button { if ready { claim() } } label: {
            HStack(spacing: 6) {
                ZStack {
                    PixelIcon(name: l.icon, size: 26)
                    if claimed { OutlinedText(text: "✓", size: 18, color: BUI.green) }
                    if locked { PixelIcon(name: "bloom_ui_lock", size: 14).offset(x: 12, y: 10) }
                }
                .frame(width: 30)
                OutlinedText(text: l.label, size: 11, color: big ? BUI.gold : BUI.cream, fixed: false, lines: 2, align: .leading)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 8)
            .frame(width: 120, height: 44)
            .background(RoundedRectangle(cornerRadius: 12).fill(ready ? BUI.orange.opacity(0.45) : BUI.panelHi))
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(ready || big ? BUI.gold : BUI.ink.opacity(0.6), lineWidth: 2))
            .opacity(claimed || locked ? 0.6 : 1)
        }
        .buttonStyle(.plain)
    }

    private func shopTile(_ item: BloomCarnival.ShopItem) -> some View {
        let can = game.s.carn.tickets >= item.tickets
        return VStack(spacing: 6) {
            PixelIcon(name: item.icon, size: 36).frame(height: 40)
            OutlinedText(text: tr(item.title), size: 12, fixed: false)
            Button { game.buyCarnival(item) } label: {
                HStack(spacing: 3) {
                    PixelIcon(name: "bloom_icon_ticket", size: 16)
                    OutlinedText(text: "\(item.tickets)", size: 13)
                }
                .frame(width: 100)
            }
            .buttonStyle(BloomButtonStyle(color: can ? BUI.orange : BUI.panel, edge: can ? BUI.orangeEdge : BUI.ink))
        }
        .padding(.vertical, 10)
        .frame(width: 150)
        .background(RoundedRectangle(cornerRadius: 14).fill(BUI.panelHi))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(BUI.ink.opacity(0.6), lineWidth: 2))
    }
}

/// A booth: the rules, the record, and "play" for one lantern.
struct BoothView: View {
    @EnvironmentObject private var game: BloomGame
    let id: String

    var body: some View {
        if let g = BloomCarnival.game(id) {
            Card {
                HStack(spacing: 12) {
                    PixelIcon(name: g.icon, size: 44)
                        .frame(width: 56, height: 56)
                        .background(RoundedRectangle(cornerRadius: 12).fill(BUI.ink.opacity(0.4)))
                    VStack(alignment: .leading, spacing: 3) {
                        OutlinedText(text: tr(g.text), size: 12, fixed: false, lines: 3, align: .leading)
                        OutlinedText(text: tr("%@ секунд · рекорд %@", Int(g.seconds), game.s.carn.best[id] ?? 0), size: 11, color: BUI.gold)
                    }
                    Spacer(minLength: 0)
                }
            }
            CarnivalCounters()
            Button {
                guard game.useLamp(id) else { return }
                game.panel = nil
                game.onStartMini?(id)
            } label: {
                HStack(spacing: 6) {
                    OutlinedText(text: tr("Играть"), size: 16)
                    PixelIcon(name: "bloom_icon_lamp", size: 20)
                    OutlinedText(text: "1", size: 16)
                }
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(BloomButtonStyle(color: game.s.carn.lamps > 0 ? BUI.orange : BUI.panel, edge: game.s.carn.lamps > 0 ? BUI.orangeEdge : BUI.ink))
            if game.s.carn.lamps == 0 {
                OutlinedText(text: tr("Фонарики кончились. Они зажгутся сами, или зажги их сразу"), size: 11, color: BUI.muted, fixed: false, lines: 2)
                Button { game.panel = .carnival } label: {
                    OutlinedText(text: tr("Карнавал"), size: 14).frame(maxWidth: .infinity)
                }
                .buttonStyle(BloomButtonStyle(color: BUI.panelHi, edge: BUI.ink))
            }
        }
    }
}

/// Timer and score while a booth game or a dive runs.
struct MiniBar: View {
    @EnvironmentObject private var game: BloomGame
    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.25)) { _ in
            let left = max(0, Int((game.mini?.endsAt.timeIntervalSinceNow ?? 0).rounded(.up)))
            HStack(spacing: 0) {
                HStack(spacing: 6) {
                    OutlinedText(text: "⏱", size: 16)
                    OutlinedText(text: "\(left)", size: 20, color: left <= 5 ? BUI.red : BUI.cream)
                }
                .frame(width: 110)
                Rectangle().fill(BUI.cream.opacity(0.3)).frame(width: 2, height: 26)
                HStack(spacing: 6) {
                    PixelIcon(name: game.mini?.icon ?? "bloom_icon_ticket", size: 22)
                    OutlinedText(text: "\(game.mini?.score ?? 0)", size: 20, color: BUI.gold)
                }
                .frame(width: 110)
            }
            .frame(height: 44)
            .background(Capsule().fill(BUI.ink.opacity(0.88)))
            .overlay(Capsule().stroke(BUI.gold.opacity(0.8), lineWidth: 2))
        }
    }
}

struct MiniResultCard: View {
    @EnvironmentObject private var game: BloomGame
    let result: MiniResult
    var body: some View {
        VStack(spacing: 12) {
            OutlinedText(text: result.newBest ? tr("Новый рекорд!") : tr(result.title), size: 20, color: BUI.gold)
            OutlinedText(text: "\(result.score)", size: 44, color: BUI.cream)
            OutlinedText(text: tr("Рекорд: %@", result.best), size: 13, color: BUI.muted)
            HStack(spacing: 14) {
                if result.tickets > 0 {
                    HStack(spacing: 4) {
                        PixelIcon(name: "bloom_icon_ticket", size: 22)
                        OutlinedText(text: "+\(result.tickets)", size: 16, color: BUI.gold)
                    }
                }
                HStack(spacing: 4) {
                    PixelIcon(name: "bloom_item_coin", size: 20)
                    OutlinedText(text: "+\(result.coins.short)", size: 16)
                }
                if result.gems > 0 {
                    HStack(spacing: 4) {
                        PixelIcon(name: "bloom_item_gem", size: 18)
                        OutlinedText(text: "+\(result.gems)", size: 16)
                    }
                }
            }
            if result.bonus > 0 {
                OutlinedText(text: tr("Из них %@ от пропуска", result.bonus), size: 11, color: BUI.green)
            } else if result.tickets > 0 && !game.carnPassActive {
                OutlinedText(text: tr("С пропуском было бы +%@", result.tickets / 2), size: 11, color: BUI.muted)
            }
            HStack(spacing: 10) {
                if result.tickets > 0 && game.s.carn.lamps > 0 {
                    Button {
                        let id = result.game
                        game.miniResult = nil
                        if game.useLamp(id) { game.onStartMini?(id) }
                    } label: {
                        HStack(spacing: 4) {
                            OutlinedText(text: tr("Ещё раз"), size: 15, fixed: false)
                            PixelIcon(name: "bloom_icon_lamp", size: 18)
                        }
                        .frame(width: 103)   // two buttons and the gap fill the card's 264 pt exactly
                    }
                    .buttonStyle(BloomButtonStyle(color: BUI.orange, edge: BUI.orangeEdge))
                }
                Button { game.miniResult = nil } label: {
                    OutlinedText(text: tr("Хорошо"), size: 15, fixed: false).frame(width: 103)
                }
                .buttonStyle(BloomButtonStyle(color: BUI.green, edge: BUI.greenEdge))
            }
        }
        .padding(18)
        .frame(width: 300)
        .background(RoundedRectangle(cornerRadius: 22).fill(BUI.panel))
        .overlay(RoundedRectangle(cornerRadius: 22).stroke(BUI.ink, lineWidth: 4))
    }
}

/// Carnival decorations won on the track, placed for free from the decorations panel.
struct CarnivalDecorRow: View {
    @EnvironmentObject private var game: BloomGame
    var body: some View {
        let won = BloomCarnival.decor.filter { (game.s.carn.decor[$0.id] ?? 0) > 0 }
        if !won.isEmpty {
            OutlinedText(text: tr("Призы карнавала"), size: 13, color: BUI.gold)
            LazyVGrid(columns: [GridItem(.fixed(150), spacing: 12), GridItem(.fixed(150), spacing: 12)], spacing: 12) {
                ForEach(won) { d in
                    VStack(spacing: 6) {
                        PixelIcon(name: "bloom_decor_" + d.id, size: 48).frame(height: 56)
                        OutlinedText(text: tr(d.title), size: 12, fixed: false)
                        Button { game.placeCarnivalDecor(d) } label: {
                            OutlinedText(text: tr("Поставить ×%@", game.s.carn.decor[d.id] ?? 0), size: 13, fixed: false).frame(width: 100)
                        }
                        .buttonStyle(BloomButtonStyle(color: BUI.green, edge: BUI.greenEdge))
                    }
                    .padding(.vertical, 10)
                    .frame(width: 150)
                    .background(RoundedRectangle(cornerRadius: 14).fill(BUI.panelHi))
                    .overlay(RoundedRectangle(cornerRadius: 14).stroke(BUI.gold.opacity(0.8), lineWidth: 2))
                }
            }
        }
    }
}
