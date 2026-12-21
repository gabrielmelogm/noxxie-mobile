package dev.noxxie.api

import kotlin.test.AfterTest
import kotlin.test.BeforeTest
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFailsWith
import kotlin.test.assertIs
import kotlin.test.assertNull
import kotlin.test.assertTrue
import kotlin.time.Duration.Companion.seconds
import kotlinx.coroutines.CoroutineStart
import kotlinx.coroutines.async
import kotlinx.coroutines.flow.filter
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.flow.take
import kotlinx.coroutines.flow.toList
import kotlinx.coroutines.launch
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withTimeout
import mockwebserver3.MockResponse
import mockwebserver3.MockWebServer
import okhttp3.RequestBody.Companion.toRequestBody
import okhttp3.Response
import okhttp3.WebSocket
import okhttp3.WebSocketListener

private const val USER = """{"id":"u1","name":"Ana","pronouns":"","bio":"","banner":"brand","avatar":null,"avatarSource":null}"""
private const val MESSAGE =
    """{"id":"9007199254740993","channelId":"c1","clientId":"k1","author":$USER,"content":"Olá","createdAt":"2026-12-16T12:00:00Z"}"""

class ApiTest {
    private val server = MockWebServer()
    private val session = object : SessionStore {
        override var token: String? = "t".repeat(64)
        override fun expired(token: String) { if (this.token == token) this.token = null }
    }
    private lateinit var api: NoxxieApi

    @BeforeTest fun start() {
        server.start()
        api = NoxxieApi(server.url("/api").toString(), session)
    }
    @AfterTest fun stop() = server.close()

    private fun reply(body: String = "", code: Int = 200, vararg headers: String) =
        server.enqueue(MockResponse(code, okhttp3.Headers.headersOf(*headers), body))

    @Test fun `envia mensagem sem campos vazios`() = runBlocking {
        reply(MESSAGE, 201)
        val sent = api.sendMessage("c1", NewMessage("k1", "Olá"))
        val request = server.takeRequest()
        assertEquals("/api/channels/c1/messages", request.target)
        assertEquals("Bearer ${"t".repeat(64)}", request.headers["Authorization"])
        assertEquals("""{"clientId":"k1","content":"Olá"}""", request.body?.utf8())
        assertEquals(9007199254740993, sent.id.toLong())
        assertTrue(sent.attachments.isEmpty())
    }

    @Test fun `PATCH distingue ausente de nulo`() = runBlocking {
        val role = """{"id":"r","name":"Mod","color":null,"position":1,"permissions":80,"everyone":false}"""
        reply(role); reply(role)
        val updated = api.updateRole("s", "r", color = Change(null))
        api.updateRole("s", "r", name = "Mod")
        assertEquals("""{"color":null}""", server.takeRequest().body?.utf8())
        assertEquals("""{"name":"Mod"}""", server.takeRequest().body?.utf8())
        assertTrue(updated.allows(Permission.BAN_MEMBERS) && !updated.allows(Permission.MANAGE_SERVER))
    }

    @Test fun `codifica emoji, arquivo e corpo vazio`() = runBlocking {
        reply("[]"); reply("", 204)
        reply("""{"id":"f","name":"a b.png","url":"/api/files/f/a%20b.png","size":3,"contentType":"image/png","width":1,"height":1,"createdAt":"2026-12-16T12:00:00Z"}""", 201)
        api.react("c", "1", "👍", add = true)
        api.deleteMessage("c", "1")
        val file = api.uploadFile("a b.png", byteArrayOf(1, 2, 3).toRequestBody())
        val react = server.takeRequest()
        assertEquals("PUT /api/channels/c/messages/1/reactions/%F0%9F%91%8D", "${react.method} ${react.target}")
        assertEquals("DELETE", server.takeRequest().method)
        val upload = server.takeRequest()
        assertEquals("a b.png", upload.url.queryParameter("name"))
        assertEquals("3", upload.headers["Content-Length"])
        assertEquals(server.url("/api/files/f/a%20b.png").toString(), api.mediaUrl(file.url))
    }

    @Test fun `entra por convite`() = runBlocking {
        reply("""{"id":"s","name":"Casa","ownerId":"u1","icon":null,"description":""}""")
        assertEquals("Casa", api.joinInvite("abc").name)
        val request = server.takeRequest()
        assertEquals("POST /api/invites/abc/join", "${request.method} ${request.target}")
    }

    @Test fun `erros trazem a mensagem, a espera e derrubam a sessão`() = runBlocking {
        reply("""{"error":"Espere."}""", 429, "Retry-After", "7")
        reply("""{"error":"Entre na sua conta."}""", 401)
        val limited = assertFailsWith<ApiException> { api.gifs() }
        assertEquals(Triple(429, "Espere.", 7), Triple(limited.status, limited.message, limited.retryAfter))
        assertEquals(401, assertFailsWith<ApiException> { api.me() }.status)
        assertNull(session.token)
    }

    @Test fun `ICE aceita texto ou lista e tipos novos não quebram`() = runBlocking {
        reply("""{"iceServers":[{"urls":"stun:a"},{"urls":["turn:b","turns:c"],"username":"u","credential":"p"}]}""")
        reply("""[{"id":"c","serverId":"s","name":"x","type":"forum","source":"local","readOnly":false,"private":false,"novo":1}]""")
        assertEquals(listOf(listOf("stun:a"), listOf("turn:b", "turns:c")), api.voiceConfig().iceServers.map { it.urls })
        assertEquals(ChannelType.UNKNOWN, api.channels("s").single().type)
    }

    @Test fun `eventos conhecidos e desconhecidos`() {
        val created = decodeEvent("""{"type":"message.created","message":$MESSAGE,"serverId":"s","channelType":"text"}""")
        assertEquals("Ana", assertIs<RealtimeEvent.MessageCreated>(created).message.author.name)
        val left = decodeEvent("""{"type":"voice.left","channelId":"c","reason":"disconnected","by":$USER}""")
        assertEquals("u1", assertIs<RealtimeEvent.VoiceLeft>(left).by?.id)
        assertIs<RealtimeEvent.FriendsChanged>(decodeEvent("""{"type":"friends.changed"}"""))
        assertEquals("algo.novo", assertIs<RealtimeEvent.Unknown>(decodeEvent("""{"type":"algo.novo","x":1}""")).type)
    }

    /** Um "servidor" que anota o que recebe e responde `ready` ao `authenticate`. */
    private fun socket(received: MutableList<String>, afterWatch: (WebSocket) -> Unit) =
        MockResponse.Builder().webSocketUpgrade(object : WebSocketListener() {
            override fun onMessage(webSocket: WebSocket, text: String) {
                synchronized(received) { received += text }
                if ("authenticate" in text) webSocket.send("""{"type":"ready","peerId":"p1","resume":"prova"}""")
                if ("server.watch" in text) afterWatch(webSocket)
            }
            override fun onClosing(webSocket: WebSocket, code: Int, reason: String) { webSocket.close(1000, null) }
        }).build()

    @Test fun `tempo real autentica, retoma após 1012 e para quando a sessão expira`() = runBlocking {
        val first = mutableListOf<String>()
        val second = mutableListOf<String>()
        server.enqueue(socket(first) { it.close(1012, "API reiniciando") })
        server.enqueue(socket(second) { it.send("""{"type":"session.expired"}""") })
        val realtime = Realtime(api)
        realtime.watch("s1")
        withTimeout(10.seconds) {
            val ready = async(start = CoroutineStart.UNDISPATCHED) {
                realtime.events.filter { it is RealtimeEvent.Ready }.take(2).toList()
            }
            realtime.run()
            assertEquals(2, ready.await().size)
        }
        val token = "t".repeat(64)
        assertEquals("""{"type":"authenticate","token":"$token"}""", first[0])
        assertEquals("""{"type":"server.watch","serverId":"s1"}""", first[1])
        assertEquals("""{"type":"authenticate","token":"$token","resume":{"peerId":"p1","proof":"prova"}}""", second[0])
        assertEquals(RealtimeStatus.OFFLINE, realtime.status.value)
        assertNull(session.token)
    }

    @Test fun `cancelar fecha a conexão`() = runBlocking {
        server.enqueue(socket(mutableListOf()) {})
        val realtime = Realtime(api)
        val job = launch { realtime.run() }
        withTimeout(10.seconds) { realtime.status.first { it == RealtimeStatus.CONNECTED } }
        job.cancel(); job.join()
        assertEquals(RealtimeStatus.OFFLINE, realtime.status.value)
        assertTrue(!realtime.send(RealtimeCommand.Ping))
    }
}
