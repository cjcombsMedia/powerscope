package com.cjcombs.powerscope.ui

import androidx.compose.animation.core.LinearEasing
import androidx.compose.animation.core.animateFloat
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.infiniteRepeatable
import androidx.compose.animation.core.rememberInfiniteTransition
import androidx.compose.animation.core.spring
import androidx.compose.animation.core.tween
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.Battery5Bar
import androidx.compose.material.icons.rounded.Bolt
import androidx.compose.material.icons.rounded.MoreHoriz
import androidx.compose.material.icons.rounded.Power
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.drawscope.rotate
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import com.cjcombs.powerscope.power.PowerState
import kotlin.math.PI
import kotlin.math.cos
import kotlin.math.max
import kotlin.math.roundToInt
import kotlin.math.sin

/**
 * The big ring: fill and color follow the charge thresholds. While charging, a spark runs along
 * the filled arc. Compose can't blur a stroke, so the Mac's soft glow is two wider, fainter arcs.
 */
@Composable
fun BatteryGauge(percent: Double?, color: Color, state: PowerState, modifier: Modifier = Modifier) {
    val tones = LocalTones.current
    val target = ((percent ?: 0.0) / 100.0).coerceIn(0.0, 1.0).toFloat()
    val fraction by animateFloatAsState(target, spring(dampingRatio = 0.85f, stiffness = 60f), label = "fill")
    val spark = rememberInfiniteTransition(label = "spark")
    val u by spark.animateFloat(0f, 1f, infiniteRepeatable(tween(2200, easing = LinearEasing)), label = "u")
    val label = percent?.let { "Battery ${it.roundToInt()} percent" } ?: "Battery unknown"

    Box(modifier.semantics { contentDescription = label }, contentAlignment = Alignment.Center) {
        Canvas(Modifier.fillMaxSize()) {
            val line = 12.dp.toPx()
            val inset = line * 1.5f
            val rect = Rect(Offset(inset, inset), Size(size.width - 2 * inset, size.height - 2 * inset))
            drawArc(tones.ink(0.08f), 0f, 360f, false, rect.topLeft, rect.size, style = Stroke(line))
            if (fraction > 0.004f) {
                val sweep = 360f * fraction
                drawArc(color.copy(alpha = 0.16f), -90f, sweep, false, rect.topLeft, rect.size,
                        style = Stroke(line * 2.1f, cap = StrokeCap.Round))
                drawArc(color.copy(alpha = 0.3f), -90f, sweep, false, rect.topLeft, rect.size,
                        style = Stroke(line * 1.4f, cap = StrokeCap.Round))
                rotate(-90f, rect.center) {
                    val brush = Brush.sweepGradient(
                        0f to color.copy(alpha = 0.6f), max(fraction, 0.02f) to color, 1f to color,
                        center = rect.center,
                    )
                    drawArc(brush, 0f, sweep, false, rect.topLeft, rect.size, style = Stroke(line, cap = StrokeCap.Round))
                }
                if (state == PowerState.CHARGING && fraction > 0.03f) {
                    val angle = (-90.0 + 360.0 * fraction * u) * PI / 180.0
                    val r = rect.width / 2
                    val p = Offset(rect.center.x + (cos(angle) * r).toFloat(), rect.center.y + (sin(angle) * r).toFloat())
                    val fade = sin(u * PI).toFloat()
                    drawCircle(Brush.radialGradient(listOf(Color.White.copy(alpha = 0.45f * fade), Color.Transparent), p, line),
                               line, p)
                    drawCircle(Color.White.copy(alpha = 0.95f * fade), line * 0.3f, p)
                }
            }
        }
        Column(horizontalAlignment = Alignment.CenterHorizontally) {
            Row(verticalAlignment = Alignment.Bottom) {
                RollingText(
                    text = percent?.let { "${it.roundToInt()}" } ?: "—",
                    style = style(34f, FontWeight.Bold, tones.primary, tabular = true),
                    distance = 15.dp,
                    countsDown = state == PowerState.ON_BATTERY || state == PowerState.DRAINING_ON_ADAPTER,
                )
                if (percent != null) {
                    Text("%", style = style(15f, FontWeight.SemiBold, tones.secondary), modifier = Modifier.padding(bottom = 4.dp))
                }
            }
            val (icon, tint) = when (state) {
                PowerState.CHARGING -> Icons.Rounded.Bolt to Palette.charge
                PowerState.ON_BATTERY -> Icons.Rounded.Battery5Bar to Palette.discharge
                PowerState.DRAINING_ON_ADAPTER -> Icons.Rounded.Power to Palette.discharge
                PowerState.UNKNOWN -> Icons.Rounded.MoreHoriz to tones.secondary
                else -> Icons.Rounded.Power to tones.secondary
            }
            Icon(icon, null, Modifier.size(14.dp), tint = tint)
        }
    }
}
