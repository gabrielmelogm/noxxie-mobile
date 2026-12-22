package dev.noxxie.android.ui

import androidx.compose.foundation.Canvas
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.StrokeJoin
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import dev.noxxie.android.Demo
import dev.noxxie.android.data.Instance
import dev.noxxie.android.data.Store
import dev.noxxie.api.NoxxieApi
import dev.noxxie.api.SessionStore
import java.io.IOException
import kotlinx.coroutines.CancellationException

@Composable
fun Mark(size: Dp) {
    val ink = MaterialTheme.colorScheme.onSurface
    val brand = noxxie.brandText
    Canvas(Modifier.size(size)) {
        val u = this.size.width / 100
        fun chevron(a: Float) = Path().apply { moveTo(a * u, 22 * u); lineTo(50 * u, 50 * u); lineTo(a * u, 78 * u) }
        val stroke = Stroke(16 * u, cap = StrokeCap.Round, join = StrokeJoin.Round)
        drawPath(chevron(22f), ink, style = stroke)
        drawPath(chevron(78f), brand, style = stroke)
    }
}

@Composable
fun Login() {
    val store = LocalStore.current
    val context = LocalContext.current
    var picking by remember { mutableStateOf(false) }
    val discord by produceState(false, store.api) { value = runCatching { store.api.discordAuthEnabled() }.getOrDefault(false) }

    Column(Modifier.fillMaxSize().safeDrawingPadding().verticalScroll(rememberScrollState()).padding(24.dp), horizontalAlignment = Alignment.CenterHorizontally) {
        Spacer(Modifier.height(88.dp))
        Mark(96.dp)
        Text("Noxxie", Modifier.padding(top = 12.dp), style = MaterialTheme.typography.displaySmall)
        Text("Converse por texto e voz com as pessoas dos seus servidores.", Modifier.padding(top = 12.dp).widthIn(max = 300.dp), textAlign = TextAlign.Center, color = MaterialTheme.colorScheme.onSurfaceVariant)
        Spacer(Modifier.height(56.dp))
        Column(Modifier.widthIn(max = 420.dp).fillMaxWidth(), Arrangement.spacedBy(12.dp)) {
            // Os botões seguem ativos: quem fechou o navegador pode começar de novo.
            BrandButton("Continuar com Google", Modifier.fillMaxWidth()) { store.login(context) { google() } }
            if (discord) FilledTonalButton({ store.login(context) { discord() } }, Modifier.fillMaxWidth().heightIn(min = 52.dp)) {
                Text("Continuar com Discord", style = MaterialTheme.typography.titleMedium)
            }
            if (store.loggingIn) Text("Conclua o login no navegador e volte para cá.", Modifier.fillMaxWidth(), textAlign = TextAlign.Center, color = MaterialTheme.colorScheme.onSurfaceVariant)
            store.loginError?.let { Text(it, Modifier.fillMaxWidth(), color = MaterialTheme.colorScheme.error, textAlign = TextAlign.Center) }
            TextButton({ picking = true }, Modifier.align(Alignment.CenterHorizontally)) {
                Icon(Icons.Rounded.Dns, null, Modifier.size(18.dp)); Spacer(Modifier.width(8.dp)); Text("Servidor: ${store.prefs.current.host}")
            }
            LegalLinks(Modifier.fillMaxWidth())
            if (Demo.AVAILABLE) TextButton(store::startDemo, Modifier.align(Alignment.CenterHorizontally)) { Text("Ver demonstração") }
        }
    }
    if (picking) ModalBottomSheet({ picking = false }) {
        Column(Modifier.verticalScroll(rememberScrollState()).padding(16.dp), Arrangement.spacedBy(16.dp)) {
            Text("Onde fica sua conta?", style = MaterialTheme.typography.titleLarge)
            Group {
                store.prefs.instances.forEach { item ->
                    Choice(item.host, if (item.official) "Oficial" else "Self-hosted", item.url == store.prefs.currentUrl) { store.switchTo(item.url); picking = false }
                }
            }
            AddInstance { store.switchTo(it.url); picking = false }
        }
    }
}

/** Confere se o endereço responde como um Noxxie antes de salvar. */
@Composable
fun AddInstance(onAdded: (Instance) -> Unit) {
    val store = LocalStore.current
    val task = rememberTask()
    var address by rememberSaveable { mutableStateOf("") }
    OutlinedTextField(
        address, { address = it; task.error = null }, Modifier.fillMaxWidth(), label = { Text("Endereço do servidor Noxxie") },
        placeholder = { Text("chat.suaempresa.com") }, singleLine = true, isError = task.error != null,
        supportingText = { Text(task.error ?: "A gente confere se é um Noxxie antes de salvar.") },
        keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Uri, autoCorrectEnabled = false), shape = MaterialTheme.shapes.medium,
    )
    BrandButton("Adicionar servidor", Modifier.fillMaxWidth(), address.isNotBlank(), task.busy) {
        task(inline = true) {
            val url = address.trim().trimEnd('/').let { if ("://" in it) it else "https://$it" }.let { if (it.endsWith("/api")) it else "$it/api" }
            val guest = object : SessionStore { override val token = null; override fun expired(token: String) = Unit }
            try { NoxxieApi(url, guest).googleConfig() }
            catch (error: CancellationException) { throw error }
            catch (_: Exception) { throw IOException("Não encontramos um Noxxie nesse endereço.") }
            val added = Instance(url)
            if (store.prefs.instances.none { it.url == url }) store.prefs.instances += added
            address = ""
            onAdded(added)
        }
    }
}

/** Aparece uma vez, para quem entrou com o Discord. */
@Composable
fun DiscordConsent() {
    val store = LocalStore.current
    val task = rememberTask()
    var photo by rememberSaveable { mutableStateOf(true) }
    var activity by rememberSaveable { mutableStateOf(false) }
    Column(Modifier.fillMaxSize().safeDrawingPadding().verticalScroll(rememberScrollState()).padding(24.dp), Arrangement.spacedBy(20.dp)) {
        Spacer(Modifier.height(40.dp))
        Mark(56.dp)
        Text("O que trazer do Discord?", style = MaterialTheme.typography.headlineMedium)
        Text("Você decide o que aparece no Noxxie. Dá para mudar depois em Configurações, Discord.", color = MaterialTheme.colorScheme.onSurfaceVariant)
        Group {
            Toggle("Usar minha foto do Discord", "Sua foto de perfil do Discord vira a sua foto no Noxxie.", Icons.Rounded.AccountCircle, photo) { photo = it }
            Toggle("Mostrar minha atividade do Discord", "Quem está nos seus servidores vê o jogo, a música ou o vídeo do seu status.", Icons.Rounded.SportsEsports, activity) { activity = it }
        }
        BrandButton("Continuar", Modifier.fillMaxWidth(), busy = task.busy) {
            task { store.api.discordConsent(photo, activity); store.askDiscordConsent = false }
        }
    }
}
