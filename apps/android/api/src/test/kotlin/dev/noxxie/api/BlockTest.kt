package dev.noxxie.api

import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertIs
import kotlinx.coroutines.runBlocking
import mockwebserver3.MockResponse
import mockwebserver3.MockWebServer

class BlockTest {
    @Test fun `bloqueia, desbloqueia e lista`() = runBlocking {
        val server = MockWebServer().apply { start(); repeat(2) { enqueue(MockResponse(204)) } }
        server.enqueue(MockResponse(body = """[{"user":{"id":"u2","name":"Bia"},"createdAt":"2026-12-22T10:00:00Z"}]"""))
        val session = object : SessionStore { override val token = "t"; override fun expired(token: String) = Unit }
        val api = NoxxieApi(server.url("/api").toString(), session)
        api.setBlocked("u2", true)
        api.setBlocked("u2", false)
        assertEquals(listOf("u2"), api.blocks().map { it.user.id })
        assertEquals(listOf("PUT /api/blocks/u2", "DELETE /api/blocks/u2", "GET /api/blocks"), List(3) { server.takeRequest().let { "${it.method} ${it.target}" } })
        server.close()
    }

    @Test fun `reconhece a mudança em outro aparelho`() {
        assertIs<RealtimeEvent.BlocksChanged>(decodeEvent("""{"type":"blocks.changed"}"""))
    }
}
