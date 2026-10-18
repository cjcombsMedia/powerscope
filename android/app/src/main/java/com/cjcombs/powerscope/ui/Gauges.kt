package com.cjcombs.powerscope.ui

import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.spring
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.RowScope
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import com.cjcombs.powerscope.power.PowerSnapshot
import java.util.Locale
import kotlin.math.abs
import kotlin.math.max
import kotlin.math.roundToInt

/**
 * Four dials for what Android measures directly on this phone: battery voltage, battery current,
 * battery temperature and the system's thermal headroom. The Mac has no counterpart; its sensors
 * answer different questions. Each dial is a 270° arc with the value in the middle and the
 * quantity named underneath, and each has a range chosen for a phone battery.
 */
@Composable
fun Gauges(reading: PowerSnapshot, modifier: Modifier = Modifier) {
    val tones = LocalTones.current
    Row(
        modifier.fillMaxWidth().tileBackground(tones).padding(horizontal = 6.dp, vertical = 10.dp),
        horizontalArrangement = Arrangement.SpaceEvenly,
        verticalAlignment = Alignment.Top,
    ) {
        // Lithium cells sit between about 3.3 V empty and 4.5 V full.
        Dial("Voltage", reading.voltageV?.let { fmt(it, 2) }, "V", reading.voltageV?.let { ((it - 3.3) / 1.2).toFloat() }, Palette.inflow)

        // Current into (+) or out of (−) the battery. The range grows if the phone exceeds it.
        val amps = reading.currentA
        val ampsMax = max(3.0, reading.peakCurrentA ?: 0.0)
        Dial("Current", amps?.let { (if (it < -0.005) Format.MINUS else if (it > 0.005) "+" else "") + fmt(abs(it), 2) }, "A",
             amps?.let { (abs(it) / ampsMax).toFloat() },
             if ((amps ?: 0.0) < -PowerSnapshot.IDLE_WATTS / 5) Palette.discharge else Palette.charge)

        // Battery temperature. Comfortable under 35 °C, warm to 40, hot beyond.
        val t = reading.temperatureC
        Dial("Temp", t?.let { fmt(it, 1) }, "°C", t?.let { ((it - 15) / 30).toFloat() },
             when { t == null -> tones.secondary; t <= 35 -> Palette.charge; t <= 40 -> Palette.charger; else -> Palette.heat })

        // Android's thermal headroom: 1.0 is the point where it throttles the phone. Shown as what's
        // left before that point, so "37%" means 37% of the way still to go.
        val left = reading.thermalHeadroom?.let { (1f - it).coerceIn(0f, 1f) }
        Dial("Headroom", left?.let { "${(it * 100).roundToInt()}" }, if (left != null) "%" else null, left,
             when { left == null -> tones.secondary; left >= 0.3f -> Palette.charge; left >= 0.1f -> Palette.charger; else -> Palette.heat })
    }
}

@Composable
private fun RowScope.Dial(label: String, value: String?, unit: String?, fraction: Float?, color: Color) {
    val tones = LocalTones.current
    val target = (fraction ?: 0f).coerceIn(0f, 1f)
    val fill by animateFloatAsState(target, spring(dampingRatio = 0.9f, stiffness = 80f), label = "dial")
    Column(Modifier.weight(1f), horizontalAlignment = Alignment.CenterHorizontally) {
        Box(Modifier.size(64.dp), contentAlignment = Alignment.Center) {
            Canvas(Modifier.size(64.dp)) {
                val stroke = 6.dp.toPx()
                val inset = stroke / 2 + 1.dp.toPx()
                val arc = Size(size.width - 2 * inset, size.height - 2 * inset)
                val topLeft = Offset(inset, inset)
                drawArc(tones.ink(0.08f), 135f, 270f, false, topLeft, arc, style = Stroke(stroke, cap = StrokeCap.Round))
                if (fill > 0.002f) {
                    drawArc(color.copy(alpha = 0.25f), 135f, 270f * fill, false, topLeft, arc, style = Stroke(stroke * 1.8f, cap = StrokeCap.Round))
                    drawArc(color, 135f, 270f * fill, false, topLeft, arc, style = Stroke(stroke, cap = StrokeCap.Round))
                }
            }
            Row(verticalAlignment = Alignment.Bottom) {
                RollingText(value ?: "—", style(14f, FontWeight.SemiBold, if (value == null) tones.tertiary else tones.primary, tabular = true), distance = 6.dp)
                if (unit != null && value != null) {
                    Spacer(Modifier.size(1.dp))
                    Text(unit, style = style(8.5f, FontWeight.Medium, tones.secondary), modifier = Modifier.padding(bottom = 1.dp))
                }
            }
        }
        Spacer(Modifier.height(2.dp))
        Text(label.uppercase(), style = style(9f, FontWeight.SemiBold, tones.secondary, tracking = 0.5f), maxLines = 1)
    }
}

private fun fmt(value: Double, decimals: Int): String = String.format(Locale.US, "%.${decimals}f", value)
