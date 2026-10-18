package com.cjcombs.powerscope.power

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.os.Build
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch

/**
 * Polls the battery once a second while the screen is showing and keeps five minutes of history.
 * Android also broadcasts ACTION_BATTERY_CHANGED when something changes (level, plug, status),
 * and that triggers an immediate reading.
 */
class PowerMonitor(context: Context, private val intervalMillis: Long = 1_000L) {
    companion object {
        const val HISTORY_WINDOW_MILLIS = 5 * 60 * 1_000L
        /** A current that hasn't moved for this long isn't live, whatever the API says. */
        private const val STALE_AFTER_MILLIS = 20_000L
    }

    private val app = context.applicationContext
    private val reader = PowerReader(app)

    private val _reading = MutableStateFlow(PowerSnapshot.EMPTY)
    val reading: StateFlow<PowerSnapshot> = _reading

    private val _history = MutableStateFlow<List<PowerSample>>(emptyList())
    val history: StateFlow<List<PowerSample>> = _history

    /** Counts up with every reading; the LIVE pill pulses on each change. */
    private val _sampleCount = MutableStateFlow(0)
    val sampleCount: StateFlow<Int> = _sampleCount

    private var telemetryMillis: Long? = null
    private var scope: CoroutineScope? = null
    private var lastCurrent: Double? = null
    private var lastCurrentChange = 0L

    private val receiver = object : BroadcastReceiver() {
        override fun onReceive(context: Context?, intent: Intent?) {
            telemetryMillis = System.currentTimeMillis()
            sample()
        }
    }

    fun start() {
        if (scope != null) return
        val filter = IntentFilter(Intent.ACTION_BATTERY_CHANGED)
        if (Build.VERSION.SDK_INT >= 33) {
            app.registerReceiver(receiver, filter, Context.RECEIVER_NOT_EXPORTED)
        } else {
            app.registerReceiver(receiver, filter)
        }
        scope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate).also { s ->
            s.launch {
                while (isActive) {
                    sample()
                    delay(intervalMillis)
                }
            }
        }
    }

    fun stop() {
        scope?.cancel()
        scope = null
        runCatching { app.unregisterReceiver(receiver) }
    }

    private fun sample() {
        val raw = reader.read(telemetryMillis)
        val now = raw.timeMillis
        if (raw.currentA != lastCurrent) {
            lastCurrent = raw.currentA
            lastCurrentChange = now
        }
        val live = raw.currentA != null &&
            (now - lastCurrentChange < STALE_AFTER_MILLIS || _sampleCount.value < STALE_AFTER_MILLIS / intervalMillis)
        val snapshot = raw.copy(isLive = live)
        _reading.value = snapshot
        _sampleCount.value += 1

        val w = snapshot.batteryW
        val sample = PowerSample(now, inW = w?.coerceAtLeast(0.0), outW = w?.let { (-it).coerceAtLeast(0.0) })
        _history.value = (_history.value + sample).filter { now - it.timeMillis <= HISTORY_WINDOW_MILLIS }
    }
}
