package com.cjcombs.powerscope

import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import com.cjcombs.powerscope.power.PowerMonitor
import com.cjcombs.powerscope.ui.CardScreen
import com.cjcombs.powerscope.ui.PowerScopeTheme

class MainActivity : ComponentActivity() {
    private lateinit var monitor: PowerMonitor

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        enableEdgeToEdge()
        monitor = PowerMonitor(this)
        setContent {
            PowerScopeTheme {
                CardScreen(monitor)
            }
        }
    }

    override fun onStart() {
        super.onStart()
        monitor.start()
    }

    // Keep the history filling for five minutes after leaving, so a quick return shows a full chart.
    override fun onStop() {
        monitor.pause()
        super.onStop()
    }

    override fun onDestroy() {
        if (isFinishing) monitor.stop()
        super.onDestroy()
    }
}
