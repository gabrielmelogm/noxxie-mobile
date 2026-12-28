package dev.noxxie.android.ui

import android.Manifest
import android.content.ActivityNotFoundException
import android.content.ContentResolver
import android.content.ContentUris
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.graphics.Bitmap
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.provider.MediaStore
import android.provider.Settings
import android.util.Size
import androidx.activity.compose.LocalActivity
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.core.app.ActivityCompat
import androidx.core.content.ContextCompat
import androidx.core.content.FileProvider
import androidx.core.net.toUri
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LifecycleEventEffect
import coil3.compose.AsyncImage
import dev.noxxie.api.FileGallery
import dev.noxxie.api.MediaUpload
import dev.noxxie.api.isPro
import java.io.File
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext

// ---- Fotos do aparelho ----

private enum class Access { ALL, PARTIAL, NONE }

private val MEDIA_PERMISSIONS = when {
    Build.VERSION.SDK_INT >= 34 -> arrayOf(Manifest.permission.READ_MEDIA_IMAGES, Manifest.permission.READ_MEDIA_VIDEO, Manifest.permission.READ_MEDIA_VISUAL_USER_SELECTED)
    Build.VERSION.SDK_INT >= 33 -> arrayOf(Manifest.permission.READ_MEDIA_IMAGES, Manifest.permission.READ_MEDIA_VIDEO)
    else -> arrayOf(Manifest.permission.READ_EXTERNAL_STORAGE)
}

private fun granted(context: Context, permission: String) = ContextCompat.checkSelfPermission(context, permission) == PackageManager.PERMISSION_GRANTED

private fun mediaAccess(context: Context): Access = when {
    Build.VERSION.SDK_INT < 33 -> if (granted(context, Manifest.permission.READ_EXTERNAL_STORAGE)) Access.ALL else Access.NONE
    granted(context, Manifest.permission.READ_MEDIA_IMAGES) || granted(context, Manifest.permission.READ_MEDIA_VIDEO) -> Access.ALL
    Build.VERSION.SDK_INT >= 34 && granted(context, Manifest.permission.READ_MEDIA_VISUAL_USER_SELECTED) -> Access.PARTIAL
    else -> Access.NONE
}

private class Recent(val uri: Uri, val name: String, val size: Long, val added: Long, val seconds: Long?) { val video get() = seconds != null }

private const val RECENTS = 60

/** As fotos e os vídeos mais novos que o Android deixa ver, juntos. */
private fun recents(context: Context): List<Recent> {
    fun read(table: Uri, video: Boolean): List<Recent> {
        val columns = listOfNotNull(MediaStore.MediaColumns._ID, MediaStore.MediaColumns.DISPLAY_NAME, MediaStore.MediaColumns.SIZE, MediaStore.MediaColumns.DATE_ADDED, if (video) MediaStore.Video.VideoColumns.DURATION else null)
        val query = Bundle().apply {
            putStringArray(ContentResolver.QUERY_ARG_SORT_COLUMNS, arrayOf(MediaStore.MediaColumns.DATE_ADDED))
            putInt(ContentResolver.QUERY_ARG_SORT_DIRECTION, ContentResolver.QUERY_SORT_DIRECTION_DESCENDING)
            putInt(ContentResolver.QUERY_ARG_LIMIT, RECENTS)
        }
        // Uma das duas permissões pode faltar: a outra lista continua valendo.
        return runCatching {
            context.contentResolver.query(table, columns.toTypedArray(), query, null)?.use { row ->
                buildList {
                    // Antes do Android 11 o limite da consulta é ignorado.
                    while (size < RECENTS && row.moveToNext()) add(Recent(ContentUris.withAppendedId(table, row.getLong(0)), row.getString(1) ?: "arquivo", row.getLong(2), row.getLong(3), if (video) (row.getLong(4) + 500) / 1000 else null))
                }
            }
        }.getOrNull().orEmpty()
    }
    return (read(MediaStore.Images.Media.EXTERNAL_CONTENT_URI, false) + read(MediaStore.Video.Media.EXTERNAL_CONTENT_URI, true)).sortedByDescending { it.added }.take(RECENTS)
}

// ---- Câmera ----

/** O app de câmera para de gravar no limite; a folga é do fecho do arquivo. */
private class RecordVideo : ActivityResultContracts.CaptureVideo() {
    override fun createIntent(context: Context, input: Uri): Intent =
        super.createIntent(context, input).putExtra(MediaStore.EXTRA_SIZE_LIMIT, MediaUpload.MAX_BYTES - 256 * 1024)
}

/**
 * Abre o app de câmera para foto (`false`) ou vídeo (`true`). Como o noxxie declara `CAMERA`, o
 * Android exige a permissão concedida também para isso.
 */
@Composable
fun rememberCamera(onShot: (Uri, File) -> Unit): (Boolean) -> Unit {
    val context = LocalContext.current
    val store = LocalStore.current
    val done by rememberUpdatedState(onShot)
    // O caminho sobrevive se o Android encerrar o app com a câmera aberta.
    var shot by rememberSaveable { mutableStateOf<String?>(null) }
    var video by rememberSaveable { mutableStateOf(false) }
    fun address(file: File) = FileProvider.getUriForFile(context, "${context.packageName}.files", file)
    fun finish(saved: Boolean) {
        val file = shot?.let(::File) ?: return
        shot = null
        if (saved && file.length() > 0) done(address(file), file) else file.delete()
    }
    val photo = rememberLauncherForActivityResult(ActivityResultContracts.TakePicture()) { finish(it) }
    val record = rememberLauncherForActivityResult(remember { RecordVideo() }) { finish(it) }
    fun open() {
        val file = File(exports(context), if (video) "video-${System.currentTimeMillis()}.mp4" else "foto-${System.currentTimeMillis()}.jpg")
        shot = file.path
        try { if (video) record.launch(address(file)) else photo.launch(address(file)) }
        catch (_: ActivityNotFoundException) { shot = null; store.notify("Nenhum app de câmera encontrado.") }
    }
    val ask = rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()) { if (it) open() else store.notify("Permita a câmera nas configurações do Android para usar aqui.") }
    return { wantsVideo -> video = wantsVideo; if (granted(context, Manifest.permission.CAMERA)) open() else ask.launch(Manifest.permission.CAMERA) }
}

// ---- A gaveta ----

/** Anexar: recentes do aparelho, galeria, câmera, documento e GIF (`AndroidMedia*` do protótipo). */
@Composable
fun MediaDrawer(attached: Int, onDismiss: () -> Unit, onPick: (List<Uri>) -> Unit, onGallery: () -> Unit, onCamera: (Boolean) -> Unit, onDocument: () -> Unit, onGif: () -> Unit) {
    val store = LocalStore.current
    val context = LocalContext.current
    val activity = LocalActivity.current
    var access by remember { mutableStateOf(mediaAccess(context)) }
    // Cresce a cada volta ao app: no acesso parcial, a lista pode mudar sem a permissão mudar.
    var round by remember { mutableIntStateOf(0) }
    var asked by rememberSaveable { mutableStateOf(false) }
    val ask = rememberLauncherForActivityResult(ActivityResultContracts.RequestMultiplePermissions()) { access = mediaAccess(context); round++ }
    LaunchedEffect(Unit) { if (access == Access.NONE && !asked) { asked = true; ask.launch(MEDIA_PERMISSIONS) } }
    LifecycleEventEffect(Lifecycle.Event.ON_RESUME) { access = mediaAccess(context); round++ }

    val recent by produceState<List<Recent>?>(null, access, round) { value = if (access == Access.NONE) emptyList() else withContext(Dispatchers.IO) { recents(context) } }
    val gallery by produceState<FileGallery?>(null) { try { value = store.api.files() } catch (error: CancellationException) { throw error } catch (_: Exception) {} }
    val picked = remember { mutableStateListOf<Uri>() }
    LaunchedEffect(recent) { recent?.let { all -> picked.retainAll { uri -> all.any { it.uri == uri } } } }
    var notice by remember { mutableStateOf<String?>(null) }
    var camera by remember { mutableStateOf(false) }
    // A câmera da chamada e a do sistema não funcionam juntas.
    val hasCamera = remember { context.packageManager.hasSystemFeature(PackageManager.FEATURE_CAMERA_ANY) } && !store.call.camera

    fun toggle(item: Recent) {
        notice = null
        when {
            item.uri in picked -> picked -= item.uri
            MediaUpload.tooLarge(item.size) -> notice = MediaUpload.tooLargeNotice(item.name, item.size)
            attached + picked.size >= MediaUpload.MAX_FILES -> notice = MediaUpload.FULL
            else -> picked += item.uri
        }
    }

    ModalBottomSheet(onDismiss, sheetState = rememberModalBottomSheetState(true), containerColor = MaterialTheme.colorScheme.surfaceContainerHigh) {
        if (camera) Column(Modifier.padding(bottom = 24.dp)) {
            Option(Icons.Rounded.PhotoCamera, "Tirar foto") { onCamera(false) }
            Option(Icons.Rounded.Videocam, "Gravar vídeo", "A gravação para ao chegar em 15 MB") { onCamera(true) }
        } else Column(Modifier.verticalScroll(rememberScrollState()).padding(bottom = 24.dp)) {
            Row(Modifier.fillMaxWidth().heightIn(min = 40.dp).padding(start = 16.dp, end = 8.dp), verticalAlignment = Alignment.CenterVertically) {
                Text("Recentes", Modifier.weight(1f).semantics { heading() }, noxxie.subtle, style = MaterialTheme.typography.titleSmall)
                if (access == Access.PARTIAL) TextButton({ ask.launch(MEDIA_PERMISSIONS) }) { Text("Escolher mais fotos") }
            }
            LazyRow(contentPadding = PaddingValues(horizontal = 16.dp), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                if (hasCamera) item("camera") {
                    Column(Modifier.size(96.dp).clip(TileShape).background(noxxie.fillHover).clickable { camera = true }, Arrangement.spacedBy(4.dp, Alignment.CenterVertically), Alignment.CenterHorizontally) {
                        Icon(Icons.Rounded.PhotoCamera, null, Modifier.size(28.dp)); Text("Câmera", style = MaterialTheme.typography.labelMedium)
                    }
                }
                items(recent.orEmpty(), { it.uri.toString() }) { item -> RecentTile(item, picked.indexOf(item.uri)) { toggle(item) } }
                if (access != Access.NONE && recent?.isEmpty() == true) item("vazio") { Hint("Nenhuma foto ou vídeo por aqui.") }
            }
            if (access == Access.NONE) Row(Modifier.padding(start = 16.dp, top = 8.dp, end = 8.dp), verticalAlignment = Alignment.CenterVertically) {
                Text("Para ver as recentes aqui, permita o acesso às fotos.", Modifier.weight(1f), MaterialTheme.colorScheme.onSurfaceVariant, style = MaterialTheme.typography.bodyMedium)
                // Depois de duas recusas o Android não pergunta mais: só as configurações resolvem.
                TextButton({
                    if (activity != null && MEDIA_PERMISSIONS.any { ActivityCompat.shouldShowRequestPermissionRationale(activity, it) }) ask.launch(MEDIA_PERMISSIONS)
                    else context.startActivity(Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, "package:${context.packageName}".toUri()))
                }) { Text("Permitir") }
            }
            notice?.let { Text(it, Modifier.padding(16.dp, 8.dp, 16.dp, 0.dp).semantics { liveRegion = LiveRegionMode.Polite }, noxxie.dangerText, style = MaterialTheme.typography.bodyMedium) }
            if (picked.isNotEmpty()) Row(Modifier.fillMaxWidth().padding(16.dp, 12.dp, 16.dp, 4.dp), verticalAlignment = Alignment.CenterVertically) {
                Text(count(picked.size, "selecionada", "selecionadas"), Modifier.weight(1f), style = MaterialTheme.typography.titleMedium)
                BrandButton("Adicionar (${picked.size})") { onPick(picked.toList()) }
            }
            Spacer(Modifier.height(8.dp))
            Option(Icons.Rounded.PhotoLibrary, "Fotos e vídeos", "Abrir a galeria inteira", onGallery)
            if (hasCamera) Option(Icons.Rounded.PhotoCamera, "Câmera", "Tirar foto ou gravar vídeo") { camera = true }
            Option(Icons.Rounded.Description, "Documento", "PDF, Word, Excel, PowerPoint, TXT ou ZIP", onDocument)
            Option(Icons.Rounded.Gif, "GIF", "Buscar no Klipy", onGif)
            Text(MediaUpload.footer(gallery, store.me?.isPro == true), Modifier.padding(16.dp, 8.dp), noxxie.subtle, fontSize = 13.sp, lineHeight = 18.sp)
        }
    }
}

private val TileShape = RoundedCornerShape(14.dp)

@Composable
private fun Hint(text: String) = Box(Modifier.height(96.dp).padding(horizontal = 8.dp), Alignment.Center) { Text(text, color = MaterialTheme.colorScheme.onSurfaceVariant, style = MaterialTheme.typography.bodyMedium) }

@Composable
private fun Option(icon: ImageVector, title: String, subtitle: String? = null, onClick: () -> Unit) = Item(
    title, subtitle, leading = { Box(Modifier.size(40.dp).background(noxxie.fillHover, CircleShape), Alignment.Center) { Icon(icon, null, Modifier.size(22.dp), MaterialTheme.colorScheme.onSurface) } }, onClick = onClick,
)

@Composable
private fun RecentTile(item: Recent, order: Int, onClick: () -> Unit) {
    val large = MediaUpload.tooLarge(item.size)
    val on = order >= 0
    Box(
        Modifier.size(96.dp).clip(TileShape).background(noxxie.fillHover).clickable(onClickLabel = if (on) "Tirar da seleção" else "Selecionar", onClick = onClick)
            .semantics(mergeDescendants = true) { selected = on; contentDescription = (if (item.video) "Vídeo " else "Foto ") + item.name },
    ) {
        Box(Modifier.fillMaxSize().alpha(if (large) .35f else 1f)) {
            if (item.video) VideoThumb(item.uri) else AsyncImage(item.uri, null, Modifier.fillMaxSize(), contentScale = ContentScale.Crop)
        }
        if (on) Box(Modifier.fillMaxSize().border(3.dp, Brand, TileShape))
        if (large) Text("${MediaUpload.size(item.size)} · acima de 15 MB", Modifier.align(Alignment.BottomStart).padding(6.dp).background(noxxie.danger, RoundedCornerShape(6.dp)).padding(5.dp, 2.dp), Color.White, fontSize = 10.sp, lineHeight = 13.sp, fontWeight = FontWeight.Bold)
        else {
            DurationTag(item.seconds, Modifier.align(Alignment.BottomEnd).padding(6.dp), icon = true)
            Box(Modifier.align(Alignment.TopEnd).padding(6.dp).size(24.dp).background(if (on) Brand else Color(0x66000000), CircleShape).border(2.dp, if (on) Brand else Color.White, CircleShape), Alignment.Center) {
                if (on) Text("${order + 1}", color = OnBrand, fontSize = 12.sp, lineHeight = 16.sp, fontWeight = FontWeight.Bold)
            }
        }
    }
}

/** A miniatura que o Android já tem pronta; antes do 10, o primeiro quadro do vídeo. */
@Composable
private fun VideoThumb(uri: Uri) {
    val context = LocalContext.current
    val image: Bitmap? = if (Build.VERSION.SDK_INT >= 29) produceState<Bitmap?>(null, uri) {
        value = withContext(Dispatchers.IO) { runCatching { context.contentResolver.loadThumbnail(uri, Size(256, 256), null) }.getOrNull() }
    }.value else rememberPoster(uri)?.image
    if (image != null) Image(remember(image) { image.asImageBitmap() }, null, Modifier.fillMaxSize(), contentScale = ContentScale.Crop)
}
