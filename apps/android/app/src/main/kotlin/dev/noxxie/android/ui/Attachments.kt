package dev.noxxie.android.ui

import android.content.Context
import android.graphics.Bitmap
import android.media.MediaMetadataRetriever
import android.net.Uri
import android.provider.OpenableColumns
import android.util.LruCache
import android.webkit.MimeTypeMap
import androidx.compose.foundation.background
import androidx.compose.foundation.Image
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.rememberTransformableState
import androidx.compose.foundation.gestures.transformable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.pager.HorizontalPager
import androidx.compose.foundation.pager.rememberPagerState
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.rounded.ArrowBack
import androidx.compose.material.icons.automirrored.rounded.InsertDriveFile
import androidx.compose.material.icons.rounded.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalUriHandler
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.viewinterop.AndroidView
import androidx.core.graphics.scale
import androidx.core.net.toUri
import androidx.lifecycle.ViewModel
import androidx.lifecycle.compose.LifecycleStartEffect
import androidx.lifecycle.viewModelScope
import androidx.media3.common.AudioAttributes
import androidx.media3.common.MediaItem
import androidx.media3.common.PlaybackException
import androidx.media3.common.Player
import androidx.media3.exoplayer.ExoPlayer
import androidx.media3.ui.PlayerView
import coil3.SingletonImageLoader
import coil3.compose.AsyncImage
import coil3.request.CachePolicy
import coil3.request.ImageRequest
import coil3.request.SuccessResult
import coil3.request.allowHardware
import coil3.size.Precision
import coil3.size.Scale
import coil3.toBitmap
import dev.noxxie.android.data.Store
import dev.noxxie.android.data.describe
import dev.noxxie.api.*
import java.io.File
import java.io.IOException
import java.util.UUID
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Semaphore
import kotlinx.coroutines.sync.withPermit
import kotlinx.coroutines.withContext
import kotlinx.serialization.Serializable
import okhttp3.MediaType.Companion.toMediaTypeOrNull
import okhttp3.RequestBody
import okio.BufferedSink
import okio.source

// ---- Antes de enviar ----

/** Arquivo escolhido, enviado para a nuvem enquanto a pessoa escreve. */
class Draft(val uri: Uri, info: FileInfo, /** O que a câmera gravou no nosso cache, para apagar depois. */ private val shot: File?) {
    var info by mutableStateOf(info); internal set
    var ready by mutableStateOf<CloudFile?>(null); internal set
    var progress by mutableFloatStateOf(0f); internal set
    val image = info.type.startsWith("image/") || MediaUpload.needsJpeg(info.name, info.type)
    val video = info.type.startsWith("video/")
    internal var job: Job? = null
    internal fun discard() { job?.cancel(); shot?.delete() }
}

/** Os anexos da mensagem que está sendo escrita. Continuam aqui ao girar a tela e ao voltar de outra. */
class DraftTray : ViewModel() {
    val files = mutableStateListOf<Draft>()
    private val uploads = Semaphore(3)

    fun add(context: Context, store: Store, uris: List<Uri>, shot: File? = null) {
        if (uris.isEmpty()) return
        val app = context.applicationContext
        viewModelScope.launch {
            val read = withContext(Dispatchers.IO) { uris.mapNotNull { uri -> FileInfo.read(app, uri)?.takeIf { it.size > 0 }?.let { uri to it } } }
            val choice = MediaUpload.choose(read, files.size, { it.second.name }, { it.second.size })
            (choice.notice ?: if (read.size < uris.size) "Não foi possível abrir ${if (uris.size == 1) "o arquivo" else "alguns arquivos"}." else null)?.let(store::notify)
            if (choice.accepted.isEmpty()) shot?.delete()
            choice.accepted.forEach { (uri, info) ->
                val draft = Draft(uri, info, shot)
                files += draft
                draft.job = viewModelScope.launch { upload(app, store, draft) }
            }
        }
    }

    private suspend fun upload(context: Context, store: Store, draft: Draft) {
        var converted: File? = null
        try {
            draft.ready = uploads.withPermit {
                var source = draft.uri
                if (MediaUpload.needsJpeg(draft.info.name, draft.info.type)) {
                    val jpeg = File(exports(context), "${UUID.randomUUID()}.jpg").also { converted = it }
                    toJpeg(context, draft.uri, jpeg)
                    val info = FileInfo(MediaUpload.jpegName(draft.info.name), "image/jpeg", jpeg.length())
                    // O JPEG pode ficar maior que o HEIC.
                    if (MediaUpload.tooLarge(info.size)) throw IOException(MediaUpload.tooLargeNotice(info.name, info.size))
                    draft.info = info
                    source = jpeg.toUri()
                }
                store.upload(draft.info.name, draft.info.body(context, source) { draft.progress = it })
            }
        } catch (error: CancellationException) {
            throw error
        } catch (error: Exception) {
            files -= draft
            draft.discard()
            store.notify(describe(error))
        } finally {
            converted?.delete()
        }
    }

    fun remove(draft: Draft) { files -= draft; draft.discard() }
    /** Os anexos de uma mensagem recusada, já enviados para a nuvem. */
    fun restore(store: Store, sent: List<CloudFile>) {
        files += sent.map { file -> Draft(Uri.parse(store.api.mediaUrl(file.url)), FileInfo(file.name, file.contentType, file.size), null).apply { ready = file } }
    }
    fun clear() { files.forEach { it.discard() }; files.clear() }
    override fun onCleared() = clear()
}

/** Pasta do cache que o `FileProvider` pode entregar ao app de câmera. */
fun exports(context: Context) = File(context.cacheDir, "exports").apply { mkdirs() }

/** Lado maior de uma foto HEIC convertida: cabe na memória e sobra para ver em tela cheia. */
private const val JPEG_SIDE = 4096

/** Abre já na orientação certa (EXIF) e grava em JPEG. */
private suspend fun toJpeg(context: Context, uri: Uri, output: File) {
    val request = ImageRequest.Builder(context).data(uri)
        .size(JPEG_SIDE).scale(Scale.FIT).precision(Precision.INEXACT).allowHardware(false)
        .memoryCachePolicy(CachePolicy.DISABLED).diskCachePolicy(CachePolicy.DISABLED).build()
    val result = SingletonImageLoader.get(context).execute(request) as? SuccessResult ?: throw IOException("Não foi possível abrir a imagem.")
    withContext(Dispatchers.IO) { output.outputStream().use { result.image.toBitmap().compress(Bitmap.CompressFormat.JPEG, 90, it) } }
}

/** Nome, tipo e tamanho de um arquivo do aparelho. */
class FileInfo(val name: String, val type: String, val size: Long) {
    fun body(context: Context, uri: Uri, onProgress: (Float) -> Unit = {}) = object : RequestBody() {
        override fun contentType() = type.toMediaTypeOrNull()
        override fun contentLength() = size
        override fun writeTo(sink: BufferedSink) {
            val input = context.contentResolver.openInputStream(uri) ?: throw IOException("Não foi possível abrir o arquivo.")
            input.source().use { source ->
                var sent = 0L
                while (true) {
                    val read = source.read(sink.buffer, 64 * 1024)
                    if (read < 0) break
                    sent += read
                    sink.emitCompleteSegments()
                    onProgress(sent.toFloat() / size.coerceAtLeast(1))
                }
            }
        }
    }

    companion object {
        fun read(context: Context, uri: Uri): FileInfo? = runCatching {
            val resolver = context.contentResolver
            var name = "arquivo"; var size = -1L
            resolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME, OpenableColumns.SIZE), null, null, null)?.use {
                if (it.moveToFirst()) { name = it.getString(0) ?: name; if (!it.isNull(1)) size = it.getLong(1) }
            }
            if (size < 0) size = resolver.openAssetFileDescriptor(uri, "r")!!.use { it.length }
            if (size < 0) return null
            val type = resolver.getType(uri) ?: "application/octet-stream"
            // A API reconhece vídeo e áudio pela extensão.
            if ('.' !in name) MimeTypeMap.getSingleton().getExtensionFromMimeType(type)?.let { name += ".$it" }
            FileInfo(name, type, size)
        }.getOrNull()
    }
}

/** Os anexos sobre o campo de texto: contador, miniaturas e documentos. */
@Composable
fun DraftRow(tray: DraftTray) = Column(Modifier.padding(top = 4.dp, bottom = 2.dp), Arrangement.spacedBy(8.dp)) {
    Text(MediaUpload.counter(tray.files.size), Modifier.padding(horizontal = 4.dp), noxxie.subtle, fontSize = 12.sp, lineHeight = 16.sp, fontWeight = FontWeight.Bold)
    Row(Modifier.horizontalScroll(rememberScrollState()), Arrangement.spacedBy(8.dp)) {
        tray.files.toList().forEach { draft ->
            key(draft) {
                if (draft.image || draft.video) DraftThumb(draft) { tray.remove(draft) } else DraftDocument(draft) { tray.remove(draft) }
            }
        }
    }
}

@Composable
private fun DraftThumb(draft: Draft, onRemove: () -> Unit) = Box(Modifier.size(64.dp).clip(RoundedCornerShape(12.dp)).background(noxxie.fillHover)) {
    if (draft.video) {
        val poster = rememberPoster(draft.uri)
        PosterImage(poster, draft.info.name)
        if (draft.ready != null) DurationTag(poster?.seconds, Modifier.align(Alignment.BottomEnd).padding(4.dp))
    } else AsyncImage(draft.uri, draft.info.name, Modifier.fillMaxSize(), contentScale = ContentScale.Crop)
    if (draft.ready == null) Box(Modifier.fillMaxSize().background(Color.Black.copy(alpha = .5f)), Alignment.Center) { UploadRing(draft, Color.White) }
    // O toque vale num canto maior que o desenho.
    Box(Modifier.align(Alignment.TopEnd).size(36.dp).clickable(onClickLabel = "Tirar ${draft.info.name}", onClick = onRemove), Alignment.TopEnd) {
        Box(Modifier.padding(4.dp).size(24.dp).background(Color(0xCC1B1B1B), CircleShape), Alignment.Center) { Icon(Icons.Rounded.Close, "Tirar ${draft.info.name}", Modifier.size(14.dp), Color.White) }
    }
}

@Composable
private fun DraftDocument(draft: Draft, onRemove: () -> Unit) = Row(
    Modifier.height(64.dp).widthIn(max = 240.dp).clip(RoundedCornerShape(12.dp)).background(MaterialTheme.colorScheme.surfaceContainerHigh).padding(start = 12.dp),
    Arrangement.spacedBy(10.dp), Alignment.CenterVertically,
) {
    if (draft.ready == null) UploadRing(draft, noxxie.brandText) else ExtensionBadge(draft.info.name, 32.dp, 40.dp)
    Column(Modifier.weight(1f, false)) {
        Text(draft.info.name, fontSize = 14.sp, lineHeight = 18.sp, fontWeight = FontWeight.Bold, maxLines = 1, overflow = TextOverflow.MiddleEllipsis)
        Text("${MediaUpload.extension(draft.info.name)} · ${MediaUpload.size(draft.info.size)}", color = noxxie.subtle, fontSize = 12.sp, lineHeight = 16.sp, maxLines = 1)
    }
    BarButton(Icons.Rounded.Close, "Tirar ${draft.info.name}", size = 40.dp, iconSize = 18.dp, onClick = onRemove)
}

@Composable
private fun UploadRing(draft: Draft, color: Color) {
    val percent = (draft.progress * 100).toInt()
    Box(Modifier.size(36.dp).semantics { contentDescription = "Enviando ${draft.info.name}, $percent%" }, Alignment.Center) {
        if (percent == 0) CircularProgressIndicator(Modifier.fillMaxSize(), color, 3.dp)
        else CircularProgressIndicator({ draft.progress }, Modifier.fillMaxSize(), color, 3.dp, color.copy(alpha = .25f))
        if (percent > 0) Text("$percent%", color = color, fontSize = 9.sp, lineHeight = 12.sp, fontWeight = FontWeight.Bold)
    }
}

// ---- Vídeo: capa e duração ----

/** A API não manda capa nem duração: o Android lê as duas do começo do arquivo. */
class Poster(val image: Bitmap?, val seconds: Long?)

private object Posters {
    private val cache = LruCache<String, Poster>(24)
    private val turns = Semaphore(2)
    private const val SIDE = 640

    fun cached(uri: Uri): Poster? = cache[uri.toString()]
    suspend fun load(context: Context, uri: Uri): Poster? = cached(uri) ?: turns.withPermit { withContext(Dispatchers.IO) { cached(uri) ?: read(context, uri)?.also { cache.put(uri.toString(), it) } } }

    private fun read(context: Context, uri: Uri): Poster? {
        val reader = MediaMetadataRetriever()
        return try {
            if (uri.scheme == "https" || uri.scheme == "http") reader.setDataSource(uri.toString(), emptyMap()) else reader.setDataSource(context, uri)
            val frame = reader.getFrameAtTime(0)
            val shrink = frame?.let { SIDE.toFloat() / maxOf(it.width, it.height) } ?: 1f
            Poster(
                if (frame != null && shrink < 1) frame.scale((frame.width * shrink).toInt().coerceAtLeast(1), (frame.height * shrink).toInt().coerceAtLeast(1)) else frame,
                reader.extractMetadata(MediaMetadataRetriever.METADATA_KEY_DURATION)?.toLongOrNull()?.let { (it + 500) / 1000 },
            )
        } catch (_: Exception) {
            // Formato que o aparelho não lê, ou sem conexão: fica o fundo liso.
            null
        } finally {
            runCatching { reader.release() }.getOrDefault(Unit)
        }
    }
}

@Composable
fun rememberPoster(uri: Uri): Poster? {
    val context = LocalContext.current.applicationContext
    return produceState(remember(uri) { Posters.cached(uri) }, uri) { value = Posters.load(context, uri) }.value
}

@Composable
private fun PosterImage(poster: Poster?, name: String?, scale: ContentScale = ContentScale.Crop) {
    val image = poster?.image ?: return
    Image(remember(image) { image.asImageBitmap() }, name, Modifier.fillMaxSize(), contentScale = scale)
}

@Composable
fun DurationTag(seconds: Long?, modifier: Modifier = Modifier, icon: Boolean = false) {
    if (seconds == null) return
    Row(modifier.background(Color(0xB3000000), RoundedCornerShape(6.dp)).padding(5.dp, 1.dp), Arrangement.spacedBy(2.dp), Alignment.CenterVertically) {
        if (icon) Icon(Icons.Rounded.PlayArrow, null, Modifier.size(12.dp), Color.White)
        Text(MediaUpload.duration(seconds), color = Color.White, fontSize = 11.sp, lineHeight = 16.sp, fontWeight = FontWeight.Bold)
    }
}

@Composable
fun PlayCircle(size: Dp, modifier: Modifier = Modifier) =
    Box(modifier.size(size).background(Color(0x99000000), CircleShape), Alignment.Center) { Icon(Icons.Rounded.PlayArrow, null, Modifier.size(size * .6f), Color.White) }

// ---- Na conversa ----

private val MediaShape = RoundedCornerShape(14.dp)

/** Fotos e vídeos juntos, em grade quando há mais de um; documentos embaixo. */
@Composable
fun MessageAttachments(files: List<Attachment>) {
    val store = LocalStore.current
    val nav = LocalNav.current
    val visual = files.filter { it.isImage || it.isVideo }
    fun open(index: Int) = nav.navigate(media(visual.map { MediaEntry(store.api.mediaUrl(it.url), it.filename, it.isVideo) }, index))
    if (visual.size == 1) MediaCell(visual[0], singleShape(visual[0])) { open(0) }
    else if (visual.isNotEmpty()) Column(Modifier.width(248.dp).clip(MediaShape), Arrangement.spacedBy(3.dp)) {
        val hidden = MediaGrid.hidden(visual.size)
        visual.take(MediaGrid.shown(visual.size)).chunked(2).forEachIndexed { row, pair ->
            Row(horizontalArrangement = Arrangement.spacedBy(3.dp)) {
                pair.forEachIndexed { column, file ->
                    val index = row * 2 + column
                    // Com três, a última ocupa a linha toda.
                    MediaCell(file, Modifier.weight(1f).aspectRatio(if (pair.size == 1) 2f else 1f), if (index == MediaGrid.CELLS - 1) hidden else 0) { open(index) }
                }
            }
        }
    }
    files.filter { it !in visual }.forEach { file ->
        if (file.deleted) Text("Arquivo apagado por quem enviou", color = noxxie.subtle, style = MaterialTheme.typography.bodySmall) else DocumentCard(file)
    }
}

/** GIF do Klipy mantém a proporção dele; foto fica em 4:3 e vídeo em 16:9. */
private fun singleShape(file: Attachment): Modifier {
    val width = file.width ?: 0; val height = file.height ?: 0
    return if (file.provider != null && width > 0 && height > 0) Modifier.widthIn(max = 300.dp).heightIn(max = 320.dp).aspectRatio(width.toFloat() / height, height > width).clip(MediaShape)
    else Modifier.width(248.dp).aspectRatio(if (file.isVideo) 16 / 9f else 4 / 3f).clip(MediaShape)
}

@Composable
private fun MediaCell(file: Attachment, modifier: Modifier, hidden: Int = 0, onClick: () -> Unit) {
    val url = LocalStore.current.api.mediaUrl(file.url)
    Box(modifier.background(MaterialTheme.colorScheme.surfaceContainerHigh).clickable(onClickLabel = if (hidden > 0) "Ver mais $hidden" else if (file.isVideo) "Ver vídeo" else "Ver imagem", onClick = onClick), Alignment.Center) {
        if (file.isVideo) {
            val poster = rememberPoster(remember(url) { url.toUri() })
            Box(Modifier.fillMaxSize().background(Color(0xFF151515)).semantics { contentDescription = "Vídeo ${file.filename}" }) { PosterImage(poster, null) }
            if (hidden == 0) { PlayCircle(52.dp); DurationTag(poster?.seconds, Modifier.align(Alignment.BottomEnd).padding(8.dp)) }
        } else AsyncImage(url, file.filename, Modifier.fillMaxSize(), contentScale = ContentScale.Crop)
        if (hidden > 0) Box(Modifier.fillMaxSize().background(Color(0x99000000)), Alignment.Center) { Text("+$hidden", color = Color.White, fontSize = 24.sp, fontWeight = FontWeight.Bold) }
    }
}

@Composable
private fun DocumentCard(file: Attachment) {
    val links = LocalUriHandler.current
    val url = LocalStore.current.api.mediaUrl(file.url)
    val size = if (file.size > 0) MediaUpload.size(file.size) else null
    Row(
        Modifier.width(268.dp).clip(MediaShape).background(MaterialTheme.colorScheme.surfaceContainerHigh).clickable(onClickLabel = "Baixar") { links.openUri(url) }.padding(start = 12.dp, top = 8.dp, end = 4.dp, bottom = 8.dp),
        Arrangement.spacedBy(12.dp), Alignment.CenterVertically,
    ) {
        ExtensionBadge(file.filename, 40.dp, 48.dp)
        Column(Modifier.weight(1f)) {
            Text(file.filename, fontSize = 15.sp, lineHeight = 20.sp, fontWeight = FontWeight.Bold, maxLines = 1, overflow = TextOverflow.MiddleEllipsis)
            Text(listOfNotNull(MediaUpload.extension(file.filename), size, if (file.unavailable) "pode ter expirado" else null).joinToString(" · "), color = MaterialTheme.colorScheme.onSurfaceVariant, fontSize = 13.sp, lineHeight = 18.sp)
        }
        Box(Modifier.size(44.dp), Alignment.Center) { Icon(Icons.Rounded.Download, "Baixar ${file.filename}", tint = MaterialTheme.colorScheme.onSurfaceVariant) }
    }
}

/** A extensão sobre a cor do tipo de documento. */
@Composable
private fun ExtensionBadge(name: String, width: Dp, height: Dp) {
    val extension = MediaUpload.extension(name)
    val color = when (extension) {
        "PDF" -> Color(0xFFD14343)
        "DOC", "DOCX", "ODT" -> Color(0xFF2F6FED)
        "XLS", "XLSX", "CSV", "ODS" -> Color(0xFF1F9A52)
        "PPT", "PPTX", "ODP" -> Color(0xFFD9822B)
        "ZIP", "RAR", "7Z" -> Color(0xFF7A5AF8)
        else -> Color(0xFF666666)
    }
    Box(Modifier.size(width, height).background(color, RoundedCornerShape(8.dp)), Alignment.Center) { Text(extension, color = Color.White, fontSize = 11.sp, lineHeight = 14.sp, fontWeight = FontWeight.ExtraBold, maxLines = 1) }
}

@Composable
fun FileIcon(type: String?) = Box(Modifier.size(44.dp).background(noxxie.brandSoft, MaterialTheme.shapes.medium), Alignment.Center) {
    Icon(
        when {
            type == null -> Icons.AutoMirrored.Rounded.InsertDriveFile
            type.startsWith("image/") -> Icons.Rounded.Image
            type.startsWith("video/") -> Icons.Rounded.Movie
            type.startsWith("audio/") -> Icons.Rounded.MusicNote
            type == "application/pdf" -> Icons.Rounded.PictureAsPdf
            else -> Icons.AutoMirrored.Rounded.InsertDriveFile
        }, null, tint = noxxie.brandText,
    )
}

// ---- Tela cheia ----

@Serializable
data class MediaEntry(val url: String, val name: String, val video: Boolean = false)

fun media(entries: List<MediaEntry>, start: Int = 0) = Media(NoxxieJson.encodeToString(entries), start)

/** Fotos e vídeos de uma mensagem; arrastar para o lado passa para o próximo. */
@Composable
fun MediaScreen(entries: List<MediaEntry>, start: Int) {
    if (entries.isEmpty()) return
    val nav = LocalNav.current
    val links = LocalUriHandler.current
    val context = LocalContext.current
    val pager = rememberPagerState(start.coerceIn(entries.indices)) { entries.size }
    var zoomed by remember { mutableStateOf(false) }
    val shown = entries[pager.currentPage]
    Box(Modifier.fillMaxSize().background(Color.Black)) {
        HorizontalPager(pager, Modifier.fillMaxSize(), userScrollEnabled = !zoomed) { page ->
            val entry = entries[page]
            val active = pager.settledPage == page
            if (entry.video) VideoPage(entry, active) else ImagePage(entry, active) { zoomed = it }
        }
        TopAppBar(
            {
                Column {
                    Text(shown.name, maxLines = 1, overflow = TextOverflow.MiddleEllipsis, style = MaterialTheme.typography.titleMedium)
                    if (entries.size > 1) Text("${pager.currentPage + 1} de ${entries.size}", style = MaterialTheme.typography.bodySmall)
                }
            },
            navigationIcon = { IconButton({ nav.popBackStack() }) { Icon(Icons.AutoMirrored.Rounded.ArrowBack, "Voltar") } },
            actions = { IconButton({ share(context, shown.url) }) { Icon(Icons.Rounded.Share, "Compartilhar") }; IconButton({ links.openUri(shown.url) }) { Icon(Icons.Rounded.Download, "Baixar") } },
            colors = TopAppBarDefaults.topAppBarColors(Color(0x99000000), titleContentColor = Color.White, navigationIconContentColor = Color.White, actionIconContentColor = Color.White),
        )
    }
}

@Composable
private fun ImagePage(entry: MediaEntry, active: Boolean, onZoomed: (Boolean) -> Unit) {
    var zoom by remember { mutableFloatStateOf(1f) }
    var pan by remember { mutableStateOf(Offset.Zero) }
    val state = rememberTransformableState { _, scale, drag, _ ->
        zoom = (zoom * scale).coerceIn(1f, 6f)
        pan = if (zoom == 1f) Offset.Zero else pan + drag
        onZoomed(zoom > 1f)
    }
    LaunchedEffect(active) { if (!active) { zoom = 1f; pan = Offset.Zero } }
    AsyncImage(
        entry.url, entry.name,
        // Sem zoom, arrastar é do pager.
        Modifier.fillMaxSize().transformable(state, { zoom > 1f }).graphicsLayer { scaleX = zoom; scaleY = zoom; translationX = pan.x; translationY = pan.y },
        contentScale = ContentScale.Fit,
    )
}

@Composable
private fun VideoPage(entry: MediaEntry, active: Boolean) {
    val store = LocalStore.current
    val links = LocalUriHandler.current
    val context = LocalContext.current
    var failed by remember { mutableStateOf(false) }
    var position by rememberSaveable { mutableLongStateOf(0L) }
    if (failed) return Column(Modifier.fillMaxSize().padding(32.dp), Arrangement.spacedBy(16.dp, Alignment.CenterVertically), Alignment.CenterHorizontally) {
        Text("Não foi possível tocar este vídeo aqui.", color = Color.White, textAlign = TextAlign.Center)
        BrandButton("Abrir no navegador") { links.openUri(entry.url) }
    }
    // Um player por vez: só a página parada na tela cria o dela.
    if (!active) return Box(Modifier.fillMaxSize(), Alignment.Center) { PlayCircle(64.dp) }
    val player = remember {
        ExoPlayer.Builder(context).build().apply {
            // Numa chamada, o vídeo não toma o áudio dela.
            setAudioAttributes(AudioAttributes.DEFAULT, store.call.room == null)
            setMediaItem(MediaItem.fromUri(entry.url), position)
            addListener(object : Player.Listener { override fun onPlayerError(error: PlaybackException) { failed = true } })
            playWhenReady = true
            prepare()
        }
    }
    DisposableEffect(player) { onDispose { position = player.currentPosition; player.release() } }
    LifecycleStartEffect(player) { onStopOrDispose { position = player.currentPosition; player.pause() } }
    AndroidView({ PlayerView(it).apply { keepScreenOn = true } }, Modifier.fillMaxSize().safeDrawingPadding(), onRelease = { it.player = null }) { it.player = player }
}
