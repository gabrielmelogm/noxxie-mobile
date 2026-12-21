import NoxxieKit
import SwiftUI

struct GifPicker: View {
    let onPick: (GifChoice) -> Void
    var pickAccessibilityTitle = "Enviar GIF"

    @Environment(AppModel.self) private var app
    @Environment(\.locale) private var locale
    @State private var query = ""
    @State private var request = Request(search: "")
    @State private var completed: Request?
    @State private var results: [Gif] = []
    @State private var resultsSearch: String?
    @State private var hasNext = false
    @State private var error: String?

    private static let topics = ["Olá", "Risada", "Amor", "Aplausos", "Valeu"]

    private struct Request: Equatable {
        let search: String
        var page = 1
        var retry = 0
    }

    private var search: String {
        let normalized = query.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return String(normalized.unicodeScalars.prefix(100)).trimmingCharacters(in: .whitespaces)
    }

    private var loading: Bool { completed != request || request.search != search }

    var body: some View {
        let requested = request
        VStack(spacing: 6) {
            PickerSearchField(prompt: settingsString("Buscar no Klipy", locale: locale), query: $query)
            resultsList
            Text("GIFs por KLIPY")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(Theme.muted)
                .padding(.bottom, 6)
        }
        .onChange(of: search) { _, next in request = Request(search: next) }
        .task(id: requested) { await load(requested) }
    }

    private var resultsList: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                if search.isEmpty {
                    ScrollView(.horizontal) {
                        HStack(spacing: 6) {
                            ForEach(Self.topics, id: \.self) { topic in
                                Button(topic) { query = topic }
                                    .buttonStyle(.bordered)
                            }
                        }
                    }
                    .scrollIndicators(.hidden)
                }
                SettingsText(search.isEmpty ? "GIFs em alta" : "Resultados da busca")
                    .font(.headline)
                    .accessibilityAddTraits(.isHeader)

                if resultsSearch == search {
                    LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible())], spacing: 8) {
                        ForEach(results) { gif in
                            Button { onPick(gif.choice) } label: {
                                GifArtwork(path: gif.still ?? gif.thumbnail, fallback: gif.thumbnail)
                                    .aspectRatio(16 / 10, contentMode: .fit)
                                    .clipShape(.rect(cornerRadius: 8))
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(gif.title.isEmpty ? pickAccessibilityTitle : "\(pickAccessibilityTitle): \(gif.title)")
                        }
                    }
                }

                if loading {
                    ProgressView { SettingsText("Carregando GIFs…") }
                        .frame(maxWidth: .infinity)
                } else if let error {
                    VStack(spacing: 8) {
                        Text(error).multilineTextAlignment(.center)
                    Button { request.retry += 1 } label: { SettingsText("Tentar de novo") }
                    }
                    .frame(maxWidth: .infinity)
                } else if results.isEmpty {
                    SettingsText("Nenhum GIF encontrado.")
                        .foregroundStyle(Theme.muted)
                } else if hasNext && request.page < 5 {
                    Button { request.page += 1 } label: { SettingsText("Carregar mais") }
                        .frame(maxWidth: .infinity)
                }
            }
            .padding(.horizontal, 12)
        }
        .id(search)
        .scrollDismissesKeyboard(.interactively)
    }

    private func load(_ requested: Request) async {
        do {
            if !requested.search.isEmpty && requested.page == 1 && requested.retry == 0 {
                try await Task.sleep(for: .milliseconds(350))
            }
            let page = try await app.api.gifs(search: requested.search, page: requested.page)
            guard !Task.isCancelled, requested == request, requested.search == search else { return }
            if requested.page == 1 {
                results = []
                resultsSearch = requested.search
            }
            var known = Set(results.map(\.id))
            results.append(contentsOf: page.results.filter { known.insert($0.id).inserted })
            hasNext = page.hasNext
            error = nil
            completed = requested
        } catch {
            guard !Task.isCancelled, requested == request, requested.search == search else { return }
            if case APIError.unauthorized = error {
                await app.endSession()
            } else {
                self.error = error.localizedDescription
                completed = requested
            }
        }
    }
}
