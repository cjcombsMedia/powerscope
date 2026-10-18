package com.cjcombs.powerscope.ui

import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.heightIn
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
import androidx.compose.ui.layout.onSizeChanged
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.unit.Density
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.IntSize
import androidx.compose.ui.unit.dp
import kotlin.math.abs
import kotlin.math.min
import kotlin.math.roundToInt

/**
 * Scales the card to the screen it's on. The card is designed at a fixed width in dp, the same
 * points as the Mac card. This measures its natural size, then re-renders it through a scaled
 * density so that every dp and sp grows or shrinks together until the card fills the available
 * width or height, whichever is tighter. The user's font-size preference is kept.
 *
 * On a phone the result is close to 1:1. On a tablet the card grows; in a short landscape window
 * it shrinks, and below the minimum scale it scrolls instead.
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
        val availW = with(base) { (maxWidth - horizontalMargin * 2).toPx() }
        val availH = with(base) { (maxHeight - verticalMargin * 2).toPx() }
        val scale = natural?.let { n ->
            if (n.width <= 0 || n.height <= 0) 1f else min(availW / n.width, availH / n.height).coerceIn(minScale, maxScale)
        } ?: 1f
        val scaled = Density(base.density * scale, base.fontScale)

        Box(
            Modifier
                .fillMaxSize()
                .verticalScroll(rememberScrollState())
                .padding(horizontal = horizontalMargin, vertical = verticalMargin)
                .heightIn(min = maxHeight - verticalMargin * 2),
            contentAlignment = Alignment.Center,
        ) {
            CompositionLocalProvider(LocalDensity provides scaled) {
                Box(
                    Modifier
                        .width(designWidth)
                        .onSizeChanged { size ->
                            // Undo the current scale to recover the natural size. Ignore sub-pixel jitter
                            // so the scale doesn't chase its own rounding.
                            val n = IntSize((size.width / scale).roundToInt(), (size.height / scale).roundToInt())
                            val old = natural
                            if (old == null || abs(old.width - n.width) > 1 || abs(old.height - n.height) > 1) natural = n
                        },
                ) {
                    content()
                }
            }
        }
    }
}
