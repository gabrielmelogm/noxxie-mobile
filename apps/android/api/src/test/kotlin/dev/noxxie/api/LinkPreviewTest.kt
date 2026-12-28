package dev.noxxie.api

import java.time.Instant
import kotlin.test.AfterTest
import kotlin.test.BeforeTest
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertNull
import kotlinx.coroutines.runBlocking
import mockwebserver3.MockResponse
import mockwebserver3.MockWebServer
import okhttp3.Headers

class LinkPreviewTest {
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

    private fun message(preview: String) = NoxxieJson.decodeFromString<ChatMessage>(
        """{"id":"1","channelId":"c1","clientId":"k1","author":{"id":"u1","name":"Ana"},"content":"oi","createdAt":"2026-12-28T12:00:00Z"$preview}""",
    )

    @Test fun `decodifica a prévia completa`() {
        val preview = message(""","linkPreview":{"url":"https://youtu.be/abc","site":"youtube.com","kind":"video","title":"Aula","description":"Texto",
            "image":{"url":"/api/files/i/capa.webp","width":1280,"height":720},"icon":"/api/files/i/icone.png",
            "author":{"name":"Canal","handle":"@canal"},"publishedAt":"2026-12-01T10:00:00Z","duration":754,"player":"/api/embed/youtube/abc_-1","novo":true}""").linkPreview!!
        assertEquals(LinkKind.VIDEO, preview.kind)
        assertEquals(LinkImage("/api/files/i/capa.webp", 1280, 720), preview.image)
        assertEquals(LinkAuthor("Canal", "@canal"), preview.author)
        assertEquals(754.0, preview.duration)
        assertEquals(server.url("/api/embed/youtube/abc_-1").toString(), api.playerUrl(preview))
    }

    @Test fun `API antiga, tipo desconhecido e reel vazio`() {
        assertNull(message("").linkPreview)
        assertNull(message(""","linkPreview":null""").linkPreview)
        assertEquals(LinkKind.NONE, message(""","linkPreview":{"url":"https://a.b","site":"a.b","kind":"podcast"}""").linkPreview?.kind)
        val reel = message(""","linkPreview":{"url":"https://instagram.com/reel/x","site":"instagram.com","kind":"reel","player":"/api/embed/instagram/x"}""").linkPreview!!
        assertEquals(LinkKind.REEL, reel.kind)
        assertNull(reel.title); assertNull(reel.image)
        assertEquals(true, reel.playable)
    }

    @Test fun `só aceita o player da própria API`() {
        listOf(
            "https://mal.example/api/embed/youtube/x", "//mal.example/api/embed/x", "/api/files/x", "/api/embed/", "/api/embed/youtube/../../files/x",
            "/api/embed/youtube/x?u=https://mal.example", "/api/embed/youtube/x\n", "javascript:alert(1)", null,
        ).forEach { player ->
            val preview = LinkPreview("https://a.b", player = player)
            assertFalse(preview.playable, "$player")
            assertNull(api.playerUrl(preview), "$player")
        }
    }

    @Test fun `a busca desiste depois de 15 segundos`() {
        val preview = LinkPreview("https://a.b", kind = LinkKind.LOADING)
        val sent = Instant.parse("2026-12-28T12:00:00Z")
        assertEquals(LinkKind.LOADING, preview.shownKind("$sent", sent.plusSeconds(14)))
        assertEquals(LinkKind.NONE, preview.shownKind("$sent", sent.plusSeconds(16)))
        assertEquals(1000, preview.loadingLeft("$sent", sent.plusSeconds(14)))
        assertEquals(15_000, preview.loadingLeft("$sent", sent.minusSeconds(600)))
        assertEquals(LinkKind.NONE, preview.shownKind("ontem", sent))
        assertEquals(LinkKind.ARTICLE, preview.copy(kind = LinkKind.ARTICLE).shownKind("$sent", sent.plusSeconds(900)))
    }

    @Test fun `vídeo mostra quem fez`() {
        val video = LinkPreview("https://a.b", "a.b", LinkKind.VIDEO, "V", "D", author = LinkAuthor("Canal", "canal"))
        assertEquals("Canal", video.byline)
        assertEquals("D", video.copy(author = null).byline)
        assertEquals("D", video.copy(kind = LinkKind.ARTICLE).byline)
    }

    @Test fun `resposta atrasada não desfaz a prévia pronta`() {
        val loading = LinkPreview("https://a.b", "a.b", LinkKind.LOADING)
        val done = LinkPreview("https://a.b", "a.b", LinkKind.ARTICLE, "A")
        assertEquals(done, loading.keepingFinished(done))
        assertEquals(loading, loading.keepingFinished(null))
        assertEquals(loading, loading.keepingFinished(done.copy(url = "https://c.d")))
        assertEquals(done, done.keepingFinished(loading))
    }

    @Test fun `escolhe o primeiro link fora do código`() {
        assertEquals("https://c.d", LinkPreview.firstLink("https://app.noxxie.io/?invite=7c1f0d7e e https://c.d"))
        assertEquals("https://a.b/x", LinkPreview.firstLink("veja (https://a.b/x). e https://c.d"))
        assertEquals("https://a.b", LinkPreview.firstLink("`https://codigo.dev` ```\nhttps://bloco.dev\n``` **https://a.b**"))
        assertEquals("https://a.b/?q=1&r=2", LinkPreview.firstLink("https://a.b/?q=1&r=2"))
        listOf("sem link", "https://", "ftp://a.b", "https://app.noxxie.io/?invite=7c1f0d7e").forEach { assertNull(LinkPreview.firstLink(it), it) }
    }

    @Test fun `busca a prévia do rascunho e cala os erros`() = runBlocking {
        server.enqueue(MockResponse(200, Headers.EMPTY, """{"url":"https://a.b/?x=1&y=ç","site":"a.b","kind":"article","title":"T"}"""))
        assertEquals("T", api.linkPreview("https://a.b/?x=1&y=ç")?.title)
        val url = server.takeRequest().url
        assertEquals("/api/link-preview", url.encodedPath)
        assertEquals("https://a.b/?x=1&y=ç", url.queryParameter("url"))
        listOf(404 to """{"error":"x"}""", 429 to "", 500 to "", 200 to "não é json", 200 to "null").forEach { (code, body) ->
            server.enqueue(MockResponse(code, Headers.EMPTY, body))
            assertNull(api.linkPreview("https://a.b"), "$code $body")
        }
        server.close()
        assertNull(api.linkPreview("https://a.b"))
    }

    @Test fun `só manda linkPreview quando a pessoa tirou`() {
        assertEquals("""{"clientId":"k","content":"oi"}""", NoxxieJson.encodeToString(NewMessage("k", "oi")))
        assertEquals("""{"clientId":"k","content":"oi","linkPreview":false}""", NoxxieJson.encodeToString(NewMessage("k", "oi", linkPreview = false)))
        assertEquals("""{"clientId":"k","content":"","files":["f1","f2"]}""", NoxxieJson.encodeToString(NewMessage("k", "", files = listOf("f1", "f2"))))
    }
}
