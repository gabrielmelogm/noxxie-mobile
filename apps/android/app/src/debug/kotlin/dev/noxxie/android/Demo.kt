package dev.noxxie.android

import dev.noxxie.api.*
import java.time.Instant
import java.time.temporal.ChronoUnit
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.contentOrNull
import okhttp3.Interceptor
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.Protocol
import okhttp3.Response
import okhttp3.ResponseBody.Companion.toResponseBody
import okio.Buffer

/** Responde à API com dados de exemplo, sem rede. O app usa o mesmo caminho de sempre. */
object Demo {
    const val AVAILABLE = true

    private fun ago(minutes: Long) = Instant.now().minus(minutes, ChronoUnit.MINUTES).toString()
    private fun user(id: String, name: String, bio: String = "", banner: String = "brand") = User(id, name, bio = bio, banner = banner)
    private val levi = user("u0", "Levi", "Telas, trilhas e café coado.").copy(email = "levi@exemplo.com", pronouns = "ele/dele")
    private val ana = user("u1", "Ana Souza", "Design de produto. Falo de acessibilidade até no almoço.", "green")
    private val bruno = user("u2", "Bruno Lima", banner = "amber")
    private val carla = user("u3", "Carla Mendes", "Organizo as chamadas de sexta.", "red")
    private val diego = user("u4", "Diego Rocha", banner = "graphite")
    private val elisa = user("u5", "Elisa Prado")
    private val felipe = user("u6", "Felipe Torres")
    private val gabi = user("u7", "Gabi Nunes", banner = "green")
    private val hugo = user("u8", "Hugo Alves")
    private val isabela = user("u9", "Isabela Rocha")
    private val everybody = listOf(levi, ana, bruno, carla, diego, elisa, felipe, gabi, hugo, isabela)

    private val servers = listOf(
        Server("s1", "Estúdio Norte", "u0", description = "Design e código, todo dia às 10h.", memberCount = 9, onlineCount = 6),
        Server("s2", "Clube do Livro", "u7", description = "Um livro por mês.", memberCount = 28, onlineCount = 9),
        Server("s3", "Time Interno", "u2", memberCount = 14, onlineCount = 3),
    )
    private var channels = listOf(
        Channel("c1", "s1", "avisos", ChannelType.TEXT), Channel("c2", "s1", "geral", ChannelType.TEXT),
        Channel("c3", "s1", "reunião-diária", ChannelType.TEXT), Channel("c4", "s1", "design", ChannelType.TEXT, private = true),
        Channel("c5", "s1", "random", ChannelType.TEXT, mute = ChannelMute()),
        Channel("v1", "s1", "Sala de reunião", ChannelType.VOICE, tableMode = false), Channel("v2", "s1", "Foco", ChannelType.VOICE),
        Channel("v3", "s1", "Bate-papo", ChannelType.VOICE),
    )
    private var categories = emptyList<ChannelCategory>()
    private val roles = listOf(
        Role("r1", "Coordenação", 0xD4F542, 3, 4095), Role("r2", "Design", 0x5DD38E, 2, 136),
        Role("r3", "Código", 0xF0B232, 1, 8), Role("s1", "@everyone", null, 0, 8, true),
    )
    private val members = listOf(
        ServerMember(levi, true, listOf("r1"), PresenceStatus.ONLINE, ago(400_000)),
        ServerMember(ana, false, listOf("r2"), PresenceStatus.ONLINE, ago(390_000)),
        ServerMember(bruno, false, listOf("r3"), PresenceStatus.IDLE, ago(380_000)),
        ServerMember(carla, false, listOf("r2"), PresenceStatus.ONLINE, ago(300_000)),
        ServerMember(diego, false, listOf("r3"), PresenceStatus.DND, ago(290_000)),
        ServerMember(elisa, false, emptyList(), PresenceStatus.ONLINE, ago(200_000)),
        ServerMember(felipe, false, emptyList(), PresenceStatus.OFFLINE, ago(100_000)),
    )
    private var filter = ServerFilter(true, listOf("otário", "spoiler"), listOf("site-falso.com"), listOf("r1"), emptyList())
    private var timeouts = ServerTimeouts(
        listOf(ServerTimeout("t1", felipe, ana, "Insistiu em propaganda no geral", 86_400, ago(300), ago(300 - 1440))),
        listOf(ServerTimeout("t0", diego, levi, "Spam", 3_600, ago(9000), ago(8940))),
    )
    private var nextId = 1000L
    private var blocked = emptyList<BlockedPerson>()
    private fun msg(channel: String, author: User, minutes: Long, text: String, build: ChatMessage.() -> ChatMessage = { this }) =
        ChatMessage("${nextId++}", channel, "k$nextId", author, text, ago(minutes)).build()

    /** Imagens e vídeo de exemplo que vêm no próprio app: `mediaUrl` deixa o endereço como está. */
    private fun sample(name: String) = "android.resource://dev.noxxie.android/$name"
    private fun photo(id: String, name: String, picture: String) = Attachment(id, name, sample("drawable/$picture"), 1_840_000, "image/jpeg", 400, 300)
    private val video = Attachment("v1", "abertura.mp4", sample("raw/demo_video"), 4_200_000, "video/mp4", 640, 360)
    private val previews = listOf(
        LinkPreview("https://www.youtube.com/watch?v=jNQXAC9IVRw", "youtube.com", LinkKind.VIDEO, "Me at the zoo", image = LinkImage(sample("drawable/demo_trilha"), 1280, 720),
            author = LinkAuthor("jawed"), duration = 19.0, player = "/api/embed/youtube/jNQXAC9IVRw"),
        LinkPreview("https://exemplo.com/acessibilidade", "exemplo.com", LinkKind.ARTICLE, "Contraste não é detalhe: um guia para revisar telas", "O que conferir antes de chamar uma tela de pronta.", LinkImage(sample("drawable/demo_quadro"), 1200, 630)),
        LinkPreview("https://x.com/exemplo/status/1", "x.com", LinkKind.POST, description = "Lançamos a versão nova hoje. Obrigado a quem testou!", author = LinkAuthor("Clube do Livro", "@exemplo"), publishedAt = ago(3000)),
        LinkPreview("https://intranet.exemplo.com/pauta", "intranet.exemplo.com"),
    )
    private val uploads = mutableMapOf<String, CloudFile>()

    private val messages = listOf(
        msg("c2", felipe, 1500, "Deixei a pauta da semana no doc do time."),
        msg("c2", levi, 1490, "Valeu, Felipe. Amanhã eu fixo aqui."),
        msg("c2", carla, 62, "Bom dia, pessoal. A pauta de hoje está **fixada** na conversa.") {
            copy(reactions = listOf(Reaction("☀️", 4, listOf("u0", "u1", "u2", "u4")), Reaction("📌", 1, listOf("u5"))), pinnedAt = ago(60))
        },
        msg("c2", carla, 61, "Quem puder, entra na Sala de reunião às 10h."),
        msg("c2", levi, 55, "Bom dia! Entro na sala às 10h.") { copy(replyTo = ReplyPreview(id, author = carla, content = "Quem puder, entra na Sala de reunião às 10h.")) },
        msg("c2", bruno, 30, "<@u0> consegue revisar o PR do convite antes da call?") { copy(mentions = listOf(levi)) },
        msg("c2", ana, 22, "Subi as telas novas de configurações em design. Feedback até sexta, por favor.") {
            copy(reactions = listOf(Reaction("👍", 2, listOf("u2", "u3"))),
                attachments = listOf(Attachment("a1", "telas-configuracoes.pdf", "/api/files/a1/telas.pdf", 2_400_000, "application/pdf")))
        },
        msg("c2", gabi, 20, "Fotos da trilha de domingo") {
            copy(attachments = listOf(photo("p1", "trilha.jpg", "demo_trilha"), video, photo("p2", "mapa.jpg", "demo_quadro"), photo("p3", "cafe.jpg", "demo_cafe"), photo("p4", "chegada.jpg", "demo_trilha")))
        },
        msg("c2", bruno, 18, "A abertura ficou assim") { copy(attachments = listOf(video.copy(id = "v2"))) },
        msg("c2", carla, 16, "Olhem este: ${previews[0].url}") { copy(linkPreview = previews[0]) },
        msg("c2", ana, 14, previews[1].url) { copy(linkPreview = previews[1]) },
        msg("c2", elisa, 12, previews[2].url) { copy(linkPreview = previews[2]) },
        msg("c2", felipe, 10, "A pauta: ${previews[3].url}") { copy(linkPreview = previews[3]) },
        msg("c2", bruno, 8, "Vejam o que decidiram\n\n↪ Mensagem encaminhada:\nFechamos a paleta nova.") {
            copy(forwarded = ForwardedMessage("Vejam o que decidiram", "Fechamos a paleta nova.", author = ana, sentAt = ago(200), origin = ForwardOrigin("private"),
                attachments = listOf(Attachment("a9", "paleta.png", "", deleted = true))))
        },
        msg("c2", diego, 4, "Alguém sabe se a reunião de sexta foi mantida?"),
        msg("d1", ana, 1460, "Oi! Você vai conseguir apresentar as telas novas amanhã?"),
        msg("d1", levi, 1450, "Vou sim. Só falta fechar a parte de convites."),
        msg("d1", ana, 25, "Ficou ótima a apresentação. Me manda o link do canvas?") { copy(reactions = listOf(Reaction("💜", 1, listOf("u0")))) },
        msg("d1", ana, 24, "Quero mostrar pro pessoal do Clube do Livro também"),
        msg("d1", ana, 23, "Pode ser o link público mesmo, sem pressa"),
        msg("d2", bruno, 80, "Te mandei o PR"), msg("d2", bruno, 79, "Quando puder dá uma olhada"),
        msg("d3", carla, 1600, "Valeu!"), msg("d4", levi, 1700, "combinado"), msg("d5", felipe, 5000, "Até amanhã"),
    ).let { all ->
        // Como na API: id maior é mensagem mais nova.
        val ids = all.map { it.id }
        all.sortedBy { Instant.parse(it.createdAt) }.mapIndexed { i, message -> message.copy(id = ids[i]) }.toMutableList()
    }
    private val dmPeople = listOf("d1" to ana, "d2" to bruno, "d3" to carla, "d4" to diego, "d5" to felipe)
    private fun dms() = dmPeople.map { (id, person) ->
        val last = messages.last { it.channelId == id }
        DirectConversation(Channel(id, null, "", ChannelType.DM), person, last.id, MessagePreview(last.id, last.author.id, last.content, last.createdAt))
    }
    private var friends = Friends(
        listOf(ana to PresenceStatus.ONLINE, carla to PresenceStatus.ONLINE, diego to PresenceStatus.DND, elisa to PresenceStatus.ONLINE,
            bruno to PresenceStatus.IDLE, felipe to PresenceStatus.OFFLINE).map { Friend(it.first, it.second, ago(90_000)) },
        listOf(FriendRequest(isabela, ago(200))), listOf(FriendRequest(hugo, ago(1500))),
    )
    private fun invite(code: String = "7c1f0d7e-2a51-4e7c-9b1e-5a3f2f6f9a10", server: Server = servers[0]) =
        Invite(code, "https://app.noxxie.io/?invite=$code", Instant.now().plus(7, ChronoUnit.DAYS).toString(), null, 3, server)

    fun events(): List<RealtimeEvent> = listOf(
        RealtimeEvent.ServerSnapshot("s1", mapOf(
            "v1" to listOf(VoiceParticipant("p1", ana, false, deafened = false, camera = false), VoiceParticipant("p3", carla, true, deafened = false),
                VoiceParticipant("p4", diego, false, deafened = false, screen = true)),
            "v2" to listOf(VoiceParticipant("p6", felipe, true, deafened = true)),
        )),
        RealtimeEvent.Typing("c2", elisa),
    )

    private fun preview(url: String) = previews.firstOrNull { it.url == url } ?: LinkPreview(url, url.substringAfter("://").substringBefore('/').removePrefix("www."))

    private inline fun <reified T> json(value: T) = NoxxieJson.encodeToString(value)

    fun interceptor(): Interceptor? = Interceptor { chain ->
        val request = chain.request()
        val path = request.url.encodedPath.removePrefix("/api/").split('/')
        val input = request.body?.let { body -> runCatching { NoxxieJson.parseToJsonElement(Buffer().also(body::writeTo).readUtf8()) as JsonObject }.getOrNull() }
        fun field(name: String) = (input?.get(name) as? JsonPrimitive)?.contentOrNull ?: request.url.queryParameter(name)
        if (request.method == "PUT" && path.last() == "filter" && input != null) filter = NoxxieJson.decodeFromJsonElement(ServerFilter.serializer(), input)
        val files = (input?.get("files") as? JsonArray)?.mapNotNull { (it as? JsonPrimitive)?.contentOrNull }.orEmpty()
        val forward = input?.takeIf { path.last() == "forward" }?.let { NoxxieJson.decodeFromJsonElement(ForwardRequest.serializer(), it) }
        val body = answer(request.method, path, ::field, request.url.queryParameter("q").orEmpty(), files, request.body?.contentLength() ?: 0, forward)
        Response.Builder().request(request).protocol(Protocol.HTTP_1_1).code(if (body == null) 404 else 200).message("")
            .body((body ?: """{"error":"Não disponível na demonstração."}""").toResponseBody("application/json".toMediaType())).build()
    }

    @Synchronized
    private fun answer(method: String, path: List<String>, field: (String) -> String?, q: String, files: List<String>, size: Long, forward: ForwardRequest? = null): String? {
        val route = "$method ${path.joinToString("/") { if (it.matches(Regex("[a-z-]+"))) it else "*" }}"
        val id = path.getOrElse(1) { "" }
        fun message(change: (ChatMessage) -> ChatMessage): ChatMessage {
            val index = messages.indexOfFirst { it.id == path[3] }
            return change(messages[index]).also { messages[index] = it }
        }
        return when (route) {
            "GET me" -> json(levi)
            "PATCH me" -> json(levi.copy(name = field("name") ?: levi.name, pronouns = field("pronouns") ?: levi.pronouns, bio = field("bio") ?: levi.bio, banner = field("banner") ?: levi.banner))
            "PUT me/avatar" -> json(levi.copy(avatar = "/api/files/demo/avatar.webp", avatarSource = "upload", avatarBytes = 38_912))
            "DELETE me/avatar" -> json(levi)
            "GET servers" -> json(servers)
            "POST servers" -> json(invite(server = servers[0]))
            "GET servers/*/channels" -> json(if (id == "s1") channels else listOf(Channel("x1", id, "geral", ChannelType.TEXT), Channel("x2", id, "Sala geral", ChannelType.VOICE)))
            "POST servers/*/channels" -> Channel("n${nextId++}", id, field("name")!!, if (field("type") == "voice") ChannelType.VOICE else ChannelType.TEXT, private = field("private") == "true", categoryId = field("categoryId"))
                .also { channels = channels + it }.let { json(it) }
            "PUT channels/*/table-mode", "DELETE channels/*/table-mode" -> channels.first { it.id == id }.copy(tableMode = method == "PUT")
                .also { now -> channels = channels.map { if (it.id == id) now else it } }.let { json(it) }
            "GET servers/*/categories" -> json(if (id == "s1") categories else emptyList())
            "POST servers/*/categories" -> ChannelCategory("k${nextId++}", id, field("name")!!, field("private") == "true")
                .also { categories = categories + it }.let { json(it) }
            "PATCH categories/*" -> categories.first { it.id == id }.let { it.copy(name = field("name") ?: it.name) }
                .also { now -> categories = categories.map { if (it.id == id) now else it } }.let { json(it) }
            "GET categories/*/access" -> json(ChannelAccess(categories.first { it.id == id }.private, emptyList(), emptyList()))
            "DELETE categories/*" -> {
                channels = channels.filter { it.categoryId != id || field("channels") != "delete" }.map { if (it.categoryId == id) it.copy(categoryId = null) else it }
                categories = categories.filter { it.id != id }; ""
            }
            "PUT categories/*/collapse", "DELETE categories/*/collapse" -> { categories = categories.map { if (it.id == id) it.copy(collapsed = method == "PUT") else it }; "" }
            "POST servers/*/channels/move" -> {
                val move = if (field("type") == "category") ChannelMove.OfCategory(field("id")!!, field("beforeId")) else ChannelMove.OfChannel(field("id")!!, field("categoryId"), field("beforeId"))
                ChannelLayout(channels, categories).apply(move).let { channels = it.channels; categories = it.categories }; ""
            }
            "PATCH channels/*" -> json(channels.first { it.id == id }.copy(name = field("name")!!))
            "GET channels/*/access" -> json(ChannelAccess(id == "c4", listOf("r2"), listOf("u2")))
            "PUT channels/*/access" -> json(ChannelAccess(field("private") == "true", emptyList(), emptyList()))
            "PUT channels/*/mute" -> json(ChannelMuteEntry(id, "s1"))
            "GET servers/*/members" -> json(members)
            "GET servers/*/roles" -> json(roles)
            "POST servers/*/roles" -> json(Role("r${nextId++}", "novo cargo", null, 1, 0))
            "PATCH servers/*/roles/*" -> json(roles.first { it.id == path[3] }.let { it.copy(name = field("name") ?: it.name, color = field("color")?.toInt() ?: it.color, permissions = field("permissions")?.toLong() ?: it.permissions) })
            "GET servers/*/filter", "PUT servers/*/filter" -> json(filter)
            "POST servers/*/filter/test" -> field("content").orEmpty().lowercase().let { text ->
                """{"matches":${json(filter.words.filter { it in text }.map { FilterMatch(FilterKind.WORD, it) } + filter.links.filter { it in text }.map { FilterMatch(FilterKind.LINK, it) })}}"""
            }
            "GET me/timeouts" -> "[]"
            "GET servers/*/timeouts" -> json(timeouts)
            "PUT servers/*/timeouts/*" -> {
                val seconds = field("durationSeconds")!!.toInt()
                val given = ServerTimeout("t${nextId++}", everybody.first { it.id == path[3] }, levi, field("reason")!!, seconds, ago(0), Instant.now().plusSeconds(seconds.toLong()).toString())
                timeouts = timeouts.copy(active = listOf(given) + timeouts.active)
                json(OwnTimeout(id, "Estúdio Norte", given.reason, given.createdAt, given.expiresAt))
            }
            "DELETE servers/*/timeouts/*" -> {
                val (ended, active) = timeouts.active.partition { it.user.id == path[3] }
                timeouts = ServerTimeouts(active, ended.map { it.copy(endedAt = ago(0), endedBy = levi) } + timeouts.history)
                ""
            }
            "GET servers/*/bans" -> json(listOf(Ban(user("u20", "Rafael Couto"), "Spam no chat", ago(9000))))
            "GET servers/*/invite" -> json(invite())
            "GET servers/*/invites" -> json(listOf(
                ServerInvite("a1b2", "https://app.noxxie.io/?invite=a1b2", ago(3000), Instant.now().plus(5, ChronoUnit.DAYS).toString(), 10, 3, ana),
                ServerInvite("c3d4", "https://app.noxxie.io/?invite=c3d4", ago(9000), null, null, 12, levi)))
            "POST servers/*/invites" -> json(ServerInvite("e5f6", "https://app.noxxie.io/?invite=e5f6", ago(0), null, null, 0, levi))
            "PATCH servers/*" -> json(servers[0])
            "GET invites/*" -> json(invite(id, servers[1]))
            "POST invites/*/join" -> json(servers[1])
            "GET channels/*/messages" -> {
                val all = messages.filter { it.channelId == id && it.id.toLong() < (field("before")?.toLong() ?: Long.MAX_VALUE) && it.id.toLong() > (field("after")?.toLong() ?: 0) }
                val limit = field("limit")?.toInt() ?: 50
                json(MessagePage(if (field("after") != null) all.take(limit) else all.takeLast(limit), all.size > limit))
            }
            "POST channels/*/messages" -> msg(id, levi, 0, field("content").orEmpty()) {
                copy(clientId = field("clientId")!!, attachments = files.mapNotNull(uploads::get).map { Attachment(it.id, it.name, it.url, it.size, it.contentType, it.width, it.height) },
                    linkPreview = LinkPreview.firstLink(content)?.takeIf { field("linkPreview") != "false" }?.let(::preview))
            }.also { messages += it }.let { json(it) }
            "PATCH channels/*/messages/*" -> json(message { it.copy(content = field("content")!!, editedAt = ago(0), forwarded = it.forwarded?.copy(comment = field("content")!!)) })
            "POST channels/*/messages/*/forward" -> json(ForwardResults(forward?.destinations.orEmpty().map { target ->
                val source = messages.first { it.id == path[3] }
                val comment = forward?.comment.orEmpty()
                val from = channels.firstOrNull { it.id == id }
                val copy = source.forwarded?.copy(comment = comment) ?: ForwardedMessage(comment, source.content, source.mentions, source.attachments, source.author, source.createdAt,
                    origin = if (from == null) ForwardOrigin("direct", id, messageId = source.id) else ForwardOrigin("channel", id, from.name, "s1", "Estúdio Norte", source.id))
                ForwardResult(target.channelId, msg(target.channelId, levi, 0, comment.ifEmpty { "↪ Mensagem encaminhada" }) { copy(clientId = target.clientId, forwarded = copy) }.also { messages += it })
            }))
            "DELETE channels/*/messages/*" -> { messages.removeAll { it.id == path[3] }; "" }
            "POST channels/*/messages/*/report", "POST users/*/report" -> ""
            "GET blocks" -> json(blocked)
            "PUT blocks/*" -> { blocked = blocked + BlockedPerson(everybody.first { it.id == id }, ago(0)); "" }
            "DELETE blocks/*" -> { blocked = blocked.filter { it.user.id != id }; "" }
            "PUT channels/*/messages/*/pin" -> json(message { it.copy(pinnedAt = ago(0)) })
            "DELETE channels/*/messages/*/pin" -> json(message { it.copy(pinnedAt = null) })
            "PUT channels/*/messages/*/reactions/*", "DELETE channels/*/messages/*/reactions/*" -> {
                val emoji = java.net.URLDecoder.decode(path[5], "UTF-8")
                json(message { m ->
                    val mine = m.reactions.firstOrNull { it.emoji == emoji }
                    val users = if (method == "PUT") mine?.users.orEmpty() + "u0" else mine?.users.orEmpty() - "u0"
                    val now = Reaction(emoji, users.size, users)
                    m.copy(reactions = (if (mine == null) m.reactions + now else m.reactions.map { if (it.emoji == emoji) now else it }).filter { it.count > 0 })
                }.reactions)
            }
            "GET channels/*/pins" -> json(messages.filter { it.channelId == id && it.pinnedAt != null })
            "GET reads" -> json(listOf(ReadState("c1", "s1", "0", 2), ReadState("c2", "s1", "1004", 3), ReadState("x1", "s2", "0", 4), ReadState("d2", null, "0", 2))
                .map { state -> state.copy(firstUnreadId = messages.filter { it.channelId == state.channelId && it.author.id != "u0" }.takeLast(state.unread).firstOrNull()?.id) })
            "POST channels/*/read" -> json(ReadMark(id, field("messageId")!!))
            "GET dms" -> json(dms())
            "POST dms" -> json(dms().firstOrNull { it.user.id == field("userId") } ?: dms().first())
            "GET friends" -> json(friends)
            "POST friends/requests" -> json(FriendshipResult(Friendship.OUTGOING))
            "POST friends/requests/*/accept" -> {
                friends = friends.copy(friends = friends.friends + Friend(isabela, PresenceStatus.ONLINE, ago(0)), incoming = emptyList())
                json(FriendshipResult(Friendship.FRIENDS))
            }
            "DELETE friends/*" -> { friends = Friends(friends.friends.filter { it.user.id != id }, friends.incoming.filter { it.user.id != id }, friends.outgoing.filter { it.user.id != id }); "" }
            "GET users/*/profile" -> everybody.first { it.id == id }.let { person ->
                json(UserProfile(person, ago(400_000), listOf(MutualServer("s1", "Estúdio Norte", "u0", roles = roles.take(1))),
                    if (friends.friends.any { it.user.id == id }) Friendship.FRIENDS else Friendship.NONE,
                    members.firstOrNull { it.user.id == id }?.status))
            }
            "GET activities" -> json(mapOf("u5" to Activity("listening", "Clube da Esquina", "Milton Nascimento")))
            "GET search" -> json(SearchResults(
                channels.filter { it.name.contains(q, true) }.map { ChannelHit(it.id, "s1", "Estúdio Norte", it.name, it.type) },
                everybody.filter { it.id != "u0" && it.name.contains(q, true) },
                messages.filter { it.channelId == "c2" && it.content.contains(q, true) }.map { MessageHit(it.id, "c2", "geral", "s1", "Estúdio Norte", it.author, it.content, it.createdAt, it.mentions) },
                directMessages = messages.mapNotNull { found -> dmPeople.firstOrNull { it.first == found.channelId }?.second?.takeIf { found.content.contains(q, true) }?.let { DirectMessageHit(found.id, found.channelId, it, found.author, found.content, found.createdAt) } }))
            "GET link-preview" -> json(preview(field("url")!!))
            "POST files" -> {
                val name = field("name")!!
                val type = java.net.URLConnection.guessContentTypeFromName(name) ?: "application/octet-stream"
                val url = when (type.substringBefore('/')) { "image" -> sample("drawable/demo_trilha"); "video" -> sample("raw/demo_video"); else -> "/api/files/demo/arquivo" }
                json(CloudFile("up${nextId++}", name, url, size, type, createdAt = ago(0)).also { uploads[it.id] = it })
            }
            "GET files" -> json(FileGallery(listOf(
                CloudFile("f1", "roteiro-sexta.pdf", "/api/files/f1/roteiro.pdf", 240_000, "application/pdf", createdAt = ago(500)),
                CloudFile("f2", "planilha-custos.xlsx", "/api/files/f2/planilha.xlsx", 88_000, "application/vnd.ms-excel", createdAt = ago(4000)),
                CloudFile("f3", "reuniao.mp3", "/api/files/f3/reuniao.mp3", 9_800_000, "audio/mpeg", createdAt = ago(9000))), 327_155_712, 1_073_741_824, 15_728_640))
            "GET discord" -> json(DiscordStatus(true, true, DiscordAccount("1", "levi.dev", "Levi", shareActivity = true, canListGuilds = true, presenceSeen = true)))
            "GET servers/*/discord" -> json(DiscordServer(true, listOf(DiscordGuild("g1", "Comunidade Kotlin", available = true, channels = listOf(
                DiscordChannel("x1", "geral", "Conversas", true, DiscordImport("c2", "s1", "g1", "x1", "geral", "done", "idle", 1240)),
                DiscordChannel("x2", "ajuda", "Conversas", true), DiscordChannel("x3", "moderação", "Equipe"))))))
            "GET discord/guilds" -> json(listOf(DiscordGuildOption("g1", "Comunidade Kotlin", botInstalled = true), DiscordGuildOption("g2", "RPG de quinta")))
            else -> if (method == "DELETE" || method == "POST" || method == "PUT" || method == "PATCH") "" else null
        }
    }
}
