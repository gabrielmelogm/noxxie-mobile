package dev.noxxie.api

import kotlin.test.AfterTest
import kotlin.test.BeforeTest
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertIs
import kotlin.test.assertNull
import kotlin.test.assertTrue
import kotlinx.coroutines.runBlocking
import mockwebserver3.MockResponse
import mockwebserver3.MockWebServer

class CategoriesTest {
    private val server = MockWebServer()
    private lateinit var api: NoxxieApi

    @BeforeTest fun start() {
        server.start()
        api = NoxxieApi(server.url("/api").toString(), object : SessionStore {
            override val token = "t"
            override fun expired(token: String) = Unit
        })
    }
    @AfterTest fun stop() = server.close()

    private fun channel(id: String, category: String? = null, type: ChannelType = ChannelType.TEXT) = Channel(id, "s", id, type, categoryId = category)
    private fun category(id: String, private: Boolean = false) = ChannelCategory(id, "s", id, private)
    private val ChannelLayout.ids get() = rows.joinToString(" ") { it.id }

    /** 0 avisos, 1 A, 2 geral, 3 random, 4 B, 5 C, 6 cofre. */
    private val layout = ChannelLayout(
        listOf(channel("avisos"), channel("geral", "A"), channel("random", "A"), channel("cofre", "C")),
        listOf(category("A"), category("B"), category("C", true)),
    )

    @Test fun `leva canais de uma categoria para outra`() {
        assertEquals("avisos A geral random B C cofre", layout.ids)
        assertEquals(ChannelMove.OfChannel("avisos", "A", "random"), layout.move(0, 2))
        assertEquals(ChannelMove.OfChannel("avisos", "A", null), layout.move(0, 3))
        assertEquals(ChannelMove.OfChannel("random", "B", null), layout.move(3, 4))
        assertEquals(ChannelMove.OfChannel("cofre", null, "avisos"), layout.move(6, 0))
        assertEquals(ChannelMove.OfChannel("geral", null, null), layout.move(2, 1))
        assertNull(layout.move(2, 2))
        assertNull(layout.move(9, 0))
        val next = layout.apply(layout.move(0, 6)!!)
        assertEquals("A geral random B C cofre avisos", next.ids)
        // Entrou numa categoria privada: segue o acesso dela.
        assertTrue(next.channels.last().private)
    }

    @Test fun `leva a categoria com os canais dela`() {
        assertEquals(ChannelMove.OfCategory("C", "A"), layout.move(5, 0))
        assertEquals(ChannelMove.OfCategory("A", null), layout.move(1, 6))
        assertNull(layout.move(1, 2))
        assertEquals("avisos C cofre A geral random B", layout.apply(ChannelMove.OfCategory("C", "A")).ids)
        assertEquals(ChannelMove.OfCategory("A", "C"), layout.step(1, 1))
        assertEquals(ChannelMove.OfCategory("C", "B"), layout.step(5, -1))
        assertNull(layout.step(0, -1))
    }

    @Test fun `sem categorias, conversas e salas nao se misturam`() {
        val plain = ChannelLayout(listOf(channel("v1", type = ChannelType.VOICE), channel("t1"), channel("t2"), channel("v2", type = ChannelType.VOICE)), emptyList())
        assertEquals("t1 t2 v1 v2", plain.ids)
        assertEquals(ChannelMove.OfChannel("t1", null, null), plain.move(0, 1))
        assertNull(plain.move(1, 3))
        assertEquals(ChannelMove.OfChannel("v2", null, "v1"), plain.move(3, 0))
    }

    @Test fun `canal de categoria que nao se ve aparece sem categoria`() {
        assertEquals(listOf("a"), ChannelLayout(listOf(channel("a", "oculta")), listOf(category("A"))).groups.first().channels.map { it.id })
    }

    @Test fun `fala com as rotas de categoria`() = runBlocking {
        val body = """{"id":"A","serverId":"s","name":"Staff","private":true,"people":2,"collapsed":false}"""
        server.enqueue(MockResponse(code = 201, body = body))
        assertEquals(2, api.createCategory("s", NewCategory("Staff", true, listOf("m"))).people)
        server.takeRequest().let {
            assertEquals("/api/servers/s/categories", it.target)
            assertEquals("""{"name":"Staff","private":true,"roles":["m"]}""", it.body?.utf8())
        }
        server.enqueue(MockResponse(body = body))
        api.updateCategory("A", CategoryChanges(access = ChannelAccess(false, emptyList(), emptyList())))
        assertEquals("""{"access":{"private":false,"roles":[],"members":[]}}""", server.takeRequest().body?.utf8())
        server.enqueue(MockResponse(code = 204))
        api.deleteCategory("A", channels = true)
        server.takeRequest().let { assertEquals("DELETE /api/categories/A?channels=delete", "${it.method} ${it.target}") }
        server.enqueue(MockResponse(code = 204))
        api.moveChannel("s", ChannelMove.OfChannel("c", null, null))
        server.takeRequest().let {
            assertEquals("/api/servers/s/channels/move", it.target)
            assertEquals("""{"type":"channel","id":"c","categoryId":null,"beforeId":null}""", it.body?.utf8())
        }
        server.enqueue(MockResponse(code = 204))
        api.collapseCategory("A", false)
        server.takeRequest().let { assertEquals("DELETE /api/categories/A/collapse", "${it.method} ${it.target}") }
    }

    @Test fun `le os eventos`() {
        assertEquals(RealtimeEvent.CategoriesChanged("s"), NoxxieJson.decodeFromString<RealtimeEvent>("""{"type":"categories.changed","serverId":"s"}"""))
        val collapsed = assertIs<RealtimeEvent.CategoryCollapsed>(NoxxieJson.decodeFromString<RealtimeEvent>("""{"type":"category.collapsed","serverId":"s","categoryId":"A","collapsed":true}"""))
        assertTrue(collapsed.collapsed)
    }
}
