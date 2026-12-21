package dev.noxxie.android.ui

import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Shapes
import androidx.compose.material3.Typography
import androidx.compose.material3.darkColorScheme
import androidx.compose.material3.lightColorScheme
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.Immutable
import androidx.compose.runtime.staticCompositionLocalOf
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import dev.noxxie.android.data.ThemeMode

val Brand = Color(0xFFD4F542)
val OnBrand = Color(0xFF1B1B1B)

/** Cores do noxxie que o Material não tem: tokens Volt Lime do protótipo (`vox-tokens.css`). */
@Immutable
data class NoxxieColors(
    val brandSoft: Color, val brandText: Color, val subtle: Color,
    val online: Color, val idle: Color, val offline: Color,
    val successSoft: Color, val successText: Color, val warningSoft: Color, val warningText: Color,
    /** `--fill`, `--fill-hover` e `--line`. */
    val fill: Color, val fillHover: Color, val line: Color,
    /** Vermelho dos contadores e da linha de novas mensagens. */
    val danger: Color, val dangerText: Color,
    /** Contorno de quem fala e das salas com gente. */
    val speaking: Color,
)

private val Dark = NoxxieColors(
    brandSoft = Color(0xFF343D20), brandText = Color(0xFFD4F542), subtle = Color(0xFFA3A3A3),
    online = Color(0xFF2DC56C), idle = Color(0xFFF0B232), offline = Color(0xFF8A8A8A),
    successSoft = Color(0xFF203526), successText = Color(0xFF5DD38E), warningSoft = Color(0xFF392E18), warningText = Color(0xFFF0B232),
    fill = Color(0xFF303030), fillHover = Color(0xFF404040), line = Color(0xFF383838),
    danger = Color(0xFFC62836), dangerText = Color(0xFFFF8A8F), speaking = Color(0xFFD4F542),
)
private val Light = NoxxieColors(
    brandSoft = Color(0xFFEEF8CC), brandText = Color(0xFF556600), subtle = Color(0xFF666666),
    online = Color(0xFF1F9A52), idle = Color(0xFFB87A00), offline = Color(0xFF767676),
    successSoft = Color(0xFFE0F5E8), successText = Color(0xFF157A3F), warningSoft = Color(0xFFFCF0D6), warningText = Color(0xFF8A5A00),
    fill = Color(0xFFECECEA), fillHover = Color(0xFFDEDEDB), line = Color(0xFFE4E4E1),
    danger = Color(0xFFC62836), dangerText = Color(0xFFB81F2D), speaking = Color(0xFF6F8C00),
)

// Papéis do Material 3 como em `android-m3.css`: fundo `--surface-sunken`, barra de navegação
// `--surface`, campos `--surface-raised`, indicador e botões tonais com a marca a 22%.
private val DarkScheme = darkColorScheme(
    primary = Brand, onPrimary = OnBrand, primaryContainer = Brand, onPrimaryContainer = OnBrand,
    secondary = Color(0xFFC7C7C7), onSecondary = OnBrand, secondaryContainer = Color(0xFF4F562E), onSecondaryContainer = Color.White,
    tertiary = Dark.online, onTertiary = OnBrand,
    background = Color(0xFF1A1A1A), onBackground = Color.White, surface = Color(0xFF1A1A1A), onSurface = Color.White,
    surfaceVariant = Color(0xFF303030), onSurfaceVariant = Color(0xFFC7C7C7), surfaceTint = Color.Transparent,
    surfaceContainerLowest = Color(0xFF151515), surfaceContainerLow = Color(0xFF1C1C1C), surfaceContainer = Color(0xFF1E1E1E),
    surfaceContainerHigh = Color(0xFF292929), surfaceContainerHighest = Color(0xFF333333),
    outline = Color(0xFF8A8A8A), outlineVariant = Color(0xFF383838),
    error = Color(0xFFFF8A8F), onError = OnBrand, errorContainer = Color(0xFF402126), onErrorContainer = Color(0xFFFF8A8F),
)
private val LightScheme = lightColorScheme(
    primary = Light.brandText, onPrimary = Color.White, primaryContainer = Brand, onPrimaryContainer = OnBrand,
    secondary = Color(0xFF4A4A4A), onSecondary = Color.White, secondaryContainer = Color(0xFFE2EFB0), onSecondaryContainer = Color(0xFF1A1A1A),
    tertiary = Light.online, onTertiary = Color.White,
    background = Color(0xFFF5F5F4), onBackground = Color(0xFF1A1A1A), surface = Color(0xFFF5F5F4), onSurface = Color(0xFF1A1A1A),
    surfaceVariant = Color(0xFFECECEA), onSurfaceVariant = Color(0xFF4A4A4A), surfaceTint = Color.Transparent,
    surfaceContainerLowest = Color.White, surfaceContainerLow = Color(0xFFFAFAF9), surfaceContainer = Color.White,
    surfaceContainerHigh = Color.White, surfaceContainerHighest = Color(0xFFE4E4E1),
    outline = Color(0xFF8A8A8A), outlineVariant = Color(0xFFE4E4E1),
    error = Color(0xFFB81F2D), onError = Color.White, errorContainer = Color(0xFFFBE4E6), onErrorContainer = Color(0xFFB81F2D),
)

// Roboto, a fonte do sistema, como nas telas de Android do protótipo.
private fun style(size: Int, line: Int, weight: Int, tracking: Float = 0f) =
    TextStyle(fontFamily = FontFamily.Default, fontSize = size.sp, lineHeight = line.sp, fontWeight = FontWeight(weight), letterSpacing = tracking.sp)

private val Type = Typography(
    displaySmall = style(34, 42, 400), headlineLarge = style(30, 36, 400), headlineMedium = style(28, 36, 400),
    headlineSmall = style(24, 32, 400), titleLarge = style(22, 28, 400), titleMedium = style(16, 24, 500, .15f), titleSmall = style(14, 20, 500, .1f),
    bodyLarge = style(16, 24, 400, .16f), bodyMedium = style(14, 20, 400, .14f), bodySmall = style(12, 16, 400, .2f),
    labelLarge = style(14, 20, 500, .14f), labelMedium = style(12, 16, 500, .4f), labelSmall = style(11, 16, 500, .5f),
)

private val LocalColors = staticCompositionLocalOf { Dark }
val noxxie: NoxxieColors @Composable get() = LocalColors.current

@Composable
fun isDark(mode: ThemeMode) = when (mode) {
    ThemeMode.SYSTEM -> isSystemInDarkTheme()
    ThemeMode.LIGHT -> false
    ThemeMode.DARK -> true
}

@Composable
fun NoxxieTheme(dark: Boolean, content: @Composable () -> Unit) {
    CompositionLocalProvider(LocalColors provides if (dark) Dark else Light) {
        MaterialTheme(
            if (dark) DarkScheme else LightScheme,
            shapes = Shapes(RoundedCornerShape(6.dp), RoundedCornerShape(10.dp), RoundedCornerShape(16.dp), RoundedCornerShape(24.dp), RoundedCornerShape(28.dp)),
            typography = Type, content = content,
        )
    }
}
