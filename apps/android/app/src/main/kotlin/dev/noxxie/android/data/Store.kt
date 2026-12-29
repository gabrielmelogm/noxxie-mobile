package dev.noxxie.android.data

import android.content.Context
import android.media.RingtoneManager
import android.os.Bundle
import android.util.Log
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateListOf
import androidx.compose.runtime.mutableStateMapOf
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.runtime.snapshotFlow
import androidx.core.os.bundleOf
import dev.noxxie.android.Demo
import dev.noxxie.api.*
import java.io.IOException
import java.util.UUID
import java.util.concurrent.TimeUnit
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.CoroutineStart
import kotlinx.coroutines.Job
import kotlinx.coroutines.awaitAll
import kotlinx.coroutines.async
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.delay
import kotlinx.coroutines.channels.Channel as Queue
import kotlinx.coroutines.flow.collectLatest
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.launch
import kotlinx.coroutines.withTimeoutOrNull
import okhttp3.OkHttpClient
import okhttp3.RequestBody

enum class Delivery { SENT, SENDING, FAILED }
data class ChatItem(val message: ChatMessage, val delivery: Delivery = Delivery.SENT, val draft: NewMessage? = null, /** O que o filtro do servidor recusou. */ val refused: FilterMatch? = null)
data class ChatLog(val items: List<ChatItem> = emptyList(), val hasMore: Boolean = false, val loaded: Boolean = false,
    /** Há mensagens mais novas por carregar, abaixo das que estão na lista. */
    val hasNewer: Boolean = false,
    /** Chegaram enquanto a lista não ia até o final: entram quando ela chegar lá. */
    val late: List<ChatMessage> = emptyList(),
    /** As não lidas até onde a conversa guia, e onde fica a linha "Novas mensagens". */
    val batch: UnreadBatch? = null,
    /** Última chegada já contada como não lida. */
    val counted: Long = 0,
    /** Para onde a tela vai depois de carregar ou de um toque. */
    val landing: Landing? = null,
    /** Muda quando a tela deve acompanhar o final: a pessoa estava nele, ou enviou algo. */
    val follow: Int = 0,
)
data class Ring(
    val caller: User, val serverId: String, val serverName: String, val channelId: String, val channelName: String,
    /** Só nas chamadas que chegaram por notificação. */
    val id: String? = null, val expiresAt: Long? = null,
    /** A pessoa já tocou em atender, fora do app. */
    val answer: Boolean = false,
) {
    fun left() = (expiresAt ?: Long.MAX_VALUE) - System.currentTimeMillis()
    fun bundle() = bundleOf("caller" to caller.id, "name" to caller.name, "server" to serverId, "serverName" to serverName, "channel" to channelId, "channelName" to channelName, "id" to id, "expires" to (expiresAt ?: 0L))
}

fun ringOf(from: Bundle) = Ring(
    User(from.getString("caller").orEmpty(), from.getString("name").orEmpty()), from.getString("server").orEmpty(), from.getString("serverName").orEmpty(),
    from.getString("channel").orEmpty(), from.getString("channelName").orEmpty(), from.getString("id"), from.getLong("expires"),
)

/**
 * O estado do app na memória: carrega pela API HTTP e se mantém atualizado pelo tempo real.
 * As telas leem daqui e chamam estas funções; tudo roda na thread principal.
 */
class Store(val context: Context, val prefs: Prefs, private val scope: CoroutineScope) {
    var token by mutableStateOf<String?>(prefs.current.sealedToken?.let(Vault::open)); private set
    val signedIn get() = token != null
    var demo by mutableStateOf(false); private set
    var api by mutableStateOf(client(prefs.currentUrl)); private set
    private var realtime = Realtime(api)

    var me by mutableStateOf<User?>(null); private set
    /** Limites dos planos e preço do Pro (`GET /config`). Sem carregar, os padrões. */
    var config by mutableStateOf(AppConfig()); private set
    var online by mutableStateOf(false); private set
    var status by mutableStateOf(PresenceStatus.ONLINE); private set
    var askDiscordConsent by mutableStateOf(false)
    var servers by mutableStateOf<List<Server>?>(null); private set
    var dms by mutableStateOf<List<DirectConversation>?>(null); private set
    var friends by mutableStateOf<Friends?>(null); private set
    /** Quem a pessoa bloqueou. */
    var blocked by mutableStateOf<List<BlockedPerson>>(emptyList()); private set
    var ring by mutableStateOf<Ring?>(null); private set
    val channels = mutableStateMapOf<String, List<Channel>>()
    val members = mutableStateMapOf<String, List<ServerMember>>()
    val roles = mutableStateMapOf<String, List<Role>>()
    val voice = mutableStateMapOf<String, List<VoiceParticipant>>()
    val chats = mutableStateMapOf<String, ChatLog>()
    val unread = mutableStateMapOf<String, ReadState>()
    val typing = mutableStateMapOf<String, User>()
    val activities = mutableStateMapOf<String, Activity>()
    val categories = Categories(this)
    val call = Call(context, this, scope)
    val moderation = Moderation(this, scope)
    /** O app está na tela. */
    var foreground by mutableStateOf(false)
    private val typingJobs = mutableMapOf<String, Job>()

    /** Canal na tela: suas mensagens chegam já lidas e sem som. */
    var openChannel: String? = null
        set(value) { field = value; value?.let { Push.read(context, it) } }
    /** A conversa na tela está no final. Quem diz é a tela. */
    var atEnd = false
    /** Cargas do histórico por conversa (veja `ChatHistory.kt`). */
    val chatLoads = mutableMapOf<String, Int>()
    private var watched: String? = null

    /** Avisos curtos para a barra inferior (erros e confirmações). */
    val notices = Queue<String>(Queue.BUFFERED)
    fun notify(text: String) { notices.trySend(text) }

    private fun client(url: String): NoxxieApi {
        val session = object : SessionStore {
            override val token get() = this@Store.token
            override fun expired(token: String) {
                scope.launch {
                    if (this@Store.token != token) return@launch
                    forget()
                    notify("Sua sessão expirou. Entre novamente para continuar.")
                }
            }
        }
        val http = OkHttpClient.Builder().callTimeout(60, TimeUnit.SECONDS)
            .apply { if (demo) Demo.interceptor()?.let(::addInterceptor) }.build()
        return NoxxieApi(url, session, http)
    }

    // ---- Sessão ----

    private fun reset() {
        call.end()
        moderation.reset()
        me = null; servers = null; dms = null; friends = null; blocked = emptyList(); ring = null; online = false
        listOf(channels, members, roles, voice, chats, unread, typing, activities).forEach { it.clear() }
        categories.clear()
        readReports.values.forEach { it.cancel() }; readReports.clear(); chatLoads.clear()
        watched = null; openChannel = null; atEnd = false; pushedRing = null; pushed = false
        Push.clear(context)
        api = client(prefs.currentUrl)
        realtime = Realtime(api)
    }

    fun signIn(session: AuthSession) {
        prefs.update(prefs.currentUrl) { it.copy(account = session.user.name, sealedToken = Vault.seal(session.token)) }
        reset()
        token = session.token
        me = session.user
        askDiscordConsent = session.discordConsent
    }

    private fun forget() {
        if (!demo) prefs.update(prefs.currentUrl) { it.copy(sealedToken = null) }
        demo = false
        token = null
        reset()
    }

    private var login: Job? = null
    var loggingIn by mutableStateOf(false); private set
    var loginError by mutableStateOf<String?>(null); private set

    /** Vive no app, e não na tela: o Android pode recriar a tela com o navegador aberto. */
    fun login(activity: Context, flow: suspend BrowserLogin.() -> AuthSession) {
        val previous = login
        cancelLogin()
        loggingIn = true
        login = scope.launch {
            val mine = coroutineContext[Job]
            previous?.join()
            try { signIn(BrowserLogin(activity, this@Store).flow()) }
            catch (error: CancellationException) { throw error }
            catch (error: Exception) { loginError = describe(error) }
            finally { if (login === mine) loggingIn = false }
        }
    }

    private fun cancelLogin() { login?.cancel(); login = null; loggingIn = false; loginError = null }

    fun signOut() = act {
        runCatching { api.logout() }
        forget()
    }

    suspend fun deleteAccount() {
        api.deleteAccount()
        forget()
    }

    /** Se os termos mudaram (409), recarrega a conta para pedir o aceite da versão nova. */
    suspend fun acceptTerms() {
        val version = me?.termsVersion ?: return
        try { me = api.acceptTerms(version) }
        catch (error: ApiException) { if (error.status == 409) me = api.me(); throw error }
    }

    /** Troca de instância; a conta de cada uma continua guardada. */
    fun switchTo(url: String) {
        cancelLogin()
        leavePush()
        prefs.currentUrl = url
        demo = false
        token = prefs.current.sealedToken?.let(Vault::open)
        reset()
    }

    /** Só existe na versão de desenvolvimento: dados de exemplo, sem rede. */
    fun startDemo() {
        cancelLogin()
        demo = true
        reset()
        token = "demo"
    }

    // ---- Notificações push ----

    /** A instância avisa este aparelho com o app fechado; null enquanto não se sabe. */
    var pushReady by mutableStateOf<Boolean?>(null); private set
    private var pushed = false

    /** Uma vez por sessão a cada abertura do app. Falhar não atrapalha: tenta na próxima conexão. */
    private suspend fun registerPush() {
        if (demo || pushed) return
        try { pushReady = Push.register(context, api); pushed = true }
        catch (error: CancellationException) { throw error }
        catch (error: Exception) { Log.w("noxxie", "Notificações não registradas", error) }
    }

    fun pushTokenChanged() { scope.launch { pushed = false; if (signedIn) registerPush() } }

    /** A conta da instância que fica para trás para de avisar este aparelho. */
    private fun leavePush() {
        val registration = prefs.push ?: return
        val old = token ?: return
        if (demo) return
        prefs.push = null
        pushReady = null
        val left = NoxxieApi(prefs.currentUrl, object : SessionStore {
            override val token = old
            override fun expired(token: String) = Unit
        })
        scope.launch { runCatching { left.unregisterPush(registration.token) } }
    }

    // ---- Carga e tempo real ----

    /** Roda enquanto o app está na tela; a conexão aberta é o que deixa a pessoa "online". */
    private suspend fun connect() = coroutineScope {
        val events = async(start = CoroutineStart.UNDISPATCHED) { realtime.events.collect(::receive) }
        val state = async { realtime.status.collect {
            online = demo || it == RealtimeStatus.CONNECTED
            // Sem conexão, o fim do toque não chega: melhor não deixar o aviso preso na tela.
            // As que chegaram por notificação têm prazo e aviso de fim próprios.
            if (!online && ring?.expiresAt == null) ring = null
        } }
        launch { registerPush() }
        quietly { loadAccount() }
        if (demo) Demo.events().forEach { receive(it) }
        else {
            realtime.run()
            events.cancel(); state.cancel()
        }
    }

    /** Mantém a conexão enquanto o app está na tela ou há uma chamada. */
    suspend fun run() {
        snapshotFlow { if (signedIn && (foreground || call.room != null)) api else null }
            .collectLatest { if (it != null) connect() }
    }

    private suspend fun loadAccount() = coroutineScope {
        listOf(
            async { me = api.me() },
            async { loadConfig() },
            async { servers = api.servers() },
            async { loadDms() },
            async { friends = api.friends() },
            async { refreshBlocks() },
            async { moderation.loadOwn() },
            async { api.reads().let { all -> val local = unread.toMap(); unread.clear(); all.forEach { unread[it.channelId] = it.over(local[it.channelId]) } } },
            async { activities.clear(); activities.putAll(api.activities()) },
        ).awaitAll()
        Unit
    }

    suspend fun refreshServers() { servers = api.servers() }
    suspend fun refreshFriends() { friends = api.friends() }
    /** Falha em silêncio: servidor antigo não tem `/blocks`. */
    suspend fun refreshBlocks() {
        try { blocked = api.blocks() }
        catch (error: CancellationException) { throw error }
        catch (error: Exception) { Log.w("noxxie", "Bloqueios não carregados", error) }
    }
    fun isBlocked(userId: String) = blocked.any { it.user.id == userId }
    suspend fun setBlocked(user: User, value: Boolean) {
        api.setBlocked(user.id, value)
        blocked = blocked.filter { it.user.id != user.id }
        if (value) {
            blocked = listOf(BlockedPerson(user, java.time.Instant.now().toString())) + blocked
            refreshFriends()
        }
    }
    private suspend fun loadDms() { dms = api.dms().sortedByDescending { it.lastMessageId?.toLongOrNull() ?: 0 } }
    suspend fun refreshDms() = loadDms()

    fun watch(serverId: String) {
        if (watched != serverId) { watched = serverId; realtime.watch(serverId) }
        act { loadServer(serverId) }
    }

    suspend fun loadServer(id: String) = coroutineScope {
        listOf(
            async { categories.load(id) },
            async { members[id] = api.members(id) },
            async { roles[id] = api.roles(id) },
        ).awaitAll()
        Unit
    }

    suspend fun loadOlder(channelId: String) {
        val log = chats[channelId]?.takeIf { it.hasMore } ?: return
        val first = log.items.firstOrNull { it.delivery == Delivery.SENT } ?: return
        val page = api.messages(channelId, before = first.message.id)
        val now = chats[channelId]?.takeIf { log -> log.items.any { it.message.id == first.message.id } } ?: return
        val known = now.items.map { it.message.id }.toSet()
        chats[channelId] = now.copy(
            items = page.messages.filter { it.id !in known }.map { ChatItem(it) } + now.items, hasMore = page.hasMore,
        )
    }

    fun command(command: RealtimeCommand) = demo || realtime.send(command)

    private suspend fun receive(event: RealtimeEvent) {
        call.receive(event)
        moderation.receive(event)
        when (event) {
            is RealtimeEvent.Ready -> {
                if (status != PresenceStatus.ONLINE) realtime.send(RealtimeCommand.SetPresence(status))
                act { loadAccount() }
                openChannel?.let { act { catchUp(it) } }
            }
            is RealtimeEvent.ServerSnapshot -> {
                voice.clear(); voice.putAll(event.channels)
                event.serverId?.let { if (!demo) act { loadServer(it) } }
            }
            is RealtimeEvent.VoiceParticipants -> voice[event.channelId] = event.participants
            is RealtimeEvent.MessageCreated -> arrived(event)
            is RealtimeEvent.MessageUpdated -> edit(event.message.channelId, event.message.id) { event.message }
            is RealtimeEvent.MessageDeleted -> dropMessage(event.channelId, event.messageId)
            is RealtimeEvent.MessageReactions ->
                edit(event.channelId, event.messageId) { it.copy(reactions = event.reactions) }
            is RealtimeEvent.Typing -> if (event.user.id != me?.id && !isBlocked(event.user.id)) {
                typing[event.channelId] = event.user
                typingJobs.remove(event.channelId)?.cancel()
                typingJobs[event.channelId] = scope.launch { delay(5_000); typing.remove(event.channelId) }
            }
            is RealtimeEvent.ReadUpdated -> unread[event.channelId]?.let {
                val read = it.synced(event.lastReadId, event.unread)
                unread[event.channelId] = read
                if (read.unread == 0) allSeen(event.channelId)
            }
            is RealtimeEvent.DmCreated -> act { loadDms() }
            is RealtimeEvent.FriendsChanged -> act { refreshFriends() }
            is RealtimeEvent.BlocksChanged -> act { refreshBlocks() }
            is RealtimeEvent.ConfigUpdated -> act { loadConfig(); me = api.me() }
            is RealtimeEvent.PlanUpdated -> act { me = api.me() }
            is RealtimeEvent.PresenceUpdated -> {
                members.keys.toList().forEach { id ->
                    members[id] = members.getValue(id).map { if (it.user.id == event.userId) it.copy(status = event.status) else it }
                }
                friends = friends?.let { all ->
                    all.copy(friends = all.friends.map { if (it.user.id == event.userId) it.copy(status = event.status) else it })
                }
            }
            is RealtimeEvent.ActivityUpdated ->
                event.activity?.let { activities[event.userId] = it } ?: activities.remove(event.userId)
            is RealtimeEvent.UserUpdated -> {
                me?.takeIf { it.id == event.user.id }?.let { own ->
                    // O evento traz o perfil público: os campos só da própria conta ficam.
                    me = event.user.copy(
                        email = own.email, language = own.language, plan = own.plan, proUntil = own.proUntil,
                        proSince = own.proSince, proSource = own.proSource, showProBadge = own.showProBadge,
                        tableTipHidden = own.tableTipHidden,
                        proBadgeIn = event.user.proBadgeIn ?: own.proBadgeIn,
                        termsPending = own.termsPending, termsVersion = own.termsVersion, limits = own.limits,
                        avatarBytes = own.avatarBytes.takeIf { event.user.avatar == own.avatar },
                    )
                    // Foto nova: o tamanho dela só vem no `/me`.
                    if (event.user.avatarSource == "upload" && event.user.avatar != own.avatar) scope.launch {
                        val current = api
                        runCatching { current.me() }.onSuccess { if (api === current) me = it }
                    }
                }
                members.keys.toList().forEach { id ->
                    members[id] = members.getValue(id).map { if (it.user.id == event.user.id) it.copy(user = event.user) else it }
                }
            }
            is RealtimeEvent.ChannelCreated -> event.channel.serverId?.let { id ->
                channels[id] = channels[id].orEmpty().filter { it.id != event.channel.id } + event.channel
            }
            is RealtimeEvent.ChannelUpdated -> event.channel.serverId?.let { id ->
                channels[id] = channels[id].orEmpty().map { if (it.id == event.channel.id) event.channel.copy(mute = it.mute, categoryId = event.channel.categoryId ?: it.categoryId) else it }
            }
            is RealtimeEvent.ChannelDeleted ->
                channels[event.serverId] = channels[event.serverId].orEmpty().filter { it.id != event.channelId }
            is RealtimeEvent.ChannelMuted -> setMute(event.serverId, event.channelId, event.mute)
            is RealtimeEvent.ChannelsChanged -> act { categories.load(event.serverId) }
            is RealtimeEvent.CategoriesChanged -> act { categories.load(event.serverId) }
            is RealtimeEvent.CategoryCollapsed -> categories.show(event.serverId, event.categoryId, event.collapsed)
            is RealtimeEvent.MemberJoined -> putMember(event.serverId, event.member)
            is RealtimeEvent.MemberUpdated -> putMember(event.serverId, event.member)
            is RealtimeEvent.MemberLeft ->
                members[event.serverId] = members[event.serverId].orEmpty().filter { it.user.id != event.userId }
            is RealtimeEvent.RolesUpdated -> roles[event.serverId] = event.roles
            is RealtimeEvent.ServerUpdated ->
                servers = servers?.map { if (it.id == event.server.id) event.server.copy(memberCount = it.memberCount, onlineCount = it.onlineCount) else it }
            is RealtimeEvent.ServerDeleted -> removeServer(event.serverId, "${event.serverName} foi excluído.")
            is RealtimeEvent.ServerBanned -> removeServer(event.serverId, "Você foi banido de ${event.serverName}.")
            is RealtimeEvent.ServerLeft -> removeServer(event.serverId, null)
            is RealtimeEvent.VoiceMemberJoined ->
                if (prefs.voiceJoinNotice && event.user.id != me?.id && !isBlocked(event.user.id)) notify("${event.user.name} entrou em ${event.channelName}")
            is RealtimeEvent.VoiceRing ->
                ring = Ring(event.caller, event.serverId, event.serverName, event.channelId, event.channelName)
            is RealtimeEvent.VoiceRingEnded -> {
                if (event.caller.id == ring?.caller?.id) ring = null
                pushedRing?.let { if (event.caller.id == it.caller.id) ringEnded(it.id) }
            }
            is RealtimeEvent.Error -> notify(event.message)
            else -> Unit
        }
    }

    private fun arrived(event: RealtimeEvent.MessageCreated) {
        val message = event.message
        typing.remove(message.channelId)
        val seen = following(message.channelId)
        append(message)
        if (event.serverId == null) act { loadDms() }
        if (message.author.id == me?.id) return
        if (seen) return
        val read = unread[message.channelId] ?: ReadState(message.channelId, event.serverId, "0", 0)
        unread[message.channelId] = read.received(message.id)
        // Com a conversa aberta, quem lê mais acima vê a guia; não toca.
        if (message.channelId == openChannel) return
        val muted = channels[event.serverId]?.firstOrNull { it.id == message.channelId }?.mute != null
        if (prefs.messageSounds && !muted && !isBlocked(message.author.id) && status != PresenceStatus.DND) playSound()
    }

    private fun playSound() {
        runCatching {
            RingtoneManager.getRingtone(context, RingtoneManager.getDefaultUri(RingtoneManager.TYPE_NOTIFICATION))?.play()
        }
    }

    private fun edit(channelId: String, messageId: String, change: (ChatMessage) -> ChatMessage) {
        val log = chats[channelId] ?: return
        chats[channelId] = log.copy(items = log.items.map { if (it.message.id == messageId) it.copy(message = change(it.message)) else it })
    }

    private fun dropMessage(channelId: String, messageId: String) {
        val log = chats[channelId] ?: return
        chats[channelId] = log.copy(items = log.items.filter { it.message.id != messageId }, late = log.late.filter { it.id != messageId })
    }

    private fun putMember(serverId: String, member: ServerMember) {
        members[serverId] = members[serverId].orEmpty().filter { it.user.id != member.user.id } + member
    }

    private fun setMute(serverId: String, channelId: String, mute: ChannelMute?) {
        channels[serverId] = channels[serverId].orEmpty().map { if (it.id == channelId) it.copy(mute = mute) else it }
    }

    private fun removeServer(id: String, notice: String?) {
        servers = servers?.filter { it.id != id }
        channels.remove(id); members.remove(id); roles.remove(id)
        notice?.let(::notify)
    }

    // ---- Ações ----

    /** Executa em segundo plano e mostra o erro, se houver, na barra inferior. */
    fun act(block: suspend () -> Unit): Job = scope.launch { quietly(block) }

    private suspend fun quietly(block: suspend () -> Unit) {
        try { block() }
        catch (error: CancellationException) { throw error }
        catch (error: Exception) { failed(error) }
    }

    /** Cada falha e cada nova tentativa contam, para as telas em espera saberem. */
    var failures by mutableIntStateOf(0); private set
    var attempt by mutableIntStateOf(0); private set

    fun failed(error: Exception) { failures++; notify(describe(error)) }

    fun retry() {
        attempt++
        if (servers == null) act { loadAccount() }
    }

    fun chooseStatus(value: PresenceStatus) {
        status = value
        realtime.send(RealtimeCommand.SetPresence(value))
    }

    fun typing(channelId: String) { realtime.send(RealtimeCommand.Typing(channelId)) }

    private val readReports = mutableMapOf<String, Job>()

    /** Avisa a API até onde a pessoa leu: rolar avança muitas vezes, e só a última posição vai. */
    fun reportRead(channelId: String) {
        if (readReports[channelId]?.isActive == true) return
        val current = api
        readReports[channelId] = scope.launch {
            delay(500)
            readReports.remove(channelId)
            val sent = unread[channelId]?.takeIf { api === current } ?: return@launch
            // Falhar aqui não atrapalha ninguém: a próxima leitura corrige.
            val left = runCatching { current.markRead(channelId, sent.lastReadId) }.getOrNull()?.unread ?: return@launch
            // A conta da API vale se nada mudou enquanto isso.
            if (unread[channelId] == sent) unread[channelId] = sent.copy(unread = left)
        }
    }

    fun send(channelId: String, text: String, gif: GifChoice? = null, files: List<CloudFile> = emptyList(), replyTo: ChatMessage? = null, linkPreview: Boolean = true) {
        val author = me ?: return
        val draft = NewMessage(UUID.randomUUID().toString(), text, gif, files.map { it.id }, replyTo?.id, linkPreview)
        val local = ChatMessage(
            id = draft.clientId, channelId = channelId, clientId = draft.clientId, author = author, content = text,
            createdAt = java.time.Instant.now().toString(),
            replyTo = replyTo?.let { ReplyPreview(it.id, author = it.author, content = it.content, mentions = it.mentions) },
            attachments = files.map { Attachment(it.id, it.name, it.url, it.size, it.contentType, it.width, it.height) } +
                listOfNotNull(gif?.let { Attachment(it.slug, it.title, it.url, 0, "image/gif", it.width, it.height, provider = "klipy") }),
        )
        val log = chats[channelId] ?: ChatLog(loaded = true)
        // A própria mensagem leva ao final.
        chats[channelId] = log.copy(items = log.items + ChatItem(local, Delivery.SENDING, draft), follow = if (log.hasNewer) log.follow else log.follow + 1)
        if (log.hasNewer) act { goToEnd(channelId) }
        deliver(channelId, draft)
    }

    /** Repetir usa o mesmo `clientId`: a API nunca duplica a mensagem. */
    fun deliver(channelId: String, draft: NewMessage) {
        fun mark(change: (ChatItem) -> ChatItem) {
            val log = chats[channelId] ?: return
            chats[channelId] = log.copy(items = log.items.map { if (it.message.clientId == draft.clientId) change(it) else it })
        }
        mark { it.copy(delivery = Delivery.SENDING, refused = null) }
        scope.launch {
            try {
                val sent = api.sendMessage(channelId, draft)
                if (!keepSent(sent)) mark { ChatItem(sent.copy(linkPreview = sent.linkPreview?.keepingFinished(it.message.linkPreview))) }
            } catch (error: CancellationException) {
                throw error
            } catch (error: Exception) {
                val refusal = (error as? ApiException)?.refusal
                val match = (refusal as? Refusal.Filter)?.match
                mark { it.copy(delivery = Delivery.FAILED, refused = match) }
                // O texto volta para o campo, com o motivo; se não couber, a mensagem fica na lista com ele.
                if (match != null) chats[channelId]?.items?.firstOrNull { it.message.clientId == draft.clientId }
                    ?.let { moderation.refused = RefusedText(it.message, match, false, draft.linkPreview) }
                else notify(describe(error))
                if (refusal is Refusal.TimedOut) moderation.timedOut()
            }
        }
    }

    fun react(message: ChatMessage, emoji: String) = act {
        val mine = message.reactions.any { it.emoji == emoji && me?.id in it.users }
        val now = api.react(message.channelId, message.id, emoji, !mine)
        edit(message.channelId, message.id) { it.copy(reactions = now) }
    }

    fun pin(message: ChatMessage) = act {
        val updated = api.pin(message.channelId, message.id, message.pinnedAt == null)
        edit(message.channelId, message.id) { updated }
        notify(if (updated.pinnedAt != null) "Mensagem fixada." else "Mensagem desafixada.")
    }

    fun deleteMessage(message: ChatMessage) = act {
        api.deleteMessage(message.channelId, message.id)
        dropMessage(message.channelId, message.id)
    }

    fun editMessage(message: ChatMessage, text: String) = act {
        try {
            val updated = api.editMessage(message.channelId, message.id, text)
            edit(message.channelId, message.id) { updated }
        } catch (error: ApiException) {
            val refusal = error.refusal as? Refusal.Filter ?: throw error
            moderation.refused = RefusedText(message.copy(content = text), refusal.match, true)
        }
    }

    /** Tira da lista a mensagem recusada que voltou para o campo. */
    fun takeBack(message: ChatMessage) = dropMessage(message.channelId, message.id)

    fun mute(channel: Channel, duration: MuteDuration?) = act {
        val server = channel.serverId ?: return@act
        if (duration == null) { api.unmuteChannel(channel.id); setMute(server, channel.id, null) }
        else setMute(server, channel.id, ChannelMute(api.muteChannel(channel.id, duration).until))
    }

    suspend fun upload(name: String, body: RequestBody) = api.uploadFile(name, body)

    suspend fun openDm(userId: String): String {
        val conversation = api.openDm(userId)
        if (dms.orEmpty().none { it.channel.id == conversation.channel.id }) dms = listOf(conversation) + dms.orEmpty()
        return conversation.channel.id
    }

    fun declineRing() {
        ring?.let { act { declineFromOutside(it) } }
        ring = null
    }

    /** Chamada tocando por notificação. */
    var pushedRing by mutableStateOf<Ring?>(null); private set

    fun ringing(value: Ring) {
        scope.launch {
            pushedRing = value
            delay(value.left().coerceAtLeast(0))
            ringEnded(value.id)
        }
    }

    fun ringEnded(id: String?) {
        scope.launch {
            if (id == null) return@launch
            Push.cancelRing(context, id)
            if (pushedRing?.id == id) pushedRing = null
            if (ring?.id == id) ring = null
        }
    }

    /** O app foi aberto por uma chamada. */
    fun openRing(value: Ring) {
        Push.cancelRing(context, value.id)
        if (!signedIn) return
        if (value.left() <= 0) return notify("A chamada de ${value.caller.name} já terminou.")
        ring = value
    }

    /** Recusa mesmo sem conexão: abre uma só para isso. */
    suspend fun declineFromOutside(value: Ring) {
        ringEnded(value.id)
        val decline = RealtimeCommand.DeclineRing(value.caller.id)
        if (realtime.send(decline) || demo) return
        withTimeoutOrNull(8_000) {
            val once = Realtime(api)
            val connection = scope.launch { once.run() }
            try {
                once.status.first { it == RealtimeStatus.CONNECTED }
                once.send(decline)
                delay(500)
            } finally { connection.cancel() }
        }
    }
    fun closeRing() { ring = null }

    /** Atender acontece fora da navegação; a tela principal vê isto e abre a chamada. */
    var answered by mutableStateOf(false)

    fun answerRing() = act {
        val call = ring ?: return@act
        ring = null
        ringEnded(call.id)
        // Aberto pela notificação, o app ainda está conectando.
        withTimeoutOrNull(10_000) { snapshotFlow { online }.first { it } }
        val room = api.channels(call.serverId).firstOrNull { it.id == call.channelId }
            ?: throw IOException("Esta sala não existe mais.")
        this.call.join(room)
        answered = true
    }

    fun profileChanged(user: User) { me = user }

    // ---- Pro ----

    /** Falha em silêncio: servidor antigo não tem `/config` e as telas usam os padrões. */
    suspend fun loadConfig() { runCatching { api.config() }.onSuccess { config = it } }

    /** Ativa o Pro grátis do beta. Com o beta encerrado (409), recarrega a configuração e repassa o erro. */
    suspend fun startProTrial() {
        try { me = api.startProTrial() }
        catch (error: ApiException) { if (error.status == 409) loadConfig(); throw error }
    }

    private var badgeRevision = 0

    /** Muda o selo na hora e confirma com a API; se falhar, volta como estava. */
    fun setProBadge(show: Boolean? = null, places: List<ProBadgePlace>? = null) {
        val previous = me ?: return
        if (show == null && places == null) return
        val ordered = places?.let(ProBadgePlace::normalized)
        me = previous.copy(showProBadge = show ?: previous.showProBadge, proBadgeIn = ordered?.map { it.id } ?: previous.proBadgeIn)
        val revision = ++badgeRevision
        scope.launch {
            try {
                val user = api.updateProfile(showProBadge = show, proBadgeIn = ordered)
                if (revision == badgeRevision) me = user
            } catch (error: CancellationException) { throw error }
            catch (error: Exception) {
                if (revision == badgeRevision) me = previous
                notify(describe(error))
            }
        }
    }

    // ---- Consultas ----

    fun channel(id: String): Channel? =
        channels.values.firstNotNullOfOrNull { all -> all.firstOrNull { it.id == id } }
            ?: dms?.firstOrNull { it.channel.id == id }?.channel
    fun server(id: String?) = servers?.firstOrNull { it.id == id }
    fun dm(channelId: String) = dms?.firstOrNull { it.channel.id == channelId }
    fun unreadIn(serverId: String) = unread.values.filter { it.serverId == serverId && !muted(it.channelId) }.sumOf { it.unread }
    private fun muted(channelId: String) = channel(channelId)?.mute != null

    /** Só se mexe em cargos abaixo do próprio cargo mais alto. */
    fun below(server: Server, role: Role): Boolean {
        val mine = me?.id ?: return false
        if (server.ownerId == mine) return true
        val held = members[server.id]?.firstOrNull { it.user.id == mine }?.roles.orEmpty()
        return role.position < (roles[server.id].orEmpty().filter { it.id in held }.maxOfOrNull { it.position } ?: 0)
    }

    /** O dono pode tudo; os outros somam os cargos com o @everyone. */
    fun can(serverId: String, permission: Permission): Boolean {
        val mine = me?.id ?: return false
        if (server(serverId)?.ownerId == mine) return true
        val held = members[serverId]?.firstOrNull { it.user.id == mine }?.roles.orEmpty()
        return roles[serverId].orEmpty().any { (it.everyone || it.id in held) && it.allows(permission) }
    }
}

fun describe(error: Throwable): String = when (error) {
    is ApiException -> error.message.orEmpty()
    is java.net.UnknownHostException, is java.net.ConnectException, is java.net.SocketTimeoutException,
    is java.io.InterruptedIOException, is javax.net.ssl.SSLException -> "Não foi possível conectar. Confira sua internet."
    is IOException -> error.message ?: "Não foi possível conectar. Confira sua internet."
    else -> "Não foi possível concluir a operação."
}
