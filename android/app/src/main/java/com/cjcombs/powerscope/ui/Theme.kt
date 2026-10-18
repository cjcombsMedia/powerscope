package com.cjcombs.powerscope.ui

import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.darkColorScheme
import androidx.compose.material3.lightColorScheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.Immutable
import androidx.compose.runtime.staticCompositionLocalOf
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.PlatformTextStyle
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.sp

/** The Mac app's colors, to the byte. */
object Palette {
    val inflow = Color(0xFF29C7C2)
    val system = Color(0xFF618CFF)
    val charge = Color(0xFF30D158)
    val discharge = Color(0xFFFF942E)
    val charger = Color(0xFFFFC729)
    val time = Color(0xFFB07DFF)
    val accessory = Color(0xFF9E73FF)
    val heart = Color(0xFFFF5980)
    val ledAmber = Color(0xFFFF9E1A)
    val ledGreen = Color(0xFF40E666)
    val heat = Color(0xFFFF453A)
    private val medium = Color(0xFFFFD60A)
    private val low = Color(0xFFFF453A)

    /** Ring color by charge, with the Mac app's default thresholds: green above 50, red below 20, yellow between. */
    fun levelColor(percent: Double, greenAbove: Double = 50.0, redBelow: Double = 20.0): Color = when {
        percent > greenAbove -> charge
        percent < redBelow -> low
        else -> medium
    }
}

/** Text and surface tones for one appearance; stands in for SwiftUI's primary/secondary/tertiary. */
@Immutable
data class Tones(
    val dark: Boolean,
    val primary: Color,
    val secondary: Color,
    val tertiary: Color,
    val card: Color,
    val screen: Color,
) {
    /** `Color.primary.opacity(alpha)` on the Mac. */
    fun ink(alpha: Float): Color = primary.copy(alpha = alpha)
}

val DarkTones = Tones(
    dark = true,
    primary = Color.White,
    secondary = Color.White.copy(alpha = 0.62f),
    tertiary = Color.White.copy(alpha = 0.42f),
    card = Color(0xFF292929),
    screen = Color(0xFF0B0B0D),
)

val LightTones = Tones(
    dark = false,
    primary = Color(0xFF111111),
    secondary = Color.Black.copy(alpha = 0.6f),
    tertiary = Color.Black.copy(alpha = 0.42f),
    card = Color(0xFFF4F4F4),
    screen = Color(0xFFE6E7EB),
)

val LocalTones = staticCompositionLocalOf { DarkTones }

/** A text style in the Mac card's terms: point size, weight, optional tabular digits and tracking. */
fun style(
    size: Float,
    weight: FontWeight = FontWeight.Normal,
    color: Color = Color.Unspecified,
    tabular: Boolean = false,
    tracking: Float = 0f,
): TextStyle = TextStyle(
    fontSize = size.sp,
    fontWeight = weight,
    color = color,
    fontFeatureSettings = if (tabular) "tnum" else null,
    letterSpacing = tracking.sp,
    lineHeight = (size * 1.2f).sp,
    platformStyle = PlatformTextStyle(includeFontPadding = false),
)

@Composable
fun PowerScopeTheme(content: @Composable () -> Unit) {
    val dark = isSystemInDarkTheme()
    CompositionLocalProvider(LocalTones provides if (dark) DarkTones else LightTones) {
        MaterialTheme(colorScheme = if (dark) darkColorScheme() else lightColorScheme(), content = content)
    }
}
