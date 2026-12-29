package dev.noxxie.api

import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable

// Espelho de packages/shared/src/index.ts do noxxie, sem os tipos que só o desktop usa.
// Datas são ISO 8601 em UTC. Ids de mensagem são inteiros de 64 bits em texto: compare
// com toLong(), nunca como String. Os outros ids são UUID.

// ---- Conta ----

@Serializable
data class User(
    val id: String,
    val name: String,
    /** Só vem na própria conta (login e /me). */
    val email: String? = null,
    val pronouns: String = "",
    val bio: String = "",
    /** `brand`, `green`, `amber`, `red` ou `graphite`. */
    val banner: String = "brand",
    val avatar: String? = null,
    /** `google`, `discord`, `gif` ou `upload` (foto enviada, em `/api/files/...`). */
    val avatarSource: String? = null,
    /** Quadro parado do GIF, para quem reduz animações. */
    val avatarStill: String? = null,
    val bannerGif: String? = null,
    val bannerStill: String? = null,
    /** Autor conhecido só por mensagens importadas do Discord. */
    val discord: String? = null,
    /** `pt-BR`, `en`, `es`, ou null para seguir o sistema. Só na própria conta. */
    val language: String? = null,
    /** Conta excluída; as mensagens continuam nos servidores. */
    val removed: Boolean = false,
    /** Só na própria conta: falta aceitar os termos da versão [termsVersion]. */
    val termsPending: Boolean = false,
    val termsVersion: String? = null,

    // Plano Pro. Tudo opcional: servidores antigos não mandam.
    /** Selo visível: a pessoa é Pro e escolheu mostrar (omitido nos outros casos). */
    val pro: Boolean? = null,
    /** Lugares do selo (`profile`, `messages`, `members`), só com [pro] ou na própria conta. */
    val proBadgeIn: List<String>? = null,
    /** Só na própria conta: `free` ou `pro` (Pro vencido volta a ser grátis). */
    val plan: String? = null,
    /** Só na própria conta: fim do Pro, ou null sem data para acabar. */
    val proUntil: String? = null,
    /** Só na própria conta: quando o Pro foi concedido. */
    val proSince: String? = null,
    /** Só na própria conta, com Pro ativo: `beta` (grátis durante o beta) ou `admin`. */
    val proSource: String? = null,
    /** Só na própria conta: mostrar o selo Pro. */
    val showProBadge: Boolean? = null,
    /** Só na própria conta: a explicação do modo mesa não aparece mais. */
    val tableTipHidden: Boolean? = null,
    /** Só na própria conta: limites do plano em vigor. */
    val limits: PlanLimits? = null,
    /** Só na própria conta: quanto a foto enviada ocupa na nuvem. */
    val avatarBytes: Long? = null,
)

@Serializable
data class GoogleConfig(val desktopClientId: String? = null, val webClientId: String? = null)

@Serializable
enum class LoginPlatform {
    @SerialName("desktop") DESKTOP,
    @SerialName("web") WEB,
}

@Serializable
data class GoogleLogin(
    val code: String,
    val codeVerifier: String,
    val redirectUri: String,
    val platform: LoginPlatform,
)

@Serializable
data class DiscordLoginStart(val platform: LoginPlatform, val state: String, val port: Int? = null)

@Serializable
data class AuthSession(val user: User, val token: String, val discordConsent: Boolean = false)

@Serializable
enum class PresenceStatus {
    @SerialName("online") ONLINE,
    @SerialName("idle") IDLE,
    @SerialName("dnd") DND,
    @SerialName("offline") OFFLINE,
}

@Serializable
data class Activity(
    /** `playing`, `streaming`, `listening`, `watching` ou `competing`. */
    val kind: String,
    val name: String,
    val details: String? = null,
    val state: String? = null,
    val startedAt: String? = null,
    val image: String? = null,
    val imageText: String? = null,
    val source: String = "discord",
)

// ---- Servidores ----

@Serializable
data class Server(
    val id: String,
    val name: String,
    val ownerId: String,
    val icon: String? = null,
    val description: String = "",
    /** As contagens só vêm na lista de servidores da conta. */
    val memberCount: Int? = null,
    val onlineCount: Int? = null,
)

/** Bits de [Role.permissions]. O dono do servidor pode tudo. */
enum class Permission(val bit: Long) {
    MANAGE_SERVER(1),
    MANAGE_CHANNELS(2),
    MANAGE_ROLES(4),
    CREATE_INVITE(8),
    MANAGE_MESSAGES(16),
    MENTION_EVERYONE(32),
    BAN_MEMBERS(64),
    PIN_MESSAGES(128),
    CALL_MEMBERS(256),
    MUTE_MEMBERS(512),
    MOVE_MEMBERS(1024),
    /** Dar castigo: impedir alguém de falar por um tempo. */
    TIMEOUT_MEMBERS(2048),
}

@Serializable
data class Role(
    val id: String,
    val name: String,
    /** `0xRRGGBB`, ou null para a cor padrão. */
    val color: Int? = null,
    /** Maior fica acima na hierarquia; @everyone é 0. */
    val position: Int,
    val permissions: Long,
    val everyone: Boolean = false,
) {
    fun allows(permission: Permission) = permissions and permission.bit != 0L
}

@Serializable
data class ServerMember(
    val user: User,
    val owner: Boolean = false,
    /** Ids dos cargos, sem @everyone. */
    val roles: List<String> = emptyList(),
    val status: PresenceStatus = PresenceStatus.OFFLINE,
    val joinedAt: String,
)

@Serializable
data class Ban(val user: User, val reason: String = "", val createdAt: String)

@Serializable
data class Invite(
    val code: String,
    val url: String,
    val expiresAt: String? = null,
    val maxUses: Int? = null,
    val uses: Int = 0,
    val server: Server,
)

@Serializable
data class ServerInvite(
    val code: String,
    val url: String,
    val createdAt: String,
    val expiresAt: String? = null,
    val maxUses: Int? = null,
    val uses: Int = 0,
    val author: User? = null,
)

@Serializable
enum class InviteLifetime {
    @SerialName("1h") HOUR,
    @SerialName("1d") DAY,
    @SerialName("7d") WEEK,
    @SerialName("30d") MONTH,
    @SerialName("never") NEVER,
}

/** Sem valores, a API usa 30 dias e sem limite de usos. */
@Serializable
data class InviteOptions(val expiresIn: InviteLifetime? = null, val maxUses: Int? = null)

@Serializable
data class LeaveOptions(val silent: Boolean, val newOwnerId: String? = null)

// ---- Canais ----

@Serializable
enum class ChannelType {
    @SerialName("text") TEXT,
    @SerialName("voice") VOICE,
    @SerialName("dm") DM,
    /** Tipo criado por uma API mais nova que o app. */
    UNKNOWN,
}

@Serializable
data class Channel(
    val id: String,
    /** Null em conversas diretas. */
    val serverId: String? = null,
    val name: String,
    val type: ChannelType = ChannelType.UNKNOWN,
    val source: String = "local",
    /** Ainda importando o histórico do Discord: ninguém envia mensagens. */
    val readOnly: Boolean = false,
    val private: Boolean = false,
    val mute: ChannelMute? = null,
    /** Vem na lista de canais e no `channel.created`. Nos outros eventos falta: continua a mesma. */
    val categoryId: String? = null,
    /** Sala de voz em modo mesa. Falta nos servidores antigos. */
    val tableMode: Boolean? = null,
)

/** `until` null: até a pessoa reativar. */
@Serializable
data class ChannelMute(val until: String? = null)

@Serializable
data class ChannelMuteEntry(val channelId: String, val serverId: String, val until: String? = null)

@Serializable
enum class MuteDuration {
    @SerialName("8h") EIGHT_HOURS,
    @SerialName("1d") DAY,
    @SerialName("7d") WEEK,
    @SerialName("forever") FOREVER,
}

@Serializable
data class ChannelAccess(val private: Boolean, val roles: List<String>, val members: List<String>)

@Serializable
data class NewChannel(
    val name: String,
    val type: ChannelType,
    val private: Boolean = false,
    val roles: List<String> = emptyList(),
    val members: List<String> = emptyList(),
    /** Numa categoria privada, o canal segue o acesso dela. */
    val categoryId: String? = null,
)

// ---- Mensagens ----

@Serializable
data class ChatMessage(
    val id: String,
    val channelId: String,
    /** UUID gerado por quem envia: casa a mensagem otimista com a da API. */
    val clientId: String,
    val author: User,
    val content: String,
    val createdAt: String,
    val discordId: String? = null,
    val attachments: List<Attachment> = emptyList(),
    val editedAt: String? = null,
    /** Pessoas citadas como `<@id>` no texto. */
    val mentions: List<User> = emptyList(),
    val reactions: List<Reaction> = emptyList(),
    val replyTo: ReplyPreview? = null,
    val pinnedAt: String? = null,
    /** `member_left` é um aviso do sistema; null numa mensagem comum. */
    val kind: String? = null,
    /** Prévia do primeiro link do texto. Uma API antiga não manda. */
    val linkPreview: LinkPreview? = null,
    /** A mensagem que esta encaminha. [content] e [attachments] só repetem a cópia para apps antigos. */
    val forwarded: ForwardedMessage? = null,
)

@Serializable
data class Attachment(
    val id: String,
    val filename: String,
    /** `/api/files/...` ou absoluta: resolva com [NoxxieApi.mediaUrl]. */
    val url: String,
    val size: Long = 0,
    val contentType: String? = null,
    val width: Int? = null,
    val height: Int? = null,
    val unavailable: Boolean = false,
    val provider: String? = null,
    val still: String? = null,
    val deleted: Boolean = false,
)

@Serializable
data class ReplyPreview(
    val id: String,
    val deleted: Boolean = false,
    val author: User? = null,
    val content: String = "",
    val mentions: List<User> = emptyList(),
    val attachments: Boolean = false,
)

@Serializable
data class Reaction(val emoji: String, val count: Int, val users: List<String> = emptyList())

@Serializable
data class MessagePage(val messages: List<ChatMessage>, val hasMore: Boolean)

/** Texto de 1 a 4000 caracteres; pode ser vazio com GIF ou arquivos (até 10). */
@Serializable
data class NewMessage(
    val clientId: String,
    val content: String,
    val gif: GifChoice? = null,
    /** Ids devolvidos por [NoxxieApi.uploadFile]. */
    val files: List<String> = emptyList(),
    val replyTo: String? = null,
    /** Só vai no corpo quando é `false`: a pessoa tirou a prévia do link. */
    val linkPreview: Boolean = true,
)

@Serializable
data class ReadState(
    val channelId: String,
    val serverId: String? = null,
    /** "0" quando nada foi lido. */
    val lastReadId: String,
    /** Contado até 100. */
    val unread: Int,
    /** A primeira não lida: diz onde abrir uma conversa que nunca foi lida. */
    val firstUnreadId: String? = null,
)

@Serializable
data class ReadMark(
    val channelId: String, val lastReadId: String,
    /** O que ainda falta ler; servidores antigos não mandam. */
    val unread: Int? = null,
)

@Serializable
data class CloudFile(
    val id: String,
    val name: String,
    val url: String,
    val size: Long,
    val contentType: String,
    val width: Int? = null,
    val height: Int? = null,
    val createdAt: String,
)

@Serializable
data class FileGallery(val files: List<CloudFile>, val used: Long, val quota: Long, val maxFileSize: Long)

@Serializable
data class Gif(
    val id: String,
    val slug: String,
    val title: String,
    val url: String,
    val thumbnail: String,
    val still: String? = null,
    val width: Int,
    val height: Int,
) {
    fun choice() = GifChoice(slug, title, url, still, width, height)
}

@Serializable
data class GifChoice(
    val slug: String,
    val title: String,
    val url: String,
    val still: String? = null,
    val width: Int,
    val height: Int,
)

@Serializable
data class GifPage(val results: List<Gif>, val page: Int, val hasNext: Boolean)

// ---- Pessoas ----

@Serializable
data class DirectConversation(
    val channel: Channel,
    val user: User,
    val lastMessageId: String? = null,
    val lastMessage: MessagePreview? = null,
    val startedAt: String? = null,
)

@Serializable
data class MessagePreview(val id: String, val authorId: String? = null, val content: String, val createdAt: String)

@Serializable
data class Friend(val user: User, val status: PresenceStatus = PresenceStatus.OFFLINE, val since: String)

@Serializable
data class FriendRequest(val user: User, val createdAt: String)

@Serializable
data class Friends(
    val friends: List<Friend>,
    val incoming: List<FriendRequest>,
    val outgoing: List<FriendRequest>,
)

/** `outgoing`: a pessoa da conta pediu. */
@Serializable
enum class Friendship {
    @SerialName("none") NONE,
    @SerialName("outgoing") OUTGOING,
    @SerialName("incoming") INCOMING,
    @SerialName("friends") FRIENDS,
}

@Serializable
data class FriendshipResult(val status: Friendship)

@Serializable
data class MutualServer(
    val id: String,
    val name: String,
    val ownerId: String,
    val icon: String? = null,
    val description: String = "",
    val owner: Boolean = false,
    val roles: List<Role> = emptyList(),
)

@Serializable
data class UserProfile(
    val user: User,
    val memberSince: String,
    val mutualServers: List<MutualServer> = emptyList(),
    val friendship: Friendship = Friendship.NONE,
    val status: PresenceStatus? = null,
)

// ---- Busca ----

@Serializable
data class ChannelHit(
    val id: String,
    val serverId: String,
    val serverName: String,
    val name: String,
    val type: ChannelType = ChannelType.UNKNOWN,
)

@Serializable
data class MessageHit(
    val id: String,
    val channelId: String,
    val channelName: String,
    val serverId: String,
    val serverName: String,
    val author: User,
    val content: String,
    val createdAt: String,
    val mentions: List<User> = emptyList(),
)

@Serializable
data class SearchResults(
    val channels: List<ChannelHit>,
    val people: List<User>,
    val messages: List<MessageHit>,
    val nextCursor: String? = null,
    /** Vazio em servidores antigos, que não buscam em conversas diretas. */
    val directMessages: List<DirectMessageHit> = emptyList(),
    val nextDirectCursor: String? = null,
)

/** Mensagem achada numa conversa direta; [user] é a outra pessoa, tenha ela escrito ou não. */
@Serializable
data class DirectMessageHit(
    val id: String,
    val channelId: String,
    val user: User,
    val author: User,
    val content: String,
    val createdAt: String,
    val mentions: List<User> = emptyList(),
)

// ---- Voz ----

@Serializable
data class VoiceConfig(val iceServers: List<IceServer>)

@Serializable
data class IceServer(
    /** A API manda um texto ou uma lista. */
    @Serializable(with = StringOrList::class) val urls: List<String>,
    val username: String? = null,
    val credential: String? = null,
)

@Serializable
data class VoiceParticipant(
    val peerId: String,
    val user: User,
    val muted: Boolean,
    /** Silenciado pela moderação: o app também descarta a voz da pessoa. */
    val serverMuted: Boolean = false,
    val deafened: Boolean,
    val screen: Boolean = false,
    val camera: Boolean = false,
    val screenAudio: Boolean = false,
    val draw: DrawPolicy? = null,
    /** O app da pessoa conhece o modo mesa. `false` nas versões antigas. */
    val tables: Boolean? = null,
    /** Onde a pessoa está sentada, com a sala em modo mesa. */
    val seat: TableSeat? = null,
)

@Serializable
enum class DrawMode {
    @SerialName("everyone") EVERYONE,
    @SerialName("chosen") CHOSEN,
    @SerialName("onlyMe") ONLY_ME,
}

@Serializable
data class DrawPolicy(val mode: DrawMode = DrawMode.ONLY_ME, val allowed: List<String> = emptyList())

@Serializable
data class SessionDescription(val type: String, val sdp: String = "")

@Serializable
data class IceCandidate(
    val candidate: String,
    val sdpMid: String? = null,
    val sdpMLineIndex: Int? = null,
    val usernameFragment: String? = null,
)

/** Sinalização WebRTC entre dois participantes; a API só repassa. */
@Serializable
data class SignalPayload(
    val description: SessionDescription? = null,
    val candidate: IceCandidate? = null,
    /** Id do stream de vídeo → `screen` ou `camera`. */
    val streams: Map<String, String>? = null,
    val screenPaused: Boolean? = null,
    val screenAudioPaused: Boolean? = null,
)

// ---- Discord ----

@Serializable
data class DiscordAccount(
    val id: String,
    val username: String,
    val displayName: String? = null,
    val avatar: String? = null,
    val shareActivity: Boolean = false,
    val useAvatar: Boolean = false,
    val consentPending: Boolean = false,
    val canListGuilds: Boolean = false,
    val presenceSeen: Boolean = false,
)

@Serializable
data class DiscordStatus(
    val enabled: Boolean,
    val presence: Boolean = false,
    val account: DiscordAccount? = null,
    val clientId: String? = null,
)

@Serializable
data class DiscordGuildOption(
    val id: String,
    val name: String,
    val icon: String? = null,
    val botInstalled: Boolean = false,
    val importedServerId: String? = null,
)

@Serializable
data class DiscordGuildImport(
    val server: Invite,
    val installUrl: String? = null,
    val channels: Int = 0,
    val warning: String? = null,
)

@Serializable
data class DiscordImport(
    val channelId: String,
    val serverId: String,
    val guildId: String,
    val discordChannelId: String,
    val discordChannelName: String,
    /** `history` ou `done`. */
    val phase: String,
    /** `queued`, `running`, `idle` ou `error`. */
    val status: String,
    val imported: Long = 0,
    val error: String? = null,
    val syncedAt: String? = null,
)

@Serializable
data class DiscordChannel(
    val id: String,
    val name: String,
    val category: String? = null,
    val readable: Boolean = false,
    val import: DiscordImport? = null,
    val target: String? = null,
)

@Serializable
data class DiscordGuild(
    val id: String,
    val name: String,
    val icon: String? = null,
    val available: Boolean = false,
    val error: String? = null,
    val channels: List<DiscordChannel> = emptyList(),
)

@Serializable
data class DiscordServer(
    val messageContent: Boolean? = null,
    val guilds: List<DiscordGuild> = emptyList(),
    val imports: List<DiscordImport> = emptyList(),
)

/** O projeto do Firebase em que o app se inscreve para receber notificações. */
@Serializable
data class PushClient(val projectId: String, val appId: String, val apiKey: String, val senderId: String)

@Serializable
data class PushConfig(val fcm: PushClient? = null)
