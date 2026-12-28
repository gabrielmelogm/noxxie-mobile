package dev.noxxie.api

import java.time.Instant
import java.time.ZoneOffset
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFailsWith
import kotlin.test.assertFalse
import kotlin.test.assertIs
import kotlin.test.assertNull
import kotlin.test.assertTrue
import kotlinx.coroutines.runBlocking
import mockwebserver3.MockResponse
import mockwebserver3.MockWebServer

class ModerationTest {
    private val now = Instant.parse("2026-12-28T10:00:00Z")
    private fun after(seconds: Long) = now.plusSeconds(seconds).toString()

    private fun withApi(vararg responses: MockResponse, block: suspend (NoxxieApi, MockWebServer) -> Unit) = runBlocking {
        val server = MockWebServer().apply { start(); responses.forEach(::enqueue) }
        val session = object : SessionStore { override val token = "t"; override fun expired(token: String) = Unit }
        try { block(NoxxieApi(server.url("/api").toString(), session), server) } finally { server.close() }
    }

    @Test fun `as permissões de castigo e do filtro são os bits da API`() {
        assertEquals(2048, Permission.TIMEOUT_MEMBERS.bit)
        assertEquals(4096, Permission.MANAGE_FILTER.bit)
        assertEquals(8191, Permission.entries.sumOf { it.bit })
    }

    @Test fun `palavras e sites vão limpos para as listas`() {
        assertEquals("otário", ServerFilter.word("  OTÁRIO "))
        assertNull(ServerFilter.word("a!"))
        assertNull(ServerFilter.word("a".repeat(51)))
        assertTrue(ServerFilter.sameWord("otário", "OTARIO"))
        assertFalse(ServerFilter.sameWord("otário", "otários"))
        assertEquals("exemplo.com", ServerFilter.site("https://www.Exemplo.com/a?b=1"))
        assertEquals("exemplo.com", ServerFilter.site("exemplo.com"))
        listOf("exemplo", "ftp://exemplo.com", "a b.com", "", "1.2.3.4").forEach { assertNull(ServerFilter.site(it), it) }
    }

    @Test fun `salva o filtro com todos os campos e testa uma mensagem`() = withApi(
        MockResponse(body = """{"enabled":true,"words":[],"links":[],"roles":[],"channels":[]}"""),
        MockResponse(body = """{"matches":[{"kind":"link","term":"site.com"}]}"""),
    ) { api, server ->
        api.saveFilter("s1", ServerFilter(true, emptyList(), emptyList(), emptyList(), emptyList()))
        assertEquals("""{"enabled":true,"words":[],"links":[],"roles":[],"channels":[]}""", server.takeRequest().body?.utf8())
        assertEquals(listOf(FilterMatch(FilterKind.LINK, "site.com")), api.testFilter("s1", "veja site.com", listOf("x1"), listOf("site.com")))
        assertEquals("POST /api/servers/s1/filter/test", server.takeRequest().let { "${it.method} ${it.target}" })
    }

    @Test fun `dá e encerra um castigo`() = withApi(
        MockResponse(body = """{"serverId":"s1","serverName":"E","reason":"ofensas","createdAt":"${after(0)}","expiresAt":"${after(3600)}"}"""),
        MockResponse(204),
    ) { api, server ->
        assertEquals("ofensas", api.giveTimeout("s1", "u2", 3600, "ofensas").reason)
        api.endTimeout("s1", "u2")
        val put = server.takeRequest()
        assertEquals("PUT /api/servers/s1/timeouts/u2", "${put.method} ${put.target}")
        assertEquals("""{"durationSeconds":3600,"reason":"ofensas"}""", put.body?.utf8())
        assertEquals("DELETE", server.takeRequest().method)
    }

    @Test fun `separa as recusas da moderação dos outros erros`() = withApi(
        MockResponse(400, body = """{"error":"Recusada.","code":"server_filter","kind":"word","term":"otário"}"""),
        MockResponse(403, body = """{"error":"De castigo.","code":"timed_out","serverId":"s1","expiresAt":"${after(60)}","reason":"x"}"""),
        MockResponse(403, body = """{"error":"Sem acesso."}"""),
    ) { api, _ ->
        suspend fun refused() = assertFailsWith<ApiException> { api.editMessage("c1", "1", "oi") }
        refused().let { assertEquals(Refusal.Filter(FilterMatch(FilterKind.WORD, "otário")), it.refusal); assertEquals("Recusada.", it.message) }
        refused().let { assertEquals(Refusal.TimedOut, it.refusal); assertEquals(403, it.status) }
        refused().let { assertNull(it.refusal); assertEquals("Sem acesso.", it.message) }
    }

    @Test fun `diz quanto falta e quando o texto muda`() {
        assertEquals("1 min", Timeouts.left(after(20), now))
        assertEquals("1 h", Timeouts.left(after(59 * 60 + 1), now))
        assertEquals("2 h 5 min", Timeouts.left(after(125 * 60), now))
        assertEquals("1 dia", Timeouts.left(after(86_400), now))
        assertEquals("7 dias", Timeouts.left(after(604_800 - 90), now))
        assertEquals("2 dias e 1 h", Timeouts.left(after(49 * 3600), now))
        assertNull(Timeouts.nextChange(listOf(after(-1)), now))
        assertEquals(5_000, Timeouts.nextChange(listOf(after(130), after(65)), now))
        assertEquals(60_000, Timeouts.nextChange(listOf(after(120)), now))
        assertEquals("hoje às 11:00", Timeouts.until(now.plusSeconds(3600), now, ZoneOffset.UTC))
        assertEquals("amanhã às 10:00", Timeouts.until(now.plusSeconds(86_400), now, ZoneOffset.UTC))
        assertEquals("04/01 às 10:00", Timeouts.until(now.plusSeconds(604_800), now, ZoneOffset.UTC))
    }

    @Test fun `o motivo é obrigatório`() {
        assertEquals("spam", Timeouts.reason("  spam "))
        assertNull(Timeouts.reason(" a "))
        assertNull(Timeouts.reason("a".repeat(301)))
    }

    @Test fun `reconhece os eventos`() {
        val given = decodeEvent("""{"type":"timeout.updated","serverId":"s1","serverName":"E","timeout":{"serverId":"s1","serverName":"E","reason":"x","createdAt":"${after(0)}","expiresAt":"${after(60)}"}}""")
        assertEquals("x", assertIs<RealtimeEvent.TimeoutUpdated>(given).timeout?.reason)
        assertNull(assertIs<RealtimeEvent.TimeoutUpdated>(decodeEvent("""{"type":"timeout.updated","serverId":"s1","serverName":"E","timeout":null}""")).timeout)
        assertEquals("s1", assertIs<RealtimeEvent.TimeoutsChanged>(decodeEvent("""{"type":"timeouts.changed","serverId":"s1"}""")).serverId)
    }
}
