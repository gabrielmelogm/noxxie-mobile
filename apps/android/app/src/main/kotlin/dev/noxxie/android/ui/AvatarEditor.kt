package dev.noxxie.android.ui

import android.Manifest
import android.content.ActivityNotFoundException
import android.content.Context
import android.content.pm.PackageManager
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Color as AndroidColor
import android.graphics.Paint
import android.graphics.Rect
import android.net.Uri
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.PickVisualMediaRequest
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.gestures.detectTransformGestures
import androidx.compose.foundation.layout.*
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.listSaver
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clipToBounds
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Rect as ComposeRect
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.FilterQuality
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.PathFillType
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.IntOffset
import androidx.compose.ui.unit.IntSize
import androidx.compose.ui.unit.dp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import androidx.core.content.FileProvider
import androidx.core.net.toUri
import coil3.SingletonImageLoader
import coil3.request.CachePolicy
import coil3.request.ImageRequest
import coil3.request.SuccessResult
import coil3.request.allowHardware
import coil3.size.Precision
import coil3.size.Scale
import coil3.toBitmap
import dev.noxxie.api.AvatarCrop
import dev.noxxie.api.AvatarUpload
import dev.noxxie.api.Change
import dev.noxxie.api.DiscordStatus
import dev.noxxie.api.PlanText
import dev.noxxie.api.User
import java.io.ByteArrayOutputStream
import java.io.File
import java.io.IOException
import kotlin.math.roundToInt
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import okio.buffer
import okio.source

private enum class AvatarSheet { OPTIONS, SOURCE, GIF, REMOVE }

/**
 * O avatar na tela Perfil: de onde ele vem, quanto ocupa e a folha para trocar (`AndroidAvatar*`
 * do protótipo). Tudo aqui salva na hora e não mexe no que está sendo editado no resto da tela.
 */
@Composable
fun AvatarEditor(me: User) {
    val store = LocalStore.current
    val context = LocalContext.current
    val task = rememberTask()
    var sheet by rememberSaveable { mutableStateOf<AvatarSheet?>(null) }
    // O endereço, e não a imagem, para o recorte sobreviver à rotação e à câmera.
    var source by rememberSaveable { mutableStateOf<String?>(null) }
    var shot by rememberSaveable { mutableStateOf<String?>(null) }
    val discord by produceState<DiscordStatus?>(null, store.foreground) {
        // Sem Discord ou sem conexão, a opção fica desabilitada.
        try { value = store.api.discord() } catch (error: CancellationException) { throw error } catch (_: Exception) {}
    }

    val gallery = rememberLauncherForActivityResult(ActivityResultContracts.PickVisualMedia()) { uri -> if (uri != null) source = uri.toString() }
    val picture = rememberLauncherForActivityResult(ActivityResultContracts.TakePicture()) { saved ->
        val file = shot?.let(::File)
        shot = null
        if (saved && file != null) source = file.toUri().toString() else file?.delete()
    }
    val camera = rememberPermission(Manifest.permission.CAMERA, "Permita a câmera nas configurações do Android para tirar a foto.") {
        val file = File(context.cacheDir, "exports").apply { mkdirs() }.resolve("avatar-${System.currentTimeMillis()}.jpg")
        shot = file.path
        try { picture.launch(FileProvider.getUriForFile(context, "${context.packageName}.files", file)) }
        catch (_: ActivityNotFoundException) { shot = null; store.notify("Nenhum app de câmera encontrado.") }
    }
    fun openGallery() = gallery.launch(PickVisualMediaRequest(ActivityResultContracts.PickVisualMedia.ImageOnly))
    fun save(notice: String, change: suspend () -> User) = task { store.profileChanged(change()); store.notify(notice) }

    Group("Avatar") {
        val (title, note) = describeAvatar(me, (me.limits ?: store.config.plans.free).storageBytes)
        Item(title, note, leading = { Avatar(me, 52.dp) }, trailing = {
            if (task.busy) CircularProgressIndicator(Modifier.size(24.dp), strokeWidth = 2.dp)
            else CapsuleButton("Alterar") { sheet = AvatarSheet.OPTIONS }
        })
    }

    when (sheet) {
        AvatarSheet.OPTIONS -> AvatarOptions(me, discord, { sheet = null }, onPhoto = {
            // A câmera da chamada e a do sistema não funcionam juntas.
            val hasCamera = context.packageManager.hasSystemFeature(PackageManager.FEATURE_CAMERA_ANY) && !store.call.camera
            if (hasCamera) sheet = AvatarSheet.SOURCE else { sheet = null; openGallery() }
        }, onGif = { sheet = AvatarSheet.GIF }, onDiscord = {
            sheet = null
            save("Usando a foto do Discord") { store.api.updateDiscord(useAvatar = true); store.api.me() }
        }, onRemove = { sheet = AvatarSheet.REMOVE })
        AvatarSheet.SOURCE -> ModalBottomSheet({ sheet = null }) {
            Column(Modifier.padding(bottom = 24.dp)) {
                SheetTitle("Carregar foto")
                Item("Escolher da galeria", icon = Icons.Rounded.PhotoLibrary) { sheet = null; openGallery() }
                Item("Tirar foto", icon = Icons.Rounded.PhotoCamera) { sheet = null; camera() }
            }
        }
        AvatarSheet.GIF -> GifSheet({ sheet = null }) { gif ->
            sheet = null
            save("GIF salvo como avatar") { store.api.updateProfile(avatarGif = Change(gif.choice())) }
        }
        AvatarSheet.REMOVE -> Confirm("Remover foto?", "Fica o avatar padrão com a sua inicial. Você pode colocar outra quando quiser.", "Remover foto", onDismiss = { sheet = null }) {
            sheet = null
            save("Foto removida") { store.api.removeAvatar() }
        }
        null -> Unit
    }

    source?.let { uri ->
        fun close() { discardShot(context, uri); source = null }
        AvatarCropDialog(uri, onDismiss = ::close, onOther = ::openGallery) { jpeg, original ->
            val saved = store.api.uploadAvatar(jpeg)
            store.profileChanged(saved)
            store.notify(saved.avatarBytes?.let { "Foto salva · ${fileSize(original)} → ${fileSize(it)}" } ?: "Foto salva")
            close()
        }
        // Trocar por outra foto também descarta a que a câmera gravou.
        DisposableEffect(uri) { onDispose { if (source != null && source != uri) discardShot(context, uri) } }
    }
}

private fun describeAvatar(me: User, quota: Long): Pair<String, String?> = when {
    me.avatar == null -> "Avatar padrão" to "Sem foto, aparece a sua inicial"
    me.avatarSource == "upload" -> "Sua foto" to me.avatarBytes?.let { "Ocupa ${fileSize(it)} dos seus ${PlanText.storage(quota)} na nuvem" }
    me.avatarSource == "gif" -> "GIF do Klipy" to "Não ocupa espaço na nuvem"
    me.avatarSource == "discord" -> "Foto do Discord" to "Acompanha a foto do Discord"
    me.avatarSource == "google" -> "Foto do Google" to "Não ocupa espaço na nuvem"
    else -> "Sua foto" to null
}

@Composable
private fun SheetTitle(text: String) = Text(text, Modifier.padding(16.dp, 0.dp, 16.dp, 8.dp).semantics { heading() }, style = MaterialTheme.typography.titleLarge)

@Composable
private fun AvatarOptions(me: User, discord: DiscordStatus?, onDismiss: () -> Unit, onPhoto: () -> Unit, onGif: () -> Unit, onDiscord: () -> Unit, onRemove: () -> Unit) {
    val account = discord?.account
    ModalBottomSheet(onDismiss, sheetState = rememberModalBottomSheetState(true)) {
        Column(Modifier.padding(bottom = 24.dp)) {
            SheetTitle("Alterar avatar")
            Item("Carregar foto", "Da galeria ou da câmera. Você recorta em círculo e a gente compacta.", Icons.Rounded.AddAPhoto, onClick = onPhoto)
            Item("Usar GIF", "Do Klipy. Não ocupa seu espaço na nuvem.", Icons.Rounded.Gif, onClick = onGif)
            Box(Modifier.alpha(if (account != null) 1f else .45f)) {
                Item(
                    "Usar foto do Discord",
                    if (account != null) "Conectado como ${account.displayName?.ifBlank { null } ?: account.username}. Acompanha a foto de lá." else "Conecte o Discord em Conexões para usar.",
                    Icons.Rounded.Link, enabled = account != null, onClick = onDiscord,
                )
            }
            Box(Modifier.alpha(if (me.avatar != null) 1f else .45f)) {
                Item("Remover foto", "Volta para o avatar padrão com a inicial.", Icons.Rounded.Delete, danger = true, enabled = me.avatar != null, onClick = onRemove)
            }
        }
    }
}

// ---- Recorte ----

private class Photo(val bitmap: Bitmap, val bytes: Long)

private val CropSaver = listSaver<MutableState<AvatarCrop?>, Double>(
    { state -> state.value?.let { listOf(it.width.toDouble(), it.height.toDouble(), it.zoom, it.x, it.y) }.orEmpty() },
    { saved -> mutableStateOf(if (saved.isEmpty()) null else AvatarCrop(saved[0].toInt(), saved[1].toInt()).zoomTo(saved[2]).pan(saved[3], saved[4])) },
)

/** Recorte circular em tela cheia: arrastar, pinça e zoom de 1 a 3×. */
@Composable
private fun AvatarCropDialog(uri: String, onDismiss: () -> Unit, onOther: () -> Unit, onSave: suspend (ByteArray, Long) -> Unit) {
    val context = LocalContext.current
    val task = rememberTask()
    var photo by remember(uri) { mutableStateOf<Photo?>(null) }
    var crop by rememberSaveable(uri, saver = CropSaver) { mutableStateOf(null) }
    LaunchedEffect(uri) {
        task(inline = true) {
            val opened = openPhoto(context, uri.toUri())
            // Depois de girar a tela, o recorte guardado continua valendo.
            if (crop?.let { it.width == opened.bitmap.width && it.height == opened.bitmap.height } != true) crop = AvatarCrop(opened.bitmap.width, opened.bitmap.height)
            photo = opened
        }
    }
    // Fechar só pelo X e pelo voltar, e nunca no meio do envio.
    Dialog({ if (!task.busy || photo == null) onDismiss() }, DialogProperties(dismissOnClickOutside = false, usePlatformDefaultWidth = false, decorFitsSystemWindows = false)) {
        MaterialTheme(colorScheme = darkColorScheme(primary = Brand, onPrimary = OnBrand)) {
            CompositionLocalProvider(LocalContentColor provides Color.White) {
                Column(Modifier.fillMaxSize().background(Color.Black).safeDrawingPadding()) {
                    Row(Modifier.fillMaxWidth().height(64.dp).padding(horizontal = 4.dp), verticalAlignment = Alignment.CenterVertically) {
                        IconButton(onDismiss, enabled = !task.busy || photo == null) { Icon(Icons.Rounded.Close, "Cancelar") }
                        Text("Recortar foto", Modifier.weight(1f).padding(horizontal = 8.dp).semantics { heading() }, style = MaterialTheme.typography.titleLarge)
                        TextButton({
                            val ready = photo; val area = crop?.source
                            if (ready != null && area != null) task(inline = true) { onSave(withContext(Dispatchers.Default) { encode(ready.bitmap, area) }, ready.bytes) }
                        }, enabled = photo != null && !task.busy) { Text(if (task.busy && photo != null) "Salvando…" else "Salvar", fontWeight = FontWeight.Bold) }
                    }
                    BoxWithConstraints(Modifier.weight(1f).fillMaxWidth(), Alignment.Center) {
                        val side = minOf(maxWidth, maxHeight)
                        val ready = photo
                        if (ready != null) Stage(ready.bitmap, crop, Modifier.size(side), !task.busy) { crop = it(crop ?: return@Stage) }
                        if (task.busy) CircularProgressIndicator(color = Color.White)
                    }
                    Column(Modifier.fillMaxWidth().widthIn(max = 580.dp).align(Alignment.CenterHorizontally).padding(20.dp, 12.dp), Arrangement.spacedBy(12.dp), Alignment.CenterHorizontally) {
                        task.error?.let { Text(it, color = Color(0xFFFF8A8F), textAlign = TextAlign.Center) }
                        val zoom = crop?.zoom ?: 1.0
                        val percent = "${(zoom * 100).roundToInt()}%"
                        Row(Modifier.fillMaxWidth(), Arrangement.spacedBy(12.dp), Alignment.CenterVertically) {
                            Text("Zoom", style = MaterialTheme.typography.titleSmall)
                            Slider(zoom.toFloat(), { crop = crop?.zoomTo(it.toDouble()) }, Modifier.weight(1f).semantics { contentDescription = "Zoom"; stateDescription = percent }, enabled = photo != null && !task.busy, valueRange = AvatarCrop.MIN_ZOOM.toFloat()..AvatarCrop.MAX_ZOOM.toFloat())
                            Text(percent, Modifier.widthIn(min = 44.dp), Color(0xFFC7C7C7), textAlign = TextAlign.End, style = MaterialTheme.typography.bodyMedium)
                        }
                        Text("Ao salvar, vira 256 × 256 em WebP, geralmente entre 15 e 60 KB.", color = Color(0xFFA3A3A3), textAlign = TextAlign.Center, style = MaterialTheme.typography.bodySmall)
                        TextButton(onOther, enabled = !task.busy) { Text("Escolher outra foto") }
                    }
                }
            }
        }
    }
}

@Composable
private fun Stage(bitmap: Bitmap, crop: AvatarCrop?, modifier: Modifier, enabled: Boolean, onChange: ((AvatarCrop) -> AvatarCrop) -> Unit) {
    val image = remember(bitmap) { bitmap.asImageBitmap() }
    val change by rememberUpdatedState(onChange)
    if (crop != null) Canvas(
        modifier.clipToBounds().semantics { contentDescription = "Foto para recortar. Arraste para mover." }
            .then(if (enabled) Modifier.pointerInput(bitmap) {
                val diameter = size.width - 2 * MARGIN.toPx()
                detectTransformGestures { _, pan, zoom, _ -> change { it.zoomTo(it.zoom * zoom).pan(pan.x / diameter.toDouble(), pan.y / diameter.toDouble()) } }
            } else Modifier),
    ) {
        val diameter = size.width - 2 * MARGIN.toPx()
        val width = (crop.displayWidth * diameter).toFloat()
        val height = (crop.displayHeight * diameter).toFloat()
        val corner = Offset(center.x - width / 2 + (crop.x * diameter).toFloat(), center.y - height / 2 + (crop.y * diameter).toFloat())
        drawImage(image, dstOffset = IntOffset(corner.x.roundToInt(), corner.y.roundToInt()), dstSize = IntSize(width.roundToInt(), height.roundToInt()), filterQuality = FilterQuality.Medium)
        val circle = ComposeRect(center, diameter / 2)
        drawPath(Path().apply { fillType = PathFillType.EvenOdd; addRect(ComposeRect(Offset.Zero, Size(size.width, size.height))); addOval(circle) }, Color.Black.copy(alpha = .62f))
        drawCircle(Color.White, diameter / 2, style = Stroke(2.dp.toPx()))
    }
}

private val MARGIN = 24.dp

/** Apaga a foto que a câmera gravou no cache. A da galeria não é nossa. */
private fun discardShot(context: Context, uri: String) {
    val file = uri.toUri().takeIf { it.scheme == "file" }?.path?.let(::File) ?: return
    if (file.parentFile == File(context.cacheDir, "exports")) file.delete()
}

/** Abre a foto já na orientação certa (EXIF) e reduzida na leitura. O limite vale para a galeria: a câmera não deixa escolher. */
private suspend fun openPhoto(context: Context, uri: Uri): Photo {
    val unreadable = "Não foi possível abrir a imagem."
    val (data, size) = withContext(Dispatchers.IO) {
        if (uri.scheme == "file") uri to File(uri.path.orEmpty()).length()
        else try {
            (context.contentResolver.openInputStream(uri) ?: throw IOException(unreadable)).source().buffer().use {
                if (it.request(AvatarUpload.MAX_ORIGINAL_BYTES + 1)) throw TooLarge()
                it.readByteArray().let { bytes -> bytes to bytes.size.toLong() }
            }
        } catch (error: TooLarge) { throw error } catch (_: Exception) { throw IOException(unreadable) }
    }
    val request = ImageRequest.Builder(context).data(data)
        .size(AvatarUpload.MAX_DECODED_SIDE).scale(Scale.FIT).precision(Precision.INEXACT).allowHardware(false)
        .memoryCachePolicy(CachePolicy.DISABLED).diskCachePolicy(CachePolicy.DISABLED).build()
    val result = SingletonImageLoader.get(context).execute(request) as? SuccessResult ?: throw IOException(unreadable)
    return Photo(withContext(Dispatchers.Default) { result.image.toBitmap() }, size)
}

private class TooLarge : IOException("Essa imagem passa de 8 MB")

/** O quadrado escolhido em JPEG de 512 px; o servidor converte para WebP. */
private fun encode(bitmap: Bitmap, area: AvatarCrop.Square): ByteArray {
    var square = Bitmap.createBitmap(bitmap, area.x, area.y, area.side, area.side)
    // Reduz pela metade por vez: de uma vez só, a imagem fica serrilhada.
    while (square.width >= AvatarUpload.SIDE * 2) square = Bitmap.createScaledBitmap(square, square.width / 2, square.height / 2, true)
    val output = Bitmap.createBitmap(AvatarUpload.SIDE, AvatarUpload.SIDE, Bitmap.Config.ARGB_8888)
    Canvas(output).apply {
        // JPEG não tem transparência: sem fundo, ela viraria preto.
        drawColor(AndroidColor.WHITE)
        drawBitmap(square, null, Rect(0, 0, AvatarUpload.SIDE, AvatarUpload.SIDE), Paint(Paint.FILTER_BITMAP_FLAG))
    }
    return ByteArrayOutputStream().also { output.compress(Bitmap.CompressFormat.JPEG, 90, it) }.toByteArray()
}
