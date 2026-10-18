package com.cjcombs.powerscope.ui

import java.util.Locale
import kotlin.math.abs

/** The same number formats as the Mac app, so the two cards read alike. */
object Format {
    const val MINUS = "−"
    private val locale = Locale.US

    /** "7.1", "22.3", "140". No unit. */
    fun watts(w: Double): String {
        val a = abs(w)
        return if (a >= 100) String.format(locale, "%.0f", a) else String.format(locale, "%.1f", a)
    }

    /** Charger ratings: "70", "7.5". */
    fun rating(w: Double): String =
        if (w == Math.rint(w)) String.format(locale, "%.0f", w) else String.format(locale, "%.1f", w)

    /** "+40.1" / "−15.1". Idle shows "0.0" with no sign. */
    fun signedWatts(w: Double): String {
        if (abs(w) < 0.05) return "0.0"
        return (if (w > 0) "+" else MINUS) + watts(w)
    }

    /** (value, unit): "52" "min", or "1:42" "h". */
    fun duration(minutes: Int): Pair<String, String> =
        if (minutes < 60) "$minutes" to "min"
        else String.format(locale, "%d:%02d", minutes / 60, minutes % 60) to "h"

    /** "1 h 42 min" for sentences. */
    fun durationPhrase(minutes: Int): String {
        val h = minutes / 60
        val m = minutes % 60
        if (h == 0) return "$m min"
        return if (m == 0) "$h h" else "$h h $m min"
    }

    /** "5 V", "15 V", "4.75 V" */
    fun volts(v: Double): String = trimmed(v) + " V"

    /** "1.5 A", "3 A", "3.25 A" */
    fun amps(a: Double): String = trimmed(a) + " A"

    fun celsius(c: Double): String = String.format(locale, "%.1f °C", c)

    fun fahrenheit(f: Double): String = String.format(locale, "%.1f °F", f)

    private fun trimmed(value: Double): String {
        var s = String.format(locale, "%.2f", value)
        while (s.endsWith("0")) s = s.dropLast(1)
        if (s.endsWith(".")) s = s.dropLast(1)
        return s
    }
}
