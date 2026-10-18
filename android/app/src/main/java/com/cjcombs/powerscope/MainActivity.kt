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

    // Poll only while the card is on screen.
    override fun onStart() {
        super.onStart()
        monitor.start()
    }

    override fun onStop() {
        monitor.stop()
        super.onStop()
    }
}
