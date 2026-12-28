package dev.noxxie.api

import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFailsWith
import kotlin.test.assertFalse
import kotlin.test.assertNotEquals
import kotlin.test.assertNull
import kotlin.test.assertTrue
import kotlinx.coroutines.runBlocking
import mockwebserver3.MockResponse
import mockwebserver3.MockWebServer

class ForwardTest {
    private fun message(extra: String) = NoxxieJson.decodeFromString<ChatMessage>(
        """{"id":"9","channelId":"c","clientId":"k","author":{"id":"u","name":"Ana"},"content":"vejam\n\n↪ Mensagem encaminhada:\nOlá","createdAt":"2026-12-28T12:00:00Z"$extra}""")

    private fun forwarded(origin: String, extra: String = "") =
        message(""","forwarded":{"comment":"vejam","content":"Olá","author":null,"sentAt":"2026-12-28T11:00:00Z","origin":$origin$extra}""")

    @Test fun `le a origem que a pessoa pode ver`() {
        val channel = forwarded("""{"type":"channel","channelId":"c1","channelName":"geral","channelType":"text","serverId":"s","serverName":"Clube","messageId":"1"}""").forwarded!!.origin
        assertEquals("Encaminhada de #geral · Clube", channel.label)
        assertTrue(channel.canOpen)
        assertFalse(channel.copy(messageId = null).canOpen)
        mapOf("private" to "Encaminhada de um canal privado", "server" to "Encaminhada de outro servidor", "direct" to "Encaminhada de uma conversa direta",
            "unknown" to "Mensagem encaminhada", "novidade" to "Mensagem encaminhada").forEach { (type, label) ->
            val origin = forwarded("""{"type":"$type"}""").forwarded!!.origin
            assertEquals(label, origin.label)
            assertFalse(origin.canOpen)
        }
    }

    @Test fun `separa o comentario da copia`() {
        val copy = forwarded("""{"type":"private"}""", ""","attachments":[{"id":"f","filename":"a.png","url":"","deleted":true}]""")
        assertEquals("vejam", copy.ownContent)
        assertNull(copy.forwarded!!.author)
        assertTrue(copy.forwarded.attachments.single().deleted)
        assertEquals("vejam\n\n↪ Mensagem encaminhada:\nOlá", message("").ownContent)
    }

    @Test fun `escolhe ate cinco e repete o id na nova tentativa`() {
        val picked = listOf("a", "b", "c", "d", "e", "f").fold(emptyList(), ForwardRules::toggle)
        assertEquals(listOf("a", "b", "c", "d", "e"), picked)
        assertEquals(listOf("b", "c", "d", "e"), ForwardRules.toggle(picked, "a"))
        val ids = ForwardIds()
        val first = ids.request(listOf("a", "b"), " oi ")
        assertEquals("oi", first.comment)
        assertEquals(first.destinations.take(1), ids.request(listOf("a"), "oi").destinations)
        assertNotEquals(first.destinations[0].clientId, ids.request(listOf("a"), "outro").destinations[0].clientId)
        assertEquals(1000, ForwardRules.limit("😀".repeat(600)).length)
    }

    @Test fun `encaminha e le o resultado de cada destino`() = runBlocking {
        val server = MockWebServer().apply {
            start()
            enqueue(MockResponse(200, body = """{"results":[{"channelId":"c2","error":"Sem acesso.","status":403}]}"""))
            enqueue(MockResponse(404, body = """{"error":"Mensagem não encontrada."}"""))
        }
        val session = object : SessionStore { override val token = "t"; override fun expired(token: String) = Unit }
        val api = NoxxieApi(server.url("/api").toString(), session)
        val request = ForwardRequest(listOf(ForwardTarget("c2", "k")), "")
        val result = api.forwardMessage("c1", "7", request).single()
        assertEquals("Sem acesso." to 403, result.error to result.status)
        server.takeRequest().let {
            assertEquals("POST /api/channels/c1/messages/7/forward", "${it.method} ${it.target}")
            assertEquals("""{"destinations":[{"channelId":"c2","clientId":"k"}],"comment":""}""", it.body?.utf8())
        }
        assertEquals(404, assertFailsWith<ApiException> { api.forwardMessage("c1", "7", request) }.status)
        server.close()
    }
}
