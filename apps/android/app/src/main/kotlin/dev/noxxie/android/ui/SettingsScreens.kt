package dev.noxxie.android.ui

import android.Manifest
import android.content.Intent
import android.os.Build
import android.provider.Settings as AndroidSettings
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.rounded.Logout
import androidx.compose.material.icons.automirrored.rounded.VolumeUp
import androidx.compose.material.icons.rounded.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.drawscope.drawIntoCanvas
import androidx.compose.ui.graphics.nativeCanvas
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalUriHandler
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.sp
import androidx.compose.ui.unit.dp
import androidx.core.app.NotificationManagerCompat
import androidx.core.content.FileProvider
import androidx.core.net.toUri
import coil3.compose.AsyncImage
import dev.noxxie.android.data.Call
import dev.noxxie.android.data.CameraBackground
import dev.noxxie.android.data.Lens
import dev.noxxie.android.data.Push
import dev.noxxie.android.data.ThemeMode
import dev.noxxie.api.*
import java.io.File
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import org.webrtc.PeerConnectionFactory

/** Aba "Você": a tela de Configurações do protótipo, com o cartão do perfil e o Pro no topo. */
@Composable
fun YouScreen() = Scaffold(topBar = { TopBar() }) { padding -> SettingsHome(Modifier.padding(padding).consumeWindowInsets(padding), large = true) }

@Composable
fun SettingsScreen() {
    val nav = LocalNav.current
    Scaffold(topBar = { TopBar({ nav.popBackStack() }) }) { padding -> SettingsHome(Modifier.padding(padding).consumeWindowInsets(padding), large = true) }
}

@Composable
private fun SettingsHome(modifier: Modifier, large: Boolean) {
    val store = LocalStore.current
    val nav = LocalNav.current
    val me = store.me ?: return Loading(modifier)
    var query by rememberSaveable { mutableStateOf("") }
    var choosing by remember { mutableStateOf(false) }
    var leaving by remember { mutableStateOf(false) }
    LaunchedEffect(Unit) { store.loadConfig() }
    CompositionLocalProvider(LocalBleed provides 16.dp) {
        Column(modifier.fillMaxSize().imePadding().verticalScroll(rememberScrollState()).padding(bottom = 24.dp)) {
            if (large) LargeTitle("Configurações")
            PillSearch(query, "Buscar nas configurações") { query = it }
            Spacer(Modifier.height(12.dp))
            if (query.isNotBlank()) {
                val found = Pages.flatMap { (group, pages) -> pages.map { group to it } }.filter { (_, it) -> "${it.title} ${it.text} ${it.words}".matches(query) }
                if (found.isEmpty()) EmptyNote("Nada encontrado para “${query.trim()}”.")
                else Group("Resultados") { found.forEach { (group, page) -> Item(page.title, group, page.icon) { nav.navigate(page.route) } } }
                return@Column
            }
            // Cartão do perfil.
            ListRow(minHeight = 104.dp, vertical = 12.dp, onClick = { nav.navigate(EditProfile) }) {
                Avatar(me, 64.dp, store.status)
                Column(Modifier.weight(1f)) {
                    Row(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically) {
                        Text(me.name, Modifier.weight(1f, false), fontSize = 22.sp, lineHeight = 28.sp, fontWeight = FontWeight.Bold, maxLines = 1, overflow = TextOverflow.Ellipsis)
                        if (me.showsProBadge(ProBadgePlace.PROFILE)) ProBadge()
                    }
                    if (me.pronouns.isNotEmpty()) Text(me.pronouns, color = MaterialTheme.colorScheme.onSurfaceVariant, style = MaterialTheme.typography.bodyMedium)
                    Text("Editar perfil", color = noxxie.brandText, style = MaterialTheme.typography.bodyMedium, fontWeight = FontWeight.SemiBold)
                }
            }
            // O Pro: o paywall para quem não assina, o selo para quem assina.
            val pro = me.isPro
            val pricing = store.config.pricing
            Box(Modifier.padding(16.dp, 4.dp).clip(RoundedCornerShape(16.dp)).border(1.dp, Brand.copy(alpha = .45f), RoundedCornerShape(16.dp))) {
                ListRow(minHeight = 68.dp, vertical = 10.dp, onClick = { nav.navigate(if (pro) ProBadgeRoute else ProRoute) }) {
                    ProBadge(13.sp)
                    RowText(
                        if (pro) "Noxxie Pro" else if (pricing.betaFree) "Experimente o Noxxie Pro" else "Assinar Noxxie Pro",
                        if (pro) "Selo no perfil e assinatura" else "Tela em ${store.config.plans.pro.screenMaxHeight}p e ${store.config.plans.pro.screenMaxFps} fps, ${PlanText.storage(store.config.plans.pro.storageBytes)} na nuvem, salas de até ${store.config.plans.pro.roomCapacity}",
                        weight = FontWeight.Bold,
                    )
                }
            }
            Pages.forEach { (title, pages) ->
                Group(title) {
                    if (title == "Conta") Item("Status", store.status.label, leading = { Box(Modifier.size(40.dp), Alignment.Center) { StatusDot(store.status, size = 18.dp, gap = MaterialTheme.colorScheme.background) } }) { choosing = true }
                    pages.forEach { page -> Item(page.title, page.value(), leading = { Tile(page.icon, brand = page.brand) }) { nav.navigate(page.route) } }
                }
            }
            Spacer(Modifier.height(16.dp))
            Group { Item("Sair da conta", danger = true) { leaving = true } }
        }
    }
    if (choosing) ModalBottomSheet({ choosing = false }) {
        Column(Modifier.padding(bottom = 24.dp)) {
            listOf(PresenceStatus.ONLINE to null, PresenceStatus.IDLE to "Você está longe do aparelho", PresenceStatus.DND to "Sem sons de mensagem").forEach { (status, text) ->
                Choice(status.label, text, store.status == status, { StatusDot(status, size = 22.dp, gap = MaterialTheme.colorScheme.surfaceContainerLow) }) { store.chooseStatus(status); choosing = false }
            }
        }
    }
    if (leaving) LogOut { leaving = false }
}

@Composable
private fun LogOut(onDismiss: () -> Unit) {
    val store = LocalStore.current
    Confirm("Sair da conta?", "Você sai de ${store.prefs.current.host} neste aparelho.", "Sair", onDismiss = onDismiss) { onDismiss(); store.signOut() }
}

private class Page(val title: String, val text: String, val icon: ImageVector, val route: Any, val words: String = "", val brand: Boolean = false, val value: @Composable () -> String? = { null })
private val Pages = listOf(
    "Conta" to listOf(
        Page("Conta", "E-mail, seus dados e exclusão", Icons.Rounded.Person, Account, "login google excluir baixar e-mail", brand = true),
        Page("Notificações", "Sons e avisos", Icons.Rounded.Notifications, Notifications, "mensagem sala de voz"),
        Page("Idioma", "O idioma da sua conta", Icons.Rounded.Language, Language, "português english español") {
            when (LocalStore.current.me?.language) { "pt-BR" -> "Português"; "en" -> "English"; "es" -> "Español"; else -> "Igual ao sistema" }
        },
        Page("Pessoas bloqueadas", "Quem não pode falar com você", Icons.Rounded.Block, BlockedPeople, "bloquear desbloquear privacidade"),
        Page("Discord", "Atividade, foto e importação", Icons.Rounded.Link, DiscordRoute, "conexões jogo música"),
    ),
    "Chamadas" to listOf(
        Page("Voz e vídeo", "Microfone, saída e câmera", Icons.Rounded.Mic, VoiceVideo, "ruído eco ganho alto-falante microfone", brand = true),
        Page("Fundo da câmera", "Desfoque ou imagem", Icons.Rounded.Videocam, CameraBackgroundRoute, "desfoque praia imagem") { backgroundName(LocalStore.current.prefs.cameraBackground) },
    ),
    "App" to listOf(
        Page("Aparência", "Tema claro ou escuro", Icons.Rounded.Palette, Appearance, "tema cores") { LocalStore.current.prefs.theme.label },
        Page("Seus arquivos", "Espaço usado na nuvem", Icons.Rounded.Folder, Files, "nuvem espaço armazenamento"),
    ),
    "Servidores" to listOf(
        Page("Instâncias", "Servidores Noxxie e contas", Icons.Rounded.Dns, Instances, "self-hosted endereço") { LocalStore.current.prefs.instances.size.toString() },
        Page("Sobre", "Versão, termos e privacidade", Icons.Rounded.Info, About, "versão termos de serviço política de privacidade"),
    ),
    )

@Composable
fun AccountScreen() {
    val store = LocalStore.current
    val nav = LocalNav.current
    val context = LocalContext.current
    val task = rememberTask()
    val me = store.me ?: return Loading()
    var visible by remember { mutableStateOf(false) }
    var deleting by remember { mutableStateOf(false) }
    var sure by remember { mutableStateOf(false) }
    Screen("Conta") {
        Scrolling {
            Column(Modifier.fillMaxWidth().padding(top = 8.dp), Arrangement.spacedBy(8.dp), Alignment.CenterHorizontally) {
                Avatar(me, 72.dp, store.status)
                Text(me.name, fontSize = 22.sp, lineHeight = 28.sp, fontWeight = FontWeight.Bold)
                if (me.pronouns.isNotEmpty()) Text(me.pronouns, color = noxxie.subtle, fontSize = 15.sp)
            }
            Group("Informações") {
                Item("Nome de exibição", me.name, chevron = true) { nav.navigate(EditProfile) }
                me.email?.let { email -> Item("E-mail", if (visible) email else email.take(1) + "••••@" + email.substringAfter('@'), trailing = { TextButton({ visible = !visible }) { Text(if (visible) "Ocultar" else "Mostrar") } }) }
                Item("Servidor da conta", store.prefs.current.host)
            }
            Group("Seus dados", "Uma cópia em JSON do seu perfil, servidores, amizades, mensagens que você escreveu e arquivos enviados.") {
                Item("Baixar meus dados", if (task.busy) "Preparando…" else null, Icons.Rounded.Download) {
                    task {
                        val data = store.api.exportData()
                        val file = withContext(Dispatchers.IO) { File(context.cacheDir, "exports").apply { mkdirs() }.resolve("noxxie-meus-dados.json").apply { writeText(data.toString()) } }
                        val uri = FileProvider.getUriForFile(context, "${context.packageName}.files", file)
                        context.startActivity(Intent.createChooser(Intent(Intent.ACTION_SEND).setType("application/json").putExtra(Intent.EXTRA_STREAM, uri).addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION), null))
                    }
                }
            }
            Group(footer = "Suas mensagens ficam, mas seu nome vira “Usuário removido”. Não dá para desfazer.") { Item("Excluir conta", icon = Icons.Rounded.DeleteForever, danger = true) { deleting = true } }
        }
    }
    if (deleting) Confirm("Excluir sua conta?", "Seu perfil, amizades, conversas diretas e os arquivos que você enviou serão apagados. Servidores em que só você está são excluídos junto.", "Excluir conta", busy = task.busy, enabled = sure, onDismiss = { deleting = false; sure = false }, extra = {
        CheckRow("Entendi que não dá para desfazer.", sure) { sure = it }
    }) { task { store.deleteAccount() } }
}

private val PRONOUNS = listOf("" to "Prefiro não informar", "ela/dela" to "Ela/dela", "ele/dele" to "Ele/dele", "elu/delu" to "Elu/delu", "ela/dela e ele/dele" to "Ela/dela e ele/dele", "qualquer pronome" to "Qualquer pronome")
private val BANNERS = listOf("brand" to "Verde-limão", "green" to "Verde", "amber" to "Âmbar", "red" to "Vermelho", "graphite" to "Grafite")

@Composable
fun EditProfileScreen() {
    val store = LocalStore.current
    val nav = LocalNav.current
    val task = rememberTask()
    val me = store.me ?: return Loading()
    var name by rememberSaveable { mutableStateOf(me.name) }
    var pronouns by rememberSaveable { mutableStateOf(me.pronouns) }
    var bio by rememberSaveable { mutableStateOf(me.bio) }
    var banner by rememberSaveable { mutableStateOf(me.banner) }
    var avatarGif by remember { mutableStateOf<Change<GifChoice>?>(null) }
    var bannerGif by remember { mutableStateOf<Change<GifChoice>?>(null) }
    var picking by remember { mutableStateOf<String?>(null) }
    val preview = me.copy(name = name.ifBlank { me.name }, banner = banner, avatar = avatarGif?.let { it.value?.url ?: if (me.avatarSource == "gif") null else me.avatar } ?: me.avatar.takeIf { avatarGif == null }, bannerGif = if (bannerGif != null) bannerGif?.value?.url else me.bannerGif)
    val changed = name.trim() != me.name || pronouns != me.pronouns || bio != me.bio || banner != me.banner || avatarGif != null || bannerGif != null
    Screen("Perfil", actions = {
        CapsuleButton("Salvar", filled = changed && name.isNotBlank(), enabled = changed && name.isNotBlank() && !task.busy) {
            task { store.profileChanged(store.api.updateProfile(name.trim(), pronouns, bio.trim(), banner, avatarGif = avatarGif, bannerGif = bannerGif)); store.notify("Perfil salvo."); nav.popBackStack() }
        }
        Spacer(Modifier.width(8.dp))
    }) {
        Scrolling {
            Box(Modifier.clip(MaterialTheme.shapes.extraLarge).background(MaterialTheme.colorScheme.surfaceContainer).fillMaxWidth().padding(bottom = 16.dp)) {
                Banner(preview, Modifier.fillMaxWidth().height(110.dp))
                Row(Modifier.padding(start = 16.dp, top = 70.dp), Arrangement.spacedBy(12.dp), Alignment.Bottom) {
                    Box(Modifier.background(MaterialTheme.colorScheme.surfaceContainer, CircleShape).padding(5.dp)) { Avatar(preview, 84.dp) }
                    Column(Modifier.padding(bottom = 4.dp)) { Text(preview.name, style = MaterialTheme.typography.titleLarge, maxLines = 1, overflow = TextOverflow.Ellipsis); if (pronouns.isNotEmpty()) Text(pronouns, style = MaterialTheme.typography.bodySmall) }
                }
            }
            OutlinedTextField(name, { name = it.take(32) }, Modifier.fillMaxWidth(), label = { Text("Nome de exibição") }, singleLine = true, supportingText = { Text("É o nome que aparece nas mensagens e chamadas.") }, shape = MaterialTheme.shapes.medium)
            Dropdown("Pronomes", PRONOUNS + listOf(me.pronouns to me.pronouns).filter { own -> PRONOUNS.none { it.first == own.first } }, pronouns) { pronouns = it }
            OutlinedTextField(bio, { bio = it.take(190) }, Modifier.fillMaxWidth(), label = { Text("Sobre mim") }, minLines = 3, supportingText = { Text("${bio.length}/190") }, shape = MaterialTheme.shapes.medium)
            Group("Avatar", "Um GIF do Klipy no lugar da foto. Sem ele, fica a foto do Google ou do Discord.") {
                Item("Escolher GIF", icon = Icons.Rounded.Gif) { picking = "avatar" }
                if (me.avatarSource == "gif" || avatarGif?.value != null) Item("Remover GIF", icon = Icons.Rounded.Close) { avatarGif = Change(null) }
            }
            Text("Cor do banner", style = MaterialTheme.typography.titleSmall)
            Row(horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                BANNERS.forEach { (id, label) -> Box(Modifier.size(48.dp).clip(CircleShape).background(bannerColor(id)).then(if (banner == id) Modifier.border(3.dp, MaterialTheme.colorScheme.onSurface, CircleShape) else Modifier).clickable { banner = id }.semantics { contentDescription = label + if (banner == id) ", escolhida" else "" }) }
            }
            Group("GIF do banner") {
                Item("Escolher GIF", icon = Icons.Rounded.Gif) { picking = "banner" }
                if (preview.bannerGif != null) Item("Remover GIF", icon = Icons.Rounded.Close) { bannerGif = Change(null) }
            }
        }
    }
    picking?.let { target -> GifSheet({ picking = null }) { if (target == "avatar") avatarGif = Change(it.choice()) else bannerGif = Change(it.choice()); picking = null } }
}

@Composable
fun NotificationsScreen() {
    val store = LocalStore.current
    val context = LocalContext.current
    val allowed = remember(store.foreground) { NotificationManagerCompat.from(context).areNotificationsEnabled() }
    val fillsScreen = remember(store.foreground) { Push.canFillScreen(context) }
    Screen("Notificações") {
        Scrolling {
            Group("No app") {
                Toggle("Sons de mensagem", "Toca um som curto quando chega mensagem.", Icons.Rounded.MusicNote, store.prefs.messageSounds) { store.prefs.messageSounds = it }
                Toggle("Avisar quando alguém entra na sala de voz", "Em qualquer servidor seu.", Icons.AutoMirrored.Rounded.VolumeUp, store.prefs.voiceJoinNotice) { store.prefs.voiceJoinNotice = it }
            }
            Group("No Android", when (store.pushReady) {
                true -> "Mensagens, chamadas e entradas em salas avisam também com o app fechado."
                false -> "Este servidor do Noxxie ainda não envia notificações com o app fechado."
                null -> null
            }) {
                Item("Configurações de notificação", if (allowed) "Permitidas" else "Bloqueadas", Icons.Rounded.Notifications, chevron = true) { context.startActivity(Intent(AndroidSettings.ACTION_APP_NOTIFICATION_SETTINGS).putExtra(AndroidSettings.EXTRA_APP_PACKAGE, context.packageName)) }
                if (!fillsScreen && Build.VERSION.SDK_INT >= 34) Item("Chamadas em tela cheia", "Bloqueadas. Com a tela apagada, a chamada aparece só como notificação.", Icons.Rounded.Call, chevron = true) {
                    context.startActivity(Intent(AndroidSettings.ACTION_MANAGE_APP_USE_FULL_SCREEN_INTENT, "package:${context.packageName}".toUri()))
                }
            }
        }
    }
}

@Composable
fun VoiceVideoScreen() {
    val prefs = LocalStore.current.prefs
    val nav = LocalNav.current
    Screen("Voz e vídeo") {
        Scrolling {
            Group("Microfone", "Valem a partir da próxima chamada.") {
                Toggle("Redução de ruído", "Tira ventilador, teclado e barulho de rua.", Icons.Rounded.GraphicEq, prefs.noiseSuppression) { prefs.noiseSuppression = it }
                Toggle("Cancelamento de eco", "Evita que os outros se ouçam de volta.", Icons.Rounded.SurroundSound, prefs.echoCancellation) { prefs.echoCancellation = it }
                Toggle("Ganho automático", "Mantém sua voz num volume constante.", Icons.Rounded.Tune, prefs.autoGain) { prefs.autoGain = it }
            }
            Group("Saída") { Toggle("Começar no alto-falante", "Desligado, usa o fone ou o auricular.", Icons.AutoMirrored.Rounded.VolumeUp, prefs.speakerphone) { prefs.speakerphone = it } }
            Group("Câmera") {
                Toggle("Começar com a câmera frontal", icon = Icons.Rounded.Cameraswitch, checked = prefs.frontCamera) { prefs.frontCamera = it }
                Toggle("Espelhar minha prévia", "Só para você; os outros veem normal.", Icons.Rounded.Flip, prefs.mirrorPreview) { prefs.mirrorPreview = it }
                Item("Fundo da câmera", backgroundName(prefs.cameraBackground), Icons.Rounded.BlurOn, chevron = true) { nav.navigate(CameraBackgroundRoute) }
            }
        }
    }
}

private fun backgroundName(id: String) = when (id) { "none" -> "Sem efeito"; "soft" -> "Desfoque leve"; "strong" -> "Desfoque forte"; else -> CameraBackground.SCENES[id] ?: id }

@Composable
fun CameraBackgroundScreen() {
    val store = LocalStore.current
    val prefs = store.prefs
    var preview by remember { mutableStateOf(false) }
    val start = rememberPermission(Manifest.permission.CAMERA, "Permita a câmera nas configurações do Android para ver a prévia.") { preview = true }
    val mode = when (prefs.cameraBackground) { "none" -> 0; "soft", "strong" -> 1; else -> 2 }
    Screen("Fundo da câmera") {
        Scrolling {
            Box(Modifier.fillMaxWidth().aspectRatio(1f).clip(MaterialTheme.shapes.extraLarge).background(MaterialTheme.colorScheme.surfaceContainerHigh), Alignment.Center) {
                // Uma câmera por vez: durante a chamada, a prévia é a da própria chamada.
                val live = store.call.localVideo
                when {
                    live != null -> VideoView(live, Modifier.fillMaxSize(), prefs.mirrorPreview && prefs.frontCamera)
                    preview && store.foreground -> Preview(prefs.frontCamera)
                    else -> FilledTonalButton(start) { Icon(Icons.Rounded.Videocam, null); Spacer(Modifier.width(8.dp)); Text("Ver prévia") }
                }
            }
            Segments(listOf(0 to "Nenhum", 1 to "Desfoque", 2 to "Imagem"), mode) { prefs.cameraBackground = when (it) { 0 -> "none"; 1 -> "strong"; else -> "office" } }
            if (mode == 1) Segments(listOf("soft" to "Leve", "strong" to "Forte"), prefs.cameraBackground) { prefs.cameraBackground = it }
            if (mode == 2) Row(Modifier.fillMaxWidth(), Arrangement.spacedBy(10.dp)) {
                CameraBackground.SCENES.forEach { (id, label) ->
                    Column(Modifier.weight(1f).clip(MaterialTheme.shapes.medium).clickable { prefs.cameraBackground = id }, Arrangement.spacedBy(6.dp), Alignment.CenterHorizontally) {
                        Canvas(Modifier.fillMaxWidth().aspectRatio(.8f).clip(MaterialTheme.shapes.medium).then(if (prefs.cameraBackground == id) Modifier.border(3.dp, MaterialTheme.colorScheme.primary, MaterialTheme.shapes.medium) else Modifier)) { drawIntoCanvas { CameraBackground.paintScene(it.nativeCanvas, id, size.width, size.height) } }
                        Text(label, style = MaterialTheme.typography.labelMedium, maxLines = 1)
                    }
                }
            }
            Text(when (mode) { 0 -> "Sua câmera aparece como está, sem efeito no fundo."; 1 -> "Só o que está atrás de você fica desfocado."; else -> "A imagem aparece no lugar do que está atrás de você." } + if (mode == 0) "" else " O efeito é feito neste aparelho e pode gastar mais bateria.", color = MaterialTheme.colorScheme.onSurfaceVariant)
        }
    }
}

@Composable
private fun Preview(front: Boolean) {
    val store = LocalStore.current
    val context = LocalContext.current
    val lens = remember(front) { mutableStateOf<Lens?>(null) }
    DisposableEffect(front) {
        Call.initialize(context)
        val factory = PeerConnectionFactory.builder().createPeerConnectionFactory()
        lens.value = Lens.open(context, store.prefs, factory)
        if (lens.value == null) store.notify("Nenhuma câmera encontrada.")
        onDispose { lens.value?.close(); factory.dispose() }
    }
    lens.value?.let { VideoView(it.track, Modifier.fillMaxSize(), store.prefs.mirrorPreview && front) }
}

@Composable
fun InstancesScreen() {
    val store = LocalStore.current
    var removing by remember { mutableStateOf<dev.noxxie.android.data.Instance?>(null) }
    Screen("Instâncias") {
        Scrolling {
            Text("Cada instância é um servidor Noxxie com contas próprias. Suas contas ficam guardadas neste aparelho.", color = MaterialTheme.colorScheme.onSurfaceVariant)
            store.prefs.instances.forEach { item ->
                val current = item.url == store.prefs.currentUrl
                Group {
                    Item(item.host, item.account?.let { "Conta $it" } ?: "Nenhuma conta ainda", Icons.Rounded.Dns, trailing = { Tag(if (item.official) "Oficial" else "Self-hosted") })
                    if (current) Item("Em uso agora", icon = Icons.Rounded.CheckCircle)
                    else {
                        Item(if (item.signedIn) "Usar esta conta" else "Entrar nesta instância", icon = Icons.Rounded.SwapHoriz) { store.switchTo(item.url) }
                        if (!item.official) Item("Remover", icon = Icons.Rounded.Delete, danger = true) { removing = item }
                    }
                }
            }
            Text("Adicionar instância", style = MaterialTheme.typography.titleMedium)
            AddInstance { store.notify("${it.host} adicionada.") }
        }
    }
    removing?.let { item -> Confirm("Remover ${item.host}?", "A conta guardada neste aparelho é esquecida. Nada é apagado no servidor.", "Remover", onDismiss = { removing = null }) { store.prefs.instances -= item; removing = null } }
}

@Composable
fun AppearanceScreen() {
    val prefs = LocalStore.current.prefs
    Screen("Aparência") { Scrolling { Group("Tema") { ThemeMode.entries.forEach { mode -> Choice(mode.label, null, prefs.theme == mode, { Icon(when (mode) { ThemeMode.SYSTEM -> Icons.Rounded.PhoneAndroid; ThemeMode.LIGHT -> Icons.Rounded.LightMode; ThemeMode.DARK -> Icons.Rounded.DarkMode }, null) }) { prefs.theme = mode } } } } }
}

@Composable
fun LanguageScreen() {
    val store = LocalStore.current
    val task = rememberTask()
    Screen("Idioma") {
        Scrolling {
            Group(footer = "Vale para a sua conta e muda também o app do computador. O app Android ainda está só em português.") {
                listOf(null to "Igual ao sistema", "pt-BR" to "Português", "en" to "English", "es" to "Español").forEach { (id, label) ->
                    Choice(label, selected = store.me?.language == id) { task { store.profileChanged(store.api.updateProfile(language = Change(id))) } }
                }
            }
        }
    }
}

@Composable
fun DiscordScreen() {
    val store = LocalStore.current
    val nav = LocalNav.current
    val links = LocalUriHandler.current
    val task = rememberTask()
    var version by remember { mutableIntStateOf(0) }
    val loaded by rememberLoaded(version, store.foreground) { store.api.discord() }
    var shown by remember { mutableStateOf<DiscordStatus?>(null) }
    LaunchedEffect(loaded) { loaded?.let { shown = it } }
    Screen("Discord") {
        val data = shown ?: return@Screen Loading()
        val account = data.account
        fun change(next: DiscordAccount, block: suspend () -> Unit) = task { block(); shown = data.copy(account = next) }
        when {
            !data.enabled -> Empty(Icons.Rounded.CloudOff, "Discord indisponível", "A integração com o Discord não está configurada neste servidor do Noxxie.")
            account == null -> Empty(Icons.Rounded.Link, "Conecte o Discord", "Mostre aqui o que você está jogando, ouvindo ou assistindo, e traga seus servidores.") { BrandButton("Conectar conta do Discord", busy = task.busy) { task { links.openUri(store.api.linkDiscord()) } } }
            else -> Scrolling {
                Group { Item(account.displayName ?: account.username, account.username, Icons.Rounded.AccountCircle, trailing = { Tag("Conectada", noxxie.successSoft, noxxie.successText) }) }
                Group(footer = when { !account.shareActivity -> "Sua atividade do Discord não aparece para ninguém aqui."; !data.presence -> "O Noxxie não está recebendo atividades do Discord agora."; !account.presenceSeen -> "Ainda não vimos sua atividade."; else -> "Quem está nos seus servidores vê isso no seu perfil." }) {
                    Toggle("Mostrar minha atividade", "O jogo, a música ou o vídeo do seu status do Discord.", Icons.Rounded.SportsEsports, account.shareActivity, !task.busy) { change(account.copy(shareActivity = it)) { store.api.updateDiscord(shareActivity = it) } }
                    Toggle("Usar minha foto do Discord", icon = Icons.Rounded.Face, checked = account.useAvatar, enabled = !task.busy) { change(account.copy(useAvatar = it)) { store.api.updateDiscord(useAvatar = it) } }
                }
                Group {
                    Item("Importar um servidor", icon = Icons.Rounded.CloudDownload, chevron = true) { nav.navigate(ImportDiscord) }
                    Item("Desconectar", icon = Icons.Rounded.LinkOff, danger = true) { task { store.api.unlinkDiscord(); shown = data.copy(account = null); version++ } }
                }
            }
        }
    }
}

@Composable
fun FilesScreen() {
    val store = LocalStore.current
    val nav = LocalNav.current
    val context = LocalContext.current
    val links = LocalUriHandler.current
    val task = rememberTask()
    var gallery by rememberLoaded(Unit) { store.api.files() }
    var filter by rememberSaveable { mutableIntStateOf(0) }
    var deleting by remember { mutableStateOf<CloudFile?>(null) }
    Screen("Seus arquivos") {
        val data = gallery ?: return@Screen Loading()
        val shown = data.files.filter { filter == 0 || (filter == 1) == it.contentType.startsWith("image/") }
        LazyColumn(contentPadding = PaddingValues(16.dp, 8.dp)) {
            item {
                Surface(shape = MaterialTheme.shapes.large, color = MaterialTheme.colorScheme.surfaceContainer) {
                    Column(Modifier.fillMaxWidth().padding(16.dp), Arrangement.spacedBy(10.dp)) {
                        Text("${fileSize(data.used)} de ${fileSize(data.quota)} usados", style = MaterialTheme.typography.titleMedium)
                        LinearProgressIndicator({ data.used.toFloat() / data.quota.coerceAtLeast(1) }, Modifier.fillMaxWidth().height(8.dp))
                        Text("Até ${fileSize(data.maxFileSize)} por arquivo.", style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
                    }
                }
            }
            item { Segments(listOf(0 to "Todos", 1 to "Imagens", 2 to "Outros"), filter, Modifier.padding(vertical = 14.dp)) { filter = it } }
            if (shown.isEmpty()) item { Empty(Icons.Rounded.Folder, if (data.files.isEmpty()) "Você ainda não enviou arquivos" else "Nenhum arquivo neste filtro") }
            items(shown, { it.id }) { file ->
                val url = store.api.mediaUrl(file.url)
                val image = file.contentType.startsWith("image/")
                Item(file.name, "${fileSize(file.size)} · ${shortDate(file.createdAt)}", leading = { if (image) AsyncImage(url, null, Modifier.size(44.dp).clip(MaterialTheme.shapes.medium)) else FileIcon(file.contentType) }, trailing = { IconButton({ deleting = file }) { Icon(Icons.Rounded.Delete, "Apagar ${file.name}") } }) { if (image) nav.navigate(Media(url, file.name)) else links.openUri(url) }
            }
        }
    }
    deleting?.let { file -> Confirm("Apagar ${file.name}?", "O arquivo some das conversas em que foi enviado e o espaço volta para você.", "Apagar", busy = task.busy, onDismiss = { deleting = null }) { task { store.api.deleteFile(file.id); gallery = gallery?.let { it.copy(files = it.files - file, used = it.used - file.size) }; deleting = null } } }
}

@Composable
fun AboutScreen() {
    val links = LocalUriHandler.current
    val context = LocalContext.current
    val store = LocalStore.current
    val version = remember { context.packageManager.getPackageInfo(context.packageName, 0).versionName }
    Screen("Sobre") {
        Scrolling {
            Column(Modifier.fillMaxWidth().padding(vertical = 24.dp), Arrangement.spacedBy(8.dp), Alignment.CenterHorizontally) { Mark(80.dp); Text("Noxxie", style = MaterialTheme.typography.displaySmall); Text("Versão $version", color = MaterialTheme.colorScheme.onSurfaceVariant) }
            Group { Item("Servidor", store.prefs.current.host, Icons.Rounded.Dns); Item("Android", "${Build.VERSION.RELEASE} · ${Build.MODEL}", Icons.Rounded.PhoneAndroid) }
            Group("Termos e privacidade") {
                Item("Termos de Serviço", icon = Icons.Rounded.Description, chevron = true) { links.openUri(TERMS_URL) }
                Item("Política de Privacidade", icon = Icons.Rounded.PrivacyTip, chevron = true) { links.openUri(PRIVACY_URL) }
            }
        }
    }
}
