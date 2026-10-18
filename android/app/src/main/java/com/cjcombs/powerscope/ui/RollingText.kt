package com.cjcombs.powerscope.ui

import androidx.compose.animation.AnimatedContent
import androidx.compose.animation.SizeTransform
import androidx.compose.animation.core.tween
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.slideInVertically
import androidx.compose.animation.slideOutVertically
import androidx.compose.animation.togetherWith
import androidx.compose.foundation.layout.Row
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.key
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp

/**
 * Text whose changed characters roll in: the old character slides out the top, the new one slides
 * up from below, staggered left to right. Each character rides a plain ease curve to exactly the
 * static text's position, so nothing shifts once the roll ends (the lesson from the Mac app's
 * third iteration). Slots are keyed from the end, so decimals stay put when a digit is added in front.
 */
@Composable
fun RollingText(
    text: String,
    style: TextStyle,
    modifier: Modifier = Modifier,
    color: Color = Color.Unspecified,
    distance: Dp = 8.dp,
    countsDown: Boolean = false,
) {
    val chars = text.toList()
    val density = LocalDensity.current
    val travel = with(density) { distance.roundToPx() }
    Row(modifier.semantics { contentDescription = text }) {
        chars.forEachIndexed { index, char ->
            key(chars.size - 1 - index) {
                val delay = index * 40
                AnimatedContent(
                    targetState = char,
                    transitionSpec = {
                        val dir = if (countsDown) -1 else 1
                        val enter = slideInVertically(tween(350, delay)) { dir * travel } + fadeIn(tween(350, delay))
                        val exit = slideOutVertically(tween(350, delay)) { -dir * travel } + fadeOut(tween(350, delay))
                        (enter togetherWith exit).using(SizeTransform(clip = false))
                    },
                    label = "roll",
                ) { c ->
                    Text(c.toString(), style = style, color = color, maxLines = 1, softWrap = false)
                }
            }
        }
    }
}
