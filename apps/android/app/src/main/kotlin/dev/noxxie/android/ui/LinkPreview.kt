package dev.noxxie.android.ui

import android.annotation.SuppressLint
import android.content.Context
import android.graphics.Color as AndroidColor
import android.net.Uri
import android.view.View
import android.view.ViewGroup
import android.webkit.RenderProcessGoneDetail
import android.webkit.WebChromeClient
import android.webkit.WebResourceError
import android.webkit.WebResourceRequest
import android.webkit.WebResourceResponse
import android.webkit.WebView
import android.webkit.WebViewClient
import androidx.compose.animation.core.RepeatMode
import androidx.compose.animation.core.animateFloat
import androidx.compose.animation.core.infiniteRepeatable
import androidx.compose.animation.core.rememberInfiniteTransition
import androidx.compose.animation.core.tween
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.rounded.OpenInNew
import androidx.compose.material.icons.rounded.Close
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalUriHandler
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.text.withStyle
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.viewinterop.AndroidView
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import androidx.core.net.toUri
import androidx.lifecycle.compose.LifecycleResumeEffect
import coil3.compose.AsyncImage
import dev.noxxie.api.LinkKind
import dev.noxxie.api.LinkPreview
import kotlinx.coroutines.delay

private val CardShape = RoundedCornerShape(14.dp)
private val LinkPreview.place get() = site.ifEmpty { url.toUri().host.orEmpty().removePrefix("www.") }
private val LinkPreview.vertical get() = kind == LinkKind.REEL

@Composable
private fun LinkPreview.opener(): () -> Unit {
    val links = LocalUriHandler.current
    // Só endereço da web: a prévia não pode abrir outro app por um esquema próprio.
    return { if (url.startsWith("https://", true) || url.startsWith("http://", true)) links.openUri(url) }
}

/** O cartão embaixo da mensagem (`linkcard` do protótipo). */
@Composable
fun LinkCard(preview: LinkPreview, createdAt: String) {
    val kind by produceState(preview.shownKind(createdAt), preview, createdAt) {
        value = preview.shownKind(createdAt)
        if (value == LinkKind.LOADING) { delay(preview.loadingLeft(createdAt)); value = LinkKind.NONE }
    }
    when (kind) {
        LinkKind.LOADING -> Skeleton()
        LinkKind.VIDEO, LinkKind.REEL -> if (preview.playable || preview.image != null || preview.title != null) VideoCard(preview) else PlainCard(preview)
        LinkKind.ARTICLE -> if (preview.title != null || preview.image != null) ArticleCard(preview) else PlainCard(preview)
        LinkKind.POST -> if (preview.description != null || preview.author != null) PostCard(preview) else PlainCard(preview)
        LinkKind.NONE -> PlainCard(preview)
    }
}

@Composable
private fun Modifier.card(width: Dp) = padding(top = 6.dp).widthIn(max = width).fillMaxWidth().clip(CardShape).background(MaterialTheme.colorScheme.surfaceContainerHigh).border(1.dp, noxxie.line, CardShape)

@Composable
private fun Favicon(preview: LinkPreview, size: Dp) = Box(Modifier.size(size).clip(RoundedCornerShape(size * .22f)).background(noxxie.fillHover), Alignment.Center) {
    val icon = preview.icon
    if (icon != null) AsyncImage(LocalStore.current.api.mediaUrl(icon), null, Modifier.fillMaxSize())
    else Text(preview.place.take(1).uppercase(), fontSize = (size.value * .5f).sp, lineHeight = (size.value * .6f).sp, fontWeight = FontWeight.Bold)
}

@Composable
private fun SiteRow(preview: LinkPreview) = Row(horizontalArrangement = Arrangement.spacedBy(6.dp), verticalAlignment = Alignment.CenterVertically) {
    Favicon(preview, 16.dp)
    Text(preview.place, color = noxxie.subtle, fontSize = 12.sp, lineHeight = 16.sp, fontWeight = FontWeight.SemiBold, maxLines = 1, overflow = TextOverflow.Ellipsis)
}

@Composable
private fun CardText(preview: LinkPreview) = Column(Modifier.padding(12.dp, 10.dp), Arrangement.spacedBy(4.dp)) {
    SiteRow(preview)
    preview.title?.let { Text(it, fontSize = 15.sp, lineHeight = 20.sp, fontWeight = FontWeight.Bold, maxLines = 2, overflow = TextOverflow.Ellipsis) }
    preview.byline?.let { Text(it, color = MaterialTheme.colorScheme.onSurfaceVariant, fontSize = 13.sp, lineHeight = 18.sp, maxLines = 2, overflow = TextOverflow.Ellipsis) }
}

@Composable
private fun ArticleCard(preview: LinkPreview) = Column(Modifier.card(440.dp).clickable(onClickLabel = "Abrir no navegador", onClick = preview.opener())) {
    preview.image?.let { image ->
        val width = image.width ?: 0; val height = image.height ?: 0
        // Imagem muito alta ou muito larga não toma a conversa.
        val ratio = if (width > 0 && height > 0) (width.toFloat() / height).coerceIn(4 / 3f, 2.4f) else 1.91f
        AsyncImage(LocalStore.current.api.mediaUrl(image.url), null, Modifier.fillMaxWidth().aspectRatio(ratio).background(noxxie.fill), contentScale = ContentScale.Crop)
    }
    CardText(preview)
}

/** Vídeo toca aqui dentro; sem player, abre no navegador. */
@Composable
private fun VideoCard(preview: LinkPreview) {
    val store = LocalStore.current
    val open = preview.opener()
    val player = store.api.playerUrl(preview)
    var playing by remember(preview.url) { mutableStateOf(false) }
    Column(Modifier.card(if (preview.vertical) 240.dp else 440.dp)) {
        Box(Modifier.fillMaxWidth().aspectRatio(if (preview.vertical) 9 / 16f else 16 / 9f).background(Color(0xFF151515)), Alignment.Center) {
            if (playing && player != null) Player(player, Modifier.fillMaxSize()) { playing = false; store.notify("Não foi possível tocar aqui. Toque no título para abrir no navegador.") }
            else Box(Modifier.fillMaxSize().clickable(onClickLabel = if (player != null) "Tocar" else "Abrir no navegador") { if (player != null) playing = true else open() }, Alignment.Center) {
                preview.image?.let { AsyncImage(store.api.mediaUrl(it.url), null, Modifier.fillMaxSize(), contentScale = ContentScale.Crop) }
                PlayCircle(60.dp)
                if (player != null) Row(Modifier.align(Alignment.TopStart).padding(8.dp).background(Color(0xB3000000), CircleShape).padding(8.dp, 3.dp), Arrangement.spacedBy(6.dp), Alignment.CenterVertically) {
                    Box(Modifier.size(6.dp).background(Brand, CircleShape))
                    Text("Toca no noxxie", color = Color.White, fontSize = 11.sp, lineHeight = 14.sp, fontWeight = FontWeight.Bold)
                }
                DurationTag(preview.duration?.toLong(), Modifier.align(Alignment.BottomEnd).padding(8.dp))
            }
        }
        Box(Modifier.fillMaxWidth().clickable(onClickLabel = "Abrir no navegador", onClick = open)) { CardText(preview) }
    }
}

/** Post de rede social: quem escreveu e o texto. */
@Composable
private fun PostCard(preview: LinkPreview) = Column(Modifier.card(440.dp).clickable(onClickLabel = "Abrir no navegador", onClick = preview.opener()).padding(12.dp), Arrangement.spacedBy(8.dp)) {
    val name = preview.author?.name?.ifEmpty { null } ?: preview.title ?: preview.place
    Row(horizontalArrangement = Arrangement.spacedBy(10.dp), verticalAlignment = Alignment.CenterVertically) {
        Box(Modifier.size(32.dp).background(noxxie.brandSoft, CircleShape), Alignment.Center) { Text(initials(name).take(1), color = noxxie.brandText, fontSize = 14.sp, lineHeight = 18.sp, fontWeight = FontWeight.Bold) }
        Column(Modifier.weight(1f)) {
            Text(name, fontSize = 15.sp, lineHeight = 19.sp, fontWeight = FontWeight.Bold, maxLines = 1, overflow = TextOverflow.Ellipsis)
            preview.author?.handle?.ifEmpty { null }?.let { Text("@" + it.removePrefix("@"), color = noxxie.subtle, fontSize = 13.sp, lineHeight = 17.sp, maxLines = 1, overflow = TextOverflow.Ellipsis) }
        }
        Favicon(preview, 16.dp)
    }
    preview.description?.let { Text(it, fontSize = 15.sp, lineHeight = 21.sp, maxLines = 12, overflow = TextOverflow.Ellipsis) }
    preview.image?.let { image ->
        val width = image.width ?: 0; val height = image.height ?: 0
        AsyncImage(LocalStore.current.api.mediaUrl(image.url), null, Modifier.fillMaxWidth().aspectRatio(if (width > 0 && height > 0) (width.toFloat() / height).coerceIn(1f, 2.4f) else 16 / 9f).clip(RoundedCornerShape(10.dp)).background(noxxie.fill), contentScale = ContentScale.Crop)
    }
    Text(listOfNotNull(preview.publishedAt?.let(::longDate)?.ifEmpty { null }, preview.place).joinToString(" · "), color = noxxie.subtle, fontSize = 12.sp, lineHeight = 16.sp)
}

@Composable
private fun PlainCard(preview: LinkPreview) = Row(
    Modifier.card(360.dp).clickable(onClickLabel = "Abrir no navegador", onClick = preview.opener()).padding(12.dp), Arrangement.spacedBy(12.dp), Alignment.CenterVertically,
) {
    Favicon(preview, 36.dp)
    Column(Modifier.weight(1f)) {
        Text(preview.place, fontSize = 15.sp, lineHeight = 20.sp, fontWeight = FontWeight.Bold, maxLines = 1, overflow = TextOverflow.Ellipsis)
        Text("Sem prévia · abre no navegador", color = MaterialTheme.colorScheme.onSurfaceVariant, fontSize = 13.sp, lineHeight = 18.sp)
    }
    Icon(Icons.AutoMirrored.Rounded.OpenInNew, null, Modifier.size(18.dp), noxxie.subtle)
}

@Composable
private fun Skeleton() {
    val pulse by rememberInfiniteTransition(label = "prévia").animateFloat(.5f, 1f, infiniteRepeatable(tween(800), RepeatMode.Reverse), label = "prévia")
    val bone = noxxie.fillHover
    Row(Modifier.card(440.dp).clearAndSetSemantics { contentDescription = "Buscando prévia do link" }.padding(12.dp).graphicsLayer { alpha = pulse }, Arrangement.spacedBy(12.dp), Alignment.CenterVertically) {
        Box(Modifier.size(72.dp, 48.dp).background(bone, RoundedCornerShape(8.dp)))
        Column(Modifier.weight(1f), Arrangement.spacedBy(8.dp)) { listOf(.35f, .9f, .6f).forEach { Box(Modifier.fillMaxWidth(it).height(10.dp).background(bone, CircleShape)) } }
    }
}

// ---- Rascunho ----

/** A prévia do link sendo escrito, com a opção de enviar sem ela. */
@Composable
fun LinkDraft(preview: LinkPreview, onRemove: () -> Unit) = Row(
    Modifier.fillMaxWidth().padding(vertical = 4.dp).clip(CardShape).background(MaterialTheme.colorScheme.surfaceContainerHigh).padding(start = 10.dp, top = 8.dp, bottom = 8.dp), Arrangement.spacedBy(10.dp), Alignment.CenterVertically,
) {
    val image = preview.image
    if (image != null) AsyncImage(LocalStore.current.api.mediaUrl(image.url), null, Modifier.size(72.dp, 48.dp).clip(RoundedCornerShape(8.dp)).background(noxxie.fill), contentScale = ContentScale.Crop)
    else Favicon(preview, 36.dp)
    Column(Modifier.weight(1f)) {
        val brand = noxxie.brandText
        Text(buildAnnotatedString {
            append(preview.place)
            if (preview.playable) withStyle(SpanStyle(color = brand)) { append(" · toca no noxxie") }
        }, color = noxxie.subtle, fontSize = 12.sp, lineHeight = 16.sp, fontWeight = FontWeight.SemiBold, maxLines = 1, overflow = TextOverflow.Ellipsis)
        Text(
            when {
                preview.kind == LinkKind.POST && preview.description != null -> listOfNotNull(preview.author?.name?.ifEmpty { null }, preview.description).joinToString(": ")
                preview.title != null -> preview.title!!
                preview.playable -> "Vídeo"
                else -> "Sem prévia, vai só o link"
            }, fontSize = 14.sp, lineHeight = 19.sp, maxLines = 1, overflow = TextOverflow.Ellipsis,
        )
    }
    BarButton(Icons.Rounded.Close, "Enviar sem a prévia", iconSize = 20.dp, onClick = onRemove)
}

/** Depois de tirar a prévia: dá para voltar atrás. */
@Composable
fun LinkDraftRemoved(onRestore: () -> Unit) = Row(Modifier.fillMaxWidth().padding(start = 8.dp), verticalAlignment = Alignment.CenterVertically) {
    Text("O link vai sem prévia.", color = noxxie.subtle, style = MaterialTheme.typography.bodyMedium)
    TextButton(onRestore) { Text("Mostrar prévia") }
}

// ---- Player ----

/**
 * A página de player da nossa API (`/api/embed/...`) num WebView, o único do app. Nada além dela
 * abre aqui: o resto vai para o navegador. Sai da memória junto com o cartão.
 */
@Composable
private fun Player(url: String, modifier: Modifier, onFail: () -> Unit) {
    val links = LocalUriHandler.current
    val fail by rememberUpdatedState(onFail)
    var full by remember { mutableStateOf<View?>(null) }
    var leave by remember { mutableStateOf<WebChromeClient.CustomViewCallback?>(null) }
    var web by remember { mutableStateOf<WebView?>(null) }
    AndroidView({ context ->
        playerView(
            context, url, onExternal = { runCatching { links.openUri(it.toString()) } }, onFail = { fail() },
            onFull = { view, callback -> full = view; leave = callback },
        ).also { web = it }
    }, modifier, onRelease = { web = null; it.stopLoading(); (it.parent as? ViewGroup)?.removeView(it); it.destroy() })
    // Com o app fora da tela, o vídeo para.
    LifecycleResumeEffect(web) { web?.onResume(); onPauseOrDispose { web?.onPause() } }
    full?.let { view ->
        Dialog({ leave?.onCustomViewHidden(); full = null }, DialogProperties(usePlatformDefaultWidth = false, decorFitsSystemWindows = false)) {
            AndroidView({ (view.parent as? ViewGroup)?.removeView(view); view }, Modifier.fillMaxSize().background(Color.Black))
        }
    }
}

@SuppressLint("SetJavaScriptEnabled") // O player do YouTube e o do Instagram são JavaScript.
private fun playerView(context: Context, url: String, onExternal: (Uri) -> Unit, onFail: () -> Unit, onFull: (View?, WebChromeClient.CustomViewCallback?) -> Unit) = WebView(context).apply {
    layoutParams = ViewGroup.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT)
    setBackgroundColor(AndroidColor.BLACK)
    settings.apply {
        javaScriptEnabled = true
        domStorageEnabled = true
        allowFileAccess = false
        allowContentAccess = false
        // A pessoa já tocou no botão do cartão.
        mediaPlaybackRequiresUserGesture = false
    }
    webViewClient = object : WebViewClient() {
        override fun shouldOverrideUrlLoading(view: WebView, request: WebResourceRequest): Boolean {
            val target = request.url
            val web = target.scheme == "https" || target.scheme == "http"
            if (!request.isForMainFrame) return !web
            if (target.toString() == url) return false
            if (web) onExternal(target)
            return true
        }
        override fun onReceivedError(view: WebView, request: WebResourceRequest, error: WebResourceError) { if (request.isForMainFrame) onFail() }
        override fun onReceivedHttpError(view: WebView, request: WebResourceRequest, response: WebResourceResponse) { if (request.isForMainFrame) onFail() }
        // Sem isto, a queda do processo do WebView derruba o app.
        override fun onRenderProcessGone(view: WebView, detail: RenderProcessGoneDetail): Boolean { onFail(); return true }
    }
    webChromeClient = object : WebChromeClient() {
        override fun onShowCustomView(view: View, callback: CustomViewCallback) = onFull(view, callback)
        override fun onHideCustomView() = onFull(null, null)
    }
    loadUrl(url)
}
