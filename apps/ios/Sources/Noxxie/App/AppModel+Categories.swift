import NoxxieKit
import SwiftUI

/// Mudanças de ordem a caminho da API, uma de cada vez.
struct ChannelMoves {
    var pending = 0
    /// Muda a cada movimento: uma lista pedida antes dele não vale mais.
    var revision = 0
    var last: Task<Void, Never>?
}

/// Categorias e ordem dos canais. Tudo aparece na hora; se a API recusar, a
/// lista volta ao que o servidor tem.
extension AppModel {
    func channelLayout(serverId: String) -> ChannelLayout {
        ChannelLayout(channels: channels[serverId] ?? [], categories: categories[serverId] ?? [])
    }

    /// Canais e categorias juntos, para um nunca aparecer sem o outro.
    func loadChannelLayout(serverId: String) async {
        guard channelMoves.pending == 0 else { return }
        let revision = channelMoves.revision
        async let found = loadCategories(serverId: serverId)
        let list = await attempt { try await self.api.channels(serverId: serverId) }
        let groups = await found
        // Alguém moveu algo enquanto carregava: a lista é pedida de novo depois do envio.
        guard revision == channelMoves.revision else { return }
        if let groups { categories[serverId] = groups }
        if let list { channels[serverId] = list }
    }

    /// Vazio num servidor antigo, sem categorias; `nil` quando não deu para saber.
    private func loadCategories(serverId: String) async -> [ChannelCategory]? {
        do {
            return try await api.categories(serverId: serverId)
        } catch APIError.server(status: 404, _) {
            return []
        } catch {
            return nil
        }
    }

    func moveChannel(serverId: String, _ move: ChannelMove) {
        let next = channelLayout(serverId: serverId).applying(move)
        channels[serverId] = next.channels
        categories[serverId] = next.categories
        channelMoves.revision += 1
        channelMoves.pending += 1
        let before = channelMoves.last
        channelMoves.last = Task {
            await before?.value
            await attempt { try await self.api.moveChannel(serverId: serverId, move) }
            channelMoves.pending -= 1
            // Confere com o servidor: outra pessoa pode ter mudado algo no meio.
            if channelMoves.pending == 0 { await loadChannelLayout(serverId: serverId) }
        }
    }

    func setCollapsed(_ category: ChannelCategory, _ collapsed: Bool) {
        showCollapsed(serverId: category.serverId, categoryId: category.id, collapsed)
        Task {
            if await attempt({ try await self.api.setCategoryCollapsed(id: category.id, collapsed) }) == nil {
                showCollapsed(serverId: category.serverId, categoryId: category.id, !collapsed)
            }
        }
    }

    func showCollapsed(serverId: String, categoryId: String, _ collapsed: Bool) {
        guard let index = categories[serverId]?.firstIndex(where: { $0.id == categoryId }) else { return }
        categories[serverId]?[index].collapsed = collapsed
    }

    /// Cargos e pessoas do servidor, e se a própria pessoa gerencia os canais.
    func loadChannelManagement(serverId: String) async -> ChannelManagement? {
        async let roles = try? api.roleSummaries(serverId: serverId)
        async let members = try? api.members(serverId: serverId)
        guard let roles = await roles, let members = await members, let own = members.first(where: { $0.id == me?.id }) else { return nil }
        return ChannelManagement(roles: roles.filter { !$0.everyone }, members: members, allowed: RoleSummary.managesChannels(own, roles: roles))
    }
}

struct ChannelManagement {
    /// Sem o @everyone.
    var roles: [RoleSummary]
    var members: [ServerMember]
    var allowed: Bool
}
