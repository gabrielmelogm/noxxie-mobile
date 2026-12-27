package dev.noxxie.api

import kotlin.math.abs
import kotlin.test.AfterTest
import kotlin.test.BeforeTest
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFailsWith
import kotlin.test.assertNull
import kotlin.test.assertTrue
import kotlinx.coroutines.runBlocking
import mockwebserver3.MockResponse
import mockwebserver3.MockWebServer
import okhttp3.Headers

class AvatarCropTest {
    @Test fun `cobre o círculo e começa no centro`() {
        val crop = AvatarCrop(2000, 1000)
        assertEquals(2.0 to 1.0, crop.displayWidth to crop.displayHeight)
        assertEquals(AvatarCrop.Square(500, 0, 1000), crop.source)
    }

    @Test fun `arrastar para nas bordas`() {
        val left = AvatarCrop(2000, 1000).pan(9.0, 9.0)
        assertEquals(0.5 to 0.0, left.x to left.y)
        assertEquals(AvatarCrop.Square(0, 0, 1000), left.source)
        assertEquals(AvatarCrop.Square(1000, 0, 1000), left.pan(-99.0, 0.0).source)
    }

    @Test fun `zoom mantém o centro e os limites`() {
        val double = AvatarCrop(1000, 1500).zoomTo(2.0)
        assertEquals(AvatarCrop.Square(250, 500, 500), double.source)
        val moved = double.pan(0.25, 0.0)
        assertEquals(AvatarCrop.Square(125, 500, 500), moved.source)
        val most = moved.zoomTo(9.0)
        assertEquals(3.0, most.zoom)
        assertTrue(abs(most.source.x + most.source.side / 2 - 375) <= 1)
        assertEquals(1.0 to 0.0, most.zoomTo(0.1).let { it.zoom to it.x })
        assertEquals(3.0, most.zoomTo(Double.NaN).zoom)
    }

    @Test fun `o recorte nunca sai da imagem`() {
        for ((width, height) in listOf(1 to 1, 3 to 2, 333 to 517, 4032 to 3024, 100 to 2048)) {
            var crop = AvatarCrop(width, height)
            for (zoom in listOf(1.0, 1.37, 2.2, 3.0)) for (move in listOf(5.0, -10.0, 0.3)) {
                crop = crop.zoomTo(zoom).pan(move, move)
                val (x, y, side) = crop.source
                assertTrue(side >= 1 && x >= 0 && y >= 0 && x + side <= width && y + side <= height)
            }
        }
    }
}

class AvatarApiTest {
    private val server = MockWebServer()
    private lateinit var api: NoxxieApi

    @BeforeTest fun start() {
        server.start()
        api = NoxxieApi(server.url("/api").toString(), object : SessionStore {
            override val token = "t0k"
            override fun expired(token: String) = Unit
        })
    }
    @AfterTest fun stop() = server.close()

    private fun reply(body: String, code: Int = 200) = server.enqueue(MockResponse(code, Headers.headersOf(), body))

    @Test fun `envia os bytes da imagem e lê a conta`() = runBlocking {
        reply("""{"id":"u1","name":"Ana","avatar":"/api/files/f1/avatar.webp","avatarSource":"upload","avatarBytes":38912,"limits":{"storageBytes":524288000}}""")
        val user = api.uploadAvatar(byteArrayOf(1, 2, 3))
        val request = server.takeRequest()
        assertEquals("PUT /api/me/avatar", "${request.method} ${request.target}")
        assertEquals("image/jpeg", request.headers["Content-Type"])
        assertEquals("Bearer t0k", request.headers["Authorization"])
        assertEquals(listOf<Byte>(1, 2, 3), request.body?.toByteArray()?.toList())
        assertEquals("upload" to 38912L, user.avatarSource to user.avatarBytes)
        assertEquals(524_288_000, user.limits?.storageBytes)
        assertEquals(server.url("/api/files/f1/avatar.webp").toString(), api.mediaUrl(user.avatar!!))
    }

    @Test fun `remove a foto`() = runBlocking {
        reply("""{"id":"u1","name":"Ana","avatar":null,"avatarSource":null,"avatarBytes":null}""")
        val user = api.removeAvatar()
        val request = server.takeRequest()
        assertEquals("DELETE /api/me/avatar", "${request.method} ${request.target}")
        assertNull(user.avatar)
        assertNull(user.avatarBytes)
    }

    @Test fun `servidor antigo tem mensagem clara e os outros erros passam`() = runBlocking {
        reply("", 405); reply("", 404); reply("""{"error":"A imagem passa de 2 MB."}""", 413)
        val old = "Este servidor do Noxxie ainda não aceita foto de perfil."
        assertEquals(old, assertFailsWith<ApiException> { api.uploadAvatar(byteArrayOf(1)) }.message)
        assertEquals(old, assertFailsWith<ApiException> { api.removeAvatar() }.message)
        assertEquals("A imagem passa de 2 MB.", assertFailsWith<ApiException> { api.uploadAvatar(byteArrayOf(1)) }.message)
    }
}
