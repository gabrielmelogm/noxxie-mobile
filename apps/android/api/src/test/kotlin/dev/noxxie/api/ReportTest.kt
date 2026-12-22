package dev.noxxie.api

import kotlin.test.Test
import kotlin.test.assertEquals
import kotlinx.coroutines.runBlocking
import mockwebserver3.MockResponse
import mockwebserver3.MockWebServer

class ReportTest {
    @Test fun `denuncia mensagem e pessoa`() = runBlocking {
        val server = MockWebServer().apply { start(); repeat(2) { enqueue(MockResponse(204)) } }
        val session = object : SessionStore { override val token = "t"; override fun expired(token: String) = Unit }
        val api = NoxxieApi(server.url("/api").toString(), session)
        api.reportMessage("c1", "7", ReportReason.HATE, "  ")
        api.reportUser("u1", ReportReason.OTHER, " golpe ")
        server.takeRequest().let {
            assertEquals("POST /api/channels/c1/messages/7/report", "${it.method} ${it.target}")
            assertEquals("""{"reason":"hate"}""", it.body?.utf8())
        }
        server.takeRequest().let {
            assertEquals("POST /api/users/u1/report", "${it.method} ${it.target}")
            assertEquals("""{"reason":"other","details":"golpe"}""", it.body?.utf8())
        }
        server.close()
    }
}
