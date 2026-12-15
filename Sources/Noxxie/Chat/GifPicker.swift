import NoxxieKit
import SwiftUI

struct GifPicker: View {
    let onPick: (GifChoice) -> Void

    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var request = Request(search: "")
    @State private var completed: Request?
    @State private var results: [Gif] = []
    @State private var resultsSearch: String?
    @State private var hasNext = false
    @State private var error: String?
    @State private var selected: Gif?
    @FocusState private var searchFocused: Bool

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
        NavigationStack {
            VStack(spacing: 0) {
                if let selected {
                    preview(selected)
                } else {
                    searchField
                    resultsList
                }
                Text("GIFs por KLIPY")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Theme.muted)
                    .padding(10)
            }
            .background(Theme.background)
            .navigationTitle("Enviar GIF")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Fechar") { dismiss() }
                }
            }
        }
        .onChange(of: search) { _, next in request = Request(search: next) }
        .task(id: requested) { await load(requested) }
    }

    private var searchField: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(Theme.muted)
            TextField("Buscar GIFs", text: $query)
                .focused($searchFocused)
                .submitLabel(.search)
                .onSubmit { searchFocused = false }
            if !query.isEmpty {
                Button { query = "" } label: {
                    Image(systemName: "xmark.circle.fill")
                }
                .accessibilityLabel("Limpar busca")
            }
        }
        .padding(10)
        .background(Theme.raised, in: .rect(cornerRadius: 10))
        .padding()
    }

    private var resultsList: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text(search.isEmpty ? "GIFs em alta" : "Resultados da busca")
                    .font(.headline)
                    .accessibilityAddTraits(.isHeader)

                if resultsSearch == search {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 120), spacing: 8)], spacing: 8) {
                        ForEach(results) { gif in
                            Button {
                                searchFocused = false
                                selected = gif
                            } label: {
                                GifArtwork(path: gif.still ?? gif.thumbnail, fallback: gif.thumbnail)
                                    .aspectRatio(4 / 3, contentMode: .fit)
                                    .clipShape(.rect(cornerRadius: 8))
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(gif.title.isEmpty ? "Selecionar GIF" : gif.title)
                        }
                    }
                }

                if loading {
                    ProgressView("Carregando GIFs…")
                        .frame(maxWidth: .infinity)
                } else if let error {
                    VStack(spacing: 8) {
                        Text(error).multilineTextAlignment(.center)
                        Button("Tentar de novo") { request.retry += 1 }
                    }
                    .frame(maxWidth: .infinity)
                } else if results.isEmpty {
                    Text("Nenhum GIF encontrado.")
                        .foregroundStyle(Theme.muted)
                } else if hasNext && request.page < 5 {
                    Button("Carregar mais") { request.page += 1 }
                        .frame(maxWidth: .infinity)
                }
            }
            .padding(.horizontal)
        }
        .id(search)
        .scrollDismissesKeyboard(.interactively)
    }

    private func preview(_ gif: Gif) -> some View {
        ScrollView {
            VStack(spacing: 16) {
                Text(gif.title.isEmpty ? "Prévia do GIF" : gif.title)
                    .font(.headline)
                GifPlayback(url: gif.url, still: gif.still, title: gif.title,
                            width: gif.width, height: gif.height, maxSize: 320)
                Button("Enviar GIF") {
                    onPick(gif.choice)
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
                Button("Escolher outro GIF") { selected = nil }
            }
            .frame(maxWidth: .infinity)
            .padding()
        }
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
