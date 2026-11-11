package com.cjcombs.powerscope.ui

import android.content.Intent
import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.FastOutSlowInEasing
import androidx.compose.animation.core.tween
import androidx.compose.foundation.background
import com.cjcombs.powerscope.R
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.draw.clip
import androidx.compose.foundation.layout.requiredSize
import androidx.compose.foundation.Image
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawingPadding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.ArrowCircleDown
import androidx.compose.material.icons.rounded.ArrowCircleUp
import androidx.compose.material.icons.rounded.Battery5Bar
import androidx.compose.material.icons.rounded.BatteryChargingFull
import androidx.compose.material.icons.rounded.Bolt
import androidx.compose.material.icons.rounded.History
import androidx.compose.material.icons.rounded.HourglassEmpty
import androidx.compose.material.icons.rounded.MoreHoriz
import androidx.compose.material.icons.rounded.PhoneAndroid
import androidx.compose.material.icons.rounded.Power
import androidx.compose.material.icons.rounded.Settings
import androidx.compose.material.icons.rounded.Warning
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableLongStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.draw.scale
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import com.cjcombs.powerscope.power.PlugKind
import com.cjcombs.powerscope.power.PowerMonitor
import com.cjcombs.powerscope.power.PowerSnapshot
import com.cjcombs.powerscope.power.PowerState
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import java.text.DateFormat
import java.util.Date

private val CardRadius = 20.dp

/**
 * The whole card, laid out like the Mac's: header, hero, flow, tiles, connection, health, history.
 * It is designed at the Mac card's width and scaled to whatever screen it lands on.
 */
@Composable
fun CardScreen(monitor: PowerMonitor) {
    val tones = LocalTones.current
    val reading by monitor.reading.collectAsState()
    val history by monitor.history.collectAsState()
    val sampleCount by monitor.sampleCount.collectAsState()
    val levelColor = Palette.levelColor(reading.chargePercent ?: 100.0)
    val shape = RoundedCornerShape(CardRadius)

    Box(Modifier.fillMaxSize().background(tones.screen).safeDrawingPadding()) {
        FitToScreen {
            Column(
                Modifier
                    .fillMaxSize()
                    .shadow(14.dp, shape, ambientColor = Color.Black.copy(alpha = if (tones.dark) 0.45f else 0.18f),
                            spotColor = Color.Black.copy(alpha = if (tones.dark) 0.45f else 0.18f))
                    .background(tones.card, shape)
                    // A faint wash of the charge color from behind the gauge.
                    .drawBehind {
                        drawRoundRect(
                            Brush.radialGradient(
                                listOf(levelColor.copy(alpha = if (tones.dark) 0.16f else 0.08f), Color.Transparent),
                                center = Offset(size.width * 0.2f, size.height * 0.17f), radius = 250.dp.toPx(),
                            ),
                            cornerRadius = CornerRadius(CardRadius.toPx()),
                        )
                    }
                    .border(0.5.dp, tones.ink(if (tones.dark) 0.14f else 0.08f), shape)
                    .padding(16.dp),
                verticalArrangement = Arrangement.spacedBy(10.dp),
            ) {
                Header(reading, sampleCount)
                Hero(reading, levelColor)
                PowerFlow(reading)
                Tiles(reading)
                Gauges(reading)
                ConnectionBadge(reading)
                HealthStrip(reading)
                Sparkline(history, PowerMonitor.HISTORY_WINDOW_MILLIS, Modifier.weight(1f))
            }
        }
    }
}

// MARK: Header

@Composable
private fun Header(reading: PowerSnapshot, sampleCount: Int) {
    val tones = LocalTones.current
    val context = LocalContext.current
    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(9.dp)) {
        BrandMark(24.dp)
        Column {
            Text("CJ's PowerScope", style = style(13f, FontWeight.SemiBold, tones.primary))
            val source = when (reading.externalConnected) {
                true -> when (reading.plugKind) {
                    PlugKind.AC -> "On wall charger"
                    PlugKind.USB -> "On USB power"
                    PlugKind.WIRELESS -> "On wireless charger"
                    PlugKind.DOCK -> "On dock"
                    null -> "On power"
                }
                false -> "On battery"
                null -> "Power source unknown"
            }
            Text(source, style = style(11f, color = tones.secondary))
        }
        Spacer(Modifier.weight(1f))
        LivePill(reading.isLive, sampleCount, reading.telemetryMillis)
        Box(
            Modifier
                .size(26.dp)
                .background(tones.ink(0.06f), CircleShape)
                .clickable {
                    // The gear opens Android's own battery settings: that's where this phone's charging options live.
                    runCatching { context.startActivity(Intent(Intent.ACTION_POWER_USAGE_SUMMARY).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)) }
                },
            contentAlignment = Alignment.Center,
        ) {
            Icon(Icons.Rounded.Settings, "Battery settings", Modifier.size(15.dp), tint = tones.secondary)
        }
    }
}

/**
 * "LIVE" with a ring that pulses each time a reading arrives. If the current sensor stops moving,
 * it says how old Android's last battery broadcast is instead, so a frozen number never looks live.
 */
@Composable
private fun LivePill(isLive: Boolean, sampleCount: Int, telemetryMillis: Long?) {
    val tones = LocalTones.current
    val tint = if (isLive) Palette.charge else tones.secondary
    val scale = remember { Animatable(0.5f) }
    val fade = remember { Animatable(0f) }
    LaunchedEffect(sampleCount) {
        if (!isLive) return@LaunchedEffect
        scale.snapTo(0.5f)
        fade.snapTo(0.9f)
        launch { scale.animateTo(1.7f, tween(900, easing = FastOutSlowInEasing)) }
        fade.animateTo(0f, tween(900, easing = FastOutSlowInEasing))
    }
    var now by remember { mutableLongStateOf(System.currentTimeMillis()) }
    LaunchedEffect(isLive) {
        while (!isLive) {
            now = System.currentTimeMillis()
            delay(1_000)
        }
    }
    Row(
        Modifier.background(tint.copy(alpha = 0.13f), CircleShape).padding(start = 5.dp, end = 8.dp, top = 3.dp, bottom = 3.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(5.dp),
    ) {
        Box(Modifier.size(12.dp), contentAlignment = Alignment.Center) {
            if (isLive) {
                Box(Modifier.size(12.dp).scale(scale.value).alpha(fade.value).drawBehind {
                    drawCircle(Palette.charge, style = Stroke(1.5.dp.toPx()))
                })
            }
            Box(Modifier.size(6.dp).background(tint, CircleShape))
        }
        if (isLive) {
            Text("LIVE", style = style(9.5f, FontWeight.Bold, Palette.charge, tracking = 0.6f))
        } else {
            val text = telemetryMillis?.let {
                val age = ((now - it) / 1000).coerceAtLeast(0)
                if (age < 60) "Updated $age s ago" else "Updated ${age / 60} min ago"
            } ?: "Not live"
            Text(text, style = style(10f, FontWeight.Medium, tones.secondary, tabular = true))
        }
    }
}

// MARK: Hero

@Composable
private fun Hero(reading: PowerSnapshot, levelColor: Color) {
    val tones = LocalTones.current
    val state = reading.state
    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(16.dp)) {
        BatteryGauge(if (reading.hasBattery) reading.chargePercent else null, levelColor, state, Modifier.size(118.dp))
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(5.dp)) {
            val title = when (state) {
                PowerState.CHARGING -> "Charging"
                PowerState.HOLDING -> "Not Charging"
                PowerState.FULL -> "Fully Charged"
                PowerState.DRAINING_ON_ADAPTER -> "Draining on Charger"
                PowerState.ON_BATTERY -> "On Battery"
                PowerState.NO_BATTERY -> "No Battery"
                PowerState.UNKNOWN -> "Reading…"
            }
            Text(title, style = style(19f, FontWeight.SemiBold, tones.primary), maxLines = 1)
            val detail = when (state) {
                PowerState.CHARGING -> reading.minutesToFull?.let { "Full in about ${Format.durationPhrase(it)}." }
                    ?: "Working out the time to full."
                PowerState.HOLDING -> when {
                    reading.batteryProtection == true -> "Battery protection is holding the charge. The charger runs the phone."
                    reading.chargeInhibited == true -> "Charging is on hold (adaptive charging). The charger runs the phone."
                    else -> "Plugged in. The charger runs the phone."
                }
                PowerState.FULL -> if (reading.batteryProtection == true) "The charger runs the phone. Battery protection paused charging."
                    else "The charger runs the phone."
                PowerState.DRAINING_ON_ADAPTER -> "The phone uses more than the charger gives. The battery covers the rest."
                PowerState.ON_BATTERY -> reading.minutesToEmpty?.let { "About ${Format.durationPhrase(it)} left at this rate." }
                    ?: "Working out the time remaining."
                PowerState.NO_BATTERY -> "This device reports no battery."
                PowerState.UNKNOWN -> "Waiting for the first reading."
            }
            Text(detail, style = style(12f, color = tones.secondary, tabular = true))
            StatePill(state)
        }
    }
}

@Composable
private fun StatePill(state: PowerState) {
    val tones = LocalTones.current
    val (label, icon, tint) = when (state) {
        PowerState.CHARGING -> Triple("Power in", Icons.Rounded.ArrowCircleDown, Palette.charge)
        PowerState.HOLDING, PowerState.FULL -> Triple("On charger", Icons.Rounded.Power, Palette.inflow)
        PowerState.DRAINING_ON_ADAPTER -> Triple("Battery assisting", Icons.Rounded.Warning, Palette.discharge)
        PowerState.ON_BATTERY -> Triple("Power out", Icons.Rounded.ArrowCircleUp, Palette.discharge)
        PowerState.NO_BATTERY -> Triple("Charger only", Icons.Rounded.Power, Palette.inflow)
        PowerState.UNKNOWN -> Triple("Waiting", Icons.Rounded.MoreHoriz, tones.secondary)
    }
    Row(
        Modifier.padding(top = 2.dp).background(tint.copy(alpha = 0.14f), CircleShape).padding(horizontal = 8.dp, vertical = 3.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(4.dp),
    ) {
        Icon(icon, null, Modifier.size(11.dp), tint = tint)
        Text(label, style = style(10f, FontWeight.SemiBold, tint))
    }
}

// MARK: Tiles

/**
 * The Mac's first row is adapter, system and battery watts. Android measures only the battery's,
 * so the other two tiles carry what the phone can tell instead: charge moved since PowerScope
 * opened, and the phone's thermal state with battery saver.
 */
@Composable
private fun Tiles(reading: PowerSnapshot) {
    val batW = reading.batteryW
    val onBattery = reading.externalConnected == false
    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
        Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            val since = reading.watchingSinceMillis?.let { DateFormat.getTimeInstance(DateFormat.SHORT).format(Date(it)) }
            MetricTile("Since open", Icons.Rounded.History, Palette.inflow,
                       reading.gainedMah?.let { TileValue.Number(signedInt(it), "mAh") } ?: TileValue.Unavailable,
                       since?.let { "since $it" })
            MetricTile("Phone", Icons.Rounded.PhoneAndroid, Palette.system,
                       reading.thermalLabel?.let { TileValue.Number(it, null) } ?: TileValue.Unavailable,
                       when (reading.batterySaver) {
                           true -> "heat · saver on"
                           false -> "heat · saver off"
                           null -> "thermal state"
                       })
            val batteryIcon: ImageVector = if (batW != null && batW > PowerSnapshot.IDLE_WATTS) Icons.Rounded.BatteryChargingFull else Icons.Rounded.Battery5Bar
            val batteryTint = if (batW != null && batW < -PowerSnapshot.IDLE_WATTS) Palette.discharge else Palette.charge
            val electrical = if (reading.voltageV != null && reading.currentA != null)
                "${Format.volts(reading.voltageV)} · ${Format.amps(kotlin.math.abs(reading.currentA))}" else null
            val (batteryValue, batteryCaption) = when {
                !reading.hasBattery -> TileValue.Dash to "no battery"
                batW == null -> TileValue.Unavailable to null
                else -> TileValue.Number(Format.signedWatts(batW), "W") to
                    (electrical ?: if (batW > PowerSnapshot.IDLE_WATTS) "charging" else if (batW < -PowerSnapshot.IDLE_WATTS) "discharging" else "idle")
            }
            MetricTile("Battery", batteryIcon, batteryTint, batteryValue, batteryCaption)
        }
        Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            val (chargerValue, chargerCaption) = when {
                onBattery -> TileValue.Dash to "not plugged in"
                reading.maxChargingW == null -> TileValue.Unavailable to null
                else -> TileValue.Number(Format.rating(Math.round(reading.maxChargingW!! * 10) / 10.0), "W") to
                    "${Format.volts(reading.maxChargingV!!)} · ${Format.amps(reading.maxChargingA!!)}"
            }
            MetricTile("Charger", Icons.Rounded.Bolt, Palette.charger, chargerValue, chargerCaption)
            fun minutes(m: Int?): TileValue = m?.let { val (v, u) = Format.duration(it); TileValue.Number(v, u) } ?: TileValue.Words("Calculating…")
            val (timeTitle, timeValue, timeCaption) = when (reading.state) {
                PowerState.CHARGING -> Triple("To Full", minutes(reading.minutesToFull), "until 100%")
                PowerState.ON_BATTERY -> Triple("Remaining", minutes(reading.minutesToEmpty), "on battery")
                PowerState.DRAINING_ON_ADAPTER -> Triple("Remaining", minutes(reading.minutesToEmpty), "at this rate")
                PowerState.HOLDING, PowerState.FULL -> Triple("Time", TileValue.Dash, "on charger")
                PowerState.NO_BATTERY -> Triple("Time", TileValue.Dash, "no battery")
                PowerState.UNKNOWN -> Triple("Time", TileValue.Unavailable, null)
            }
            MetricTile(timeTitle, Icons.Rounded.HourglassEmpty, Palette.time, timeValue, timeCaption)
        }
    }
}

/** "+12", "−8", "0". */
private fun signedInt(value: Int): String = when {
    value > 0 -> "+$value"
    value < 0 -> Format.MINUS + (-value)
    else -> "0"
}

/**
 * The app icon, small: the launcher icon's own foreground layer (white charge ring, yellow bolt) on
 * the same black gradient tile. The layer is 108 units with the tile in its centre 72, so it is
 * drawn at 1.5× the tile and clipped.
 */
@Composable
private fun BrandMark(size: Dp) {
    val dark = LocalTones.current.dark
    val shape = RoundedCornerShape(size * 0.225f)
    Box(
        Modifier
            .size(size)
            .clip(shape)
            .background(Brush.verticalGradient(if (dark) listOf(Color(0xFF242424), Color(0xFF030303)) else listOf(Color(0xFF2B2B2B), Color(0xFF050505))))
            .border(0.5.dp, LocalTones.current.ink(0.16f), shape),
        contentAlignment = Alignment.Center,
    ) {
        Image(painterResource(R.drawable.ic_launcher_foreground), contentDescription = null, modifier = Modifier.requiredSize(size * 1.5f))
    }
}

