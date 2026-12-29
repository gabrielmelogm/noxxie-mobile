import NoxxieKit
import SwiftUI
@preconcurrency import WebRTC

/// "Grade | Modo mesa" para quem gerencia os canais; para os outros, quem
/// ligou. Com um servidor antigo, nada aparece.
struct TableModeSwitch: View {
    @Environment(VoiceModel.self) private var voice
    @Environment(AppModel.self) private var app
    @Environment(\.locale) private var locale
    @State private var manages = false
    @State private var asking = false
    @State private var busy = false

    var body: some View {
        Group {
            if manages, let channel = voice.channel, available {
                HStack(spacing: 0) {
                    option("Grade", symbol: "square.grid.2x2.fill", on: voice.table == nil) {
                        if voice.table != nil { turn(channel, false) }
                    }
                    option("Modo mesa", symbol: "chair.lounge.fill", on: voice.table != nil) {
                        if voice.table == nil { asking = true }
                    }
                }
                .padding(4)
                .background(Theme.card, in: Capsule())
                .disabled(busy)
                .sheet(isPresented: $asking) {
                    EnableTableModeSheet {
                        asking = false
                        turn(channel, true)
                    }
                }
            } else if let table = voice.table {
                Label {
                    Text(table.by.map { String(format: settingsString("Modo mesa ligado por %@", locale: locale), $0.name) }
                        ?? settingsString("Modo mesa ligado", locale: locale))
                        .lineLimit(1)
                } icon: {
                    Image(systemName: "chair.lounge.fill")
                }
                .font(.footnote.weight(.semibold))
                .padding(.horizontal, 14)
                .frame(height: 36)
                .background(Theme.card, in: Capsule())
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.bottom, 12)
        .task(id: voice.channel?.id) {
            manages = false
            guard let serverId = voice.channel?.serverId else { return }
            manages = await app.loadChannelManagement(serverId: serverId)?.allowed == true
        }
    }

    private var available: Bool {
        guard let channel = voice.channel, let serverId = channel.serverId else { return false }
        return (app.channels[serverId]?.first { $0.id == channel.id } ?? channel).tableMode != nil
    }

    private func option(_ label: String, symbol: String, on: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label { SettingsText(label) } icon: { Image(systemName: symbol) }
                .font(.subheadline.weight(.semibold))
                .frame(maxWidth: .infinity, minHeight: 36)
                .foregroundStyle(on ? Theme.onBrand : Theme.inkMuted)
                .background(on ? Theme.brand : .clear, in: Capsule())
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private func turn(_ channel: Channel, _ on: Bool) {
        busy = true
        Task {
            _ = await app.attempt { try await app.api.setTableMode(channelId: channel.id, on) }
            busy = false
        }
    }
}

/// "Ligar o modo mesa?": vale para todos e não é privado.
private struct EnableTableModeSheet: View {
    @Environment(\.dismiss) private var dismiss
    let confirm: () -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                SettingsText("Ligar o modo mesa?").font(.title2.bold()).accessibilityAddTraits(.isHeader)
                fact("person.3.fill", "Vale para todo mundo na sala, até alguém com permissão desligar.")
                fact("speaker.wave.2.fill", "Na mesma mesa, todo mundo se ouve no mesmo volume. As outras mesas ficam mais baixas conforme a distância, até 15%.")
                fact("info.circle.fill", "Não é privado: todos na sala recebem o áudio, só que mais baixo.")
                VStack(spacing: 10) {
                    button("Ligar para a sala", brand: true, action: confirm)
                    button("Agora não", brand: false) { dismiss() }
                }
                .padding(.top, 6)
            }
            .padding(24)
        }
        .foregroundStyle(.white)
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .presentationBackground(Theme.sunken)
    }

    private func fact(_ symbol: String, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: symbol).foregroundStyle(Theme.brand).frame(width: 26)
            SettingsText(text).font(.subheadline).foregroundStyle(Theme.inkMuted)
        }
        .accessibilityElement(children: .combine)
    }

    private func button(_ label: String, brand: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            SettingsText(label)
                .font(.headline)
                .frame(maxWidth: .infinity, minHeight: 50)
                .foregroundStyle(brand ? Theme.onBrand : .white)
                .background(brand ? Theme.brand : Theme.fill, in: Capsule())
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }
}

/// O salão: mesas uma embaixo da outra. Segurar o próprio avatar e arrastar
/// troca de cadeira; soltar na área tracejada cria uma mesa.
struct TableModeView: View {
    @Environment(VoiceModel.self) private var voice
    @Environment(AppModel.self) private var app
    @Environment(\.locale) private var locale
    /// Rola a chamada até uma mesa (ou a área de mesa nova).
    let scrollTo: (String) -> Void
    /// Onde está o dedo, na tela, enquanto o avatar está seguro.
    @GestureState private var finger: CGPoint?
    @State private var tip = false
    /// Fechada nesta sessão, sem "Não mostrar novamente".
    private static var tipClosed = false

    private static let zoneHeight = 76.0
    private static let zoneId = "table:new"

    private enum Target: Equatable {
        case seat(TableSeat), newTable(Int), full
    }

    private var me: VoiceParticipant? { voice.peerId.flatMap { voice.participant($0) } }
    private var taken: [TableSeat?] { voice.participants.filter { $0.peerId != voice.peerId }.map(\.seat) }

    var body: some View {
        let tables = TableMode.tables(taken + [me?.seat])
        let screens = voice.videos.filter { $0.source == .screen }
        VStack(spacing: 12) {
            if let screen = screens.first {
                VideoView(track: screen.track)
                    .frame(height: 210)
                    .frame(maxWidth: .infinity)
                    .background(Color.black)
                    .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
                    .onTapGesture { voice.focusedVideo = screen.id }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(Text(String(format: settingsString("Tela de %@, toque para ampliar", locale: locale), voice.name(of: screen.peerId))))
                    .accessibilityAddTraits(.isButton)
            }
            if tip { explanation(sharing: !screens.isEmpty) }
            GeometryReader { geometry in
                hall(TableMode.Layout(tables: tables, width: geometry.size.width), geometry)
            }
            .frame(height: Double(tables.count) * TableMode.Layout.slot + Self.zoneHeight)
            .background(alignment: .top) {
                // Marcos para a rolagem automática.
                VStack(spacing: 0) {
                    ForEach(tables, id: \.self) { Color.clear.frame(height: TableMode.Layout.slot).id("table:\($0)") }
                    Color.clear.frame(height: Self.zoneHeight).id(Self.zoneId)
                }
            }
            .background(Theme.card, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        }
        .onAppear { tip = app.me?.tableTipHidden != true && !Self.tipClosed }
        .sensoryFeedback(.impact, trigger: finger != nil)
        .onChange(of: me?.seat?.table) { old, new in
            guard let old, let new, old != new else { return }
            let alone = !taken.contains { $0?.table == new }
            voice.notice = String(format: settingsString(alone && new != 1
                ? "Você criou a Mesa %@ e sentou nela. Quem quiser conversar com você é só arrastar o avatar para lá."
                : "Você sentou na Mesa %@.", locale: locale), "\(new)")
        }
    }

    // MARK: - Salão

    private func hall(_ layout: TableMode.Layout, _ geometry: GeometryProxy) -> some View {
        let origin = geometry.frame(in: .global).origin
        let held = finger.map { CGPoint(x: $0.x - origin.x, y: $0.y - origin.y) }
        let target = held.map { self.target(at: $0, layout) }
        let next: TableSeat? = switch target {
        case .seat(let seat): seat
        case .newTable(let number): TableSeat(table: number, chair: 0)
        default: nil
        }
        let volumes = TableMode.volumes(voice.participants, me: voice.peerId ?? "", seat: next)
        return ZStack(alignment: .topLeading) {
            ForEach(layout.tables, id: \.number) { table in
                tableShape(table, mine: table.number == (target == nil ? me?.seat?.table : next?.table))
            }
            ForEach(layout.chairs.filter { chair in !voice.participants.contains { $0.seat == chair.seat } }, id: \.seat) { chair in
                let lit = target == .seat(chair.seat)
                Circle()
                    .strokeBorder(lit ? Theme.brand : .white.opacity(0.2), style: StrokeStyle(lineWidth: 2, dash: lit ? [] : [5, 4]))
                    .background(Circle().fill(lit ? Theme.brand.opacity(0.2) : .clear))
                    .frame(width: 44, height: 44)
                    .contentShape(Circle())
                    .onTapGesture { voice.sit(chair.seat) }
                    .position(x: chair.x, y: chair.y)
                    .accessibilityHidden(true)
            }
            zone(layout, target: target, holding: held != nil)
            ForEach(voice.participants) { person in
                if let seat = person.seat, let chair = layout.chair(seat) {
                    let mine = person.peerId == voice.peerId
                    let at = mine ? held ?? CGPoint(x: chair.x, y: chair.y) : CGPoint(x: chair.x, y: chair.y)
                    SeatedPerson(participant: person, mine: mine, above: chair.above,
                                 volume: volumes[person.peerId] ?? 1, held: mine && held != nil)
                        .gesture(drag(layout, geometry), including: mine ? .all : .subviews)
                        .accessibilityActions { if mine { seatActions(layout) } }
                        .position(at)
                        .zIndex(mine && held != nil ? 2 : 1)
                        .animation(mine && held != nil ? nil : .easeOut(duration: 0.25), value: seat)
                }
            }
            if let held, let target, let text = bubble(target) {
                Text(text)
                    .font(.footnote.weight(.bold))
                    .foregroundStyle(Theme.onBrand)
                    .lineLimit(1)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 7)
                    .background(Theme.brand, in: Capsule())
                    .fixedSize()
                    .position(x: min(max(held.x, 120), geometry.size.width - 120), y: held.y - 56)
                    .zIndex(3)
                    .allowsHitTesting(false)
            }
        }
        .task(id: finger != nil) { await followFinger(layout, geometry) }
    }

    private func tableShape(_ table: TableMode.Layout.Table, mine: Bool) -> some View {
        Capsule()
            .fill(LinearGradient(colors: [Color(hex: 0x6B4A2E), Color(hex: 0x4B321E), Color(hex: 0x3D2817)], startPoint: .topLeading, endPoint: .bottomTrailing))
            .overlay(Capsule().strokeBorder(mine ? Theme.brand : .clear, lineWidth: 2))
            .overlay(Text(String(format: settingsString("Mesa %@", locale: locale), "\(table.number)")).font(.subheadline.bold()))
            .frame(width: table.width, height: table.height)
            .position(x: table.x, y: table.y)
            .accessibilityAddTraits(.isHeader)
    }

    private func zone(_ layout: TableMode.Layout, target: Target?, holding: Bool) -> some View {
        let number = TableMode.newTable(others: taken)
        let over = if case .newTable = target { true } else { false }
        let text = number == nil ? String(format: settingsString("Limite de %@ mesas", locale: locale), "\(TableMode.maxTables)")
            : over ? String(format: settingsString("Solte para criar a Mesa %@", locale: locale), "\(number!)")
            : settingsString(holding ? "Solte aqui para criar uma nova mesa" : "Nova mesa", locale: locale)
        return Button { voice.newTable() } label: {
            Label(text, systemImage: "plus")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(number == nil ? Theme.inkSubtle : .white)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(over ? Theme.brand.opacity(0.18) : .white.opacity(0.04), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(over ? Theme.brand : .white.opacity(holding ? 0.4 : 0.15), style: StrokeStyle(lineWidth: 2, dash: [6, 5])))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(number == nil)
        .padding(.horizontal, 12)
        .padding(.bottom, 12)
        .frame(height: Self.zoneHeight)
        .offset(y: layout.height)
    }

    // MARK: - Arrastar

    private func target(at point: CGPoint, _ layout: TableMode.Layout) -> Target {
        if point.y >= layout.height { return TableMode.newTable(others: taken).map(Target.newTable) ?? .full }
        return layout.nearest(x: point.x, y: point.y, others: taken).map(Target.seat) ?? .full
    }

    private func drag(_ layout: TableMode.Layout, _ geometry: GeometryProxy) -> some Gesture {
        LongPressGesture(minimumDuration: 0.2)
            .sequenced(before: DragGesture(minimumDistance: 0, coordinateSpace: .global))
            .updating($finger) { value, state, _ in
                if case .second(true, let drag?) = value { state = drag.location }
            }
            .onEnded { value in
                guard case .second(true, let drag?) = value else { return }
                let origin = geometry.frame(in: .global).origin
                // Solto sem sair do lugar: não muda nada.
                guard hypot(drag.translation.width, drag.translation.height) > 8 else { return }
                switch target(at: CGPoint(x: drag.location.x - origin.x, y: drag.location.y - origin.y), layout) {
                case .seat(let seat): if seat != me?.seat { voice.sit(seat) }
                case .newTable: voice.newTable()
                case .full: break
                }
            }
    }

    /// Perto da borda da tela, rola uma mesa por vez enquanto o avatar está seguro.
    private func followFinger(_ layout: TableMode.Layout, _ geometry: GeometryProxy) async {
        while finger != nil, !Task.isCancelled {
            try? await Task.sleep(for: .milliseconds(350))
            guard let finger, !Task.isCancelled else { return }
            let screen = UIScreen.main.bounds.height
            let direction = finger.y > screen - 190 ? 1 : finger.y < 190 ? -1 : 0
            guard direction != 0 else { continue }
            let y = finger.y - geometry.frame(in: .global).minY
            let index = Int((y / TableMode.Layout.slot).rounded(.down)) + direction
            if index >= layout.tables.count { scrollTo(Self.zoneId) } else if index >= 0 { scrollTo("table:\(layout.tables[index].number)") }
        }
    }

    private func bubble(_ target: Target) -> String? {
        switch target {
        case .newTable: return nil
        case .full: return String(format: settingsString("Limite de %@ mesas", locale: locale), "\(TableMode.maxTables)")
        case .seat(let seat):
            let names = voice.participants.filter { $0.peerId != voice.peerId && $0.seat?.table == seat.table }
                .map { $0.user.name.split(separator: " ").first.map(String.init) ?? $0.user.name }
            guard !names.isEmpty else { return String(format: settingsString("Sentar na Mesa %@", locale: locale), "\(seat.table)") }
            let shown = names.count > 2 ? Array(names.prefix(2)) + ["+\(names.count - 2)"] : names
            return String(format: settingsString("Sentar na Mesa %@ com %@", locale: locale), "\(seat.table)", shown.formatted(.list(type: .and).locale(locale)))
        }
    }

    /// Para o VoiceOver, que não arrasta.
    @ViewBuilder private func seatActions(_ layout: TableMode.Layout) -> some View {
        ForEach(layout.tables.map(\.number).filter { $0 != me?.seat?.table }, id: \.self) { number in
            if let free = layout.chairs.first(where: { $0.seat.table == number && !taken.contains($0.seat) }) {
                Button(String(format: settingsString("Sentar na Mesa %@", locale: locale), "\(number)")) { voice.sit(free.seat) }
            }
        }
        if TableMode.newTable(others: taken) != nil {
            Button(settingsString("Nova mesa", locale: locale)) { voice.newTable() }
        }
    }

    // MARK: - Explicação

    private func explanation(sharing: Bool) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "info.circle.fill").foregroundStyle(Theme.brand)
                VStack(alignment: .leading, spacing: 6) {
                    SettingsText("Na mesma mesa, todo mundo se ouve no mesmo volume. As outras mesas ficam mais baixas conforme a distância, até 15%.")
                    SettingsText("Segure seu avatar para trocar de mesa ou criar uma.")
                    if sharing { SettingsText("O som da tela não muda com a distância.") }
                    SettingsText("Não é privado: todos na sala recebem o áudio, só que mais baixo.").fontWeight(.semibold).foregroundStyle(.white)
                }
                Spacer(minLength: 0)
                Button { closeTip() } label: {
                    Image(systemName: "xmark").font(.footnote.bold()).frame(width: 32, height: 32).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text(settingsString("Fechar", locale: locale)))
            }
            Button {
                closeTip()
                Task {
                    var changes = ProfileChanges()
                    changes.tableTipHidden = true
                    _ = try? await app.saveProfile(changes)
                }
            } label: {
                SettingsText("Não mostrar novamente").fontWeight(.semibold).foregroundStyle(Theme.brand).frame(minHeight: 32)
            }
            .buttonStyle(.plain)
            .padding(.leading, 28)
        }
        .font(.footnote)
        .foregroundStyle(Theme.inkMuted)
        .padding(14)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    private func closeTip() {
        Self.tipClosed = true
        withAnimation { tip = false }
    }
}

/// Alguém numa cadeira: a câmera ou a foto no círculo, o nome e o volume.
private struct SeatedPerson: View {
    @Environment(VoiceModel.self) private var voice
    @Environment(\.locale) private var locale
    let participant: VoiceParticipant
    let mine: Bool
    let above: Bool
    let volume: Double
    let held: Bool

    var body: some View {
        let speaking = voice.speaking.contains(participant.peerId)
        let camera = voice.videos.first { $0.peerId == participant.peerId && $0.source == .camera }
        ZStack {
            if mine, let local = voice.localCamera {
                VideoView(track: local.track, contentMode: .scaleAspectFill)
                    .scaleEffect(x: voice.cameraPreferences.mirrored ? -1 : 1, y: 1)
            } else if let camera {
                VideoView(track: camera.track, contentMode: .scaleAspectFill)
            } else {
                AvatarView(user: participant.user, size: 48)
            }
        }
        .frame(width: 48, height: 48)
        .clipShape(Circle())
        .overlay {
            Circle().stroke(speaking ? Theme.successText : mine ? Theme.brand : .clear, lineWidth: speaking ? 3 : 2).padding(-2)
        }
        .overlay(alignment: .bottomTrailing) {
            if participant.muted || participant.serverMuted == true || participant.deafened {
                Image(systemName: participant.deafened ? "speaker.slash.fill" : "mic.slash.fill")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(Theme.dangerText)
                    .padding(4)
                    .background(Theme.sunken, in: Circle())
                    .offset(x: 4, y: 4)
            }
        }
        .opacity(mine ? 1 : 0.45 + 0.55 * volume)
        .overlay(alignment: .top) {
            if let emoji = voice.reactions[participant.peerId] {
                Text(emoji).font(.system(size: 26)).offset(x: 24, y: -14).transition(.scale.combined(with: .opacity))
            }
        }
        // Na mão, o balão já diz para onde vai.
        .overlay { if !held { label.offset(y: above ? -36 : 36) } }
        .scaleEffect(held ? 1.12 : 1)
        .shadow(color: .black.opacity(held ? 0.5 : 0), radius: 12, y: 8)
        .contentShape(Circle())
        .onTapGesture { if let camera { voice.focusedVideo = camera.id } }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(spoken(speaking: speaking)))
        .accessibilityAddTraits(camera != nil ? .isButton : [])
    }

    private var label: some View {
        HStack(spacing: 4) {
            Text(mine ? settingsString("Você", locale: locale) : participant.user.name.split(separator: " ").first.map(String.init) ?? participant.user.name)
                .lineLimit(1)
                .frame(maxWidth: 64)
                .fixedSize()
            if !mine {
                Text(participant.tables == false ? settingsString("App antigo", locale: locale) : percent)
                    .foregroundStyle(volume >= 0.7 && participant.tables != false ? Theme.successText : Theme.inkMuted)
                    .monospacedDigit()
                    .padding(.horizontal, 5)
                    .background(.black.opacity(0.5), in: Capsule())
                    .fixedSize()
            }
        }
        .font(.system(size: 11, weight: .bold))
    }

    private var percent: String { "\(Int((volume * 100).rounded()))%" }

    private func spoken(speaking: Bool) -> String {
        var parts = [mine ? settingsString("Você", locale: locale) : participant.user.name]
        if let seat = participant.seat { parts.append(String(format: settingsString("Mesa %@", locale: locale), "\(seat.table)")) }
        if !mine { parts.append(participant.tables == false ? settingsString("App antigo", locale: locale) : percent) }
        if speaking { parts.append(settingsString("Falando", locale: locale)) }
        if participant.serverMuted == true { parts.append(settingsString("Silenciado pela moderação", locale: locale)) }
        else if participant.muted { parts.append(settingsString("Microfone desligado", locale: locale)) }
        return parts.joined(separator: ", ")
    }
}
