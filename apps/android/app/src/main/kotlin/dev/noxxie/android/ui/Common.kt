package dev.noxxie.android.ui

import android.content.ClipData
import android.content.Context
import android.content.Intent
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.selection.toggleable
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.rounded.ArrowBack
import androidx.compose.material.icons.automirrored.rounded.KeyboardArrowRight
import androidx.compose.material.icons.rounded.Check
import androidx.compose.material.icons.rounded.Close
import androidx.compose.material.icons.rounded.CloudOff
import androidx.compose.material.icons.rounded.Search
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.layout.layout
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.navigation.NavHostController
import coil3.compose.AsyncImage
import dev.noxxie.android.data.Store
import dev.noxxie.android.data.describe
import dev.noxxie.api.PresenceStatus
import dev.noxxie.api.Server
import dev.noxxie.api.User
import java.text.Normalizer
import java.time.Duration
import java.time.Instant
import java.time.LocalDate
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.util.Locale
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.launch

val LocalStore = staticCompositionLocalOf<Store> { error("Store") }
val LocalNav = staticCompositionLocalOf<NavHostController> { error("Nav") }

// ---- Texto e datas ----

private val BR = Locale.forLanguageTag("pt-BR")
private fun local(iso: String) = runCatching { Instant.parse(iso).atZone(ZoneId.systemDefault()) }.getOrNull()
fun clock(iso: String) = local(iso)?.format(DateTimeFormatter.ofPattern("HH:mm")).orEmpty()
fun day(iso: String): LocalDate? = local(iso)?.toLocalDate()
fun dayName(date: LocalDate): String = when (date) {
    LocalDate.now() -> "Hoje"
    LocalDate.now().minusDays(1) -> "Ontem"
    else -> date.format(DateTimeFormatter.ofPattern(if (date.year == LocalDate.now().year) "d 'de' MMMM" else "d 'de' MMMM 'de' yyyy", BR))
}
fun longDate(iso: String) = local(iso)?.format(DateTimeFormatter.ofPattern("d 'de' MMMM 'de' yyyy", BR)).orEmpty()
fun shortDate(iso: String): String {
    val date = day(iso) ?: return ""
    return when {
        date == LocalDate.now() -> clock(iso)
        date == LocalDate.now().minusDays(1) -> "Ontem"
        date > LocalDate.now().minusDays(7) -> date.format(DateTimeFormatter.ofPattern("EEE", BR)).removeSuffix(".").replaceFirstChar(Char::uppercase)
        else -> date.format(DateTimeFormatter.ofPattern("dd/MM/yy"))
    }
}
fun untilText(iso: String): String {
    val minutes = local(iso)?.let { Duration.between(Instant.now(), it).toMinutes() } ?: return ""
    return when {
        minutes < 1 -> "agora"
        minutes < 60 -> "em $minutes min"
        minutes < 48 * 60 -> "em " + count((minutes / 60).toInt(), "hora", "horas")
        else -> "em " + count((minutes / (24 * 60)).toInt(), "dia", "dias")
    }
}
fun count(n: Int, one: String, many: String) = "$n ${if (n == 1) one else many}"
/** Em base 1024, como os limites da API. */
fun fileSize(bytes: Long): String = when {
    bytes < 1024 -> "$bytes B"
    bytes < 1024 * 1024 -> "${bytes / 1024} KB"
    bytes < 1024L * 1024 * 1024 -> String.format(BR, "%.1f MB", bytes / 1048576.0)
    else -> String.format(BR, "%.1f GB", bytes / 1073741824.0)
}.replace(",0 ", " ")
/** Para buscar sem diferenciar acentos nem maiúsculas. */
fun fold(text: String) = Normalizer.normalize(text, Normalizer.Form.NFD).replace(Regex("\\p{M}+"), "").lowercase(BR)
fun String.matches(query: String) = query.isBlank() || fold(this).contains(fold(query.trim()))
fun initials(name: String) = name.trim().split(Regex("\\s+")).filter { it.isNotEmpty() }
    .let { words -> (words.take(1) + words.drop(1).takeLast(1)).joinToString("") { String(Character.toChars(it.codePointAt(0))) }.uppercase() }

fun share(context: Context, text: String) = context.startActivity(
    Intent.createChooser(Intent(Intent.ACTION_SEND).setType("text/plain").putExtra(Intent.EXTRA_TEXT, text), null),
)
fun copy(context: Context, text: String) =
    context.getSystemService(android.content.ClipboardManager::class.java).setPrimaryClip(ClipData.newPlainText("Noxxie", text))

val PresenceStatus.label get() = when (this) {
    PresenceStatus.ONLINE -> "Online"
    PresenceStatus.IDLE -> "Ausente"
    PresenceStatus.DND -> "Não perturbe"
    PresenceStatus.OFFLINE -> "Offline"
}

// ---- Pessoas e servidores ----

@Composable
fun Avatar(user: User, size: Dp = 44.dp, status: PresenceStatus? = null, ring: Boolean = false, modifier: Modifier = Modifier) {
    val store = LocalStore.current
    Box(modifier.size(size)) {
        Box(
            Modifier.fillMaxSize()
                .then(if (ring) Modifier.border(3.dp, noxxie.online, CircleShape).padding(5.dp) else Modifier)
                .clip(CircleShape).background(noxxie.brandSoft),
            Alignment.Center,
        ) {
            Text(initials(user.name), color = noxxie.brandText, fontWeight = FontWeight.Bold, fontSize = (size.value * .36f).sp, style = Tight)
            user.avatar?.let { AsyncImage(store.api.mediaUrl(it), null, Modifier.fillMaxSize(), contentScale = ContentScale.Crop) }
        }
        if (status != null) StatusDot(status, Modifier.align(Alignment.BottomEnd), (size.value * .3f).coerceIn(12f, 24f).dp)
    }
}

private val Tight = TextStyle(lineHeight = 1.sp)

/** Cada status tem uma forma própria, além da cor. */
@Composable
fun StatusDot(status: PresenceStatus, modifier: Modifier = Modifier, size: Dp = 14.dp, gap: Color = MaterialTheme.colorScheme.surface) {
    val color = when (status) {
        PresenceStatus.ONLINE -> noxxie.online
        PresenceStatus.IDLE -> noxxie.idle
        PresenceStatus.DND -> MaterialTheme.colorScheme.error
        PresenceStatus.OFFLINE -> noxxie.offline
    }
    Box(modifier.size(size).background(gap, CircleShape).padding(2.dp).background(color, CircleShape).semantics { contentDescription = status.label }, Alignment.Center) {
        when (status) {
            PresenceStatus.DND -> Box(Modifier.fillMaxWidth(.55f).height(2.dp).background(gap, CircleShape))
            PresenceStatus.OFFLINE -> Box(Modifier.fillMaxSize(.5f).background(gap, CircleShape))
            PresenceStatus.IDLE -> Box(Modifier.fillMaxSize(.62f).align(Alignment.TopStart).background(gap, CircleShape))
            PresenceStatus.ONLINE -> Unit
        }
    }
}

/** Ícone do servidor: iniciais sobre `--fill-hover`, ou sobre a marca quando tem novidade ou está aberto. */
@Composable
fun ServerIcon(name: String, icon: String?, size: Dp = 48.dp, highlighted: Boolean = false) {
    val store = LocalStore.current
    Box(Modifier.size(size).clip(RoundedCornerShape(size * .32f)).background(if (highlighted) Brand else noxxie.fillHover), Alignment.Center) {
        Text(initials(name), color = if (highlighted) OnBrand else MaterialTheme.colorScheme.onSurface, fontWeight = FontWeight.ExtraBold, fontSize = (size.value * .32f).sp, style = Tight)
        icon?.let { AsyncImage(store.api.mediaUrl(it), null, Modifier.fillMaxSize(), contentScale = ContentScale.Crop) }
    }
}

@Composable
fun ServerIcon(server: Server, size: Dp = 48.dp, highlighted: Boolean = false) = ServerIcon(server.name, server.icon, size, highlighted)

// ---- Estrutura ----

/** Tela interna: barra do topo com voltar (64 dp, como no protótipo), e o conteúdo respeitando as barras do sistema. */
@Composable
fun Screen(
    title: String,
    subtitle: String? = null,
    close: Boolean = false,
    actions: @Composable RowScope.() -> Unit = {},
    floating: @Composable () -> Unit = {},
    bottom: @Composable () -> Unit = {},
    content: @Composable ColumnScope.() -> Unit,
) {
    val nav = LocalNav.current
    Scaffold(
        topBar = {
            if (close) TopBar(title = {
                BarButton(Icons.Rounded.Close, "Fechar") { nav.popBackStack() }
                BarTitle(title, subtitle)
            }, actions = actions)
            else TopBar({ nav.popBackStack() }, title = { BarTitle(title, subtitle) }, actions = actions)
        },
        floatingActionButton = floating, bottomBar = bottom,
        contentWindowInsets = WindowInsets.safeDrawing.only(WindowInsetsSides.Horizontal + WindowInsetsSides.Bottom),
    ) { padding -> Column(Modifier.padding(padding).consumeWindowInsets(padding).fillMaxSize(), content = content) }
}

/** Quanto os grupos podem passar da margem do pai para ocupar a largura toda. */
val LocalBleed = compositionLocalOf { 0.dp }

/** Estica até as bordas da tela, desfazendo a margem lateral do pai (`LocalBleed`). */
@Composable
fun Modifier.bleed(): Modifier {
    val bleed = LocalBleed.current
    return if (bleed == 0.dp) this else layout { measurable, constraints ->
        val extra = (bleed * 2).roundToPx()
        val width = constraints.maxWidth + extra
        val placeable = measurable.measure(constraints.copy(minWidth = width, maxWidth = width))
        layout(constraints.maxWidth, placeable.height) { placeable.place(-bleed.roundToPx(), 0) }
    }
}

/** Formulários e configurações: rola e sobe com o teclado. */
@Composable
fun Scrolling(spacing: Dp = 16.dp, content: @Composable ColumnScope.() -> Unit) = CompositionLocalProvider(LocalBleed provides 16.dp) {
    Column(
        Modifier.fillMaxSize().imePadding().verticalScroll(rememberScrollState()).padding(start = 16.dp, end = 16.dp, top = 8.dp, bottom = 24.dp),
        Arrangement.spacedBy(spacing), content = content,
    )
}

@Composable
fun Heading(text: String, modifier: Modifier = Modifier, action: @Composable () -> Unit = {}) =
    Row(modifier.fillMaxWidth().padding(start = 16.dp, end = 4.dp).heightIn(min = 44.dp), verticalAlignment = Alignment.CenterVertically) {
        Text(text, Modifier.weight(1f).semantics { heading() }, style = MaterialTheme.typography.titleSmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
        action()
    }

/** Grupo de linhas (`.group` do protótipo): largura total, sem cartão, título na cor da marca. */
@Composable
fun Group(title: String? = null, footer: String? = null, content: @Composable ColumnScope.() -> Unit) = Column(Modifier.bleed()) {
    title?.let { Text(it, Modifier.fillMaxWidth().padding(16.dp, 4.dp, 16.dp, 4.dp).semantics { heading() }, noxxie.brandText, style = MaterialTheme.typography.titleSmall) }
    Column(content = content)
    footer?.let { GroupFooter(it, Modifier.padding(bottom = 4.dp)) }
}

/** Uma linha de lista do Material 3: 56 dp, texto de 16 sp, sem seta. */
@Composable
fun Item(
    title: String, subtitle: String? = null, icon: ImageVector? = null, danger: Boolean = false, enabled: Boolean = true, chevron: Boolean = false,
    leading: (@Composable () -> Unit)? = null, trailing: (@Composable () -> Unit)? = null, maxLines: Int = 4, onClick: (() -> Unit)? = null,
) {
    val color = if (danger) noxxie.dangerText else MaterialTheme.colorScheme.onSurface
    ListItem(
        headlineContent = { Text(title, maxLines = 2, overflow = TextOverflow.Ellipsis) },
        supportingContent = subtitle?.let { { Text(it, maxLines = maxLines, overflow = TextOverflow.Ellipsis) } },
        leadingContent = leading ?: icon?.let { { Icon(it, null) } },
        trailingContent = trailing,
        colors = ListItemDefaults.colors(containerColor = Color.Transparent, headlineColor = color, leadingIconColor = if (danger) color else MaterialTheme.colorScheme.onSurfaceVariant),
        modifier = Modifier.then(if (onClick != null) Modifier.clickable(enabled, onClick = onClick) else Modifier),
    )
}

@Composable
fun Toggle(title: String, subtitle: String? = null, icon: ImageVector? = null, checked: Boolean, enabled: Boolean = true, onChange: (Boolean) -> Unit) = ListItem(
    headlineContent = { Text(title) },
    supportingContent = subtitle?.let { { Text(it) } },
    leadingContent = icon?.let { { Icon(it, null) } },
    trailingContent = { Switch(checked, null, enabled = enabled) },
    colors = ListItemDefaults.colors(containerColor = Color.Transparent),
    modifier = Modifier.toggleableRow(checked, enabled, onChange),
)

private fun Modifier.toggleableRow(checked: Boolean, enabled: Boolean, onChange: (Boolean) -> Unit) =
    toggleable(checked, enabled = enabled, role = Role.Switch, onValueChange = onChange)

@Composable
fun Choice(title: String, subtitle: String? = null, selected: Boolean, leading: (@Composable () -> Unit)? = null, onClick: () -> Unit) = ListItem(
    headlineContent = { Text(title) },
    supportingContent = subtitle?.let { { Text(it) } },
    leadingContent = leading,
    trailingContent = { RadioButton(selected, null) },
    colors = ListItemDefaults.colors(containerColor = Color.Transparent),
    modifier = Modifier.selectable(selected, role = Role.RadioButton, onClick = onClick),
)

@Composable
fun CheckRow(title: String, checked: Boolean, enabled: Boolean = true, leading: (@Composable () -> Unit)? = null, onChange: (Boolean) -> Unit) = ListItem(
    headlineContent = { Text(title) },
    leadingContent = leading,
    trailingContent = { Checkbox(checked, null, enabled = enabled) },
    colors = ListItemDefaults.colors(containerColor = Color.Transparent),
    modifier = Modifier.toggleableRow(checked, enabled, onChange),
)

// ---- Estados ----

@Composable
fun Loading(modifier: Modifier = Modifier) {
    val store = LocalStore.current
    var seen by remember { mutableIntStateOf(store.failures) }
    if (store.failures == seen) Box(modifier.fillMaxWidth().padding(48.dp), Alignment.Center) { CircularProgressIndicator() }
    else Empty(Icons.Rounded.CloudOff, "Não foi possível carregar", modifier = modifier) {
        FilledTonalButton({ seen = store.failures; store.retry() }) { Text("Tentar de novo") }
    }
}

@Composable
fun Empty(icon: ImageVector, title: String, text: String? = null, modifier: Modifier = Modifier, action: @Composable () -> Unit = {}) = Column(
    modifier.fillMaxWidth().padding(32.dp, 56.dp), Arrangement.spacedBy(12.dp), Alignment.CenterHorizontally,
) {
    Box(Modifier.size(72.dp).background(noxxie.brandSoft, MaterialTheme.shapes.large), Alignment.Center) { Icon(icon, null, Modifier.size(32.dp), noxxie.brandText) }
    Text(title, style = MaterialTheme.typography.titleLarge, textAlign = TextAlign.Center)
    text?.let { Text(it, color = MaterialTheme.colorScheme.onSurfaceVariant, textAlign = TextAlign.Center) }
    action()
}

/** Contador de não lidas (`Vox.Badge count`): vermelho, como no protótipo. */
@Composable
fun Badge(count: Int) {
    if (count > 0) Box(Modifier.heightIn(min = 20.dp).widthIn(min = 20.dp).background(noxxie.danger, CircleShape).padding(horizontal = 6.dp), Alignment.Center) {
        Text(if (count >= 100) "99+" else "$count", color = Color.White, fontSize = 11.sp, lineHeight = 14.sp, fontWeight = FontWeight.Bold)
    }
}

@Composable
fun Tag(text: String, background: Color = noxxie.brandSoft, color: Color = noxxie.brandText) =
    Text(text, Modifier.background(background, CircleShape).padding(8.dp, 2.dp), color = color, style = MaterialTheme.typography.labelMedium)

// ---- Ações ----

/** Estado de um botão que chama a API: trava enquanto espera e mostra o erro na barra inferior. */
class Task(private val scope: CoroutineScope, private val store: Store) {
    var busy by mutableStateOf(false); private set
    var error by mutableStateOf<String?>(null)
    operator fun invoke(inline: Boolean = false, block: suspend () -> Unit) {
        if (busy) return
        busy = true
        error = null
        scope.launch {
            try { block() }
            catch (failure: CancellationException) { throw failure }
            catch (failure: Exception) { describe(failure).let { if (inline) error = it else store.notify(it) } }
            finally { busy = false }
        }
    }
}

@Composable
fun rememberTask(): Task {
    val scope = rememberCoroutineScope()
    val store = LocalStore.current
    return remember { Task(scope, store) }
}

/** Carrega ao abrir; `null` enquanto espera. */
@Composable
fun <T> rememberLoaded(vararg keys: Any?, load: suspend () -> T): MutableState<T?> {
    val store = LocalStore.current
    val state = remember(*keys) { mutableStateOf<T?>(null) }
    LaunchedEffect(*keys, store.attempt) {
        try { state.value = load() }
        catch (error: CancellationException) { throw error }
        catch (error: Exception) { store.failed(error) }
    }
    return state
}

@Composable
fun BrandButton(text: String, modifier: Modifier = Modifier, enabled: Boolean = true, busy: Boolean = false, icon: ImageVector? = null, onClick: () -> Unit) = Button(
    onClick, modifier.heightIn(min = 48.dp), enabled && !busy,
    colors = ButtonDefaults.buttonColors(Brand, OnBrand),
) {
    when {
        busy -> CircularProgressIndicator(Modifier.size(20.dp), MaterialTheme.colorScheme.onSurface, 2.dp)
        icon != null -> Icon(icon, null, Modifier.size(20.dp))
    }
    if (busy || icon != null) Spacer(Modifier.width(8.dp))
    Text(text, fontSize = 14.sp, fontWeight = FontWeight.Medium)
}

@Composable
fun Confirm(title: String, text: String, action: String, danger: Boolean = true, busy: Boolean = false, onDismiss: () -> Unit, extra: @Composable () -> Unit = {}, enabled: Boolean = true, onConfirm: () -> Unit) = AlertDialog(
    onDismiss,
    confirmButton = {
        TextButton(onConfirm, enabled = enabled && !busy, colors = ButtonDefaults.textButtonColors(contentColor = if (danger) MaterialTheme.colorScheme.error else MaterialTheme.colorScheme.primary)) { Text(action) }
    },
    dismissButton = { TextButton(onDismiss) { Text("Cancelar") } },
    title = { Text(title) },
    text = { Column(verticalArrangement = Arrangement.spacedBy(12.dp)) { Text(text); extra() } },
)

/** Busca em cápsula do protótipo, sem margem própria. */
@Composable
fun SearchField(value: String, placeholder: String, modifier: Modifier = Modifier, onChange: (String) -> Unit) = PillField(value, placeholder, modifier, onChange)

@Composable
fun plainField() = TextFieldDefaults.colors(
    focusedIndicatorColor = Color.Transparent, unfocusedIndicatorColor = Color.Transparent, disabledIndicatorColor = Color.Transparent,
    focusedContainerColor = MaterialTheme.colorScheme.surfaceContainerHighest, unfocusedContainerColor = MaterialTheme.colorScheme.surfaceContainerHighest,
)

@Composable
fun <T> Segments(options: List<Pair<T, String>>, selected: T, modifier: Modifier = Modifier, onSelect: (T) -> Unit) =
    SingleChoiceSegmentedButtonRow(modifier.fillMaxWidth()) {
        options.forEachIndexed { i, (value, label) ->
            SegmentedButton(value == selected, { onSelect(value) }, SegmentedButtonDefaults.itemShape(i, options.size), colors = SegmentedButtonDefaults.colors(activeContainerColor = MaterialTheme.colorScheme.secondaryContainer, activeContentColor = MaterialTheme.colorScheme.onSecondaryContainer, activeBorderColor = MaterialTheme.colorScheme.outline, inactiveBorderColor = MaterialTheme.colorScheme.outline)) { Text(label, maxLines = 1) }
        }
    }

/** Campo que abre as opções num menu do sistema. */
@Composable
fun <T> Dropdown(label: String, options: List<Pair<T, String>>, selected: T, modifier: Modifier = Modifier, onSelect: (T) -> Unit) {
    var open by remember { mutableStateOf(false) }
    ExposedDropdownMenuBox(open, { open = it }, modifier) {
        OutlinedTextField(
            options.firstOrNull { it.first == selected }?.second.orEmpty(), {}, Modifier.menuAnchor(ExposedDropdownMenuAnchorType.PrimaryNotEditable).fillMaxWidth(),
            readOnly = true, label = { Text(label) }, trailingIcon = { ExposedDropdownMenuDefaults.TrailingIcon(open) }, shape = MaterialTheme.shapes.medium,
        )
        ExposedDropdownMenu(open, { open = false }) {
            options.forEach { (value, text) ->
                DropdownMenuItem({ Text(text) }, { open = false; onSelect(value) }, trailingIcon = { if (value == selected) Icon(Icons.Rounded.Check, null) })
            }
        }
    }
}
