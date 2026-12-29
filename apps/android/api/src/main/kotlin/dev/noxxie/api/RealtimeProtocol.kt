package dev.noxxie.api

import kotlinx.serialization.EncodeDefault
import kotlinx.serialization.ExperimentalSerializationApi
import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive

/** O que a API envia pelo WebSocket. Tipos que o app não conhece chegam como [Unknown]. */
@Serializable
sealed interface RealtimeEvent {
    /** [resume] prova que [peerId] é desta sessão; volta na reconexão. */
    @Serializable @SerialName("ready")
    data class Ready(val peerId: String, val resume: String? = null) : RealtimeEvent
    @Serializable @SerialName("pong") data object Pong : RealtimeEvent
    @Serializable @SerialName("session.expired") data object SessionExpired : RealtimeEvent
    @Serializable @SerialName("error")
    data class Error(val operation: String, val message: String) : RealtimeEvent

    // Servidor e canais
    @Serializable @SerialName("server.snapshot")
    data class ServerSnapshot(
        val serverId: String? = null,
        val channels: Map<String, List<VoiceParticipant>> = emptyMap(),
    ) : RealtimeEvent
    @Serializable @SerialName("server.updated") data class ServerUpdated(val server: Server) : RealtimeEvent
    @Serializable @SerialName("server.deleted")
    data class ServerDeleted(val serverId: String, val serverName: String) : RealtimeEvent
    @Serializable @SerialName("server.banned")
    data class ServerBanned(val serverId: String, val serverName: String) : RealtimeEvent
    @Serializable @SerialName("server.left")
    data class ServerLeft(val serverId: String, val serverName: String) : RealtimeEvent
    @Serializable @SerialName("channel.created") data class ChannelCreated(val channel: Channel) : RealtimeEvent
    @Serializable @SerialName("channel.updated") data class ChannelUpdated(val channel: Channel) : RealtimeEvent
    @Serializable @SerialName("channel.deleted")
    data class ChannelDeleted(val serverId: String, val channelId: String) : RealtimeEvent
    /** O acesso a canais privados mudou: recarregue a lista. */
    @Serializable @SerialName("channels.changed") data class ChannelsChanged(val serverId: String) : RealtimeEvent
    /** As categorias ou a ordem dos canais mudaram: recarregue as duas listas. */
    @Serializable @SerialName("categories.changed") data class CategoriesChanged(val serverId: String) : RealtimeEvent
    /** A pessoa recolheu ou abriu uma categoria, talvez em outro aparelho. */
    @Serializable @SerialName("category.collapsed")
    data class CategoryCollapsed(val serverId: String, val categoryId: String, val collapsed: Boolean) : RealtimeEvent
    @Serializable @SerialName("channel.mute")
    data class ChannelMuted(val serverId: String, val channelId: String, val mute: ChannelMute? = null) : RealtimeEvent
    @Serializable @SerialName("member.joined")
    data class MemberJoined(val serverId: String, val member: ServerMember) : RealtimeEvent
    @Serializable @SerialName("member.updated")
    data class MemberUpdated(val serverId: String, val member: ServerMember) : RealtimeEvent
    @Serializable @SerialName("member.left")
    data class MemberLeft(val serverId: String, val userId: String) : RealtimeEvent
    @Serializable @SerialName("roles.updated")
    data class RolesUpdated(val serverId: String, val roles: List<Role>) : RealtimeEvent

    // Moderação
    /** A própria pessoa ficou de castigo, ou ele foi encerrado antes do prazo (null). */
    @Serializable @SerialName("timeout.updated")
    data class TimeoutUpdated(val serverId: String, val serverName: String, val timeout: OwnTimeout? = null) : RealtimeEvent
    /** Os castigos do servidor mudaram: só chega a quem pode dar. */
    @Serializable @SerialName("timeouts.changed") data class TimeoutsChanged(val serverId: String) : RealtimeEvent

    // Mensagens
    /** Em servidores, chega de todos os canais da pessoa, não só do servidor aberto. */
    @Serializable @SerialName("message.created")
    data class MessageCreated(
        val message: ChatMessage,
        val serverId: String? = null,
        val serverName: String? = null,
        val channelName: String? = null,
        val channelType: ChannelType? = null,
    ) : RealtimeEvent
    @Serializable @SerialName("message.updated") data class MessageUpdated(val message: ChatMessage) : RealtimeEvent
    @Serializable @SerialName("message.deleted")
    data class MessageDeleted(val channelId: String, val messageId: String) : RealtimeEvent
    @Serializable @SerialName("message.reactions")
    data class MessageReactions(
        val channelId: String, val messageId: String, val reactions: List<Reaction>,
    ) : RealtimeEvent
    /** Repete a cada poucos segundos enquanto a pessoa digita. */
    @Serializable @SerialName("typing") data class Typing(val channelId: String, val user: User) : RealtimeEvent
    @Serializable @SerialName("read.updated")
    data class ReadUpdated(val channelId: String, val lastReadId: String, val unread: Int? = null) : RealtimeEvent
    @Serializable @SerialName("dm.created")
    data class DmCreated(val conversation: DirectConversation) : RealtimeEvent

    // Pessoas
    @Serializable @SerialName("user.updated") data class UserUpdated(val user: User) : RealtimeEvent
    @Serializable @SerialName("friends.changed") data object FriendsChanged : RealtimeEvent
    /** A própria pessoa bloqueou ou desbloqueou alguém, neste ou em outro aparelho. */
    @Serializable @SerialName("blocks.changed") data object BlocksChanged : RealtimeEvent
    /** Um admin mudou a configuração remota (limites ou preço): recarregar `/me` e `/config`. */
    @Serializable @SerialName("config.updated") data object ConfigUpdated : RealtimeEvent
    /** O plano da pessoa mudou (Pro concedido ou retirado): recarregar `/me`. */
    @Serializable @SerialName("plan.updated") data object PlanUpdated : RealtimeEvent
    @Serializable @SerialName("presence.updated")
    data class PresenceUpdated(val userId: String, val status: PresenceStatus = PresenceStatus.OFFLINE) : RealtimeEvent
    @Serializable @SerialName("activity.updated")
    data class ActivityUpdated(val userId: String, val activity: Activity? = null) : RealtimeEvent

    // Voz
    @Serializable @SerialName("voice.participants")
    data class VoiceParticipants(
        val serverId: String, val channelId: String, val participants: List<VoiceParticipant>,
        /** A sala está em modo mesa. */
        val table: TableRoom? = null,
    ) : RealtimeEvent
    @Serializable @SerialName("voice.joined")
    data class VoiceJoined(
        val channelId: String, val peerId: String, val participants: List<VoiceParticipant>, val table: TableRoom? = null,
    ) : RealtimeEvent
    /** Alguém da sala (a própria pessoa também) sentou numa cadeira. */
    @Serializable @SerialName("voice.seat")
    data class VoiceSeat(val channelId: String, val peerId: String, val seat: TableSeat) : RealtimeEvent
    /**
     * [reason]: `left`, `replaced` (entrou por outro aparelho), `removed`, `access`,
     * `moved` (entre em [to]) ou `disconnected` (por [by]).
     */
    @Serializable @SerialName("voice.left")
    data class VoiceLeft(
        val channelId: String, val reason: String, val by: User? = null, val to: Channel? = null,
    ) : RealtimeEvent
    @Serializable @SerialName("voice.signal")
    data class VoiceSignal(val channelId: String, val peerId: String, val data: SignalPayload) : RealtimeEvent
    @Serializable @SerialName("voice.reaction")
    data class VoiceReaction(
        val channelId: String, val peerId: String, val userId: String, val reaction: String,
    ) : RealtimeEvent
    @Serializable @SerialName("voice.member.joined")
    data class VoiceMemberJoined(
        val serverId: String, val serverName: String, val channelId: String, val channelName: String, val user: User,
    ) : RealtimeEvent
    /** Alguém está chamando; toca por [expiresInMs]. */
    @Serializable @SerialName("voice.ring")
    data class VoiceRing(
        val caller: User, val serverId: String, val serverName: String,
        val channelId: String, val channelName: String, val expiresInMs: Long,
    ) : RealtimeEvent
    @Serializable @SerialName("voice.ring.started")
    data class VoiceRingStarted(val user: User, val channelId: String) : RealtimeEvent
    /** [reason]: `accepted`, `declined`, `timeout` ou `cancelled`. */
    @Serializable @SerialName("voice.ring.ended")
    data class VoiceRingEnded(
        val caller: User, val user: User, val channelId: String, val reason: String,
    ) : RealtimeEvent

    // Discord
    @Serializable @SerialName("discord.updated")
    data class DiscordUpdated(val serverId: String? = null) : RealtimeEvent
    @Serializable @SerialName("discord.import")
    data class DiscordImportUpdated(val serverId: String, val import: DiscordImport) : RealtimeEvent

    /** Evento ainda não mapeado (`screen.*`, `app.update`) ou de uma API mais nova. */
    data class Unknown(val type: String, val data: JsonObject) : RealtimeEvent
}

internal fun decodeEvent(text: String): RealtimeEvent {
    val data = NoxxieJson.parseToJsonElement(text) as JsonObject
    return runCatching { NoxxieJson.decodeFromJsonElement(RealtimeEvent.serializer(), data) }
        .getOrElse { RealtimeEvent.Unknown((data["type"] as? JsonPrimitive)?.content.orEmpty(), data) }
}

/** O que o app envia. A API aceita até 300 eventos a cada 10 s por conexão. */
@Serializable
sealed interface RealtimeCommand {
    @Serializable @SerialName("ping") data object Ping : RealtimeCommand
    @Serializable @SerialName("server.watch") data class WatchServer(val serverId: String?) : RealtimeCommand
    @Serializable @SerialName("typing.start") data class Typing(val channelId: String) : RealtimeCommand
    /** `online`, `idle` ou `dnd`. */
    @Serializable @SerialName("presence.set") data class SetPresence(val status: PresenceStatus) : RealtimeCommand
    /** [resume]: voltando à chamada depois de a API reiniciar, sem anunciar a chegada. */
    /** [tables]: este app conhece o modo mesa. [seat]: a cadeira de antes da queda, para sentar nela de novo. */
    @OptIn(ExperimentalSerializationApi::class)
    @Serializable @SerialName("voice.join")
    data class JoinVoice(
        val channelId: String, val muted: Boolean, val deafened: Boolean, val resume: Boolean = false,
        @EncodeDefault val tables: Boolean = true, val seat: TableSeat? = null,
    ) : RealtimeCommand
    /** Senta numa cadeira das mesas da sala. */
    @Serializable @SerialName("voice.seat") data class Sit(val table: Int, val chair: Int) : RealtimeCommand
    /** Senta numa mesa nova; o servidor escolhe o número. */
    @Serializable @SerialName("voice.table.new") data object NewTable : RealtimeCommand
    @Serializable @SerialName("voice.leave") data object LeaveVoice : RealtimeCommand
    @Serializable @SerialName("voice.state")
    data class VoiceState(
        val muted: Boolean, val deafened: Boolean,
        val screen: Boolean = false, val camera: Boolean = false, val screenAudio: Boolean = false,
    ) : RealtimeCommand
    @Serializable @SerialName("voice.signal")
    data class Signal(val peerId: String, val data: SignalPayload) : RealtimeCommand
    @Serializable @SerialName("voice.ring") data class Ring(val userId: String) : RealtimeCommand
    @Serializable @SerialName("voice.ring.decline") data class DeclineRing(val callerId: String) : RealtimeCommand
    /** `thumbsUp`, `heart`, `laugh`, `party`, `clap`, `fire`, `wow` ou `sad`; no máximo uma por segundo. */
    @Serializable @SerialName("voice.react") data class React(val reaction: String) : RealtimeCommand
}
