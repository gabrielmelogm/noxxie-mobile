package dev.noxxie.android.data

import android.content.Context
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.LinearGradient
import android.graphics.Paint
import android.graphics.Shader
import com.google.android.gms.tasks.Tasks
import com.google.mlkit.vision.common.InputImage
import com.google.mlkit.vision.segmentation.Segmentation
import com.google.mlkit.vision.segmentation.selfie.SelfieSegmenterOptions
import java.nio.ByteBuffer
import java.nio.FloatBuffer
import org.webrtc.Camera2Enumerator
import org.webrtc.CameraVideoCapturer
import org.webrtc.JavaI420Buffer
import org.webrtc.PeerConnectionFactory
import org.webrtc.SurfaceTextureHelper
import org.webrtc.VideoFrame
import org.webrtc.VideoProcessor
import org.webrtc.VideoSink
import org.webrtc.VideoSource
import org.webrtc.VideoTrack
import org.webrtc.YuvHelper

/** A câmera do aparelho como faixa de vídeo, com o fundo trocado antes de sair daqui. */
class Lens private constructor(
    private val capturer: CameraVideoCapturer,
    private val helper: SurfaceTextureHelper,
    private val source: VideoSource,
    private val background: CameraBackground,
    val track: VideoTrack,
) {
    fun flip() = capturer.switchCamera(null)

    fun close() {
        runCatching { capturer.stopCapture() }
        capturer.dispose(); track.dispose(); source.dispose(); helper.dispose(); background.close()
    }

    companion object {
        fun open(context: Context, prefs: Prefs, factory: PeerConnectionFactory): Lens? {
            val cameras = Camera2Enumerator(context)
            val name = cameras.deviceNames.firstOrNull { cameras.isFrontFacing(it) == prefs.frontCamera }
                ?: cameras.deviceNames.firstOrNull() ?: return null
            val capturer = cameras.createCapturer(name, null) ?: return null
            val helper = SurfaceTextureHelper.create("noxxie-camera", Call.eglBase.eglBaseContext)
            val source = factory.createVideoSource(false)
            val background = CameraBackground(prefs)
            source.setVideoProcessor(background)
            capturer.initialize(helper, context, source.capturerObserver)
            capturer.startCapture(640, 480, 24)
            return Lens(capturer, helper, source, background, factory.createVideoTrack("noxxie-camera", source))
        }
    }
}

/**
 * Desfoca ou troca o fundo no próprio aparelho: o ML Kit separa a pessoa e a mistura é feita
 * direto em YUV. `none`, `soft`, `strong` ou o nome de uma cena.
 */
class CameraBackground(private val prefs: Prefs) : VideoProcessor {
    private var sink: VideoSink? = null
    private val segmenter = lazy {
        Segmentation.getClient(
            SelfieSegmenterOptions.Builder().setDetectorMode(SelfieSegmenterOptions.STREAM_MODE).build(),
        )
    }
    private var scene: Triple<String, Int, Array<ByteArray>>? = null

    override fun setSink(sink: VideoSink?) { this.sink = sink }
    override fun onCapturerStarted(success: Boolean) = Unit
    override fun onCapturerStopped() = Unit

    fun close() { if (segmenter.isInitialized()) segmenter.value.close() }

    override fun onFrameCaptured(frame: VideoFrame) {
        val effect = prefs.cameraBackground
        if (effect == "none") { sink?.onFrame(frame); return }
        val changed = runCatching { apply(frame, effect) }.getOrNull()
        // Sem conseguir separar a pessoa, não mostra o cômodo: pula o quadro.
        if (changed != null) { sink?.onFrame(changed); changed.release() }
    }

    private fun apply(frame: VideoFrame, effect: String): VideoFrame {
        val input = frame.buffer.toI420()!!
        val turned = frame.rotation % 180 != 0
        val w = if (turned) input.height else input.width
        val h = if (turned) input.width else input.height
        val out = JavaI420Buffer.allocate(w, h)
        YuvHelper.I420Rotate(
            input.dataY, input.strideY, input.dataU, input.strideU, input.dataV, input.strideV,
            out.dataY, out.strideY, out.dataU, out.strideU, out.dataV, out.strideV, input.width, input.height, frame.rotation,
        )
        input.release()

        val mask = Tasks.await(segmenter.value.process(InputImage.fromByteArray(nv21(out, w, h), w, h, 0, InputImage.IMAGE_FORMAT_NV21)))
        val person = mask.buffer.asFloatBuffer()
        val planes = listOf(
            Triple(out.dataY, out.strideY, 1), Triple(out.dataU, out.strideU, 2), Triple(out.dataV, out.strideV, 2),
        )
        val blur = when (effect) { "soft" -> 12; "strong" -> 28; else -> 0 }
        val picture = if (blur == 0) scene(effect, w, h) else null
        planes.forEachIndexed { i, (data, stride, scale) ->
            val pw = w / scale; val ph = h / scale
            val behind = picture?.get(i) ?: blurred(data, stride, pw, ph, blur / scale)
            blend(data, stride, pw, ph, behind, person, mask.width, mask.height)
        }
        return VideoFrame(out, 0, frame.timestampNs)
    }

    private fun blend(data: ByteBuffer, stride: Int, w: Int, h: Int, behind: ByteArray, person: FloatBuffer, mw: Int, mh: Int) {
        val row = ByteArray(w)
        for (y in 0 until h) {
            data.position(y * stride); data.get(row)
            val maskRow = y * mh / h * mw
            for (x in 0 until w) {
                // Aperta a borda: abaixo de 0,3 é fundo, acima de 0,7 é pessoa.
                val alpha = ((person.get(maskRow + x * mw / w) - 0.3f) / 0.4f).coerceIn(0f, 1f)
                val back = behind[y * w + x].toInt() and 0xff
                row[x] = (back + ((row[x].toInt() and 0xff) - back) * alpha).toInt().toByte()
            }
            data.position(y * stride); data.put(row)
        }
        data.position(0)
    }

    /** Média por blocos e ampliação suave: barato e sem detalhes reconhecíveis. */
    private fun blurred(data: ByteBuffer, stride: Int, w: Int, h: Int, block: Int): ByteArray {
        val gw = (w + block - 1) / block; val gh = (h + block - 1) / block
        val sums = IntArray(gw * gh); val counts = IntArray(gw * gh)
        val row = ByteArray(w)
        for (y in 0 until h) {
            data.position(y * stride); data.get(row)
            for (x in 0 until w) { val i = y / block * gw + x / block; sums[i] += row[x].toInt() and 0xff; counts[i]++ }
        }
        data.position(0)
        val grid = FloatArray(sums.size) { sums[it].toFloat() / counts[it] }
        return ByteArray(w * h).also { result ->
            for (y in 0 until h) {
                val gy = (y / block.toFloat() - 0.5f).coerceIn(0f, gh - 1f); val y0 = gy.toInt(); val y1 = minOf(y0 + 1, gh - 1); val fy = gy - y0
                for (x in 0 until w) {
                    val gx = (x / block.toFloat() - 0.5f).coerceIn(0f, gw - 1f); val x0 = gx.toInt(); val x1 = minOf(x0 + 1, gw - 1); val fx = gx - x0
                    val top = grid[y0 * gw + x0] * (1 - fx) + grid[y0 * gw + x1] * fx
                    val bottom = grid[y1 * gw + x0] * (1 - fx) + grid[y1 * gw + x1] * fx
                    result[y * w + x] = (top * (1 - fy) + bottom * fy).toInt().toByte()
                }
            }
        }
    }

    private fun nv21(frame: VideoFrame.I420Buffer, w: Int, h: Int): ByteArray {
        val out = ByteArray(w * h * 3 / 2)
        val y = frame.dataY; val u = frame.dataU; val v = frame.dataV
        for (r in 0 until h) { y.position(r * frame.strideY); y.get(out, r * w, w) }
        y.position(0)
        var i = w * h
        for (r in 0 until h / 2) for (c in 0 until w / 2) {
            out[i++] = v.get(r * frame.strideV + c); out[i++] = u.get(r * frame.strideU + c)
        }
        return out
    }

    private fun scene(name: String, w: Int, h: Int): Array<ByteArray> {
        scene?.let { (key, width, planes) -> if (key == name && width == w && planes[0].size == w * h) return planes }
        val bitmap = Bitmap.createBitmap(w, h, Bitmap.Config.ARGB_8888)
        paintScene(Canvas(bitmap), name, w.toFloat(), h.toFloat())
        val pixels = IntArray(w * h).also { bitmap.getPixels(it, 0, w, 0, 0, w, h) }
        val planes = arrayOf(ByteArray(w * h), ByteArray((w / 2) * (h / 2)), ByteArray((w / 2) * (h / 2)))
        for (y in 0 until h) for (x in 0 until w) {
            val c = pixels[y * w + x]; val r = Color.red(c); val g = Color.green(c); val b = Color.blue(c)
            planes[0][y * w + x] = ((66 * r + 129 * g + 25 * b) / 256 + 16).toByte()
            if (y % 2 == 0 && x % 2 == 0 && y / 2 < h / 2 && x / 2 < w / 2) {
                val i = y / 2 * (w / 2) + x / 2
                planes[1][i] = ((-38 * r - 74 * g + 112 * b) / 256 + 128).toByte()
                planes[2][i] = ((112 * r - 94 * g - 18 * b) / 256 + 128).toByte()
            }
        }
        scene = Triple(name, w, planes)
        return planes
    }

    companion object {
        val SCENES = linkedMapOf("office" to "Escritório", "beach" to "Praia", "sunset" to "Pôr do sol", "noxxie" to "noxxie")

        /** Também desenha as miniaturas da tela de configuração. */
        fun paintScene(canvas: Canvas, name: String, w: Float, h: Float) {
            fun band(from: Float, to: Float, top: Long, bottom: Long) = canvas.drawRect(0f, h * from, w, h * to, Paint().apply {
                shader = LinearGradient(0f, h * from, 0f, h * to, top.toInt(), bottom.toInt(), Shader.TileMode.CLAMP)
            })
            when (name) {
                "office" -> { band(0f, .62f, 0xff2d3a4a, 0xff3d4d61); band(.62f, 1f, 0xff6b4f3a, 0xff4d3829) }
                "beach" -> { band(0f, .5f, 0xff7ec8f0, 0xffc5e8f7); band(.5f, .68f, 0xff2f8fc4, 0xff5fb3d6); band(.68f, 1f, 0xfff1d9a8, 0xffe0bf85) }
                "sunset" -> { band(0f, .6f, 0xff5c4a7d, 0xfff2a56b); band(.6f, 1f, 0xff3e5a4a, 0xff243a2f) }
                else -> {
                    canvas.drawColor(0xff1b1b1b.toInt())
                    val line = Paint(Paint.ANTI_ALIAS_FLAG).apply { strokeCap = Paint.Cap.ROUND; style = Paint.Style.STROKE; strokeWidth = w * .09f }
                    line.color = 0xff2a2a2a.toInt()
                    canvas.drawLines(floatArrayOf(w * .15f, h * .2f, w * .45f, h * .5f, w * .45f, h * .5f, w * .15f, h * .8f), line)
                    line.color = 0xff4d5e0a.toInt()
                    canvas.drawLines(floatArrayOf(w * .85f, h * .2f, w * .55f, h * .5f, w * .55f, h * .5f, w * .85f, h * .8f), line)
                }
            }
        }
    }
}
