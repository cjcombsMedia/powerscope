package com.cjcombs.powerscope.ui

import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.PathEffect
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.StrokeJoin
import androidx.compose.ui.graphics.drawscope.DrawScope
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import com.cjcombs.powerscope.power.PowerSample
import kotlin.math.max

/** The last five minutes of watts into the battery and out of it. */
@Composable
fun Sparkline(history: List<PowerSample>, windowMillis: Long, modifier: Modifier = Modifier) {
    val tones = LocalTones.current
    val hasIn = history.any { it.inW != null }
    val hasOut = history.any { it.outW != null }
    val peak = history.flatMap { listOfNotNull(it.inW, it.outW) }.maxOrNull()

    Column(
        modifier.fillMaxWidth().tileBackground(tones).padding(horizontal = 10.dp, vertical = 8.dp),
        verticalArrangement = Arrangement.spacedBy(5.dp),
    ) {
        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(10.dp)) {
            Text("LAST 5 MIN", style = style(9f, FontWeight.SemiBold, tones.secondary, tracking = 0.5f))
            Spacer(Modifier.weight(1f))
            Legend("In", Palette.inflow, hasIn)
            Legend("Out", Palette.system, hasOut)
            if (peak != null) {
                Text("peak ${Format.watts(peak)} W", style = style(9.5f, FontWeight.Medium, tones.tertiary, tabular = true))
            }
        }
        // At least the Mac's 38 pt; taller when the screen has room to spare.
        Box(Modifier.fillMaxWidth().weight(1f).heightIn(min = 38.dp), contentAlignment = Alignment.Center) {
            Canvas(Modifier.fillMaxSize()) { draw(history, windowMillis, peak, tones) }
            if (history.size < 2) {
                Text("Collecting…", style = style(10f, color = tones.tertiary))
            } else if (!hasIn && !hasOut) {
                Text(TileValue.UNAVAILABLE_TEXT, style = style(10f, color = tones.secondary))
            }
        }
    }
}

@Composable
private fun Legend(name: String, color: Color, available: Boolean) {
    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(4.dp)) {
        Box(Modifier.size(10.dp, 3.dp).background(color.copy(alpha = if (available) 1f else 0.3f), CircleShape))
        Text(if (available) name else "$name n/a", style = style(9.5f, FontWeight.Medium, LocalTones.current.secondary))
    }
}

private fun DrawScope.draw(history: List<PowerSample>, windowMillis: Long, peak: Double?, tones: Tones) {
    // Grid: baseline and a midline.
    for (f in listOf(0.5f, 1f)) {
        val y = size.height * f - 0.5f
        drawLine(
            tones.ink(if (f == 1f) 0.12f else 0.06f), Offset(0f, y), Offset(size.width, y), strokeWidth = 0.5.dp.toPx(),
            pathEffect = if (f == 1f) null else PathEffect.dashPathEffect(floatArrayOf(2.dp.toPx(), 3.dp.toPx())),
        )
    }
    if (history.size < 2) return
    val end = history.last().timeMillis
    val start = end - windowMillis
    val top = max(5.0, (peak ?: 0.0) * 1.18)
    fun point(s: PowerSample, w: Double) = Offset(
        size.width * ((s.timeMillis - start).toFloat() / windowMillis),
        size.height - 1 - (size.height - 3) * (w / top).toFloat(),
    )
    series(history.mapNotNull { s -> s.outW?.let { point(s, it) } }, Palette.system, 0.18f)
    series(history.mapNotNull { s -> s.inW?.let { point(s, it) } }, Palette.inflow, 0.28f)
}

private fun DrawScope.series(points: List<Offset>, color: Color, fill: Float) {
    if (points.size < 2) return
    val line = Path().apply {
        moveTo(points[0].x, points[0].y)
        // Gentle smoothing: quadratic curves through the midpoints.
        for (i in 1 until points.size) {
            val mid = Offset((points[i - 1].x + points[i].x) / 2, (points[i - 1].y + points[i].y) / 2)
            quadraticTo(points[i - 1].x, points[i - 1].y, mid.x, mid.y)
        }
        lineTo(points.last().x, points.last().y)
    }
    val area = Path().apply {
        addPath(line)
        lineTo(points.last().x, size.height)
        lineTo(points[0].x, size.height)
        close()
    }
    drawPath(area, Brush.verticalGradient(listOf(color.copy(alpha = fill), color.copy(alpha = 0f)), 0f, size.height))
    drawPath(line, color, style = Stroke(1.5.dp.toPx(), cap = StrokeCap.Round, join = StrokeJoin.Round))
    drawCircle(color, 2.5.dp.toPx(), points.last())
}
