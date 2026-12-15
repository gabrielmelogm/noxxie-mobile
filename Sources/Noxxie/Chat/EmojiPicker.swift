import SwiftUI

struct EmojiPicker: View {
    var selected: Set<String> = []
    let onPick: (String) -> Void

    @AppStorage("recentChatEmoji") private var recentEmoji = ""
    @State private var query = ""
    @State private var category: Group = .faces

    private enum Group: String, CaseIterable {
        case recent = "Recentes"
        case faces = "Rostos"
        case people = "Gestos"
        case nature = "Natureza"
        case food = "Comida"
        case activities = "Atividades"
        case symbols = "Símbolos"

        var icon: String {
            switch self {
            case .recent: "clock"
            case .faces: "face.smiling"
            case .people: "hand.wave"
            case .nature: "leaf"
            case .food: "fork.knife"
            case .activities: "gamecontroller"
            case .symbols: "heart"
            }
        }
    }

    private struct Entry {
        let emoji: String
        let keywords: String
    }

    // Palavras de busca em português, como no seletor do desktop.
    private static let entries: [Group: [Entry]] = [
        .faces: """
        😀 sorriso feliz alegre
        😁 sorriso dentes
        😆 risada rindo
        😅 suor nervoso risada
        😂 chorando de rir lágrimas risada kkk
        🤣 rolando rindo gargalhada
        🙂 sorriso leve
        🙃 cabeça para baixo ironia
        😉 piscadela piscando
        😊 sorriso corado fofo
        😇 anjo inocente
        🥰 apaixonado corações amor
        😍 olhos de coração amor
        🤩 estrelas deslumbrado
        😘 beijo
        😋 delicioso gostoso
        😜 língua piscando brincadeira
        🤪 maluco doido
        🤗 abraço
        🤭 mão na boca ops
        🤫 silêncio segredo
        🤔 pensando dúvida hmm
        🤨 sobrancelha desconfiado
        😐 neutro sem expressão
        🙄 revirando os olhos
        😒 entediado insatisfeito
        😔 pensativo triste
        😴 dormindo sono
        😎 óculos escuros legal
        🤓 nerd
        🥳 festa comemoração aniversário
        😬 careta constrangido
        🫠 derretendo
        🫡 continência saudação
        😮 surpreso boca aberta uau
        🤯 cabeça explodindo chocado
        😱 gritando medo assustado
        😳 envergonhado corado
        🥺 pidão por favor olhos
        🥹 segurando lágrimas emoção
        😢 chorando triste lágrima
        😭 chorando muito triste
        😤 bufando triunfo
        😡 bravo raiva
        🤬 xingando palavrão
        😵 tonto
        🤢 enjoado náusea
        🤡 palhaço
        👻 fantasma
        💀 caveira morri
        👽 alienígena et
        🤖 robô
        """,
        .people: """
        👍 joinha positivo curti ok sim
        👎 negativo não
        👏 palmas aplausos
        🙌 comemorar mãos levantadas
        👋 tchau oi aceno olá
        🤝 aperto de mãos acordo
        🙏 oração obrigado por favor
        🤞 dedos cruzados sorte
        ✌️ paz vitória
        🤟 te amo
        🤘 rock
        👌 ok perfeito
        🫶 mãos coração amor
        💪 força músculo
        👊 soco punho
        🤜 soco direita
        🤛 soco esquerda
        👀 olhos olhando
        """,
        .nature: """
        🔥 fogo quente
        ✨ brilho faísca
        ⭐ estrela
        🌟 estrela brilhante
        🌈 arco-íris
        ☀️ sol
        🌙 lua
        ⚡ raio relâmpago
        ☁️ nuvem
        ❄️ neve gelo
        🌧️ chuva
        🌊 onda mar
        🌻 girassol
        🌹 rosa flor
        🍀 trevo sorte
        🐶 cachorro cão
        🐱 gato
        🐸 sapo
        🦊 raposa
        🐐 cabra bode goat
        """,
        .food: """
        🍕 pizza
        🍔 hambúrguer
        🍟 batata frita
        🍿 pipoca
        🍣 sushi
        🍰 bolo
        🍫 chocolate
        ☕ café
        🍻 cerveja brinde
        🧉 mate chimarrão
        """,
        .activities: """
        🎉 festa confete parabéns
        🎊 confete comemoração
        🎈 balão aniversário
        🎁 presente
        🏆 troféu vitória
        🎮 controle jogo videogame
        ⚽ futebol bola
        🎵 música nota
        🎶 notas musicais
        📸 foto câmera
        📌 alfinete fixar
        💡 ideia lâmpada
        🗿 moai pedra
        """,
        .symbols: """
        ❤️ coração vermelho amor
        🧡 coração laranja
        💛 coração amarelo
        💚 coração verde
        💙 coração azul
        💜 coração roxo
        🖤 coração preto
        🤍 coração branco
        🤎 coração marrom
        💔 coração partido
        💖 coração brilhante
        💕 dois corações
        💯 cem 100 perfeito
        ✅ certo aprovado
        ❌ errado xis
        ❗ exclamação
        ❓ interrogação pergunta
        💬 balão conversa
        🔔 sino notificação
        🚩 bandeira vermelha
        🏳️‍🌈 bandeira arco-íris orgulho
        🇧🇷 bandeira brasil
        """,
    ].mapValues { (list: String) in
        list.split(separator: "\n").compactMap { line in
            let parts = line.split(separator: " ", maxSplits: 1)
            guard parts.count == 2 else { return nil }
            return Entry(emoji: String(parts[0]), keywords: String(parts[1]))
        }
    }

    private var recent: [String] { recentEmoji.split(separator: " ").map(String.init) }
    private var search: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }

    private var results: [String] {
        if search.isEmpty {
            return category == .recent ? recent : Self.entries[category, default: []].map(\.emoji)
        }
        let terms = search.split(whereSeparator: \.isWhitespace)
        return Group.allCases.flatMap { Self.entries[$0, default: []] }
            .filter { entry in
                entry.emoji == search || terms.allSatisfy {
                    entry.keywords.range(of: $0, options: [.caseInsensitive, .diacriticInsensitive]) != nil
                }
            }
            .map(\.emoji)
    }

    var body: some View {
        VStack(spacing: 6) {
            PickerSearchField(prompt: "Buscar emojis", query: $query)
            ScrollView {
                VStack(alignment: .leading, spacing: 4) {
                    if search.isEmpty {
                        Text(category.rawValue)
                            .font(.caption.weight(.semibold))
                            .accessibilityAddTraits(.isHeader)
                    }
                    let emojis = results
                    if emojis.isEmpty {
                        Text("Nenhum emoji encontrado.")
                            .font(.footnote)
                            .foregroundStyle(Theme.muted)
                    } else {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 44), spacing: 3)], spacing: 3) {
                            ForEach(emojis, id: \.self) { emoji in
                                Button {
                                    recentEmoji = ([emoji] + recent.filter { $0 != emoji }).prefix(24).joined(separator: " ")
                                    onPick(emoji)
                                } label: {
                                    Text(emoji)
                                        .font(.title2)
                                        .frame(maxWidth: .infinity, minHeight: 44)
                                        .background(selected.contains(emoji) ? Theme.brandSoft : .clear, in: .rect(cornerRadius: 8))
                                        .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .accessibilityAddTraits(selected.contains(emoji) ? .isSelected : [])
                            }
                        }
                    }
                }
                .padding(.horizontal, 12)
            }
            .id(search.isEmpty ? category.rawValue : search)
            .scrollDismissesKeyboard(.interactively)

            if search.isEmpty {
                HStack(spacing: 0) {
                    ForEach(Group.allCases, id: \.self) { group in
                        if group != .recent || !recent.isEmpty {
                            Button { category = group } label: {
                                Image(systemName: group.icon)
                                    .frame(maxWidth: .infinity, minHeight: 44)
                                    .foregroundStyle(category == group ? Theme.brand : Theme.muted)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(group.rawValue)
                            .accessibilityAddTraits(category == group ? .isSelected : [])
                        }
                    }
                }
                .padding(.horizontal, 8)
                .background(Theme.raised)
            }
        }
        .onAppear {
            if !recent.isEmpty { category = .recent }
        }
    }
}
