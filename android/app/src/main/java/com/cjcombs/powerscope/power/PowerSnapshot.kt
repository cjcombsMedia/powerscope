package com.cjcombs.powerscope.power

import android.os.BatteryManager

/** How the phone is plugged in, as Android reports it. */
enum class PlugKind(val label: String) {
    AC("AC adapter"),
    USB("USB power"),
    WIRELESS("Wireless charger"),
    DOCK("Dock"),
}

enum class PowerState {
    CHARGING,
    HOLDING,                // plugged in, not charging (adaptive or protected charging)
    FULL,
    DRAINING_ON_ADAPTER,    // plugged in, but the phone uses more than the charger supplies
    ON_BATTERY,
    NO_BATTERY,
    UNKNOWN,
}

/**
 * One reading of everything PowerScope shows. Every value is nullable: null means this phone
 * doesn't report it, and the UI says "Not available on this phone" instead of showing zero.
 */
data class PowerSnapshot(
    val timeMillis: Long = 0L,
    val hasBattery: Boolean = true,

    // Charge
    val chargePercent: Double? = null,
    /** BatteryManager.BATTERY_STATUS_* */
    val status: Int? = null,
    val externalConnected: Boolean? = null,
    val plugKind: PlugKind? = null,
    /** The system is holding the charge (adaptive charging, a charge limit). */
    val chargeInhibited: Boolean? = null,

    // Battery electrical
    val voltageV: Double? = null,
    /** Amps, + into the battery. */
    val currentA: Double? = null,
    /** Watts, + into the battery, − out of it. */
    val batteryW: Double? = null,

    // Health
    val temperatureC: Double? = null,
    /** BatteryManager.BATTERY_HEALTH_* */
    val healthCode: Int? = null,
    val technology: String? = null,
    val remainingMah: Int? = null,
    val estimatedFullMah: Int? = null,
    val cycleCount: Int? = null,

    // Charger, when the phone reports what it negotiated
    val maxChargingV: Double? = null,
    val maxChargingA: Double? = null,

    /** Battery design capacity from the phone's power profile, when readable. */
    val designCapacityMah: Int? = null,

    // Time, in minutes
    val minutesToFull: Int? = null,
    val minutesToEmpty: Int? = null,

    // What else the phone says about power
    /** A high-voltage (fast) charger is attached. Samsung's `hv_charger` extra. */
    val fastCharger: Boolean? = null,
    /** The maker's battery protection (charge limit) is on. Samsung's `protection` extra. */
    val batteryProtection: Boolean? = null,
    /** The phone is wirelessly charging something else. Samsung's `power_sharing` extra. */
    val powerSharing: Boolean? = null,
    /** PowerManager.THERMAL_STATUS_* */
    val thermalStatus: Int? = null,
    /** PowerManager's thermal headroom forecast: 1.0 is where the phone starts throttling. */
    val thermalHeadroom: Float? = null,
    /** Highest battery current seen while watching, in amps; sets the current dial's range. */
    val peakCurrentA: Double? = null,
    val batterySaver: Boolean? = null,
    /** Charge counter change since PowerScope started watching, in mAh. */
    val gainedMah: Int? = null,
    val watchingSinceMillis: Long? = null,

    /** True when the current sensor answers and has moved recently. */
    val isLive: Boolean = false,
    /** When Android last broadcast ACTION_BATTERY_CHANGED. */
    val telemetryMillis: Long? = null,
) {
    companion object {
        /** Battery flow under this many watts counts as idle, so the state doesn't flicker. */
        const val IDLE_WATTS = 0.5
        val EMPTY = PowerSnapshot()
    }

    val state: PowerState
        get() {
            if (!hasBattery) return if (externalConnected == true) PowerState.FULL else PowerState.NO_BATTERY
            val external = externalConnected ?: return PowerState.UNKNOWN
            if (!external) return PowerState.ON_BATTERY
            // Measured watts beat the flags, as on the Mac.
            batteryW?.let { w ->
                if (w > IDLE_WATTS) return PowerState.CHARGING
                if (w < -IDLE_WATTS) return PowerState.DRAINING_ON_ADAPTER
            }
            if (status == BatteryManager.BATTERY_STATUS_CHARGING && chargeInhibited != true) return PowerState.CHARGING
            if (status == BatteryManager.BATTERY_STATUS_FULL || (chargePercent ?: 0.0) >= 100) return PowerState.FULL
            return PowerState.HOLDING
        }

    /** Full-charge estimate against design capacity, capped like the Mac does for a fresh battery. */
    val healthPercent: Double?
        get() {
            val full = estimatedFullMah ?: return null
            val design = designCapacityMah ?: return null
            if (design <= 0 || full <= 0) return null
            return (full.toDouble() / design * 100).coerceAtMost(100.0)
        }

    /** Android's thermal headroom in a word. */
    val thermalLabel: String?
        get() = when (thermalStatus) {
            0 -> "Normal"
            1 -> "Light"
            2 -> "Moderate"
            3 -> "Severe"
            4 -> "Critical"
            5 -> "Emergency"
            6 -> "Shutdown"
            else -> null
        }

    val maxChargingW: Double?
        get() = if (maxChargingV != null && maxChargingA != null) maxChargingV * maxChargingA else null

    val temperatureF: Double?
        get() = temperatureC?.let { it * 9 / 5 + 32 }

    /** Android's own word for the battery's condition. It doesn't publish a percentage. */
    val healthLabel: String?
        get() = when (healthCode) {
            BatteryManager.BATTERY_HEALTH_GOOD -> "Good"
            BatteryManager.BATTERY_HEALTH_OVERHEAT -> "Overheating"
            BatteryManager.BATTERY_HEALTH_DEAD -> "Dead"
            BatteryManager.BATTERY_HEALTH_OVER_VOLTAGE -> "Over voltage"
            BatteryManager.BATTERY_HEALTH_UNSPECIFIED_FAILURE -> "Failure"
            BatteryManager.BATTERY_HEALTH_COLD -> "Cold"
            else -> null
        }
}

/** One point of history: watts into the battery and watts out of it. */
data class PowerSample(val timeMillis: Long, val inW: Double?, val outW: Double?)
