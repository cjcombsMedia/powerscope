package com.cjcombs.powerscope.ui

import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.layout.Layout
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.unit.Constraints
import androidx.compose.ui.unit.Density
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.IntSize
import androidx.compose.ui.unit.dp
import kotlin.math.abs
import kotlin.math.max
import kotlin.math.min
import kotlin.math.roundToInt

/**
 * Fits the card to the screen it's on. The card is designed at a fixed width in dp, the same
 * points as the Mac card. This learns its natural (intrinsic) height, scales every dp and sp
 * together through a scaled density until the card fills the available width or height, whichever
 * is tighter, and then hands the card the whole remaining height, so a stretchy section inside
 * it (the history chart) takes up any slack. The user's font-size preference is kept.
 *
 * A tall phone is width-limited, so the card is scaled to the width and stretched to the height.
 * A tablet grows the card; a short landscape window shrinks it, and below the minimum scale it
 * scrolls instead.
 */
@Composable
fun FitToScreen(
    designWidth: Dp = 360.dp,
    horizontalMargin: Dp = 16.dp,
    verticalMargin: Dp = 12.dp,
    minScale: Float = 0.8f,
    maxScale: Float = 1.9f,
    content: @Composable () -> Unit,
) {
    val base = LocalDensity.current
    // Natural size in base-density pixels, learned from the first layout and kept up to date.
    var natural by remember { mutableStateOf<IntSize?>(null) }

    BoxWithConstraints(Modifier.fillMaxSize()) {
        val availW = with(base) { (maxWidth - horizontalMargin * 2).roundToPx() }
        val availH = with(base) { (maxHeight - verticalMargin * 2).roundToPx() }
        val scale = natural?.let { n ->
            if (n.width <= 0 || n.height <= 0) 1f
            else min(availW.toFloat() / n.width, availH.toFloat() / n.height).coerceIn(minScale, maxScale)
        } ?: 1f
        val scaled = Density(base.density * scale, base.fontScale)

        Box(
            Modifier
                .fillMaxSize()
                .verticalScroll(rememberScrollState())
                .padding(horizontal = horizontalMargin, vertical = verticalMargin),
            contentAlignment = Alignment.TopCenter,
        ) {
            CompositionLocalProvider(LocalDensity provides scaled) {
                Layout(
                    content = { Box(propagateMinConstraints = true) { content() } },
                    modifier = Modifier.width(designWidth),
                ) { measurables, constraints ->
                    val card = measurables.first()
                    val width = constraints.maxWidth
                    // The card's own height, before any stretching. Pixels are pixels whatever the
                    // density, so undoing the current scale gives the design-size figure.
                    val intrinsic = card.minIntrinsicHeight(width)
                    val n = IntSize((width / scale).roundToInt(), (intrinsic / scale).roundToInt())
                    val old = natural
                    if (old == null || abs(old.width - n.width) > 1 || abs(old.height - n.height) > 1) natural = n
                    // Fill the screen when the width is the limit; never squeeze below the natural height.
                    val target = max(intrinsic, availH)
                    val placeable = card.measure(Constraints.fixed(width, target))
                    layout(placeable.width, placeable.height) { placeable.placeRelative(0, 0) }
                }
            }
        }
    }
}
