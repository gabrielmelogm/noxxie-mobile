package dev.noxxie.api

import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertIs
import kotlin.test.assertNull
import kotlin.test.assertTrue
import kotlinx.coroutines.runBlocking
import mockwebserver3.MockResponse
import mockwebserver3.MockWebServer

class ChatScrollTest {
    private fun state(last: String, unread: Int, first: String? = null) = ReadState("c", null, last, unread, first)

    @Test fun `abre na primeira não lida ou no final`() {
        assertNull(UnreadBatch.opening(null))
        assertNull(UnreadBatch.opening(state("5", 0)))
        assertEquals(UnreadBatch(5, 2), UnreadBatch.opening(state("5", 2, "8")))
        // Nunca lida: só dá para saber onde começa se o servidor disser.
        assertEquals(UnreadBatch(11, 4), UnreadBatch.opening(state("0", 4, "12")))
        assertNull(UnreadBatch.opening(state("0", 4)))
    }

    @Test fun `conta as que chegam só para quem lê mais acima`() {
        val waiting = UnreadBatch(5, 2)
        assertNull(UnreadBatch.adding(null, listOf(9), true))
        assertEquals(waiting, UnreadBatch.adding(waiting, listOf(9), true))
        assertEquals(waiting, UnreadBatch.adding(waiting, emptyList(), false))
        assertEquals(UnreadBatch(5, 4), UnreadBatch.adding(waiting, listOf(9, 10), false))
        assertEquals(100, UnreadBatch.adding(waiting.copy(count = 99), listOf(9, 10), false)?.count)
        assertEquals(UnreadBatch(8, 2), UnreadBatch.adding(waiting.copy(seen = true), listOf(10, 9), false))
        assertEquals(UnreadBatch(8, 1), UnreadBatch.adding(null, listOf(9), false))
    }

    @Test fun `guia a partir de três, do lado em que estão`() {
        val batch = UnreadBatch(5, 3)
        assertEquals(Guide.TOP, batch.guide(Side.ABOVE))
        assertEquals(Guide.BOTTOM, batch.guide(Side.BELOW))
        assertNull(batch.guide(Side.VISIBLE))
        assertNull(batch.copy(count = 2).guide(Side.ABOVE))
        assertNull(batch.copy(seen = true).guide(Side.BELOW))
    }

    @Test fun `acha onde está a primeira não lida`() {
        val batch = UnreadBatch(5, 3)
        assertEquals(Side.ABOVE, batch.side(6, false, 8L..20L))
        assertEquals(Side.VISIBLE, batch.side(6, false, 4L..6L))
        assertEquals(Side.BELOW, batch.side(30, false, 8L..20L))
        assertEquals(Side.ABOVE, batch.side(8, true, 8L..20L))
        // Ainda não carregada: está no histórico que falta, abaixo.
        assertEquals(Side.BELOW, batch.side(null, false, 1L..4L))
        assertEquals(Side.VISIBLE, batch.side(6, false, null))
        assertTrue(batch.startsAbove(9, true))
        assertFalse(batch.startsAbove(5, true))
        assertFalse(batch.startsAbove(9, false))
        assertFalse(batch.startsAbove(null, true))
    }

    @Test fun `oferece o final a mais de uma tela`() {
        assertFalse(awayFromEnd(600, 600, false))
        assertTrue(awayFromEnd(601, 600, false))
        assertTrue(awayFromEnd(0, 600, true))
    }

    @Test fun `a leitura avança com o que foi visto`() {
        val half = state("5", 4, "6").read(7, listOf(4, 6, 7, 8, 9), true)!!
        assertEquals(state("7", 2, "8"), half)
        assertNull(half.read(6, listOf(6, 7, 8, 9), true))
        assertNull(half.read(7, listOf(6, 7, 8, 9), true))
        assertEquals(state("9", 0), half.read(9, listOf(6, 7, 8, 9), true))
        // Com histórico por carregar, o resto continua contando.
        assertEquals(78, state("5", 80, "6").read(7, listOf(6, 7, 8), false)?.unread)
        assertEquals(2, state("5", 1, "6").read(6, listOf(6, 7, 8), false)?.unread)
        // O contador que sobrou de mensagens apagadas some ao chegar ao final.
        assertEquals(0, state("9", 2).read(9, listOf(8, 9), true)?.unread)
    }

    @Test fun `acompanha os outros aparelhos`() {
        val read = state("5", 4, "6").synced("7", 2)
        assertEquals(state("7", 2), read)
        assertEquals(read, read.synced("6", 3))
        // O próprio eco de um servidor antigo não zera o que falta.
        assertEquals(read, read.synced("7", null))
        assertEquals(state("9", 0), read.synced("9", null))
        assertEquals(state("8", 0), state("5", 3).over(state("8", 0)))
        assertEquals(state("9", 1), state("9", 1).over(state("8", 0)))
        assertEquals(state("0", 2, "12"), state("0", 0).received("12").received("13"))
        assertEquals(100, state("0", 100, "1").received("14").unread)
    }

    @Test fun `marca os termos no trecho`() {
        assertEquals(listOf(ExcerptPiece("Um ", false), ExcerptPiece("Café", true), ExcerptPiece(" quente", false)), searchExcerpt("Um Café\nquente", "cafe"))
        assertEquals(listOf(ExcerptPiece("nada aqui", false)), searchExcerpt("nada aqui", "x"))
        assertEquals(listOf(ExcerptPiece("oi", false)), searchExcerpt("oi", "!!"))
        assertTrue(searchExcerpt("", "oi").isEmpty())
        val long = searchExcerpt("palavra ".repeat(30) + "ponte final", "ponte")
        assertTrue(long[0].text.startsWith("…") && long[0].text.length <= 25)
        assertEquals(ExcerptPiece("ponte", true), long[1])
    }

    @Test fun `lê os campos novos e aceita servidores antigos`() = runBlocking {
        val server = MockWebServer().apply { start() }
        val api = NoxxieApi(server.url("/api").toString(), object : SessionStore {
            override val token = "t".repeat(64)
            override fun expired(token: String) = Unit
        })
        fun reply(body: String) = server.enqueue(MockResponse(200, okhttp3.Headers.headersOf(), body))
        val person = """{"id":"u2","name":"Bia"}"""
        reply("""{"channels":[],"people":[],"messages":[],"nextCursor":null,"nextDirectCursor":"40","directMessages":[{"id":"41","channelId":"d1","user":$person,"author":$person,"content":"café","createdAt":"2026-12-16T12:00:00Z"}]}""")
        val found = api.search("café", beforeDirect = "50")
        assertEquals("50", server.takeRequest().url.queryParameter("beforeDirect"))
        assertEquals("Bia", found.directMessages.single().user.name)
        assertEquals("40", found.nextDirectCursor)
        reply("""{"channels":[],"people":[],"messages":[],"nextCursor":null}""")
        assertTrue(api.search("x").directMessages.isEmpty())
        reply("""{"channelId":"c","lastReadId":"7","unread":2}""")
        assertEquals(2, api.markRead("c", "7").unread)
        reply("""{"channelId":"c","lastReadId":"7"}""")
        assertNull(api.markRead("c", "7").unread)
        reply("""[{"channelId":"c","serverId":null,"lastReadId":"0","unread":1,"firstUnreadId":"12"}]""")
        assertEquals("12", api.reads().single().firstUnreadId)
        server.close()
        val event = NoxxieJson.decodeFromString<RealtimeEvent>("""{"type":"read.updated","channelId":"c","lastReadId":"7","unread":2}""")
        assertEquals(2, assertIs<RealtimeEvent.ReadUpdated>(event).unread)
    }
}
