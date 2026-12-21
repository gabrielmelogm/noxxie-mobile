package dev.noxxie.android

import android.content.Intent
import android.graphics.Color
import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.SystemBarStyle
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.core.splashscreen.SplashScreen.Companion.installSplashScreen
import dev.noxxie.android.data.Push
import dev.noxxie.android.data.ringOf
import dev.noxxie.android.ui.AddServer
import dev.noxxie.android.ui.App
import dev.noxxie.android.ui.NoxxieTheme
import dev.noxxie.android.ui.OpenChat
import dev.noxxie.android.ui.ServerHome
import dev.noxxie.android.ui.isDark

class MainActivity : ComponentActivity() {
    /** Tela pedida de fora (convite ou notificação): espera o login, se ainda faltar. */
    private var target by mutableStateOf<Any?>(null)
    private val store get() = (application as NoxxieApplication).store

    override fun onCreate(savedInstanceState: Bundle?) {
        installSplashScreen()
        super.onCreate(savedInstanceState)
        if (savedInstanceState == null) read(intent)
        setContent {
            val dark = isDark(store.prefs.theme)
            LaunchedEffect(dark) {
                val bars = SystemBarStyle.auto(Color.TRANSPARENT, Color.TRANSPARENT) { dark }
                enableEdgeToEdge(bars, bars)
            }
            NoxxieTheme(dark) { App(store, target) { target = null } }
        }
    }

    override fun onNewIntent(intent: Intent) { super.onNewIntent(intent); read(intent) }
    override fun onStart() {
        super.onStart()
        store.foreground = true
        // Aberto pelo ícone com uma chamada tocando.
        store.pushedRing?.let { if (store.ring == null) store.openRing(it) }
    }
    override fun onStop() { store.foreground = false; super.onStop() }

    private fun read(intent: Intent) {
        val channel = intent.getStringExtra(Push.CHANNEL)
        val server = intent.getStringExtra(Push.SERVER)
        val ring = intent.getBundleExtra(Push.RING)
        when {
            ring != null -> store.openRing(ringOf(ring).copy(answer = intent.getBooleanExtra(Push.ANSWER, false)))
            channel != null -> target = OpenChat(channel, server)
            server != null -> target = ServerHome(server)
            else -> intent.data?.takeIf { it.isHierarchical }?.getQueryParameter("invite")?.let { target = AddServer(it) }
        }
    }
}
