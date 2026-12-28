package dev.noxxie.api

import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertNull
import kotlin.test.assertTrue

class MediaUploadTest {
    private val mb = 1024L * 1024
    private fun choose(vararg files: Pair<String, Long>, already: Int = 0) = MediaUpload.choose(files.toList(), already, { it.first }, { it.second })

    @Test fun `mostra o tamanho em MB com vírgula`() {
        assertEquals("1 KB", MediaUpload.size(10))
        assertEquals("825 KB", MediaUpload.size(825 * 1024))
        assertEquals("1,2 MB", MediaUpload.size(1_300_000))
        assertEquals("15 MB", MediaUpload.size(15 * mb))
        assertEquals("15,1 MB", MediaUpload.size(15 * mb + 1))
        assertEquals("48 MB", MediaUpload.size(48 * mb))
    }

    @Test fun `o limite é inclusivo`() {
        assertNull(choose("a.jpg" to 15 * mb).notice)
        val one = choose("a.jpg" to 100, "video.mp4" to 23 * mb + mb / 2)
        assertEquals(listOf("a.jpg"), one.accepted.map { it.first })
        assertEquals("video.mp4 tem 23,5 MB. O limite é 15 MB por arquivo.", one.notice)
        assertEquals("2 arquivos passam de 15 MB e ficaram de fora.", choose("a" to 16 * mb, "b" to 17 * mb).notice)
    }

    @Test fun `no máximo dez por mensagem`() {
        val many = Array(6) { "$it.jpg" to 1L }
        assertEquals(6, choose(*many, already = 4).accepted.size)
        val over = choose(*many, already = 7)
        assertEquals(listOf("0.jpg", "1.jpg", "2.jpg"), over.accepted.map { it.first })
        assertEquals("Dá para enviar até 10 arquivos de uma vez. 3 ficaram de fora.", over.notice)
        assertEquals("Dá para enviar até 10 arquivos de uma vez. 1 ficou de fora.", choose("a" to 1, already = 10).notice)
        // O grande demais não ocupa vaga.
        val both = choose("g.mp4" to 20 * mb, "a" to 1, "b" to 1, already = 9)
        assertEquals(listOf("a"), both.accepted.map { it.first })
        assertEquals("g.mp4 tem 20 MB. O limite é 15 MB por arquivo. Dá para enviar até 10 arquivos de uma vez. 1 ficou de fora.", both.notice)
    }

    @Test fun `textos da bandeja e da gaveta`() {
        assertEquals("3 de 10 arquivos · até 15 MB cada", MediaUpload.counter(3))
        assertEquals(listOf("Enviar", "Enviar com 1 anexo", "Enviar com 2 anexos"), (0..2).map(MediaUpload::sendLabel))
        val base = "Até 10 arquivos por envio, com no máximo 15 MB cada. Tudo conta no seu espaço na nuvem"
        assertEquals("$base.", MediaUpload.footer(null, true))
        assertEquals("$base: 1 GB livres de 5 GB no Pro.", MediaUpload.footer(FileGallery(emptyList(), 4096 * mb, 5120 * mb, 15 * mb), true))
        assertEquals("$base: 0 MB livres de 500 MB no plano grátis.", MediaUpload.footer(FileGallery(emptyList(), 600 * mb, 500 * mb, 15 * mb), false))
        assertEquals(listOf("0:07", "12:34", "1:02:03"), listOf(7L, 754L, 3723L).map(MediaUpload::duration))
    }

    @Test fun `HEIC vira JPEG`() {
        assertTrue(MediaUpload.needsJpeg("IMG_1.HEIC", null))
        assertTrue(MediaUpload.needsJpeg("1000", "image/heif"))
        assertFalse(MediaUpload.needsJpeg("a.jpg", "image/jpeg"))
        assertEquals("IMG_1.jpg", MediaUpload.jpegName("IMG_1.HEIC"))
        assertEquals("1000.jpg", MediaUpload.jpegName("1000"))
        assertEquals(listOf("PDF", "ARQ", "ARQ", "GZ"), listOf("a.pdf", "leiame", "v1.nome comprido", "x.tar.gz").map(MediaUpload::extension))
    }

    @Test fun `grade mostra quatro e conta o resto`() {
        assertEquals(listOf(2, 4, 4), listOf(2, 4, 7).map(MediaGrid::shown))
        assertEquals(listOf(0, 0, 2, 4), listOf(2, 4, 5, 7).map(MediaGrid::hidden))
        val video = Attachment("1", "a.mp4", "/api/files/1/a.mp4", contentType = "video/mp4")
        assertTrue(video.isVideo && !video.isImage && !video.copy(deleted = true).isVideo)
    }
}
