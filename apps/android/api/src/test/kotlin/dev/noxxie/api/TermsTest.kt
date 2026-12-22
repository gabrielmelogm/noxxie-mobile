package dev.noxxie.api

import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertTrue
import kotlinx.coroutines.runBlocking
import mockwebserver3.MockResponse
import mockwebserver3.MockWebServer

class TermsTest {
    @Test fun `aceita os termos da versão pedida`() = runBlocking {
        val server = MockWebServer().apply { start() }
        server.enqueue(MockResponse(body = """{"id":"u1","name":"Ana","termsPending":true,"termsVersion":"2026-12-22"}"""))
        // Servidor antigo não manda os campos: nada a aceitar.
        server.enqueue(MockResponse(body = """{"id":"u1","name":"Ana"}"""))
        val session = object : SessionStore { override val token = "t"; override fun expired(token: String) = Unit }
        val api = NoxxieApi(server.url("/api").toString(), session)
        val me = api.me()
        assertTrue(me.termsPending)
        assertFalse(api.acceptTerms(me.termsVersion!!).termsPending)
        server.takeRequest()
        server.takeRequest().let {
            assertEquals("POST /api/me/terms", "${it.method} ${it.target}")
            assertEquals("""{"version":"2026-12-22"}""", it.body?.utf8())
        }
        server.close()
    }
}
