import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

public enum APIError: Error, LocalizedError, Equatable, Sendable {
    /// 401: a sessão acabou ou foi encerrada.
    case unauthorized
    /// Resposta `{"error": "..."}` da API, já em português.
    case server(status: Int, message: String)
    /// O filtro do servidor ou um castigo.
    case moderation(ModerationRefusal)
    case invalidResponse
    case network(String)

    public var errorDescription: String? {
        switch self {
        case .unauthorized: "Sua sessão expirou. Entre de novo."
        case .server(_, let message): message
        case .moderation(let refusal): refusal.message
        case .invalidResponse: "Resposta inválida do servidor."
        case .network: "Não foi possível falar com o servidor. Verifique sua conexão."
        }
    }
}

public enum NoxxieJSON {
    public static func decoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let container = try decoder.singleValueContainer()
            let text = try container.decode(String.self)
            guard let date = parseDate(text) else {
                throw DecodingError.dataCorruptedError(in: container, debugDescription: "Data inválida: \(text)")
            }
            return date
        }
        return decoder
    }

    public static func encoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }

    /// RFC 3339 do chrono, com ou sem fração de segundo (até nanossegundos).
    public static func parseDate(_ text: String) -> Date? {
        if let date = try? Date(text, strategy: Date.ISO8601FormatStyle(includingFractionalSeconds: true)) {
            return date
        }
        if let date = try? Date(text, strategy: Date.ISO8601FormatStyle()) {
            return date
        }
        // Fração com mais casas do que o parser aceita: corta em milissegundos.
        guard let dot = text.firstIndex(of: "."),
              let zone = text[dot...].firstIndex(where: { $0 == "Z" || $0 == "+" || $0 == "-" })
        else { return nil }
        let fraction = text[text.index(after: dot)..<zone].prefix(3)
        let trimmed = text[..<dot] + "." + fraction + text[zone...]
        return try? Date(String(trimmed), strategy: Date.ISO8601FormatStyle(includingFractionalSeconds: true))
    }
}

/// Cliente da API REST do noxxie (`https://api.noxxie.io/api`).
public actor APIClient {
    public static let production = URL(string: "https://api.noxxie.io/api")!

    public let baseURL: URL
    private var token: String?
    private let session: URLSession
    /// 15 MB numa rede de celular passam fácil dos 20 s das outras rotas.
    private let uploads: URLSession
    private let decoder = NoxxieJSON.decoder()
    private let encoder = NoxxieJSON.encoder()
    private let gifCacheClock = ContinuousClock()
    private var trendingGifs: (page: GifPage, expires: ContinuousClock.Instant)?

    public init(baseURL: URL = APIClient.production, token: String? = nil) {
        self.init(baseURL: baseURL, token: token, configuration: .default)
    }

    /// Os testes passam uma configuração com `protocolClasses` falsos.
    init(baseURL: URL, token: String?, configuration: URLSessionConfiguration) {
        self.baseURL = baseURL
        self.token = token
        configuration.timeoutIntervalForRequest = 20
        self.session = URLSession(configuration: configuration)
        let uploadConfiguration = configuration.copy() as! URLSessionConfiguration
        uploadConfiguration.timeoutIntervalForRequest = 120
        uploadConfiguration.timeoutIntervalForResource = 15 * 60
        self.uploads = URLSession(configuration: uploadConfiguration)
    }

    public func setToken(_ token: String?) {
        if self.token != token { trendingGifs = nil }
        self.token = token
    }

    /// URL do WebSocket: `wss://…/api/realtime`.
    public nonisolated var realtimeURL: URL {
        var components = URLComponents(url: baseURL.appendingPathComponent("realtime"), resolvingAgainstBaseURL: false)!
        components.scheme = components.scheme == "https" ? "wss" : "ws"
        return components.url!
    }

    /// A API devolve arquivos como `/api/files/…`; resolve contra a base.
    public nonisolated func mediaURL(_ path: String?) -> URL? {
        guard let path, !path.isEmpty else { return nil }
        if path.hasPrefix("https://") || path.hasPrefix("http://") { return URL(string: path) }
        let relative = path.hasPrefix("/api/") ? String(path.dropFirst(4)) : path
        return URL(string: baseURL.absoluteString + relative)
    }

    // MARK: - Rotas

    public func googleConfig() async throws -> GoogleConfig {
        try await send("GET", "/auth/google/config", authenticated: false)
    }

    public func googleLogin(code: String, codeVerifier: String, redirectURI: String) async throws -> AuthSession {
        struct Body: Encodable { let code, codeVerifier, redirectUri, platform: String }
        // A API só aceita redirect de loopback na plataforma `desktop`, que é
        // o que o app usa (veja LoopbackServer).
        return try await send("POST", "/auth/google", body: Body(code: code, codeVerifier: codeVerifier, redirectUri: redirectURI, platform: "desktop"), authenticated: false)
    }

    /// Servidores sem o login com a Apple não têm a rota (404).
    public func appleAuthEnabled() async throws -> Bool {
        struct Config: Decodable { let enabled: Bool }
        let config: Config = try await send("GET", "/auth/apple/config", authenticated: false)
        return config.enabled
    }

    public func appleLogin(_ login: AppleLogin) async throws -> AuthSession {
        try await send("POST", "/auth/apple", body: login, authenticated: false)
    }

    public func discordAuthEnabled() async throws -> Bool {
        struct Config: Decodable { let enabled: Bool }
        let config: Config = try await send("GET", "/auth/discord/config", authenticated: false)
        return config.enabled
    }

    public func discordAuthStart(port: UInt16, state: String) async throws -> URL {
        struct Body: Encodable { let platform: String; let port: UInt16; let state: String }
        struct Response: Decodable { let url: String }
        let response: Response = try await send("POST", "/auth/discord/start", body: Body(platform: "desktop", port: port, state: state), authenticated: false)
        guard let url = URL(string: response.url) else { throw APIError.invalidResponse }
        return url
    }

    public func discordLogin(ticket: String) async throws -> AuthSession {
        struct Body: Encodable { let ticket: String }
        return try await send("POST", "/auth/discord", body: Body(ticket: ticket), authenticated: false)
    }

    public func logout() async throws {
        try await sendEmpty("POST", "/auth/logout")
    }

    public func me() async throws -> User { try await send("GET", "/me") }

    public func updateProfile(_ changes: ProfileChanges) async throws -> User {
        try await send("PATCH", "/me", body: changes)
    }

    /// Envia a foto de perfil já recortada em quadrado (JPEG, PNG ou WebP, até 2 MB).
    public func uploadAvatar(_ image: Data, contentType: String = "image/jpeg") async throws -> User {
        try await avatarRoute {
            let data = try await perform("PUT", "/me/avatar", query: [], content: image, contentType: contentType, authenticated: true)
            guard let user = try? decoder.decode(User.self, from: data) else { throw APIError.invalidResponse }
            return user
        }
    }

    /// Tira a foto de qualquer origem: fica o avatar com a inicial.
    public func removeAvatar() async throws -> User {
        try await avatarRoute { try await send("DELETE", "/me/avatar") }
    }

    /// Servidores antigos não têm a rota da foto (404 ou 405).
    private func avatarRoute(_ request: () async throws -> User) async throws -> User {
        do {
            return try await request()
        } catch APIError.server(let status, _) where status == 404 || status == 405 {
            throw APIError.server(status: status, message: "Este servidor do Noxxie ainda não aceita foto de perfil.")
        }
    }

    public func discordStatus() async throws -> DiscordStatus { try await send("GET", "/discord") }

    /// Usa (ou deixa de usar) a foto do Discord. A API responde sem corpo: recarregue `/me`.
    public func setDiscordAvatar(_ use: Bool) async throws {
        struct Body: Encodable { let useAvatar: Bool }
        try await sendEmpty("PATCH", "/discord/account", body: Body(useAvatar: use))
    }

    /// Limites dos planos e preço do Pro (configuração remota).
    public func config() async throws -> AppConfig { try await send("GET", "/config") }

    /// Aceita os termos e devolve a própria conta. Com outra versão em vigor, a API responde 409.
    public func acceptTerms(version: String) async throws -> User {
        struct Body: Encodable { let version: String }
        return try await send("POST", "/me/terms", body: Body(version: version))
    }

    public func deleteAccount() async throws {
        try await sendEmpty("DELETE", "/me")
    }

    /// Liga as notificações push neste iPhone (o token fica com a sessão).
    public func registerPushDevice(token: String, environment: PushEnvironment) async throws {
        struct Body: Encodable { let token: String; let environment: PushEnvironment }
        try await sendEmpty("PUT", "/push/devices", body: Body(token: token, environment: environment))
    }

    /// Desliga as notificações push neste iPhone.
    public func unregisterPushDevice(token: String) async throws {
        try await sendEmpty("DELETE", "/push/devices/\(token)")
    }

    public func servers() async throws -> [Server] { try await send("GET", "/servers") }

    public func channels(serverId: String) async throws -> [Channel] {
        try await send("GET", "/servers/\(serverId)/channels")
    }

    public func messages(channelId: String, before: String? = nil, after: String? = nil, limit: Int = 50) async throws -> MessagePage {
        var query = [URLQueryItem(name: "limit", value: String(limit))]
        if let before { query.append(URLQueryItem(name: "before", value: before)) }
        if let after { query.append(URLQueryItem(name: "after", value: after)) }
        return try await send("GET", "/channels/\(channelId)/messages", query: query)
    }

    public func gifs(search: String = "", page: Int = 1) async throws -> GifPage {
        let trending = search.isEmpty && page == 1
        if trending, let trendingGifs, gifCacheClock.now < trendingGifs.expires {
            return trendingGifs.page
        }
        var query = [URLQueryItem(name: "page", value: String(page))]
        if !search.isEmpty { query.append(URLQueryItem(name: "q", value: search)) }
        let requestToken = token
        let result: GifPage = try await send("GET", "/gifs", query: query)
        try Task.checkCancellation()
        if trending && token == requestToken {
            trendingGifs = (result, gifCacheClock.now.advanced(by: .seconds(300)))
        }
        return result
    }

    /// Manda um arquivo para a nuvem da pessoa, com os bytes crus no corpo.
    /// `progress` vai de 0 a 1 e chega fora do ator.
    public func uploadFile(name: String, data: Data, progress: @escaping @Sendable (Double) -> Void = { _ in }) async throws -> CloudFile {
        var request = try request("POST", "/files", query: [URLQueryItem(name: "name", value: name)], authenticated: true)
        request.timeoutInterval = 120
        request.setValue("application/octet-stream", forHTTPHeaderField: "Content-Type")
        request.setValue(String(data.count), forHTTPHeaderField: "Content-Length")
        let body: Data
        let response: URLResponse
        do {
            (body, response) = try await uploads.upload(for: request, from: data, delegate: UploadProgress(report: progress))
        } catch {
            // Descartar a mensagem cancela o envio: não é erro de rede.
            try Task.checkCancellation()
            throw APIError.network(error.localizedDescription)
        }
        let content = try checked(body, response)
        guard let file = try? decoder.decode(CloudFile.self, from: content) else { throw APIError.invalidResponse }
        return file
    }

    /// Espaço usado e total da pessoa na nuvem.
    public func cloudStorage() async throws -> CloudStorage { try await send("GET", "/files") }

    /// Prévia de um link do rascunho. Servidores antigos não têm a rota (404).
    public func linkPreview(url: String) async throws -> LinkPreview {
        try await send("GET", "/link-preview", query: [URLQueryItem(name: "url", value: url)])
    }

    public func sendMessage(channelId: String, _ body: SendMessageBody) async throws -> Message {
        try await send("POST", "/channels/\(channelId)/messages", body: body)
    }

    /// Copia uma mensagem para outros canais e conversas; cada destino responde por si.
    public func forwardMessage(channelId: String, messageId: String, to destinations: [ForwardTarget], comment: String) async throws -> [ForwardResult] {
        struct Body: Encodable { let destinations: [ForwardTarget]; let comment: String }
        struct Response: Decodable { let results: [ForwardResult] }
        let response: Response = try await send("POST", "/channels/\(channelId)/messages/\(messageId)/forward",
                                                body: Body(destinations: destinations, comment: comment))
        return response.results
    }

    public func editMessage(channelId: String, messageId: String, content: String) async throws -> Message {
        struct Body: Encodable { let content: String }
        return try await send("PATCH", "/channels/\(channelId)/messages/\(messageId)", body: Body(content: content))
    }

    public func deleteMessage(channelId: String, messageId: String) async throws {
        try await sendEmpty("DELETE", "/channels/\(channelId)/messages/\(messageId)")
    }

    public func reportMessage(channelId: String, messageId: String, reason: ReportReason, details: String) async throws {
        try await sendEmpty("POST", "/channels/\(channelId)/messages/\(messageId)/report", body: ReportBody(reason: reason, details: details))
    }

    public func reportUser(userId: String, reason: ReportReason, details: String) async throws {
        try await sendEmpty("POST", "/users/\(userId)/report", body: ReportBody(reason: reason, details: details))
    }

    public func toggleReaction(channelId: String, messageId: String, emoji: String, add: Bool) async throws -> [Reaction] {
        let encoded = emoji.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? emoji
        return try await send(add ? "PUT" : "DELETE", "/channels/\(channelId)/messages/\(messageId)/reactions/\(encoded)")
    }

    /// Devolve quantas ainda faltam ler (`nil` em servidores antigos).
    public func markRead(channelId: String, messageId: String) async throws -> Int? {
        struct Body: Encodable { let messageId: String }
        struct Response: Decodable { let channelId: String; let unread: Int? }
        let response: Response = try await send("POST", "/channels/\(channelId)/read", body: Body(messageId: messageId))
        return response.unread
    }

    public func readStates() async throws -> [ReadState] { try await send("GET", "/reads") }

    public func conversations() async throws -> [Conversation] { try await send("GET", "/dms") }

    public func openConversation(userId: String) async throws -> Conversation {
        struct Body: Encodable { let userId: String }
        return try await send("POST", "/dms", body: Body(userId: userId))
    }

    public func friends() async throws -> FriendList { try await send("GET", "/friends") }

    /// Manda um pedido de amizade, ou aceita o da pessoa se ela já tinha pedido.
    public func requestFriend(userId: String) async throws -> FriendRelation {
        struct Body: Encodable { let userId: String }
        struct Response: Decodable { let status: FriendRelation }
        let response: Response = try await send("POST", "/friends/requests", body: Body(userId: userId))
        return response.status
    }

    public func blocked() async throws -> [BlockedPerson] { try await send("GET", "/blocks") }

    /// Bloquear também desfaz a amizade e os pedidos; a outra pessoa não é avisada.
    public func setBlocked(userId: String, _ blocked: Bool) async throws {
        try await sendEmpty(blocked ? "PUT" : "DELETE", "/blocks/\(userId)")
    }

    /// Pessoas com algum servidor em comum cujo nome bate com a busca.
    public func searchPeople(_ query: String) async throws -> [User] {
        struct Results: Decodable { let people: [User] }
        let results: Results = try await send("GET", "/search", query: [URLQueryItem(name: "q", value: query)])
        return results.people
    }

    /// Mensagens dos servidores e das conversas diretas. Para a próxima página de
    /// um grupo, só o cursor dele: a resposta traz só aquele grupo.
    public func search(_ query: String, before: String? = nil, beforeDirect: String? = nil) async throws -> SearchResults {
        var items = [URLQueryItem(name: "q", value: query)]
        if let before { items.append(URLQueryItem(name: "before", value: before)) }
        if let beforeDirect { items.append(URLQueryItem(name: "beforeDirect", value: beforeDirect)) }
        return try await send("GET", "/search", query: items)
    }

    // MARK: - Servidores e convites

    /// Cria um servidor; a resposta é o convite dele, com o servidor dentro.
    public func createServer(name: String) async throws -> Invite {
        struct Body: Encodable { let name: String }
        return try await send("POST", "/servers", body: Body(name: name))
    }

    /// Um link para compartilhar: o seu que ainda vale, ou um novo.
    public func shareInvite(serverId: String) async throws -> Invite {
        try await send("GET", "/servers/\(serverId)/invite")
    }

    /// Um convite novo com a validade e o limite de usos escolhidos.
    public func createInvite(serverId: String, expiresIn: InviteLifetime, maxUses: Int?) async throws -> Invite {
        struct Body: Encodable {
            let expiresIn: InviteLifetime
            let maxUses: Int?
            func encode(to encoder: Encoder) throws {
                var c = encoder.container(keyedBy: CodingKeys.self)
                try c.encode(expiresIn, forKey: .expiresIn)
                try c.encode(maxUses, forKey: .maxUses)
            }
            enum CodingKeys: String, CodingKey { case expiresIn, maxUses }
        }
        return try await send("POST", "/servers/\(serverId)/invites", body: Body(expiresIn: expiresIn, maxUses: maxUses))
    }

    public func previewInvite(code: String) async throws -> Invite {
        try await send("GET", "/invites/\(code)")
    }

    public func joinInvite(code: String) async throws -> Server {
        try await send("POST", "/invites/\(code)/join")
    }

    public func members(serverId: String) async throws -> [ServerMember] {
        try await send("GET", "/servers/\(serverId)/members")
    }

    // MARK: - Moderação do servidor

    public func roles(serverId: String) async throws -> [Role] { try await send("GET", "/servers/\(serverId)/roles") }

    /// Muda só as permissões do cargo.
    public func updateRole(serverId: String, roleId: String, permissions: ServerPermissions) async throws -> Role {
        struct Body: Encodable { let permissions: ServerPermissions }
        return try await send("PATCH", "/servers/\(serverId)/roles/\(roleId)", body: Body(permissions: permissions))
    }

    /// As listas do servidor (quem gerencia o servidor).
    public func serverFilter(serverId: String) async throws -> ServerFilter { try await send("GET", "/servers/\(serverId)/filter") }

    public func saveServerFilter(serverId: String, _ filter: ServerFilter) async throws -> ServerFilter {
        try await send("PUT", "/servers/\(serverId)/filter", body: filter)
    }

    /// O que estas listas, salvas ou não, recusariam numa mensagem.
    public func testServerFilter(serverId: String, content: String, words: [String], links: [String]) async throws -> [FilterMatch] {
        struct Body: Encodable { let content: String; let words, links: [String] }
        struct Response: Decodable { let matches: [FilterMatch] }
        let response: Response = try await send("POST", "/servers/\(serverId)/filter/test", body: Body(content: content, words: words, links: links))
        return response.matches
    }

    /// Os castigos da própria pessoa, em todos os servidores.
    public func ownTimeouts() async throws -> [OwnTimeout] { try await send("GET", "/me/timeouts") }

    /// Os castigos do servidor (quem pode dar castigo).
    public func timeouts(serverId: String) async throws -> ServerTimeouts { try await send("GET", "/servers/\(serverId)/timeouts") }

    public func giveTimeout(serverId: String, userId: String, duration: TimeoutDuration, reason: String) async throws -> OwnTimeout {
        struct Body: Encodable { let durationSeconds: Int; let reason: String }
        return try await send("PUT", "/servers/\(serverId)/timeouts/\(userId)", body: Body(durationSeconds: duration.rawValue, reason: reason))
    }

    /// Encerra antes do prazo.
    public func endTimeout(serverId: String, userId: String) async throws {
        try await sendEmpty("DELETE", "/servers/\(serverId)/timeouts/\(userId)")
    }

    public func acceptFriend(userId: String) async throws {
        struct Response: Decodable { let status: String }
        let _: Response = try await send("POST", "/friends/requests/\(userId)/accept")
    }

    public func removeFriend(userId: String) async throws {
        try await sendEmpty("DELETE", "/friends/\(userId)")
    }

    /// Servidores STUN/TURN para as chamadas.
    public func voiceConfig() async throws -> [IceServer] {
        let config: IceConfig = try await send("GET", "/voice/config")
        return config.iceServers
    }

    // MARK: - Categorias de canais

    /// Na ordem de mostrar, só as que a pessoa vê.
    public func categories(serverId: String) async throws -> [ChannelCategory] {
        try await send("GET", "/servers/\(serverId)/categories")
    }

    public func roleSummaries(serverId: String) async throws -> [RoleSummary] {
        try await send("GET", "/servers/\(serverId)/roles")
    }

    public func createCategory(serverId: String, name: String, access: CategoryAccess) async throws -> ChannelCategory {
        struct Body: Encodable { let name: String; let `private`: Bool; let roles: [String]; let members: [String] }
        return try await send("POST", "/servers/\(serverId)/categories",
                              body: Body(name: name, private: access.isPrivate, roles: access.roles, members: access.members))
    }

    /// Só o que vier muda; o acesso novo vale também para os canais dela.
    public func updateCategory(id: String, name: String?, access: CategoryAccess?) async throws -> ChannelCategory {
        struct Body: Encodable { let name: String?; let access: CategoryAccess? }
        return try await send("PATCH", "/categories/\(id)", body: Body(name: name, access: access))
    }

    public func categoryAccess(id: String) async throws -> CategoryAccess {
        try await send("GET", "/categories/\(id)/access")
    }

    /// Exclui a categoria e, com `channels`, os canais dela.
    public func deleteCategory(id: String, channels: Bool) async throws {
        _ = try await perform("DELETE", "/categories/\(id)", query: [URLQueryItem(name: "channels", value: channels ? "delete" : "keep")],
                              body: Optional<Empty>.none, authenticated: true)
    }

    /// Recolhe ou abre só para a pessoa, em todos os aparelhos dela.
    public func setCategoryCollapsed(id: String, _ collapsed: Bool) async throws {
        try await sendEmpty(collapsed ? "PUT" : "DELETE", "/categories/\(id)/collapse")
    }

    /// Liga ou desliga o modo mesa para a sala inteira (precisa de Gerenciar canais).
    public func setTableMode(channelId: String, _ on: Bool) async throws -> Channel {
        try await send(on ? "PUT" : "DELETE", "/channels/\(channelId)/table-mode")
    }

    public func moveChannel(serverId: String, _ move: ChannelMove) async throws {
        try await sendEmpty("POST", "/servers/\(serverId)/channels/move", body: move)
    }

    // MARK: - Transporte

    private struct Empty: Encodable {}

    private func send<Response: Decodable>(_ method: String, _ path: String, query: [URLQueryItem] = [], authenticated: Bool = true) async throws -> Response {
        try await send(method, path, query: query, body: Optional<Empty>.none, authenticated: authenticated)
    }

    private func send<Body: Encodable, Response: Decodable>(_ method: String, _ path: String, query: [URLQueryItem] = [], body: Body?, authenticated: Bool = true) async throws -> Response {
        let data = try await perform(method, path, query: query, body: body, authenticated: authenticated)
        do {
            return try decoder.decode(Response.self, from: data)
        } catch {
            throw APIError.invalidResponse
        }
    }

    private func sendEmpty(_ method: String, _ path: String) async throws {
        _ = try await perform(method, path, query: [], body: Optional<Empty>.none, authenticated: true)
    }

    private func sendEmpty<Body: Encodable>(_ method: String, _ path: String, body: Body) async throws {
        _ = try await perform(method, path, query: [], body: body, authenticated: true)
    }

    private func perform<Body: Encodable>(_ method: String, _ path: String, query: [URLQueryItem], body: Body?, authenticated: Bool) async throws -> Data {
        try await perform(method, path, query: query, content: try body.map { try encoder.encode($0) },
                          contentType: "application/json", authenticated: authenticated)
    }

    private func perform(_ method: String, _ path: String, query: [URLQueryItem], content: Data?, contentType: String, authenticated: Bool) async throws -> Data {
        var request = try request(method, path, query: query, authenticated: authenticated)
        if let content {
            request.httpBody = content
            request.setValue(contentType, forHTTPHeaderField: "Content-Type")
        }
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch {
            throw APIError.network(error.localizedDescription)
        }
        return try checked(data, response)
    }

    private func request(_ method: String, _ path: String, query: [URLQueryItem], authenticated: Bool) throws -> URLRequest {
        var components = URLComponents(string: baseURL.absoluteString + path)!
        if !query.isEmpty {
            components.queryItems = query
            // A API lê a query como formulário: "+" precisa chegar como %2B.
            components.percentEncodedQuery = components.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        }
        var request = URLRequest(url: components.url!)
        request.httpMethod = method
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if authenticated {
            guard let token else { throw APIError.unauthorized }
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        return request
    }

    /// O corpo de uma resposta 2xx, ou o erro da API.
    private func checked(_ data: Data, _ response: URLResponse) throws -> Data {
        guard let http = response as? HTTPURLResponse else { throw APIError.invalidResponse }
        switch http.statusCode {
        case 200..<300:
            return data
        case 401:
            throw APIError.unauthorized
        default:
            if let refusal = ModerationRefusal(data, decoder: decoder) { throw APIError.moderation(refusal) }
            let message = (try? decoder.decode(APIErrorBody.self, from: data))?.error
            throw APIError.server(status: http.statusCode, message: message ?? "Algo deu errado (\(http.statusCode)).")
        }
    }
}

/// Repassa o quanto do corpo já foi enviado.
private final class UploadProgress: NSObject, URLSessionTaskDelegate, Sendable {
    private let report: @Sendable (Double) -> Void

    init(report: @escaping @Sendable (Double) -> Void) { self.report = report }

    func urlSession(_ session: URLSession, task: URLSessionTask, didSendBodyData bytesSent: Int64,
                    totalBytesSent: Int64, totalBytesExpectedToSend: Int64) {
        guard totalBytesExpectedToSend > 0 else { return }
        report(Double(totalBytesSent) / Double(totalBytesExpectedToSend))
    }
}
