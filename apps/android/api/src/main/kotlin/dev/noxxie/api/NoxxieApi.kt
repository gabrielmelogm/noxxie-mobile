package dev.noxxie.api

import java.io.IOException
import java.util.concurrent.TimeUnit
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.runInterruptible
import kotlinx.serialization.Serializable
import kotlinx.serialization.SerializationException
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonObjectBuilder
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.encodeToJsonElement
import kotlinx.serialization.json.put
import kotlinx.serialization.json.putJsonArray
import kotlinx.serialization.json.add
import okhttp3.HttpUrl
import okhttp3.HttpUrl.Companion.toHttpUrl
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.RequestBody
import okhttp3.RequestBody.Companion.toRequestBody

/** Onde o token fica; no app, use armazenamento cifrado pelo Android Keystore. */
interface SessionStore {
    val token: String?
    /** A API recusou [token]. Só limpe se ele ainda for o token atual. */
    fun expired(token: String)
}

/** Resposta de erro da API; [message] já vem em português, pronta para mostrar. */
class ApiException(
    val status: Int,
    message: String,
    /** Espera pedida num 429, em segundos. */
    val retryAfter: Int? = null,
    /** O filtro do servidor ou um castigo recusou. */
    val refusal: Refusal? = null,
) : IOException(message)

/**
 * Todas as rotas da API que um cliente usa. As funções lançam [ApiException] quando a API
 * recusa e [IOException] quando não há conexão.
 */
class NoxxieApi(
    baseUrl: String = DEFAULT_URL,
    private val session: SessionStore,
    internal val http: OkHttpClient = OkHttpClient(),
) {
    private val base: HttpUrl = baseUrl.trimEnd('/').toHttpUrl()
    internal val token get() = session.token
    internal fun expired(token: String) = session.expired(token)
    internal val realtimeUrl get() = url("realtime")

    // ---- Login e conta ----

    suspend fun googleConfig(): GoogleConfig = get("auth", "google", "config", auth = false)
    suspend fun googleLogin(input: GoogleLogin): AuthSession = send("POST", input, "auth", "google", auth = false)
    suspend fun discordAuthEnabled(): Boolean = get<Enabled>("auth", "discord", "config", auth = false).enabled
    /** Devolve a URL para abrir no navegador. */
    suspend fun discordAuthStart(input: DiscordLoginStart): String =
        send<_, Link>("POST", input, "auth", "discord", "start", auth = false).url
    suspend fun discordLogin(ticket: String): AuthSession =
        send("POST", json { put("ticket", ticket) }, "auth", "discord", auth = false)
    suspend fun logout(): Unit = call("POST", "auth", "logout")

    suspend fun me(): User = get("me")
    /** `language`: `pt-BR`, `en` ou `es`; `Change(null)` segue o sistema. */
    suspend fun updateProfile(
        name: String? = null,
        pronouns: String? = null,
        bio: String? = null,
        banner: String? = null,
        language: Change<String>? = null,
        avatarGif: Change<GifChoice>? = null,
        bannerGif: Change<GifChoice>? = null,
        showProBadge: Boolean? = null,
        proBadgeIn: List<ProBadgePlace>? = null,
        tableTipHidden: Boolean? = null,
    ): User = send("PATCH", json {
        name?.let { put("name", it) }
        pronouns?.let { put("pronouns", it) }
        bio?.let { put("bio", it) }
        banner?.let { put("banner", it) }
        change("language", language)
        change("avatarGif", avatarGif)
        change("bannerGif", bannerGif)
        showProBadge?.let { put("showProBadge", it) }
        tableTipHidden?.let { put("tableTipHidden", it) }
        proBadgeIn?.let { places -> put("proBadgeIn", kotlinx.serialization.json.JsonArray(ProBadgePlace.normalized(places).map { kotlinx.serialization.json.JsonPrimitive(it.id) })) }
    }, "me")
    /** Envia a foto de perfil já recortada em quadrado (JPEG, PNG ou WebP, até 2 MB). */
    suspend fun uploadAvatar(image: ByteArray, type: String = "image/jpeg"): User =
        avatarRoute { request("PUT", listOf("me", "avatar"), image.toRequestBody(type.toMediaType())) }
    /** Tira a foto de qualquer origem: fica o avatar com a inicial. */
    suspend fun removeAvatar(): User = avatarRoute { request("DELETE", listOf("me", "avatar")) }
    /** Servidores antigos não têm a rota da foto (404 ou 405). */
    private inline fun avatarRoute(call: () -> User): User = try { call() } catch (error: ApiException) {
        if (error.status == 404 || error.status == 405) throw ApiException(error.status, "Este servidor do Noxxie ainda não aceita foto de perfil.")
        throw error
    }
    /** Ativa o Pro grátis da versão beta e devolve a própria conta. Com o beta encerrado, a API responde 409. */
    suspend fun startProTrial(): User = send("POST", json {}, "me", "pro", "trial")
    /** Limites dos planos e preço do Pro (configuração remota). */
    suspend fun config(): AppConfig = get("config")
    suspend fun exportData(): JsonObject = get("me", "export")
    /** Aceita os termos e devolve a própria conta. 409 quando a versão em vigor é outra. */
    suspend fun acceptTerms(version: String): User = send("POST", json { put("version", version) }, "me", "terms")
    /** Recusado enquanto a conta for dona de um servidor com outras pessoas. */
    suspend fun deleteAccount(): Unit = call("DELETE", "me")

    // ---- Servidores e convites ----

    suspend fun servers(): List<Server> = get("servers")
    suspend fun createServer(name: String): Invite = send("POST", json { put("name", name) }, "servers")
    /** `icon`: id de uma imagem enviada com [uploadFile]. */
    suspend fun updateServer(
        serverId: String,
        name: String? = null,
        description: String? = null,
        icon: Change<String>? = null,
    ): Server = send("PATCH", json {
        name?.let { put("name", it) }
        description?.let { put("description", it) }
        change("icon", icon)
    }, "servers", serverId)
    suspend fun deleteServer(serverId: String): Unit = call("DELETE", "servers", serverId)
    suspend fun leaveServer(serverId: String, options: LeaveOptions): Unit =
        send("POST", options, "servers", serverId, "leave")

    /** O convite da própria pessoa que ainda vale, ou um novo. */
    suspend fun shareInvite(serverId: String): Invite = get("servers", serverId, "invite")
    suspend fun invites(serverId: String): List<ServerInvite> = get("servers", serverId, "invites")
    suspend fun createInvite(serverId: String, options: InviteOptions = InviteOptions()): ServerInvite =
        send("POST", options, "servers", serverId, "invites")
    suspend fun revokeInvite(serverId: String, code: String): Unit =
        call("DELETE", "servers", serverId, "invites", code)
    /** 404: não existe; 410: expirado ou esgotado. */
    suspend fun previewInvite(code: String): Invite = get("invites", code)
    suspend fun joinInvite(code: String): Server = request("POST", listOf("invites", code, "join"), EMPTY)

    // ---- Membros, cargos e banimentos ----

    suspend fun members(serverId: String): List<ServerMember> = get("servers", serverId, "members")
    suspend fun roles(serverId: String): List<Role> = get("servers", serverId, "roles")
    suspend fun createRole(
        serverId: String, name: String? = null, color: Change<Int>? = null, permissions: Long? = null,
    ): Role = send("POST", role(name, color, permissions), "servers", serverId, "roles")
    suspend fun updateRole(
        serverId: String, roleId: String, name: String? = null, color: Change<Int>? = null, permissions: Long? = null,
    ): Role = send("PATCH", role(name, color, permissions), "servers", serverId, "roles", roleId)
    suspend fun deleteRole(serverId: String, roleId: String): Unit =
        call("DELETE", "servers", serverId, "roles", roleId)
    /** Todos os cargos menos @everyone, do mais alto ao mais baixo. */
    suspend fun reorderRoles(serverId: String, ids: List<String>): List<Role> =
        send("PUT", json { putJsonArray("ids") { ids.forEach { add(it) } } }, "servers", serverId, "roles")
    suspend fun assignRole(serverId: String, userId: String, roleId: String, give: Boolean): ServerMember =
        request(putOrDelete(give), listOf("servers", serverId, "members", userId, "roles", roleId), bodyIf(give))
    suspend fun bans(serverId: String): List<Ban> = get("servers", serverId, "bans")
    suspend fun ban(serverId: String, userId: String, reason: String = ""): Unit =
        send("PUT", json { put("reason", reason) }, "servers", serverId, "bans", userId)
    suspend fun unban(serverId: String, userId: String): Unit = call("DELETE", "servers", serverId, "bans", userId)

    // ---- Moderação do servidor ----

    suspend fun filter(serverId: String): ServerFilter = get("servers", serverId, "filter")
    suspend fun saveFilter(serverId: String, filter: ServerFilter): ServerFilter = send("PUT", filter, "servers", serverId, "filter")
    /** O que estas listas, salvas ou não, recusariam numa mensagem. */
    suspend fun testFilter(serverId: String, content: String, words: List<String>, links: List<String>): List<FilterMatch> =
        send<_, FilterMatches>("POST", json {
            put("content", content)
            putJsonArray("words") { words.forEach { add(it) } }
            putJsonArray("links") { links.forEach { add(it) } }
        }, "servers", serverId, "filter", "test").matches
    /** Os castigos da própria pessoa, em todos os servidores. */
    suspend fun ownTimeouts(): List<OwnTimeout> = get("me", "timeouts")
    suspend fun timeouts(serverId: String): ServerTimeouts = get("servers", serverId, "timeouts")
    /** [seconds]: um dos prazos de [Timeouts.DURATIONS]. 403 quando a hierarquia impede; 409 se já está de castigo. */
    suspend fun giveTimeout(serverId: String, userId: String, seconds: Int, reason: String): OwnTimeout =
        send("PUT", json { put("durationSeconds", seconds); put("reason", reason) }, "servers", serverId, "timeouts", userId)
    suspend fun endTimeout(serverId: String, userId: String): Unit = call("DELETE", "servers", serverId, "timeouts", userId)

    // ---- Canais ----

    suspend fun channels(serverId: String): List<Channel> = get("servers", serverId, "channels")
    suspend fun createChannel(serverId: String, channel: NewChannel): Channel =
        send("POST", channel, "servers", serverId, "channels")
    suspend fun renameChannel(channelId: String, name: String): Channel =
        send("PATCH", json { put("name", name) }, "channels", channelId)
    suspend fun deleteChannel(channelId: String): Unit = call("DELETE", "channels", channelId)
    suspend fun channelAccess(channelId: String): ChannelAccess = get("channels", channelId, "access")
    suspend fun setChannelAccess(channelId: String, access: ChannelAccess): ChannelAccess =
        send("PUT", access, "channels", channelId, "access")
    suspend fun muteChannel(channelId: String, duration: MuteDuration): ChannelMuteEntry =
        send("PUT", mapOf("duration" to duration), "channels", channelId, "mute")
    suspend fun unmuteChannel(channelId: String): Unit = call("DELETE", "channels", channelId, "mute")
    suspend fun mutes(): List<ChannelMuteEntry> = get("mutes")

    // Categorias de canais
    /** Na ordem de mostrar, só as que a pessoa vê. */
    suspend fun categories(serverId: String): List<ChannelCategory> = get("servers", serverId, "categories")
    suspend fun createCategory(serverId: String, category: NewCategory): ChannelCategory =
        send("POST", category, "servers", serverId, "categories")
    suspend fun updateCategory(categoryId: String, changes: CategoryChanges): ChannelCategory =
        send("PATCH", changes, "categories", categoryId)
    suspend fun categoryAccess(categoryId: String): ChannelAccess = get("categories", categoryId, "access")
    /** Exclui a categoria e, com [channels], os canais dela. */
    suspend fun deleteCategory(categoryId: String, channels: Boolean): Unit =
        request("DELETE", listOf("categories", categoryId), query = mapOf("channels" to if (channels) "delete" else "keep"))
    /** Recolhe ou abre só para a pessoa, em todos os aparelhos dela. */
    suspend fun collapseCategory(categoryId: String, collapsed: Boolean): Unit =
        request(putOrDelete(collapsed), listOf("categories", categoryId, "collapse"), bodyIf(collapsed))
    suspend fun moveChannel(serverId: String, move: ChannelMove): Unit =
        send("POST", move.toJson(), "servers", serverId, "channels", "move")

    // ---- Mensagens ----

    /** [before] e [after] são ids de mensagem e não podem ir juntos; [limit] vai até 100. */
    suspend fun messages(
        channelId: String, before: String? = null, after: String? = null, limit: Int? = null,
    ): MessagePage = request(
        "GET", listOf("channels", channelId, "messages"),
        query = mapOf("before" to before, "after" to after, "limit" to limit?.toString()),
    )
    /** Repetir com o mesmo `clientId` devolve a mesma mensagem: é seguro tentar de novo. */
    suspend fun sendMessage(channelId: String, message: NewMessage): ChatMessage =
        send("POST", message, "channels", channelId, "messages")
    /** Copia a mensagem para outros canais e conversas; cada destino responde por si. */
    suspend fun forwardMessage(channelId: String, messageId: String, request: ForwardRequest): List<ForwardResult> =
        send<ForwardRequest, ForwardResults>("POST", request, "channels", channelId, "messages", messageId, "forward").results
    suspend fun editMessage(channelId: String, messageId: String, content: String): ChatMessage =
        send("PATCH", json { put("content", content) }, "channels", channelId, "messages", messageId)
    suspend fun deleteMessage(channelId: String, messageId: String): Unit =
        call("DELETE", "channels", channelId, "messages", messageId)
    /** 400 na própria mensagem; [details] vai até [ReportReason.MAX_DETAILS] caracteres. */
    suspend fun reportMessage(channelId: String, messageId: String, reason: ReportReason, details: String = ""): Unit =
        send("POST", report(reason, details), "channels", channelId, "messages", messageId, "report")
    suspend fun reportUser(userId: String, reason: ReportReason, details: String = ""): Unit =
        send("POST", report(reason, details), "users", userId, "report")
    private fun report(reason: ReportReason, details: String) = json {
        put("reason", reason.id)
        if (details.isNotBlank()) put("details", details.trim())
    }
    suspend fun react(channelId: String, messageId: String, emoji: String, add: Boolean): List<Reaction> =
        request(putOrDelete(add), listOf("channels", channelId, "messages", messageId, "reactions", emoji), bodyIf(add))
    suspend fun pin(channelId: String, messageId: String, pinned: Boolean): ChatMessage =
        request(putOrDelete(pinned), listOf("channels", channelId, "messages", messageId, "pin"), bodyIf(pinned))
    suspend fun pins(channelId: String): List<ChatMessage> = get("channels", channelId, "pins")
    suspend fun reads(): List<ReadState> = get("reads")
    suspend fun markRead(channelId: String, messageId: String): ReadMark =
        send("POST", json { put("messageId", messageId) }, "channels", channelId, "read")
    /** Cada grupo tem o seu cursor; com um deles, a resposta traz só aquele grupo. */
    suspend fun search(q: String, before: String? = null, beforeDirect: String? = null): SearchResults =
        request("GET", listOf("search"), query = mapOf("q" to q, "before" to before, "beforeDirect" to beforeDirect))

    // ---- Arquivos e GIFs ----

    suspend fun files(): FileGallery = get("files")
    /**
     * Envia o conteúdo puro (não é multipart), até 15 MB. O [body] precisa saber o próprio
     * tamanho; para mostrar progresso, conte os bytes em `writeTo`.
     */
    suspend fun uploadFile(name: String, body: RequestBody): CloudFile =
        request("POST", listOf("files"), body, mapOf("name" to name))
    suspend fun deleteFile(id: String): Unit = call("DELETE", "files", id)
    /** Sem [q], os mais populares. */
    suspend fun gifs(q: String? = null, page: Int = 1): GifPage =
        request("GET", listOf("gifs"), query = mapOf("q" to q?.ifEmpty { null }, "page" to page.toString()))

    /** Prévia de um link ainda no rascunho. Qualquer falha, até o 404 de uma API antiga, é "sem prévia". */
    suspend fun linkPreview(url: String): LinkPreview? = try {
        request<LinkPreview>("GET", listOf("link-preview"), query = mapOf("url" to url))
    } catch (_: IOException) {
        null
    }
    /** Página com o player do YouTube ou do Instagram, ou null quando a prévia não toca aqui. */
    fun playerUrl(preview: LinkPreview): String? = preview.playerPath?.let(::mediaUrl)

    /** Resolve as URLs `/api/files/...`; as outras já são absolutas. */
    fun mediaUrl(url: String): String =
        if (url.startsWith("/api/")) "$base/${url.removePrefix("/api/")}" else url

    // ---- Conversas e amigos ----

    suspend fun dms(): List<DirectConversation> = get("dms")
    suspend fun openDm(userId: String): DirectConversation = send("POST", json { put("userId", userId) }, "dms")
    suspend fun friends(): Friends = get("friends")
    /** Envia o pedido, ou aceita o da outra pessoa se ela já tinha pedido. */
    suspend fun addFriend(userId: String): FriendshipResult =
        send("POST", json { put("userId", userId) }, "friends", "requests")
    suspend fun acceptFriend(userId: String): FriendshipResult =
        request("POST", listOf("friends", "requests", userId, "accept"), EMPTY)
    /** Recusa ou cancela um pedido, ou desfaz a amizade. */
    suspend fun removeFriend(userId: String): Unit = call("DELETE", "friends", userId)
    suspend fun blocks(): List<BlockedPerson> = get("blocks")
    /** Bloquear também desfaz a amizade e os pedidos; a outra pessoa não é avisada. */
    suspend fun setBlocked(userId: String, blocked: Boolean): Unit =
        request(putOrDelete(blocked), listOf("blocks", userId), bodyIf(blocked))
    suspend fun profile(userId: String): UserProfile = get("users", userId, "profile")
    /** Atividade atual por id de usuário. */
    // ---- Notificações push ----

    /** Dados do Firebase da instância, ou null quando ela não envia notificações. */
    suspend fun pushConfig(): PushClient? = try {
        get<PushConfig>("push", "config").fcm
    } catch (error: ApiException) {
        // Uma API anterior às notificações do Android.
        if (error.status == 404) null else throw error
    }
    suspend fun registerPush(token: String): Unit = send("PUT", json { put("token", token); put("environment", "fcm") }, "push", "devices")
    suspend fun unregisterPush(token: String): Unit = call("DELETE", "push", "devices", token)

    suspend fun activities(): Map<String, Activity> = get("activities")

    // ---- Voz ----

    /** Peça antes de cada chamada: as credenciais TURN expiram. */
    suspend fun voiceConfig(): VoiceConfig = get("voice", "config")
    suspend fun voiceMute(channelId: String, userId: String, muted: Boolean): Unit =
        request(putOrDelete(muted), listOf("channels", channelId, "voice", userId, "mute"), bodyIf(muted))
    suspend fun voiceMove(channelId: String, userId: String, to: String): Unit =
        send("POST", json { put("channelId", to) }, "channels", channelId, "voice", userId, "move")
    suspend fun voiceDisconnect(channelId: String, userId: String): Unit =
        call("DELETE", "channels", channelId, "voice", userId)
    /** Liga ou desliga o modo mesa para a sala inteira (precisa de Gerenciar canais). */
    suspend fun setTableMode(channelId: String, on: Boolean): Channel =
        request(putOrDelete(on), listOf("channels", channelId, "table-mode"), bodyIf(on))

    // ---- Discord ----

    suspend fun discord(): DiscordStatus = get("discord")
    suspend fun linkDiscord(): String = request<Link>("POST", listOf("discord", "link"), EMPTY).url
    suspend fun discordConsent(useAvatar: Boolean, shareActivity: Boolean): Unit = send("POST", json {
        put("useAvatar", useAvatar)
        put("shareActivity", shareActivity)
    }, "discord", "consent")
    suspend fun updateDiscord(shareActivity: Boolean? = null, useAvatar: Boolean? = null): Unit =
        send("PATCH", json {
            shareActivity?.let { put("shareActivity", it) }
            useAvatar?.let { put("useAvatar", it) }
        }, "discord", "account")
    suspend fun unlinkDiscord(): Unit = call("DELETE", "discord", "account")
    suspend fun discordGuilds(): List<DiscordGuildOption> = get("discord", "guilds")
    suspend fun importDiscordGuild(guildId: String): DiscordGuildImport =
        request("POST", listOf("discord", "guilds", guildId, "import"), EMPTY)
    suspend fun serverDiscord(serverId: String): DiscordServer = get("servers", serverId, "discord")
    suspend fun installDiscord(serverId: String): String =
        request<Link>("POST", listOf("servers", serverId, "discord", "install"), EMPTY).url
    suspend fun unlinkGuild(serverId: String, guildId: String): Unit =
        call("DELETE", "servers", serverId, "discord", "guilds", guildId)
    suspend fun importDiscordChannel(serverId: String, guildId: String, channelId: String): DiscordImport =
        send("POST", json {
            put("guildId", guildId)
            put("channelId", channelId)
        }, "servers", serverId, "discord", "imports")
    suspend fun retryDiscordImport(channelId: String): DiscordImport =
        request("POST", listOf("discord", "imports", channelId, "retry"), EMPTY)
    suspend fun finishDiscordImport(channelId: String): DiscordImport =
        request("POST", listOf("discord", "imports", channelId, "finish"), EMPTY)

    // ---- Transporte ----

    @Serializable private data class Link(val url: String)
    @Serializable private data class Enabled(val enabled: Boolean)
    @Serializable private data class ErrorBody(val error: String? = null)
    @Serializable private data class RefusalBody(val code: String? = null, val kind: FilterKind? = null, val term: String? = null) {
        fun refusal() = when (code) {
            "server_filter" -> if (kind != null && term != null) Refusal.Filter(FilterMatch(kind, term)) else null
            "timed_out" -> Refusal.TimedOut
            else -> null
        }
    }

    private fun url(vararg path: String, query: Map<String, String?> = emptyMap()) = base.newBuilder().apply {
        path.forEach { addPathSegment(it) }
        query.forEach { (name, value) -> if (value != null) addQueryParameter(name, value) }
    }.build()

    private suspend inline fun <reified T> get(vararg path: String, auth: Boolean = true): T =
        request("GET", path.asList(), auth = auth)

    private suspend fun call(method: String, vararg path: String): Unit =
        request(method, path.asList(), bodyIf(method != "DELETE"))

    private suspend inline fun <reified B, reified T> send(
        method: String, body: B, vararg path: String, auth: Boolean = true,
    ): T = request(method, path.asList(), NoxxieJson.encodeToString(body).toRequestBody(JSON), auth = auth)

    private suspend inline fun <reified T> request(
        method: String,
        path: List<String>,
        body: RequestBody? = null,
        query: Map<String, String?> = emptyMap(),
        auth: Boolean = true,
    ): T {
        val text = execute(method, url(*path.toTypedArray(), query = query), body, auth)
        if (T::class == Unit::class) return Unit as T
        return try {
            NoxxieJson.decodeFromString<T>(text)
        } catch (error: SerializationException) {
            throw IOException("Resposta inesperada da API em $method /${path.first()}", error)
        }
    }

    private suspend fun execute(method: String, url: HttpUrl, body: RequestBody?, auth: Boolean): String {
        val token = if (auth) session.token else null
        val request = Request.Builder().url(url).method(method, body)
            .apply { if (token != null) header("Authorization", "Bearer $token") }
            .build()
        return runInterruptible(Dispatchers.IO) {
            val call = http.newCall(request)
            // 15 MB numa rede de celular não cabem no tempo das outras chamadas.
            if ((body?.contentLength() ?: 0) > LARGE_BODY) call.timeout().timeout(5, TimeUnit.MINUTES)
            call.execute().use { response ->
                val text = response.body.string()
                if (response.isSuccessful) return@use text
                if (response.code == 401 && token != null) session.expired(token)
                val error = runCatching { NoxxieJson.decodeFromString<ErrorBody>(text).error }.getOrNull()
                throw ApiException(
                    response.code,
                    error ?: "Não foi possível concluir a operação. Tente de novo.",
                    response.header("Retry-After")?.toIntOrNull(),
                    runCatching { NoxxieJson.decodeFromString<RefusalBody>(text).refusal() }.getOrNull(),
                )
            }
        }
    }

    private fun json(build: JsonObjectBuilder.() -> Unit): JsonObject = buildJsonObject(build)

    private inline fun <reified T : Any> JsonObjectBuilder.change(name: String, change: Change<T>?) {
        if (change != null) put(name, change.value?.let { NoxxieJson.encodeToJsonElement(it) } ?: JsonNull as JsonElement)
    }

    private fun role(name: String?, color: Change<Int>?, permissions: Long?) = json {
        name?.let { put("name", it) }
        change("color", color)
        permissions?.let { put("permissions", it) }
    }

    private fun putOrDelete(put: Boolean) = if (put) "PUT" else "DELETE"
    private fun bodyIf(present: Boolean) = if (present) EMPTY else null

    companion object {
        const val DEFAULT_URL = "https://api.noxxie.io/api"
        private val JSON = "application/json".toMediaType()
        private const val LARGE_BODY = 1024L * 1024
        private val EMPTY = ByteArray(0).toRequestBody()
    }
}
