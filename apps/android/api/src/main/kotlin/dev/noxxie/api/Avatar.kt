package dev.noxxie.api

import kotlin.math.max
import kotlin.math.min
import kotlin.math.roundToInt

/** Regras do envio da foto de perfil ([NoxxieApi.uploadAvatar]). */
object AvatarUpload {
    /** Maior arquivo aceito na escolha da foto. O que sobe é só o recorte. */
    const val MAX_ORIGINAL_BYTES = 8L * 1024 * 1024
    /** Lado do quadrado enviado; o servidor reduz para 256 × 256 em WebP. */
    const val SIDE = 512
    /** Lado maior da imagem aberta para recortar: em 3× uma foto 4:3 ainda enche os 512 px. */
    const val MAX_DECODED_SIDE = 2048
}

/**
 * O recorte da foto de perfil, sem depender da tela: a imagem cobre um círculo de diâmetro 1,
 * e o deslocamento é medido em diâmetros a partir do centro. [width] e [height] são os pixels
 * da imagem já na orientação certa.
 */
class AvatarCrop private constructor(val width: Int, val height: Int, val zoom: Double, val x: Double, val y: Double) {
    constructor(width: Int, height: Int) : this(max(width, 1), max(height, 1), 1.0, 0.0, 0.0)

    /** Diâmetros por pixel. Em zoom 1 o lado menor encosta no círculo. */
    private val scale = zoom / min(width, height)
    /** Tamanho da imagem na tela, em diâmetros. */
    val displayWidth = width * scale
    val displayHeight = height * scale

    private fun with(zoom: Double, x: Double, y: Double): AvatarCrop {
        val maxX = max((width * zoom / min(width, height) - 1) / 2, 0.0)
        val maxY = max((height * zoom / min(width, height) - 1) / 2, 0.0)
        return AvatarCrop(width, height, zoom, x.coerceIn(-maxX, maxX), y.coerceIn(-maxY, maxY))
    }

    /** Arrasta a imagem, sem nunca descobrir o círculo. */
    fun pan(dx: Double, dy: Double) = with(zoom, x + dx, y + dy)

    /** Aproxima em torno do centro do círculo. */
    fun zoomTo(value: Double): AvatarCrop {
        if (!value.isFinite()) return this
        val next = value.coerceIn(MIN_ZOOM, MAX_ZOOM)
        return with(next, x * next / zoom, y * next / zoom)
    }

    /** O quadrado da imagem, em pixels inteiros, que fica dentro do círculo. */
    val source: Square get() {
        val side = (1 / scale).roundToInt().coerceIn(1, min(width, height))
        fun origin(display: Double, offset: Double, total: Int) = (((display - 1) / 2 - offset) / scale).roundToInt().coerceIn(0, total - side)
        return Square(origin(displayWidth, x, width), origin(displayHeight, y, height), side)
    }

    data class Square(val x: Int, val y: Int, val side: Int)

    companion object {
        const val MIN_ZOOM = 1.0
        const val MAX_ZOOM = 3.0
    }
}
