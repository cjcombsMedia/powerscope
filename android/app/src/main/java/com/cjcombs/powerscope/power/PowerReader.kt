package com.cjcombs.powerscope.power

import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.os.BatteryManager
import android.os.Build
import android.os.PowerManager
import android.util.Log
import kotlin.math.abs
import kotlin.math.roundToInt

/**
 * Reads the battery through Android's public APIs: the sticky ACTION_BATTERY_CHANGED intent for the
 * slow-changing facts (level, status, voltage, temperature) and BatteryManager's properties for the
 * instantaneous current. Anything a phone doesn't report comes back null.
 *
 * Android has no public source for the charger's wattage or the phone's own draw, so the only
 * measured watts are the battery's: voltage × current.
 */
class PowerReader(context: Context) {
    companion object {
        private const val HEADROOM_INTERVAL_MILLIS = 2_000L
    }

    private val app = context.applicationContext
    private val manager = app.getSystemService(Context.BATTERY_SERVICE) as BatteryManager
    private val power = app.getSystemService(Context.POWER_SERVICE) as PowerManager
    private val sign = CurrentSign()
    /** Read once: the design capacity doesn't change. */
    private val designCapacityMah: Int? by lazy { readDesignCapacity() }

    fun read(telemetryMillis: Long?): PowerSnapshot {
        val now = System.currentTimeMillis()
        val intent = app.registerReceiver(null, IntentFilter(Intent.ACTION_BATTERY_CHANGED))
            ?: return PowerSnapshot(timeMillis = now, hasBattery = false)

        if (!dumped) {
            dumped = true
            dumpExtras(intent)
        }
        val present = intent.getBooleanExtra(BatteryManager.EXTRA_PRESENT, true)
        val level = intent.getIntExtra(BatteryManager.EXTRA_LEVEL, -1)
        val scale = intent.getIntExtra(BatteryManager.EXTRA_SCALE, -1)
        val percent = if (level >= 0 && scale > 0) level * 100.0 / scale
                      else intProperty(BatteryManager.BATTERY_PROPERTY_CAPACITY)?.toDouble()

        val status = intent.getIntExtra(BatteryManager.EXTRA_STATUS, BatteryManager.BATTERY_STATUS_UNKNOWN)
            .takeIf { it != BatteryManager.BATTERY_STATUS_UNKNOWN }
        val plugged = intent.getIntExtra(BatteryManager.EXTRA_PLUGGED, -1)
        val external = if (plugged < 0) null else plugged != 0
        val plugKind = when {
            plugged <= 0 -> null
            plugged and BatteryManager.BATTERY_PLUGGED_AC != 0 -> PlugKind.AC
            plugged and BatteryManager.BATTERY_PLUGGED_USB != 0 -> PlugKind.USB
            plugged and BatteryManager.BATTERY_PLUGGED_WIRELESS != 0 -> PlugKind.WIRELESS
            Build.VERSION.SDK_INT >= 33 && plugged and BatteryManager.BATTERY_PLUGGED_DOCK != 0 -> PlugKind.DOCK
            else -> null
        }

        val voltageMv = intent.getIntExtra(BatteryManager.EXTRA_VOLTAGE, -1)
        val voltage = if (voltageMv > 0) voltageMv / 1000.0 else null
        val tempTenths = intent.getIntExtra(BatteryManager.EXTRA_TEMPERATURE, Int.MIN_VALUE)
        val temperature = if (tempTenths != Int.MIN_VALUE && tempTenths > -500) tempTenths / 10.0 else null
        val health = intent.getIntExtra(BatteryManager.EXTRA_HEALTH, BatteryManager.BATTERY_HEALTH_UNKNOWN)
            .takeIf { it != BatteryManager.BATTERY_HEALTH_UNKNOWN }
        val technology = intent.getStringExtra(BatteryManager.EXTRA_TECHNOLOGY)?.takeIf { it.isNotBlank() }

        // Cycle count arrived in Android 14. Phones that don't track it send 0, so 0 means "not reported".
        val cycles = if (Build.VERSION.SDK_INT >= 34)
            intent.getIntExtra(BatteryManager.EXTRA_CYCLE_COUNT, 0).takeIf { it > 0 } else null
        // Charging status (Android 14): 1 is plain charging; 2 to 4 are the adaptive and long-life
        // policies that hold the charge below full. 0 means the phone doesn't say.
        val chargingStatus = if (Build.VERSION.SDK_INT >= 34)
            intent.getIntExtra(BatteryManager.EXTRA_CHARGING_STATUS, 0) else 0
        val inhibited: Boolean? = when (chargingStatus) { 0 -> null; 1 -> false; else -> true }

        // Samsung's battery service adds its own extras. Each is null when the key is absent, so other
        // phones simply don't show them.
        val fastCharger = intent.optBoolean("hv_charger")
        val protection = intent.optInt("protection")?.let { it != 0 }
        val powerSharing = intent.optBoolean("power_sharing")

        // Not in the public API, but the battery service puts these in the sticky intent on many
        // phones. Zero means not reported, and the UI says so rather than showing 0 W.
        val maxUa = intent.getIntExtra("max_charging_current", 0)
        val maxUv = intent.getIntExtra("max_charging_voltage", 0)
        val maxA = if (maxUa > 0) maxUa / 1_000_000.0 else null
        val maxV = if (maxUv > 0) maxUv / 1_000_000.0 else null

        // Instantaneous current, in microamps. Android says positive means charging; some phones invert it.
        val currentUa = intProperty(BatteryManager.BATTERY_PROPERTY_CURRENT_NOW)
        val averageUa = intProperty(BatteryManager.BATTERY_PROPERTY_CURRENT_AVERAGE)
        sign.learn(currentUa, status)
        val currentA = currentUa?.let { sign.corrected(it) / 1_000_000.0 }
        val batteryW = if (currentA != null && voltage != null) currentA * voltage else null

        val counterUah = longProperty(BatteryManager.BATTERY_PROPERTY_CHARGE_COUNTER)
        val remainingMah = counterUah?.let { (it / 1000.0).roundToInt() }
        val estimatedFull = if (remainingMah != null && percent != null && percent >= 5)
            (remainingMah * 100 / percent).roundToInt() else null

        var minutesToFull: Int? = null
        var minutesToEmpty: Int? = null
        if (external == true && status == BatteryManager.BATTERY_STATUS_CHARGING) {
            val ms = manager.computeChargeTimeRemaining()
            if (ms > 0) minutesToFull = (ms / 60_000.0).roundToInt().coerceAtLeast(1)
        } else if (external == false && remainingMah != null) {
            val drawA = (averageUa ?: currentUa)?.let { sign.corrected(it) / 1_000_000.0 }
            if (drawA != null && drawA < -0.05) minutesToEmpty = (remainingMah / 1000.0 / -drawA * 60).roundToInt()
        }

        val thermal = if (Build.VERSION.SDK_INT >= 29) power.currentThermalStatus else null
        val headroom = thermalHeadroom(now)

        return PowerSnapshot(
            timeMillis = now,
            hasBattery = present,
            chargePercent = percent,
            status = status,
            externalConnected = external,
            plugKind = plugKind,
            chargeInhibited = inhibited,
            voltageV = voltage,
            currentA = currentA,
            batteryW = batteryW,
            temperatureC = temperature,
            healthCode = health,
            technology = technology,
            remainingMah = remainingMah,
            estimatedFullMah = estimatedFull,
            cycleCount = cycles,
            maxChargingV = maxV,
            maxChargingA = maxA,
            designCapacityMah = designCapacityMah,
            minutesToFull = minutesToFull,
            minutesToEmpty = minutesToEmpty,
            fastCharger = fastCharger,
            batteryProtection = protection,
            powerSharing = powerSharing,
            thermalStatus = thermal,
            thermalHeadroom = headroom,
            batterySaver = power.isPowerSaveMode,
            isLive = currentUa != null,
            telemetryMillis = telemetryMillis,
        )
    }

    private var dumped = false

    /** Once per process: every extra the battery service put in the broadcast, so we know what this phone offers. */
    @Suppress("DEPRECATION")
    private fun dumpExtras(intent: Intent) {
        val extras = intent.extras ?: return
        val lines = extras.keySet().sorted().map { key -> "$key=${extras.get(key)}" }
        Log.i("PowerScope", "battery extras (${lines.size}): " + lines.joinToString(", "))
        val props = listOf("CAPACITY" to 4, "CHARGE_COUNTER" to 1, "CURRENT_AVERAGE" to 3, "CURRENT_NOW" to 2, "ENERGY_COUNTER" to 5, "STATUS" to 6)
        Log.i("PowerScope", "battery properties: " + props.joinToString(", ") { (n, id) -> "$n=${manager.getLongProperty(id)}" } +
            ", chargeTimeRemainingMs=${manager.computeChargeTimeRemaining()}")
    }

    private var headroomAt = 0L
    private var headroom: Float? = null

    /**
     * Android's forecast of how close the phone is to thermal throttling (1.0 = throttling).
     * The platform rate-limits the call, so it's asked every few seconds and the last answer kept.
     */
    private fun thermalHeadroom(now: Long): Float? {
        if (Build.VERSION.SDK_INT < 30) return null
        if (now - headroomAt >= HEADROOM_INTERVAL_MILLIS) {
            headroomAt = now
            val h = power.getThermalHeadroom(0)
            if (!h.isNaN()) headroom = h
        }
        return headroom
    }

    private fun Intent.optBoolean(key: String): Boolean? = if (hasExtra(key)) getBooleanExtra(key, false) else null

    private fun Intent.optInt(key: String): Int? = if (hasExtra(key)) getIntExtra(key, 0) else null

    /**
     * The battery's design capacity lives in the device's power profile, which Android keeps for
     * its own battery statistics and doesn't expose to apps. The class is reachable by reflection on
     * the phones tried so far; when it isn't, health simply has no percentage.
     */
    private fun readDesignCapacity(): Int? = runCatching {
        val cls = Class.forName("com.android.internal.os.PowerProfile")
        val profile = cls.getConstructor(Context::class.java).newInstance(app)
        val mah = cls.getMethod("getBatteryCapacity").invoke(profile) as Double
        Log.i("PowerScope", "PowerProfile battery capacity: $mah mAh")
        mah.roundToInt().takeIf { it > 100 }
    }.onFailure { Log.i("PowerScope", "PowerProfile not readable: $it") }.getOrNull()

    /** BatteryManager answers Int.MIN_VALUE for a property the phone doesn't have. */
    private fun intProperty(id: Int): Int? = manager.getIntProperty(id).takeIf { it != Int.MIN_VALUE }

    private fun longProperty(id: Int): Long? = manager.getLongProperty(id).takeIf { it != Long.MIN_VALUE }
}

/**
 * Android documents positive current as charging, but some phones report the opposite. The one
 * unambiguous moment is running on battery: the current must then be flowing out. Learn the sign
 * there and apply it everywhere, so a weak charger with a heavy load still reads as draining.
 */
private class CurrentSign {
    private var flipped = false

    fun learn(microamps: Int?, status: Int?) {
        if (microamps == null || abs(microamps) < 50_000) return
        if (status == BatteryManager.BATTERY_STATUS_DISCHARGING) flipped = microamps > 0
    }

    fun corrected(microamps: Int): Double = if (flipped) -microamps.toDouble() else microamps.toDouble()
}
