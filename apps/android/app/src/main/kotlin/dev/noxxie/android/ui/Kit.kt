package dev.noxxie.android.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.rounded.ArrowBack
import androidx.compose.material.icons.rounded.Check
import androidx.compose.material.icons.rounded.Close
import androidx.compose.material.icons.rounded.UnfoldMore
import androidx.compose.material.icons.rounded.Search
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.layout.layout
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp

// Peças das telas de Android do protótipo ("Noxxie — telas do app", `android-m3.css`):
// barra superior sólida de 64 dp, título grande, listas de largura total, FAB e cápsulas.

/** Barra superior (`.ios-nav`): 64 dp, cor do fundo, ícones de 48 dp. */
@Composable
fun TopBar(
    onBack: (() -> Unit)? = null,
    backLabel: String = "Voltar",
    title: (@Composable RowScope.() -> Unit)? = null,
    actions: @Composable RowScope.() -> Unit = {},
) = Row(
    Modifier.fillMaxWidth().background(MaterialTheme.colorScheme.background).statusBarsPadding().height(64.dp).padding(horizontal = 4.dp),
    Arrangement.spacedBy(4.dp), Alignment.CenterVertically,
) {
    if (onBack != null) BarButton(Icons.AutoMirrored.Rounded.ArrowBack, backLabel, onClick = onBack)
    if (title != null) Row(Modifier.weight(1f), Arrangement.spacedBy(12.dp), Alignment.CenterVertically, content = title) else Spacer(Modifier.weight(1f))
    actions()
}

/** Título alinhado à esquerda na barra (`.navtitle`): 20 sp e uma linha menor embaixo. */
@Composable
fun RowScope.BarTitle(title: String, subtitle: String? = null, onClick: (() -> Unit)? = null, leading: (@Composable () -> Unit)? = null) = Row(
    Modifier.weight(1f).heightIn(min = 48.dp).then(if (onClick != null) Modifier.clip(CircleShape).clickable(onClick = onClick) else Modifier).padding(start = 4.dp, end = 8.dp),
    Arrangement.spacedBy(12.dp), Alignment.CenterVertically,
) {
    leading?.invoke()
    Column(Modifier.weight(1f)) {
        Text(title, fontSize = 20.sp, lineHeight = 26.sp, maxLines = 1, overflow = TextOverflow.Ellipsis)
        subtitle?.let { Text(it, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant, maxLines = 1, overflow = TextOverflow.Ellipsis) }
    }
}

/** Botão redondo da barra (`.gbtn`): sem fundo, ícone em `--ink-muted`. */
@Composable
fun BarButton(icon: ImageVector, label: String, tint: Color = MaterialTheme.colorScheme.onSurfaceVariant, size: Dp = 48.dp, iconSize: Dp = 24.dp, onClick: () -> Unit) =
    IconButton(onClick, Modifier.size(size)) { Icon(icon, label, Modifier.size(iconSize), tint) }

/** Botão redondo cheio com a cor da marca (`.gbtn.glass-tint`). */
@Composable
fun BrandIconButton(icon: ImageVector, label: String, size: Dp = 48.dp, iconSize: Dp = 22.dp, enabled: Boolean = true, onClick: () -> Unit) =
    FilledIconButton(onClick, Modifier.size(size), enabled, colors = IconButtonDefaults.filledIconButtonColors(Brand, OnBrand)) { Icon(icon, label, Modifier.size(iconSize)) }

/** Título grande das telas (`.ltitle`): 28 sp, peso normal. */
@Composable
fun LargeTitle(text: String, modifier: Modifier = Modifier) =
    Text(text, modifier.fillMaxWidth().padding(16.dp, 8.dp, 16.dp, 20.dp).semantics { heading() }, fontSize = 28.sp, lineHeight = 36.sp)

/** Busca em cápsula (`--fill`, 44 dp), como no topo das listas do protótipo. */
@Composable
fun PillSearch(value: String, placeholder: String, modifier: Modifier = Modifier, onChange: (String) -> Unit) =
    PillField(value, placeholder, modifier.padding(horizontal = 16.dp), onChange)

@Composable
fun PillField(value: String, placeholder: String, modifier: Modifier = Modifier, onChange: (String) -> Unit) {
    val subtle = noxxie.subtle
    BasicTextField(
        value, onChange, modifier.fillMaxWidth(), singleLine = true,
        textStyle = TextStyle(color = MaterialTheme.colorScheme.onSurface, fontSize = 17.sp),
        cursorBrush = SolidColor(Brand), keyboardOptions = KeyboardOptions(imeAction = ImeAction.Search),
        decorationBox = { field ->
            Row(Modifier.clip(CircleShape).background(noxxie.fill).heightIn(min = 44.dp).padding(start = 14.dp, end = 4.dp), Arrangement.spacedBy(8.dp), Alignment.CenterVertically) {
                Icon(Icons.Rounded.Search, null, Modifier.size(18.dp), subtle)
                Box(Modifier.weight(1f)) {
                    if (value.isEmpty()) Text(placeholder, color = subtle, fontSize = 17.sp, maxLines = 1)
                    field()
                }
                if (value.isNotEmpty()) IconButton({ onChange("") }, Modifier.size(36.dp)) { Icon(Icons.Rounded.Close, "Limpar busca", Modifier.size(18.dp), subtle) }
            }
        },
    )
}

/** Cabeçalho de grupo (`.ghead`): 14 sp, cor da marca. */
@Composable
fun GroupHeader(text: String, modifier: Modifier = Modifier, trailing: @Composable () -> Unit = {}) = Row(
    modifier.fillMaxWidth().padding(16.dp, 20.dp, 16.dp, 4.dp), Arrangement.spacedBy(8.dp), Alignment.CenterVertically,
) {
    Text(text, Modifier.semantics { heading() }, noxxie.brandText, style = MaterialTheme.typography.titleSmall)
    trailing()
}

/** Linha de lista de largura total (`.row`): 56 dp, recuo 16/24 e 16 dp entre as partes. */
@Composable
fun ListRow(
    modifier: Modifier = Modifier,
    minHeight: Dp = 56.dp,
    vertical: Dp = 8.dp,
    onClick: (() -> Unit)? = null,
    content: @Composable RowScope.() -> Unit,
) = Row(
    modifier.fillMaxWidth().then(if (onClick != null) Modifier.clickable(onClick = onClick) else Modifier)
        .heightIn(min = minHeight).padding(start = 16.dp, end = 24.dp, top = vertical, bottom = vertical),
    Arrangement.spacedBy(16.dp), Alignment.CenterVertically, content = content,
)

/** Texto principal e secundário de uma linha (`.lbl` e `.sub`). */
@Composable
fun RowScope.RowText(title: String, subtitle: String? = null, titleColor: Color = MaterialTheme.colorScheme.onSurface, weight: FontWeight = FontWeight.Normal, subtitleColor: Color = MaterialTheme.colorScheme.onSurfaceVariant) =
    Column(Modifier.weight(1f)) {
        Text(title, color = titleColor, fontWeight = weight, style = MaterialTheme.typography.bodyLarge, maxLines = 2, overflow = TextOverflow.Ellipsis)
        subtitle?.let { Text(it, color = subtitleColor, style = MaterialTheme.typography.bodyMedium, maxLines = 3, overflow = TextOverflow.Ellipsis) }
    }

/** Ícone de linha (`.tile`): 40 dp; o da marca tem fundo tonal. */
@Composable
fun Tile(icon: ImageVector, brand: Boolean = false, tint: Color? = null) = Box(
    Modifier.size(40.dp).then(if (brand) Modifier.background(MaterialTheme.colorScheme.secondaryContainer, CircleShape) else Modifier), Alignment.Center,
) { Icon(icon, null, Modifier.size(22.dp), tint ?: if (brand) noxxie.brandText else MaterialTheme.colorScheme.onSurfaceVariant) }

/** FAB do Material 3 (`.fab`): 56 dp, cantos de 16 dp, cor da marca. */
@Composable
fun BrandFab(icon: ImageVector, label: String, onClick: () -> Unit) =
    FloatingActionButton(onClick, shape = RoundedCornerShape(16.dp), containerColor = Brand, contentColor = OnBrand) { Icon(icon, label) }

/** Botão em cápsula (`.gcap`): texto na cor da marca, ou cheio com a marca. */
@Composable
fun CapsuleButton(text: String, filled: Boolean = false, enabled: Boolean = true, height: Dp = 40.dp, onClick: () -> Unit) =
    if (filled) Button(onClick, Modifier.height(height), enabled, colors = ButtonDefaults.buttonColors(Brand, OnBrand), contentPadding = PaddingValues(horizontal = 24.dp)) { Text(text, fontSize = 15.sp, fontWeight = FontWeight.Medium) }
    else TextButton(onClick, Modifier.height(height), enabled, colors = ButtonDefaults.textButtonColors(contentColor = noxxie.brandText), contentPadding = PaddingValues(horizontal = 24.dp)) { Text(text, fontSize = 15.sp, fontWeight = FontWeight.Medium) }

/** Botão largo e cheio no fim dos formulários (`.btn-fill`), 48 dp. */
@Composable
fun FillButton(text: String, modifier: Modifier = Modifier, enabled: Boolean = true, busy: Boolean = false, danger: Boolean = false, onClick: () -> Unit) = Button(
    onClick, modifier.fillMaxWidth().height(48.dp), enabled && !busy,
    colors = if (danger) ButtonDefaults.buttonColors(noxxie.danger, Color.White) else ButtonDefaults.buttonColors(Brand, OnBrand),
) {
    if (busy) CircularProgressIndicator(Modifier.size(18.dp), LocalContentColor.current, 2.dp) else Text(text, fontSize = 14.sp, fontWeight = FontWeight.Medium)
}

/** Aviso centralizado de lista vazia ou busca sem resultado. */
@Composable
fun EmptyNote(text: String, modifier: Modifier = Modifier) =
    Text(text, modifier.fillMaxWidth().padding(24.dp, 48.dp, 24.dp, 0.dp), noxxie.subtle, fontSize = 15.sp, lineHeight = 21.sp, textAlign = TextAlign.Center)

/** Rodapé de grupo (`.gfoot`). */
@Composable
fun GroupFooter(text: String, modifier: Modifier = Modifier) =
    Text(text, modifier.fillMaxWidth().padding(16.dp, 4.dp, 16.dp, 0.dp), noxxie.subtle, style = MaterialTheme.typography.bodySmall)

/** Contorno de destaque, como o `box-shadow: inset 0 0 0 2px` das salas com gente. */
fun Modifier.ring(color: Color, width: Dp = 2.dp) = border(width, color)

/** Linha com escolha (`.rsel`): o nome à esquerda, o valor à direita e um menu ao tocar. */
@Composable
fun <T> SelectRow(label: String, options: List<Pair<T, String>>, selected: T, subtitle: String? = null, onSelect: (T) -> Unit) {
    var open by remember { mutableStateOf(false) }
    Box {
        ListRow(onClick = { open = true }) {
            RowText(label, subtitle)
            Text(options.firstOrNull { it.first == selected }?.second.orEmpty(), color = MaterialTheme.colorScheme.onSurfaceVariant, style = MaterialTheme.typography.bodyLarge)
            Icon(Icons.Rounded.UnfoldMore, null, Modifier.size(18.dp), noxxie.subtle)
        }
        DropdownMenu(open, { open = false }, Modifier, androidx.compose.ui.unit.DpOffset(200.dp, 0.dp)) {
            options.forEach { (value, text) ->
                DropdownMenuItem({ Text(text) }, { open = false; onSelect(value) }, trailingIcon = { if (value == selected) Icon(Icons.Rounded.Check, null) })
            }
        }
    }
}

/** Sobe o conteúdo sobre o que vem antes (como `margin-top` negativa), sem deixar sobra embaixo. */
fun Modifier.pullUp(amount: Dp) = layout { measurable, constraints ->
    val placeable = measurable.measure(constraints)
    val px = amount.roundToPx()
    layout(placeable.width, (placeable.height - px).coerceAtLeast(0)) { placeable.place(0, -px) }
}
