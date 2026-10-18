package com.cjcombs.powerscope.ui

import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.RowScope
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.Autorenew
import androidx.compose.material.icons.rounded.Dock
import androidx.compose.material.icons.rounded.Favorite
import androidx.compose.material.icons.rounded.Power
import androidx.compose.material.icons.rounded.Thermostat
import androidx.compose.material.icons.rounded.Wifi
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import com.cjcombs.powerscope.power.PlugKind
import com.cjcombs.powerscope.power.PowerSnapshot
import com.cjcombs.powerscope.power.PowerState

sealed class TileValue {
    data class Number(val text: String, val unit: String?) : TileValue()
    data class Words(val text: String) : TileValue()      // "Calculating…"
    data object Dash : TileValue()                         // known to be nothing (not plugged in)
    data object Unavailable : TileValue()                  // this phone doesn't report it

    companion object {
        const val UNAVAILABLE_TEXT = "Not available on this phone"
    }
}

/** The translucent rounded panel behind every tile. */
fun Modifier.tileBackground(tones: Tones, radius: Int = 12): Modifier {
    val shape = RoundedCornerShape(radius.dp)
    return background(tones.ink(0.045f), shape).border(0.5.dp, tones.ink(0.06f), shape)
}

@Composable
fun RowScope.MetricTile(title: String, icon: ImageVector, tint: Color, value: TileValue, caption: String? = null) {
    val tones = LocalTones.current
    Column(
        Modifier
            .weight(1f)
            .heightIn(min = 68.dp)
            .tileBackground(tones)
            .padding(horizontal = 10.dp, vertical = 8.dp),
        verticalArrangement = Arrangement.spacedBy(3.dp),
    ) {
        TileTitle(title, icon, tint)
        when (value) {
            is TileValue.Number -> {
                Row(verticalAlignment = Alignment.Bottom) {
                    RollingText(value.text, style(19f, FontWeight.SemiBold, tones.primary, tabular = true), distance = 9.dp)
                    if (value.unit != null) {
                        Spacer(Modifier.width(2.dp))
                        Text(value.unit, style = style(11f, FontWeight.Medium, tones.secondary), modifier = Modifier.padding(bottom = 2.dp))
                    }
                }
                Caption(caption)
            }
            is TileValue.Words -> {
                Text(value.text, style = style(12f, FontWeight.Medium, tones.secondary), modifier = Modifier.padding(vertical = 3.dp))
                Caption(caption)
            }
            TileValue.Dash -> {
                Text("—", style = style(19f, FontWeight.SemiBold, tones.tertiary))
                Caption(caption)
            }
            TileValue.Unavailable -> Text(TileValue.UNAVAILABLE_TEXT, style = style(10f, color = tones.secondary))
        }
    }
}

@Composable
private fun TileTitle(title: String, icon: ImageVector, tint: Color) {
    val tones = LocalTones.current
    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(4.dp)) {
        Icon(icon, null, Modifier.size(11.dp), tint = tint)
        Text(title.uppercase(), style = style(9f, FontWeight.SemiBold, tones.secondary, tracking = 0.5f), maxLines = 1)
    }
}

@Composable
private fun Caption(caption: String?) {
    if (caption != null) Text(caption, style = style(10f, color = LocalTones.current.tertiary), maxLines = 1)
}

// MARK: Connection badge

/** How the power is coming in. Phones have one port, so the question is what's on the other end. */
@Composable
fun ConnectionBadge(reading: PowerSnapshot) {
    val tones = LocalTones.current
    val connected = reading.externalConnected == true
    val ledColor = if (reading.state == PowerState.CHARGING) Palette.ledAmber else Palette.ledGreen

    val title = when {
        reading.externalConnected == false -> "Not plugged in"
        reading.plugKind == PlugKind.WIRELESS -> "Wireless charging"
        reading.plugKind == PlugKind.DOCK -> "Dock"
        reading.plugKind != null -> "USB-C"
        else -> "Power source"
    }
    val subtitle = when {
        reading.externalConnected == false -> "Running on the battery"
        reading.plugKind == PlugKind.AC -> "Wall charger"
        reading.plugKind == PlugKind.USB -> "USB port power"
        else -> reading.plugKind?.label
    }?.let { if (reading.fastCharger == true && reading.externalConnected == true) "$it · fast charger" else it }
    val note = when {
        reading.externalConnected == false -> null
        else -> buildList {
            if (reading.maxChargingV != null && reading.maxChargingA != null)
                add("Negotiated ${Format.volts(reading.maxChargingV)} × ${Format.amps(reading.maxChargingA)}.")
            else add("Android doesn't report the charger's rating on this phone.")
            if (reading.batteryProtection == true) add("Battery protection paused charging.")
            if (reading.powerSharing == true) add("Sharing power wirelessly to another device.")
        }.joinToString(" ")
    }

    Row(
        Modifier.fillMaxWidth().tileBackground(tones).padding(horizontal = 12.dp, vertical = 10.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        PortGlyph(reading.plugKind, connected, ledColor, Modifier.size(42.dp))
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
            Text(title, style = style(13f, FontWeight.SemiBold, tones.primary))
            if (subtitle != null) Text(subtitle, style = style(11f, color = tones.secondary), maxLines = 1)
            if (note != null) Text(note, style = style(10f, color = tones.tertiary))
        }
        val max = reading.maxChargingW
        if (max != null && connected) {
            Column(
                Modifier.background(Palette.charger.copy(alpha = 0.14f), CircleShape).padding(horizontal = 9.dp, vertical = 5.dp),
                horizontalAlignment = Alignment.CenterHorizontally,
            ) {
                Text(Format.rating(Math.round(max * 10) / 10.0), style = style(15f, FontWeight.SemiBold, tones.primary, tabular = true))
                Text("W max", style = style(9f, FontWeight.Medium, tones.secondary))
            }
        }
    }
}

/** A drawn connector: the phone's USB-C port with a status light, or the wireless and dock icons. */
@Composable
private fun PortGlyph(kind: PlugKind?, connected: Boolean, ledColor: Color, modifier: Modifier) {
    val tones = LocalTones.current
    val tint = if (connected) Palette.inflow else tones.secondary
    Box(
        modifier
            .background(
                Brush.radialGradient(
                    listOf(tint.copy(alpha = if (connected) 0.3f else 0.08f), tint.copy(alpha = if (connected) 0.1f else 0.03f)),
                    center = Offset.Zero, radius = 140f,
                ),
                CircleShape,
            )
            .border(1.dp, tint.copy(alpha = if (connected) 0.45f else 0.15f), CircleShape),
        contentAlignment = Alignment.Center,
    ) {
        when {
            !connected -> Icon(Icons.Rounded.Power, null, Modifier.size(20.dp), tint = tones.tertiary)
            kind == PlugKind.WIRELESS -> Icon(Icons.Rounded.Wifi, null, Modifier.size(20.dp), tint = tint)
            kind == PlugKind.DOCK -> Icon(Icons.Rounded.Dock, null, Modifier.size(20.dp), tint = tint)
            else -> Canvas(Modifier.size(28.dp, 14.dp)) {
                val w = 24.dp.toPx()
                val h = 10.dp.toPx()
                val left = (size.width - w) / 2
                val top = (size.height - h) / 2
                drawRoundRect(tint, Offset(left, top), Size(w, h), CornerRadius(5.dp.toPx()), style = Stroke(2.dp.toPx()))
                drawRoundRect(tint, Offset(left + (w - 13.dp.toPx()) / 2, top + (h - 2.5.dp.toPx()) / 2),
                              Size(13.dp.toPx(), 2.5.dp.toPx()), CornerRadius(2.dp.toPx()))
                // The charge light: amber while charging, green once it isn't.
                drawCircle(ledColor.copy(alpha = 0.5f), 4.dp.toPx(), Offset(left + w + 2.dp.toPx(), top + h / 2))
                drawCircle(ledColor, 2.dp.toPx(), Offset(left + w + 2.dp.toPx(), top + h / 2))
            }
        }
    }
}

// MARK: Health strip

@Composable
fun HealthStrip(reading: PowerSnapshot) {
    val tones = LocalTones.current
    Row(Modifier.fillMaxWidth().tileBackground(tones).padding(vertical = 9.dp), verticalAlignment = Alignment.Top) {
        HealthItem(Icons.Rounded.Autorenew, Palette.system, "Cycles",
                   reading.cycleCount?.toString(), if (reading.cycleCount != null) "charge cycles" else null,
                   missing = "Not reported by this phone")
        Divider()
        // Android's own word for health. A percentage would divide the fuel gauge's full-charge counter
        // by the power profile's design figure, two sources that disagree by 8% on a day-old battery,
        // so the two numbers are shown side by side instead of as a verdict.
        HealthItem(Icons.Rounded.Favorite, Palette.heart, "Health",
                   reading.healthLabel,
                   when {
                       reading.estimatedFullMah != null && reading.designCapacityMah != null ->
                           "~${reading.estimatedFullMah} / ${reading.designCapacityMah} mAh"
                       reading.remainingMah != null && reading.estimatedFullMah != null ->
                           "${reading.remainingMah} / ~${reading.estimatedFullMah} mAh"
                       else -> null
                   })
        Divider()
        HealthItem(Icons.Rounded.Thermostat, Palette.discharge, "Temp",
                   reading.temperatureC?.let { Format.celsius(it) },
                   reading.temperatureF?.let { Format.fahrenheit(it) })
    }
}

@Composable
private fun Divider() {
    Box(Modifier.padding(top = 2.dp).width(0.5.dp).height(40.dp).background(LocalTones.current.ink(0.08f)))
}

@Composable
private fun RowScope.HealthItem(
    icon: ImageVector, tint: Color, title: String, value: String?, detail: String?,
    missing: String = TileValue.UNAVAILABLE_TEXT,
) {
    val tones = LocalTones.current
    Column(Modifier.weight(1f).padding(horizontal = 4.dp), horizontalAlignment = Alignment.CenterHorizontally,
           verticalArrangement = Arrangement.spacedBy(2.dp)) {
        TileTitle(title, icon, tint)
        if (value != null) {
            RollingText(value, style(15f, FontWeight.SemiBold, tones.primary, tabular = true), distance = 7.dp)
            if (detail != null) Text(detail, style = style(9.5f, color = tones.tertiary, tabular = true), maxLines = 1)
        } else {
            Text(missing, style = style(9.5f, color = tones.secondary), textAlign = TextAlign.Center)
        }
    }
}
