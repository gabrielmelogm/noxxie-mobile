package dev.noxxie.android

import android.app.KeyguardManager
import android.content.Intent
import android.graphics.Color as AndroidColor
import android.os.Build
import android.os.Bundle
import android.view.WindowManager
import androidx.activity.ComponentActivity
import androidx.activity.SystemBarStyle
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.compose.foundation.layout.*
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.unit.dp
import dev.noxxie.android.data.Push
import dev.noxxie.android.data.ringOf
import dev.noxxie.android.ui.LocalStore
import dev.noxxie.android.ui.NoxxieTheme
import dev.noxxie.android.ui.RingContent
import dev.noxxie.android.ui.isDark

/** Chamada recebida com o celular bloqueado: só mostra quem chama, nada do resto do app. */
class RingActivity : ComponentActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        if (Build.VERSION.SDK_INT >= 27) { setShowWhenLocked(true); setTurnScreenOn(true) }
        else @Suppress("DEPRECATION") window.addFlags(WindowManager.LayoutParams.FLAG_SHOW_WHEN_LOCKED or WindowManager.LayoutParams.FLAG_TURN_SCREEN_ON)
        val extras = intent.getBundleExtra(Push.RING)
        val ring = extras?.let(::ringOf) ?: return finish()
        val store = (application as NoxxieApplication).store
        setContent {
            val dark = isDark(store.prefs.theme)
            LaunchedEffect(dark) { SystemBarStyle.auto(AndroidColor.TRANSPARENT, AndroidColor.TRANSPARENT) { dark }.let { enableEdgeToEdge(it, it) } }
            // Parou de tocar: atendida em outro aparelho, desligada ou sem resposta.
            LaunchedEffect(store.pushedRing) { if (store.pushedRing?.id != ring.id) finish() }
            NoxxieTheme(dark) {
                CompositionLocalProvider(LocalStore provides store) {
                    Surface(Modifier.fillMaxSize(), color = MaterialTheme.colorScheme.surface) {
                        Box(Modifier.fillMaxSize().safeDrawingPadding(), Alignment.Center) {
                            RingContent(ring, { store.act { store.declineFromOutside(ring) } }) {
                                val answer = Intent(this@RingActivity, MainActivity::class.java).putExtra(Push.RING, extras).putExtra(Push.ANSWER, true)
                                getSystemService(KeyguardManager::class.java).requestDismissKeyguard(this@RingActivity, null)
                                startActivity(answer)
                                finish()
                            }
                        }
                    }
                }
            }
        }
    }
}
