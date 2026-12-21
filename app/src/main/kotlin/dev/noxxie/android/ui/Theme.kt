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
import androidx.compose.ui.text.font.Font
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontVariation
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import dev.noxxie.android.R
import dev.noxxie.android.data.ThemeMode

val Brand = Color(0xFFD4F542)
val OnBrand = Color(0xFF1B1B1B)

/** Cores do noxxie que o Material não tem, de `tokens.css` do desktop. */
@Immutable
data class NoxxieColors(
    val brandSoft: Color, val brandText: Color, val subtle: Color,
    val online: Color, val idle: Color, val offline: Color,
    val successSoft: Color, val successText: Color, val warningSoft: Color, val warningText: Color,
)

private val Dark = NoxxieColors(
    Color(0xFF2E3315), Color(0xFFD4F542), Color(0xFF9A9C96), Color(0xFF2DC56C), Color(0xFFF0B232), Color(0xFF8A8B86),
    Color(0xFF16301F), Color(0xFF5DD38E), Color(0xFF33270F), Color(0xFFF0B232),
)
private val Light = NoxxieColors(
    Color(0xFFEEF8C8), Color(0xFF4D5E0A), Color(0xFF6B6E73), Color(0xFF23A55A), Color(0xFFB87A00), Color(0xFF7E7F7A),
    Color(0xFFDFF5E8), Color(0xFF157A3F), Color(0xFFFBF0D9), Color(0xFF8A5A00),
)

private val DarkScheme = darkColorScheme(
    primary = Brand, onPrimary = OnBrand, primaryContainer = Brand, onPrimaryContainer = OnBrand,
    secondary = Color(0xFFB4B5B0), onSecondary = OnBrand, secondaryContainer = Dark.brandSoft, onSecondaryContainer = Dark.brandText,
    tertiary = Dark.online, onTertiary = OnBrand,
    background = Color(0xFF1B1B1B), onBackground = Color(0xFFF5F5F2), surface = Color(0xFF1B1B1B), onSurface = Color(0xFFF5F5F2),
    surfaceVariant = Color(0xFF2F2F2F), onSurfaceVariant = Color(0xFFB4B5B0), surfaceTint = Color.Transparent,
    surfaceContainerLowest = Color(0xFF161616), surfaceContainerLow = Color(0xFF202020), surfaceContainer = Color(0xFF242424),
    surfaceContainerHigh = Color(0xFF2A2A2A), surfaceContainerHighest = Color(0xFF2F2F2F),
    outline = Color(0xFF5A5B57), outlineVariant = Color(0xFF303030),
    error = Color(0xFFFF8A8F), onError = OnBrand, errorContainer = Color(0xFF3D1A20), onErrorContainer = Color(0xFFFF8A8F),
)
private val LightScheme = lightColorScheme(
    primary = Light.brandText, onPrimary = Color.White, primaryContainer = Brand, onPrimaryContainer = OnBrand,
    secondary = Color(0xFF4A4C50), onSecondary = Color.White, secondaryContainer = Light.brandSoft, onSecondaryContainer = Light.brandText,
    tertiary = Light.online, onTertiary = Color.White,
    background = Color.White, onBackground = Color(0xFF17181A), surface = Color.White, onSurface = Color(0xFF17181A),
    surfaceVariant = Color(0xFFEDEDEB), onSurfaceVariant = Color(0xFF4A4C50), surfaceTint = Color.Transparent,
    surfaceContainerLowest = Color.White, surfaceContainerLow = Color(0xFFF8F8F7), surfaceContainer = Color(0xFFF5F5F4),
    surfaceContainerHigh = Color(0xFFF0F0EE), surfaceContainerHighest = Color(0xFFEDEDEB),
    outline = Color(0xFF9A9B97), outlineVariant = Color(0xFFE8E8E6),
    error = Color(0xFFC11F2D), onError = Color.White, errorContainer = Color(0xFFFBE4E6), onErrorContainer = Color(0xFFC11F2D),
)

private val Jakarta = FontFamily(listOf(400, 500, 600, 700, 800).map {
    Font(R.font.plus_jakarta_sans, FontWeight(it), variationSettings = FontVariation.Settings(FontVariation.weight(it)))
})

private fun style(size: Int, line: Int, weight: Int) =
    TextStyle(fontFamily = Jakarta, fontSize = size.sp, lineHeight = line.sp, fontWeight = FontWeight(weight))

private val Type = Typography(
    displaySmall = style(34, 42, 800), headlineLarge = style(30, 38, 800), headlineMedium = style(26, 34, 800),
    headlineSmall = style(23, 30, 800), titleLarge = style(20, 26, 700), titleMedium = style(16, 22, 700), titleSmall = style(14, 20, 700),
    bodyLarge = style(16, 24, 500), bodyMedium = style(14, 20, 500), bodySmall = style(13, 18, 500),
    labelLarge = style(14, 20, 600), labelMedium = style(12, 16, 600), labelSmall = style(11, 16, 600),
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
