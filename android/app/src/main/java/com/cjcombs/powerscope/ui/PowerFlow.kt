package com.cjcombs.powerscope.ui

import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.Battery0Bar
import androidx.compose.material.icons.rounded.Battery2Bar
import androidx.compose.material.icons.rounded.Battery4Bar
import androidx.compose.material.icons.rounded.Battery5Bar
import androidx.compose.material.icons.rounded.BatteryChargingFull
import androidx.compose.material.icons.rounded.BatteryFull
import androidx.compose.material.icons.rounded.PhoneAndroid
import androidx.compose.material.icons.rounded.Power
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.runtime.withFrameNanos
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.PathEffect
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.drawscope.DrawScope
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.layout.Layout
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import com.cjcombs.powerscope.power.PowerSnapshot
import kotlin.math.abs
import kotlin.math.min

private val NodeSize = 40.dp
private val NodeWidth = 90.dp
private val FlowHeight = 76.dp
private const val DotSpacingDp = 13f

/**
 * Charger → Phone → Battery, with dots flowing along the links. Dot speed and line weight follow
 * the watts on each link, and the battery link runs backwards when the battery is supplying power.
 * Android doesn't report the charger's watts, so when plugged in that link is drawn as a steady
 * channel with slow dots: present, not measured. Unplugged, it is a dashed trace.
 */
@Composable
fun PowerFlow(reading: PowerSnapshot, modifier: Modifier = Modifier) {
    val tones = LocalTones.current
    val connected = reading.externalConnected == true
    val batW = reading.batteryW ?: 0.0
    val batteryFlowing = reading.hasBattery && abs(batW) > PowerSnapshot.IDLE_WATTS

    // Distance the dots have travelled, integrated per frame so a change of speed doesn't make them jump.
    var phase by remember { mutableFloatStateOf(0f) }
    var chargerPhase by remember { mutableFloatStateOf(0f) }
    val speed by rememberUpdatedState(if (batteryFlowing) flowSpeed(abs(batW)) else 0f)
    val chargerSpeed by rememberUpdatedState(if (connected) flowSpeed(0.1) else 0f)
    LaunchedEffect(Unit) {
        var last = 0L
        while (true) {
            withFrameNanos { t ->
                if (last != 0L) {
                    val dt = min(0.1f, (t - last) / 1e9f)
                    phase += speed * dt
                    chargerPhase += chargerSpeed * dt
                }
                last = t
            }
        }
    }

    val summary = buildList {
        if (connected) add("Charger connected")
        reading.batteryW?.let { add(if (it > 0) "battery charging at ${Format.watts(it)} watts" else "battery supplying ${Format.watts(it)} watts") }
    }.joinToString(", ")

    Box(modifier.fillMaxWidth().height(FlowHeight).semantics { contentDescription = summary }) {
        Canvas(Modifier.fillMaxSize()) {
            val inset = (NodeSize / 2 + 12.dp).toPx()
            val xs = floatArrayOf(inset, size.width / 2, size.width - inset)
            val y = (NodeSize / 2).toPx()
            val gap = (NodeSize / 2 + 5.dp).toPx()
            // Charger → Phone: known only as plugged or not. The watts are never reported, so the
            // link carries a nominal trickle when plugged in and is dashed when it isn't.
            drawLink(Offset(xs[0] + gap, y), Offset(xs[1] - gap, y), watts = if (connected) 0.1 else null, known = connected,
                     color = Palette.inflow, reversed = false, phase = chargerPhase, ink = tones.primary)
            drawLink(Offset(xs[1] + gap, y), Offset(xs[2] - gap, y),
                     watts = if (batteryFlowing) abs(batW) else 0.0, known = reading.batteryW != null && reading.hasBattery,
                     color = if (batW < 0) Palette.discharge else Palette.charge, reversed = batW < 0,
                     phase = phase, ink = tones.primary)
        }
        Layout(content = {
            Node(Icons.Rounded.Power, Palette.inflow, connected, "Charger",
                 if (connected) "plugged in" else "unplugged")
            Node(Icons.Rounded.PhoneAndroid, Palette.system, true, "Phone", reading.thermalLabel?.let { "$it heat" } ?: "")
            Node(batteryIcon(reading), if (batW < -PowerSnapshot.IDLE_WATTS) Palette.discharge else Palette.charge,
                 reading.hasBattery, "Battery",
                 if (!reading.hasBattery) "none" else reading.batteryW?.let { Format.signedWatts(it) + " W" } ?: "n/a")
        }) { measurables, constraints ->
            val placeables = measurables.map { it.measure(constraints.copy(minWidth = 0, minHeight = 0)) }
            val inset = (NodeSize / 2 + 12.dp).roundToPx()
            val xs = intArrayOf(inset, constraints.maxWidth / 2, constraints.maxWidth - inset)
            layout(constraints.maxWidth, FlowHeight.roundToPx()) {
                placeables.forEachIndexed { i, p -> p.placeRelative(xs[i] - p.width / 2, 0) }
            }
        }
    }
}

/** Points per second for a link carrying `watts`. */
private fun flowSpeed(watts: Double): Float = if (watts < 0.05) 0f else min(150.0, 16 + watts * 3.2).toFloat()

private fun flowThickness(watts: Double): Float = min(6.5, 2 + watts * 0.1).toFloat()

private fun DrawScope.drawLink(
    from: Offset, to: Offset, watts: Double?, known: Boolean, color: Color, reversed: Boolean, phase: Float, ink: Color,
) {
    val w = watts ?: 0.0
    val active = known && w > 0.05
    if (!active) {
        val dash = if (known) null else PathEffect.dashPathEffect(floatArrayOf(3.dp.toPx(), 4.dp.toPx()))
        drawLine(ink.copy(alpha = 0.14f), from, to, strokeWidth = 2.dp.toPx(), cap = StrokeCap.Round, pathEffect = dash)
        return
    }
    val thickness = flowThickness(w).dp.toPx()
    // Track, then the colored channel.
    drawLine(ink.copy(alpha = 0.07f), from, to, strokeWidth = thickness + 4.dp.toPx(), cap = StrokeCap.Round)
    val brush = Brush.linearGradient(
        listOf(color.copy(alpha = if (reversed) 0.6f else 0.25f), color.copy(alpha = if (reversed) 0.25f else 0.6f)),
        start = from, end = to,
    )
    drawLine(brush, from, to, strokeWidth = thickness, cap = StrokeCap.Round)

    val length = to.x - from.x
    val spacing = DotSpacingDp.dp.toPx()
    val radius = thickness * 0.32f + 1.3f.dp.toPx()
    var d = (phase.dp.toPx()) % spacing
    while (d < length) {
        val x = if (reversed) to.x - d else from.x + d
        // Fade dots in and out at the ends of the link.
        val edge = min(d, length - d)
        val alpha = min(1f, edge / 10.dp.toPx())
        val p = Offset(x, from.y)
        drawCircle(color.copy(alpha = 0.55f * alpha), radius * 2.2f, p)
        drawCircle(Color.White.copy(alpha = 0.92f * alpha), radius, p)
        d += spacing
    }
}

@Composable
private fun Node(icon: ImageVector, tint: Color, active: Boolean, name: String, value: String) {
    val tones = LocalTones.current
    Column(Modifier.width(NodeWidth), horizontalAlignment = Alignment.CenterHorizontally) {
        Box(
            Modifier
                .size(NodeSize)
                .background(
                    Brush.radialGradient(
                        listOf(tint.copy(alpha = if (active) 0.32f else 0.08f), tint.copy(alpha = if (active) 0.12f else 0.04f)),
                        center = Offset.Zero, radius = NodeSizePx(),
                    ),
                    CircleShape,
                )
                .border(1.dp, tint.copy(alpha = if (active) 0.55f else 0.18f), CircleShape),
            contentAlignment = Alignment.Center,
        ) {
            Icon(icon, null, Modifier.size(19.dp), tint = if (active) tint else tones.tertiary)
        }
        Spacer(Modifier.height(4.dp))
        Text(name, style = style(10f, FontWeight.Medium, tones.secondary))
        RollingText(value, style(12f, FontWeight.SemiBold, tones.primary, tabular = true), distance = 6.dp)
    }
}

@Composable
private fun NodeSizePx(): Float = with(androidx.compose.ui.platform.LocalDensity.current) { NodeSize.toPx() }

private fun batteryIcon(reading: PowerSnapshot): ImageVector {
    val p = reading.chargePercent ?: return Icons.Rounded.Battery0Bar
    if ((reading.batteryW ?: 0.0) > PowerSnapshot.IDLE_WATTS) return Icons.Rounded.BatteryChargingFull
    return when {
        p < 13 -> Icons.Rounded.Battery0Bar
        p < 38 -> Icons.Rounded.Battery2Bar
        p < 63 -> Icons.Rounded.Battery4Bar
        p < 88 -> Icons.Rounded.Battery5Bar
        else -> Icons.Rounded.BatteryFull
    }
}

