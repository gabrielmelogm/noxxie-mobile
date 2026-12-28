package dev.noxxie.android.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.text.KeyboardOptions
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.PickVisualMediaRequest
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.input.KeyboardCapitalization
import androidx.compose.ui.text.input.KeyboardType
import coil3.compose.AsyncImage
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.rounded.ArrowBack
import androidx.compose.material.icons.automirrored.rounded.Chat
import androidx.compose.material.icons.automirrored.rounded.Login
import androidx.compose.material.icons.automirrored.rounded.Logout
import androidx.compose.material.icons.automirrored.rounded.VolumeUp
import androidx.compose.material.icons.rounded.*
import androidx.compose.material3.*
import androidx.compose.material3.pulltorefresh.PullToRefreshBox
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import dev.noxxie.android.data.describe
import dev.noxxie.api.*
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.delay

@Composable
fun ServersScreen() {
    val store = LocalStore.current
    val nav = LocalNav.current
    val refresh = rememberTask()
    var query by rememberSaveable { mutableStateOf("") }
    Scaffold(
        topBar = { TopBar() },
        floatingActionButton = { BrandFab(Icons.Rounded.Add, "Entrar ou criar servidor") { nav.navigate(AddServer()) } },
        contentWindowInsets = WindowInsets.statusBars,
    ) { padding ->
        PullToRefreshBox(refresh.busy, { refresh { store.refreshServers() } }, Modifier.padding(padding).fillMaxSize()) {
            val servers = store.servers
            val shown = servers.orEmpty().filter { it.name.matches(query) }
            LazyColumn(Modifier.fillMaxSize(), contentPadding = PaddingValues(bottom = 96.dp)) {
                item { LargeTitle("Servidores") }
                item { PillSearch(query, "Buscar servidores", Modifier.padding(bottom = 4.dp)) { query = it } }
                when {
                    servers == null -> item { Loading() }
                    servers.isEmpty() -> item { EmptyNote("Você ainda não está em nenhum servidor.") }
                    shown.isEmpty() -> item { EmptyNote("Nenhum servidor com esse nome.") }
                    else -> {
                        item { GroupHeader(instanceName(store.prefs.currentUrl)) }
                        items(shown, { it.id }) { ServerRow(it) { nav.navigate(ServerHome(it.id)) } }
                    }
                }
                item {
                    Column(Modifier.padding(top = 28.dp).padding(vertical = 4.dp)) {
                        ListRow(onClick = { nav.navigate(AddServer()) }) { Tile(Icons.Rounded.Add, brand = true); RowText("Entrar ou criar servidor") }
                        ListRow(onClick = { nav.navigate(ManageServers) }) { Tile(Icons.Rounded.GridView); RowText("Gerenciar servidores") }
                    }
                }
            }
        }
    }
}

/** Servidor na lista: quem está numa sala de voz ou onde estão as novas. */
@Composable
private fun ServerRow(server: Server, onClick: () -> Unit) {
    val store = LocalStore.current
    val unread = store.unreadIn(server.id)
    val channels = store.channels[server.id].orEmpty()
    val live = channels.firstNotNullOfOrNull { room ->
        val people = if (store.call.room?.id == room.id) store.call.participants else store.voice[room.id].orEmpty()
        if (room.type == ChannelType.VOICE && people.isNotEmpty()) "${room.name} · ${people.size} na sala" else null
    }
    val busiest = store.unread.values.filter { it.serverId == server.id && it.unread > 0 && channels.firstOrNull { c -> c.id == it.channelId }?.mute == null }.maxByOrNull { it.unread }
    val sub = when {
        live != null -> null
        unread > 0 -> busiest?.let { read -> channels.firstOrNull { it.id == read.channelId }?.let { "${count(read.unread, "nova", "novas")} em ${it.name}" } } ?: count(unread, "mensagem nova", "mensagens novas")
        else -> listOfNotNull(server.onlineCount?.let { "$it online" }, server.memberCount?.let { count(it, "membro", "membros") }).joinToString(" · ").ifEmpty { null }
    }
    ListRow(minHeight = 76.dp, vertical = 12.dp, onClick = onClick) {
        ServerIcon(server, 50.dp, highlighted = unread > 0)
        Column(Modifier.weight(1f)) {
            Text(server.name, fontSize = 17.sp, lineHeight = 22.sp, fontWeight = if (unread > 0) FontWeight.Bold else FontWeight.SemiBold, maxLines = 1, overflow = TextOverflow.Ellipsis)
            if (live != null) Row(Modifier.padding(top = 2.dp), Arrangement.spacedBy(6.dp), Alignment.CenterVertically) {
                Box(Modifier.size(8.dp).background(noxxie.speaking, CircleShape))
                Text(live, color = noxxie.successText, fontSize = 13.sp, lineHeight = 18.sp, fontWeight = FontWeight.SemiBold, maxLines = 1, overflow = TextOverflow.Ellipsis)
            }
            sub?.let { Text(it, color = MaterialTheme.colorScheme.onSurfaceVariant, style = MaterialTheme.typography.bodyMedium, maxLines = 1, overflow = TextOverflow.Ellipsis) }
        }
        Badge(unread)
    }
}

/** "noxxie.io" de "https://api.noxxie.io". */
fun instanceName(url: String): String {
    val host = runCatching { java.net.URI(url).host }.getOrNull() ?: url
    return host.removePrefix("api.")
}

@Composable
fun ServerScreen(id: String) {
    val store = LocalStore.current
    val nav = LocalNav.current
    val haptics = LocalHapticFeedback.current
    val join = rememberJoinCall()
    val server = store.server(id)
    var menu by remember { mutableStateOf(false) }
    var muting by remember { mutableStateOf<Channel?>(null) }
    LaunchedEffect(id) { store.watch(id) }
    LaunchedEffect(server == null && store.servers != null) { if (server == null && store.servers != null) nav.popBackStack(ServerHome(id), true) }
    if (server == null) return Loading()
    val channels = store.channels[id]
    val layout = store.categories.layout(id)
    val manage = store.can(id, Permission.MANAGE_CHANNELS)
    fun hold(channel: Channel) { haptics.performHapticFeedback(HapticFeedbackType.LongPress); muting = channel }
    val channelRow: @Composable (Channel) -> Unit = { channel ->
        if (channel.type == ChannelType.VOICE) VoiceRoom(channel, { hold(channel) }) { if (store.call.room?.id == channel.id) nav.navigate(CallRoute) else join(channel) }
        else TextChannel(channel) { hold(channel) }
    }

    Scaffold(
        topBar = {
            TopBar({ nav.popBackStack() }, "Voltar para Servidores") {
                BarButton(Icons.Rounded.PersonAddAlt, "Convidar pessoas") { nav.navigate(InvitePeople(id)) }
                Box {
                    BarButton(Icons.Rounded.MoreHoriz, "Opções do servidor") { menu = true }
                    DropdownMenu(menu, { menu = false }) {
                        @Composable fun option(text: String, icon: androidx.compose.ui.graphics.vector.ImageVector, route: Any) =
                            DropdownMenuItem({ Text(text) }, { menu = false; nav.navigate(route) }, leadingIcon = { Icon(icon, null) })
                        option("Pessoas", Icons.Rounded.Group, Members(id))
                        if (manage) option("Criar canal de texto", Icons.Rounded.Add, NewChannelRoute(id))
                        if (manage) option("Criar sala de voz", Icons.AutoMirrored.Rounded.VolumeUp, NewChannelRoute(id, true))
                        if (manage) option("Criar categoria", Icons.Rounded.CreateNewFolder, CategoryRoute(id))
                        if (manage && layout.rows.isNotEmpty()) option("Editar ordem e categorias", Icons.Rounded.SwapVert, ChannelOrderRoute(id))
                        if (Permission.entries.any { it in SETTINGS_PERMISSIONS && store.can(id, it) }) option("Configurações", Icons.Rounded.Settings, ServerSettings(id))
                        option("Sair do servidor", Icons.AutoMirrored.Rounded.Logout, LeaveServer(id))
                    }
                }
            }
        },
        contentWindowInsets = WindowInsets.statusBars,
    ) { padding ->
        LazyColumn(Modifier.padding(padding).fillMaxSize(), contentPadding = PaddingValues(bottom = 24.dp)) {
            item {
                // Cabeçalho do servidor: ícone, nome e quem está por aqui.
                Row(Modifier.padding(20.dp, 8.dp, 20.dp, 4.dp).clip(MaterialTheme.shapes.medium).clickable { nav.navigate(Members(id)) }, Arrangement.spacedBy(14.dp), Alignment.CenterVertically) {
                    ServerIcon(server, 56.dp, highlighted = true)
                    Column(Modifier.weight(1f)) {
                        Text(server.name, Modifier.semantics { heading() }, fontSize = 30.sp, lineHeight = 36.sp, maxLines = 1, overflow = TextOverflow.Ellipsis)
                        val people = store.members[id]
                        val line = listOfNotNull(
                            instanceName(store.prefs.currentUrl),
                            (people?.size ?: server.memberCount)?.let { count(it, "pessoa", "pessoas") },
                            (people?.count { it.status != PresenceStatus.OFFLINE } ?: server.onlineCount)?.let { "$it online" },
                        ).joinToString(" · ")
                        Text(line, color = noxxie.subtle, fontSize = 13.sp, lineHeight = 18.sp, maxLines = 1, overflow = TextOverflow.Ellipsis)
                    }
                }
            }
            if (channels == null) item { Loading() }
            if (layout.categories.isNotEmpty()) categoryGroups(layout, manage, store.categories, channelRow)
            else {
                val text = channels.orEmpty().filter { it.type == ChannelType.TEXT }
                val rooms = channels.orEmpty().filter { it.type == ChannelType.VOICE }
                if (channels != null && channels.isEmpty()) item { EmptyNote("Nenhum canal por aqui ainda.") }
                if (text.isNotEmpty()) item { GroupHeader("Conversas") }
                items(text, { it.id }) { channelRow(it) }
                if (rooms.isNotEmpty()) item { GroupHeader("Salas de voz") }
                items(rooms, { it.id }) { channelRow(it) }
            }
        }
    }
    muting?.let { ChannelSheet(it, manage) { muting = null } }
}

@Composable
private fun TextChannel(channel: Channel, onHold: () -> Unit) {
    val store = LocalStore.current
    val nav = LocalNav.current
    val raw = store.unread[channel.id]?.unread ?: 0
    val muted = channel.mute != null
    val unread = if (muted) 0 else raw
    val bold = raw > 0
    val color = if (bold) MaterialTheme.colorScheme.onSurface else MaterialTheme.colorScheme.onSurfaceVariant
    Row(
        Modifier.fillMaxWidth().combinedClickable(
            onLongClickLabel = "Opções do canal", onLongClick = onHold,
        ) { nav.navigate(Chat(channel.id)) }.heightIn(min = 56.dp).padding(start = 16.dp, end = 24.dp),
        Arrangement.spacedBy(16.dp), Alignment.CenterVertically,
    ) {
        Icon(if (channel.private) Icons.Rounded.Lock else Icons.AutoMirrored.Rounded.Chat, if (channel.private) "Canal privado" else null, Modifier.size(22.dp), if (bold) MaterialTheme.colorScheme.onSurface else noxxie.subtle)
        Text(channel.name, Modifier.weight(1f), color, fontWeight = if (bold) FontWeight.Bold else FontWeight.Normal, style = MaterialTheme.typography.bodyLarge, maxLines = 1, overflow = TextOverflow.Ellipsis)
        if (muted) {
            Icon(Icons.Rounded.NotificationsOff, "Silenciado", Modifier.size(18.dp), noxxie.subtle)
            if (raw > 0) Box(Modifier.size(8.dp).background(MaterialTheme.colorScheme.onSurface, CircleShape).semantics { contentDescription = "Novas mensagens" })
        }
        Badge(unread)
    }
}

/** Sala de voz: quem está dentro e o botão de entrar. Com gente, ganha o contorno de quem fala. */
@Composable
private fun VoiceRoom(room: Channel, onHold: () -> Unit, onJoin: () -> Unit) {
    val store = LocalStore.current
    val nav = LocalNav.current
    val here = store.call.room?.id == room.id
    val people = if (here) store.call.participants else store.voice[room.id].orEmpty()
    val busy = people.size > 1 || here
    val icon = if (room.private) Icons.Rounded.Lock else Icons.AutoMirrored.Rounded.VolumeUp
    Column(
        Modifier.fillMaxWidth().padding(bottom = 10.dp).then(if (busy) Modifier.ring(noxxie.speaking.copy(alpha = .55f)) else Modifier)
            .combinedClickable(onLongClickLabel = "Opções da sala", onLongClick = onHold) { nav.navigate(Chat(room.id)) }.padding(16.dp, 14.dp),
        Arrangement.spacedBy(12.dp),
    ) {
        if (busy) {
            Row(horizontalArrangement = Arrangement.spacedBy(10.dp), verticalAlignment = Alignment.CenterVertically) {
                Icon(icon, null, Modifier.size(20.dp), MaterialTheme.colorScheme.onSurfaceVariant)
                Text(room.name, Modifier.weight(1f), fontSize = 17.sp, lineHeight = 22.sp, fontWeight = FontWeight.Bold, maxLines = 1, overflow = TextOverflow.Ellipsis)
                if (people.any { it.screen }) Tag("AO VIVO", noxxie.danger, Color.White)
            }
            Row(horizontalArrangement = Arrangement.spacedBy(10.dp), verticalAlignment = Alignment.CenterVertically) {
                val speaker = people.firstOrNull { here && it.peerId in store.call.speaking && it.user.id != store.me?.id }?.user
                AvatarStack(people.map { it.user }, speaker?.id)
                Text(summary(people, here, speaker?.name), Modifier.weight(1f), noxxie.subtle, fontSize = 13.sp, lineHeight = 18.sp, maxLines = 1, overflow = TextOverflow.Ellipsis)
                CapsuleButton(if (here) "Abrir" else "Entrar", filled = true, height = 44.dp, onClick = onJoin)
            }
        } else Row(horizontalArrangement = Arrangement.spacedBy(10.dp), verticalAlignment = Alignment.CenterVertically) {
            Icon(icon, null, Modifier.size(20.dp), MaterialTheme.colorScheme.onSurfaceVariant)
            Column(Modifier.weight(1f)) {
                Text(room.name, fontSize = 17.sp, lineHeight = 22.sp, fontWeight = FontWeight.Bold, maxLines = 1, overflow = TextOverflow.Ellipsis)
                val person = people.firstOrNull()
                if (person != null) Row(Modifier.padding(top = 4.dp), Arrangement.spacedBy(6.dp), Alignment.CenterVertically) {
                    Avatar(person.user, 20.dp)
                    Text(person.user.name, color = noxxie.subtle, fontSize = 13.sp, lineHeight = 18.sp, maxLines = 1, overflow = TextOverflow.Ellipsis)
                } else Text("Ninguém por aqui", color = noxxie.subtle, fontSize = 13.sp, lineHeight = 18.sp)
            }
            CapsuleButton("Entrar", onClick = onJoin)
        }
    }
}

/** "Ana está falando", "Você está aqui" ou quem está na sala. */
private fun summary(people: List<VoiceParticipant>, here: Boolean, speaking: String? = null): String {
    if (speaking != null) return "${speaking.substringBefore(' ')} está falando"
    if (here) return "Você está aqui"
    val names = people.take(2).map { it.user.name.substringBefore(' ') }
    return when (people.size) {
        0 -> ""
        1 -> names[0]
        2 -> "${names[0]} e ${names[1]}"
        else -> "${names[0]} e mais ${people.size - 1}"
    }
}

/** Avatares sobrepostos de quem está numa sala. */
@Composable
fun AvatarStack(users: List<User>, speaking: String? = null, size: androidx.compose.ui.unit.Dp = 32.dp, limit: Int = 4) = Row(horizontalArrangement = Arrangement.spacedBy(-size / 4)) {
    val cutout = MaterialTheme.colorScheme.background
    users.take(limit).forEach { user ->
        Box(Modifier.background(cutout, CircleShape).padding(2.dp)) { Avatar(user, size - 4.dp, ring = user.id == speaking) }
    }
    if (users.size > limit) Box(Modifier.size(size).background(cutout, CircleShape).padding(2.dp).background(noxxie.fillHover, CircleShape), Alignment.Center) {
        Text("+${users.size - limit}", fontSize = (size.value * .36f).sp, fontWeight = FontWeight.Bold)
    }
}

private val SETTINGS_PERMISSIONS = setOf(Permission.MANAGE_SERVER, Permission.MANAGE_ROLES, Permission.CREATE_INVITE, Permission.BAN_MEMBERS, Permission.TIMEOUT_MEMBERS, Permission.MANAGE_FILTER)

@Composable
fun VoiceFlags(person: VoiceParticipant) {
    if (person.screen) Tag("AO VIVO", MaterialTheme.colorScheme.errorContainer, MaterialTheme.colorScheme.onErrorContainer)
    if (person.camera) Icon(Icons.Rounded.Videocam, "Câmera ligada", Modifier.size(18.dp), noxxie.subtle)
    if (person.deafened) Icon(Icons.Rounded.HeadsetOff, "Áudio desativado", Modifier.size(18.dp), noxxie.subtle)
    else if (person.muted || person.serverMuted) Icon(Icons.Rounded.MicOff, if (person.serverMuted) "Silenciado pela moderação" else "Microfone desligado", Modifier.size(18.dp), if (person.serverMuted) MaterialTheme.colorScheme.error else noxxie.subtle)
}

/** Entrar com convite ou criar do zero (`AndroidJoinServer` do protótipo). */
@Composable
fun AddServerScreen(invite: String, create: Boolean) {
    val store = LocalStore.current
    val nav = LocalNav.current
    val context = LocalContext.current
    val task = rememberTask()
    var creating by rememberSaveable { mutableStateOf(create) }
    var link by rememberSaveable { mutableStateOf(invite) }
    var name by rememberSaveable { mutableStateOf("") }
    var image by rememberSaveable { mutableStateOf<String?>(null) }
    var found by remember { mutableStateOf<Invite?>(null) }
    var problem by remember { mutableStateOf<String?>(null) }
    val code = inviteCode(link)
    LaunchedEffect(code) {
        found = null; problem = null
        if (code == null) return@LaunchedEffect
        delay(300)
        try { found = store.api.previewInvite(code) }
        catch (error: CancellationException) { throw error }
        catch (error: Exception) { problem = describe(error) }
    }
    val pick = rememberLauncherForActivityResult(ActivityResultContracts.PickVisualMedia()) { uri -> if (uri != null) image = uri.toString() }
    fun open(server: Server) { nav.navigate(ServerHome(server.id)) { popUpTo(Servers) } }

    Screen("Adicionar servidor", close = true) {
        Scrolling(spacing = 8.dp) {
            Segments(listOf(false to "Entrar com convite", true to "Criar servidor"), creating) { creating = it }
            if (creating) {
                Column(Modifier.fillMaxWidth().padding(top = 16.dp, bottom = 4.dp), Arrangement.spacedBy(10.dp), Alignment.CenterHorizontally) {
                    val picked = image
                    if (picked != null) AsyncImage(picked, null, Modifier.size(84.dp).clip(RoundedCornerShape(26.dp)), contentScale = ContentScale.Crop)
                    else ServerIcon(name.ifBlank { "?" }, null, 84.dp, highlighted = true)
                    Row {
                        CapsuleButton(if (picked == null) "Escolher imagem" else "Trocar imagem", height = 36.dp) { pick.launch(PickVisualMediaRequest(ActivityResultContracts.PickVisualMedia.ImageOnly)) }
                        if (picked != null) CapsuleButton("Remover", height = 36.dp) { image = null }
                    }
                }
                Group("Nome do servidor") {
                    ListRow { PlainField(name, "Ex.: Time de produto", Modifier.weight(1f)) { name = it.take(100) } }
                }
                Group("Vindo do Discord?") {
                    Item("Importar do Discord", "Traz canais e cargos de um servidor seu", leading = { Tile(Icons.Rounded.Download) }) { nav.navigate(ImportDiscord) }
                }
                Spacer(Modifier.height(16.dp))
                FillButton(if (name.isBlank()) "Dê um nome para criar" else "Criar servidor", enabled = name.isNotBlank(), busy = task.busy) {
                    task {
                        val made = store.api.createServer(name.trim())
                        image?.let { picked ->
                            val uri = android.net.Uri.parse(picked)
                            FileInfo.read(context, uri)?.takeIf { it.size <= 15L * 1024 * 1024 }?.let { info ->
                                runCatching { store.api.updateServer(made.server.id, icon = Change(store.upload(info.name, info.body(context, uri)).id)) }
                            }
                        }
                        store.refreshServers()
                        open(made.server)
                    }
                }
            } else {
                Group("Link ou código de convite", "Cole o link inteiro do convite ou só o código.") {
                    ListRow {
                        Icon(Icons.Rounded.Link, null, Modifier.size(20.dp), noxxie.subtle)
                        PlainField(link, "Link ou código do convite", Modifier.weight(1f), KeyboardType.Uri) { link = it }
                        if (link.isNotEmpty()) BarButton(Icons.Rounded.Cancel, "Limpar", noxxie.subtle, 40.dp, 20.dp) { link = "" }
                    }
                }
                val warning = problem?.let { "Esse convite não existe ou já expirou. Peça um link novo para quem te convidou." }
                    ?: if (link.isNotBlank() && code == null) "Esse link não parece um convite do Noxxie." else null
                warning?.let { Text(it, Modifier.padding(horizontal = 0.dp), noxxie.warningText, style = MaterialTheme.typography.bodySmall, fontWeight = FontWeight.SemiBold) }
                found?.let { invite ->
                    Group("Convite encontrado") {
                        Column(Modifier.padding(16.dp), Arrangement.spacedBy(14.dp)) {
                            Row(horizontalArrangement = Arrangement.spacedBy(14.dp), verticalAlignment = Alignment.CenterVertically) {
                                ServerIcon(invite.server, 56.dp, highlighted = true)
                                Column(Modifier.weight(1f)) {
                                    Text(invite.server.name, fontSize = 20.sp, lineHeight = 25.sp, fontWeight = FontWeight.Bold)
                                    Text(listOfNotNull(instanceName(store.prefs.currentUrl), invite.server.memberCount?.let { count(it, "pessoa", "pessoas") }, invite.server.onlineCount?.let { "$it online" }).joinToString(" · "), color = noxxie.subtle, fontSize = 13.sp, lineHeight = 18.sp)
                                }
                            }
                            if (invite.server.description.isNotEmpty()) Text(invite.server.description, color = MaterialTheme.colorScheme.onSurfaceVariant, style = MaterialTheme.typography.bodyMedium)
                            val already = store.server(invite.server.id) != null
                            FillButton(if (already) "Abrir servidor" else "Entrar no servidor", busy = task.busy) {
                                task { if (already) open(invite.server) else { val joined = store.api.joinInvite(invite.code); store.refreshServers(); open(joined) } }
                            }
                        }
                    }
                }
                if (code != null && found == null && problem == null) Loading()
            }
        }
    }
}

/** Campo de texto sem moldura, para as linhas dos grupos (`.fld`). */
@Composable
fun PlainField(value: String, placeholder: String, modifier: Modifier = Modifier, keyboard: KeyboardType = KeyboardType.Text, onChange: (String) -> Unit) = BasicTextField(
    value, onChange, modifier, singleLine = true,
    textStyle = TextStyle(color = MaterialTheme.colorScheme.onSurface, fontSize = 16.sp),
    cursorBrush = SolidColor(Brand),
    keyboardOptions = KeyboardOptions(if (keyboard == KeyboardType.Text) KeyboardCapitalization.Sentences else KeyboardCapitalization.None, keyboardType = keyboard),
    decorationBox = { field -> Box { if (value.isEmpty()) Text(placeholder, color = noxxie.subtle, fontSize = 16.sp, maxLines = 1); field() } },
)

private val INVITE_CODE = Regex("[0-9a-fA-F]{8}(?:-[0-9a-fA-F]{4}){3}-[0-9a-fA-F]{12}")
/** Os códigos são UUIDs, soltos ou em `?invite=`. */
fun inviteCode(text: String) = INVITE_CODE.find(text)?.value?.lowercase()

@Composable
fun ManageServersScreen() {
    val store = LocalStore.current
    val nav = LocalNav.current
    var query by rememberSaveable { mutableStateOf("") }
    val shown = store.servers.orEmpty().filter { it.name.matches(query) }
    Screen("Gerenciar servidores", count(store.servers.orEmpty().size, "servidor", "servidores"), floating = {
        FloatingActionButton({ nav.navigate(AddServer()) }) { Icon(Icons.Rounded.Add, "Criar ou entrar em um servidor") }
    }) {
        SearchField(query, "Buscar servidores", Modifier.padding(16.dp, 8.dp)) { query = it }
        LazyColumn(contentPadding = PaddingValues(bottom = 96.dp)) {
            if (shown.isEmpty()) item { Empty(Icons.Rounded.SearchOff, "Nenhum servidor encontrado", "Se o servidor ainda não é seu, entre com um convite.") }
            items(shown, { it.id }) { server ->
                var menu by remember { mutableStateOf(false) }
                Item(server.name, listOfNotNull(if (server.ownerId == store.me?.id) "Você é dono" else null, server.memberCount?.let { count(it, "membro", "membros") }).joinToString(" · "), leading = { ServerIcon(server, 44.dp) }, trailing = {
                    Box {
                        IconButton({ menu = true }) { Icon(Icons.Rounded.MoreVert, "Opções de ${server.name}") }
                        DropdownMenu(menu, { menu = false }) {
                            DropdownMenuItem({ Text("Convidar pessoas") }, { menu = false; nav.navigate(InvitePeople(server.id)) })
                            DropdownMenuItem({ Text("Configurações") }, { menu = false; nav.navigate(ServerSettings(server.id)) })
                            DropdownMenuItem({ Text("Sair do servidor", color = MaterialTheme.colorScheme.error) }, { menu = false; nav.navigate(LeaveServer(server.id)) })
                        }
                    }
                }) { nav.navigate(ServerHome(server.id)) }
            }
        }
    }
}

val LIFETIMES = listOf(InviteLifetime.HOUR to "1 hora", InviteLifetime.DAY to "1 dia", InviteLifetime.WEEK to "7 dias", InviteLifetime.MONTH to "30 dias", InviteLifetime.NEVER to "Nunca")
val MAX_USES = listOf(0 to "Sem limite", 1 to "1 uso", 5 to "5 usos", 10 to "10 usos", 25 to "25 usos", 50 to "50 usos", 100 to "100 usos")

/** Convidar para o servidor (`AndroidInvite` do protótipo): o link pronto, as regras dele e os amigos. */
@Composable
fun InvitePeopleScreen(serverId: String) {
    val store = LocalStore.current
    val context = LocalContext.current
    val server = store.server(serverId) ?: return Loading()
    val allowed = store.can(serverId, Permission.CREATE_INVITE)
    var query by rememberSaveable { mutableStateOf("") }
    var lifetime by rememberSaveable { mutableStateOf(InviteLifetime.WEEK) }
    var uses by rememberSaveable { mutableIntStateOf(0) }
    var custom by rememberSaveable { mutableStateOf(false) }
    var link by rememberSaveable { mutableStateOf<String?>(null) }
    var copied by remember { mutableStateOf(false) }
    val sent = remember { mutableStateListOf<String>() }
    LaunchedEffect(serverId, store.attempt) { if (store.members[serverId] == null) store.act { store.loadServer(serverId) } }
    // O link padrão do servidor; mudando as regras, um link novo só com elas.
    LaunchedEffect(serverId, allowed, custom, lifetime, uses) {
        if (!allowed) return@LaunchedEffect
        copied = false
        if (custom) delay(400)
        try { link = if (custom) store.api.createInvite(serverId, InviteOptions(lifetime, uses.takeIf { it > 0 })).url else store.api.shareInvite(serverId).url }
        catch (error: CancellationException) { throw error }
        catch (error: Exception) { store.notify(describe(error)) }
    }
    val inside = store.members[serverId].orEmpty().map { it.user.id }.toSet()
    val friends = store.friends?.friends.orEmpty().filter { it.user.id !in inside && it.user.name.matches(query) }
    val rules = if (custom) "${if (lifetime == InviteLifetime.NEVER) "Não expira" else "Expira em " + LIFETIMES.first { it.first == lifetime }.second}, ${if (uses == 0) "sem limite de usos" else "vale para " + count(uses, "pessoa", "pessoas")}."
        else "O link do servidor. Mude as regras abaixo para criar um link só com elas."

    Screen("Convidar para ${server.name}", close = true) {
        if (!allowed) return@Screen Empty(Icons.Rounded.Lock, "Sem permissão", "Seu cargo não permite criar convites neste servidor.")
        Scrolling(spacing = 8.dp) {
            Group {
                Column(Modifier.padding(16.dp, 8.dp), Arrangement.spacedBy(12.dp)) {
                    Row(Modifier.fillMaxWidth().clip(RoundedCornerShape(16.dp)).background(noxxie.fill).padding(start = 14.dp, end = 4.dp), Arrangement.spacedBy(10.dp), Alignment.CenterVertically) {
                        Text(link?.removePrefix("https://") ?: "Criando link…", Modifier.weight(1f).padding(vertical = 14.dp), if (link == null) noxxie.subtle else MaterialTheme.colorScheme.onSurface, fontSize = 17.sp, fontWeight = FontWeight.SemiBold, maxLines = 1, overflow = TextOverflow.Ellipsis)
                        CapsuleButton(if (copied) "Copiado" else "Copiar", enabled = link != null) { link?.let { copy(context, it); copied = true } }
                    }
                    BrandButton("Compartilhar link", Modifier.fillMaxWidth(), enabled = link != null, icon = Icons.Rounded.Share) { link?.let { share(context, it) } }
                    Text(rules, color = noxxie.subtle, fontSize = 13.sp, lineHeight = 18.sp)
                }
            }
            Group("Configurar link") {
                SelectRow("Expira em", LIFETIMES, lifetime) { lifetime = it; custom = true }
                SelectRow("Limite de usos", MAX_USES, uses) { uses = it; custom = true }
            }
            Group("Convidar amigos") {
                SearchField(query, "Buscar amigos", Modifier.padding(16.dp, 4.dp, 16.dp, 8.dp)) { query = it }
                friends.forEach { friend ->
                    val done = friend.user.id in sent
                    ListRow(minHeight = 64.dp) {
                        Avatar(friend.user, 40.dp, friend.status)
                        RowText(friend.user.name, friend.status.label)
                        CapsuleButton(if (done) "Convidado" else "Convidar", filled = !done, enabled = !done) {
                            sent += friend.user.id
                            store.act {
                                try { store.send(store.openDm(friend.user.id), store.api.shareInvite(serverId).url) }
                                catch (error: Exception) { sent -= friend.user.id; throw error }
                            }
                        }
                    }
                }
                if (friends.isEmpty()) GroupFooter(if (query.isBlank()) "Todos os seus amigos já estão no servidor." else "Nenhum amigo com esse nome.")
            }
        }
    }
}

@Composable
fun LeaveServerScreen(serverId: String) {
    val store = LocalStore.current
    val nav = LocalNav.current
    val task = rememberTask()
    val server = store.server(serverId) ?: return Loading()
    var silent by rememberSaveable { mutableStateOf(false) }
    var heir by rememberSaveable { mutableStateOf<String?>(null) }
    LaunchedEffect(serverId, store.attempt) { store.act { store.loadServer(serverId) } }
    val members = store.members[serverId] ?: return Screen("Sair do servidor") { Loading() }
    val others = members.filter { it.user.id != store.me?.id }
    val owner = server.ownerId == store.me?.id
    val room = store.call.room?.takeIf { it.serverId == serverId }
    Screen("Sair de ${server.name}?") {
        if (owner && others.isEmpty()) return@Screen Empty(Icons.Rounded.PersonOff, "Só você está aqui", "Você é a única pessoa do servidor. Para sair, exclua o servidor nas configurações.") { Button({ nav.navigate(ServerOverview(serverId)) }) { Text("Abrir configurações") } }
        Scrolling {
            Group {
                if (owner) Item("Você deixa de ser dono do servidor", "Os canais e as mensagens continuam no servidor.", Icons.Rounded.Star)
                Item("Você perde acesso aos canais e às mensagens", "Para voltar, vai precisar de um novo convite.", Icons.Rounded.Lock)
                if (room != null) Item("Você está em ${room.name}", "Ao sair, a chamada também é encerrada para você.", Icons.Rounded.CallEnd)
            }
            if (owner) Group("Novo dono") { others.forEach { member -> Choice(member.user.name, selected = heir == member.user.id, leading = { Avatar(member.user, 36.dp, member.status) }) { heir = member.user.id } } }
            Group { Toggle("Sair sem avisar no canal geral", checked = silent) { silent = it } }
            Button({
                task {
                    if (room != null) store.call.leave()
                    store.api.leaveServer(serverId, LeaveOptions(silent, heir))
                    store.refreshServers()
                    nav.popBackStack(Servers, false)
                }
            }, Modifier.fillMaxWidth().heightIn(min = 52.dp), !task.busy && (!owner || heir != null), colors = ButtonDefaults.buttonColors(MaterialTheme.colorScheme.errorContainer, MaterialTheme.colorScheme.onErrorContainer)) {
                Text(if (owner) "Passar posse e sair" else if (room != null) "Sair e encerrar chamada" else "Sair do servidor")
            }
        }
    }
}

// ---- Canais ----

@Composable
private fun ChannelSheet(channel: Channel, manage: Boolean, onDismiss: () -> Unit) {
    val store = LocalStore.current
    val nav = LocalNav.current
    ModalBottomSheet(onDismiss) {
        Column(Modifier.padding(bottom = 24.dp)) {
            Text(channel.name, Modifier.padding(16.dp, 0.dp, 16.dp, 8.dp), style = MaterialTheme.typography.titleLarge)
            if (channel.mute != null) Item("Reativar notificações", channel.mute?.until?.let { "Silenciado até ${shortDate(it)}, ${clock(it)}" } ?: "Silenciado até você reativar", Icons.Rounded.NotificationsActive) { store.mute(channel, null); onDismiss() }
            else MUTES.forEach { (duration, label) -> Item("Silenciar $label", icon = Icons.Rounded.NotificationsOff) { store.mute(channel, duration); onDismiss() } }
            if (manage) Item("Editar canal", "Nome, quem pode ver e exclusão.", Icons.Rounded.Edit) { onDismiss(); nav.navigate(ChannelSettings(channel.id)) }
        }
    }
}

val MUTES = listOf(MuteDuration.EIGHT_HOURS to "por 8 horas", MuteDuration.DAY to "por 1 dia", MuteDuration.WEEK to "por 7 dias", MuteDuration.FOREVER to "até eu reativar")

/** O mesmo formato que a API exige, aplicado enquanto a pessoa digita. */
private fun channelName(text: String) = text.lowercase().replace(Regex("\\s+"), "-").filter { it.isLetterOrDigit() || it == '-' || it == '_' }.take(64)

@Composable
fun NewChannelScreen(serverId: String, startVoice: Boolean) {
    val store = LocalStore.current
    val nav = LocalNav.current
    val task = rememberTask()
    var voice by rememberSaveable { mutableStateOf(startVoice) }
    var name by rememberSaveable { mutableStateOf("") }
    var private by rememberSaveable { mutableStateOf(false) }
    val roles = remember { mutableStateListOf<String>() }
    val people = remember { mutableStateListOf<String>() }
    val categories = store.categories.of(serverId)
    var categoryId by rememberSaveable { mutableStateOf<String?>(null) }
    val category = categories.firstOrNull { it.id == categoryId }
    Screen("Criar canal", store.server(serverId)?.name) {
        Scrolling {
            Segments(listOf(false to "Texto", true to "Voz"), voice) { voice = it }
            OutlinedTextField(
                name, { name = channelName(it) }, Modifier.fillMaxWidth(), label = { Text("Nome do canal") }, singleLine = true, shape = MaterialTheme.shapes.medium,
                leadingIcon = { Icon(if (voice) Icons.AutoMirrored.Rounded.VolumeUp else Icons.Rounded.Tag, null) },
                supportingText = { Text("Letras, números, hífens e sublinhados.") },
            )
            if (categories.isNotEmpty()) Dropdown("Categoria", listOf<Pair<String?, String>>(null to "Sem categoria") + categories.map { it.id to it.name }, category?.id) { categoryId = it }
            if (category?.private == true) Text("Categoria privada: o canal segue o acesso de ${category.name}.", color = MaterialTheme.colorScheme.onSurfaceVariant)
            else AccessFields(serverId, private, { private = it }, roles, people)
            BrandButton(if (private || category?.private == true) "Criar canal privado" else "Criar canal", Modifier.fillMaxWidth(), name.isNotBlank(), task.busy) {
                task {
                    // Numa categoria privada, quem vê é decidido por ela.
                    val own = private && category?.private != true
                    store.api.createChannel(serverId, NewChannel(name.trim(), if (voice) ChannelType.VOICE else ChannelType.TEXT, own, if (own) roles.toList() else emptyList(), if (own) people.toList() else emptyList(), category?.id))
                    store.loadServer(serverId)
                    nav.popBackStack()
                }
            }
        }
    }
}

@Composable
fun AccessFields(serverId: String, private: Boolean, onPrivate: (Boolean) -> Unit, roles: MutableList<String>, people: MutableList<String>, category: Boolean = false) {
    val store = LocalStore.current
    Group("Quem pode ver") {
        Choice(if (category) "Pública" else "Público", if (category) "Todo mundo no servidor vê a categoria e os canais dela." else "Todo mundo no servidor vê e entra.", !private, { Icon(Icons.Rounded.Public, null) }) { onPrivate(false) }
        Choice(if (category) "Privada" else "Privado", if (category) "Só os cargos e as pessoas que você escolher. Os canais dela seguem esse acesso." else "Só os cargos e as pessoas que você escolher.", private, { Icon(Icons.Rounded.Lock, null) }) { onPrivate(true) }
    }
    if (!private) return
    fun toggle(list: MutableList<String>, id: String, on: Boolean) { if (on) list += id else list -= id }
    val all = store.roles[serverId].orEmpty().filter { !it.everyone }.sortedByDescending { it.position }
    Group("Cargos com acesso") {
        if (all.isEmpty()) Item("Este servidor ainda não tem cargos.")
        all.forEach { role -> CheckRow(role.name, role.id in roles, leading = { RoleDot(role) }) { toggle(roles, role.id, it) } }
    }
    Group("Pessoas com acesso", "O dono do servidor sempre tem acesso. Tirar alguém da lista remove o acesso na hora.") {
        store.members[serverId].orEmpty().forEach { member ->
            CheckRow(member.user.name, member.owner || member.user.id in people, !member.owner, { Avatar(member.user, 36.dp) }) { toggle(people, member.user.id, it) }
        }
    }
}

@Composable
fun ChannelSettingsScreen(channelId: String) {
    val store = LocalStore.current
    val nav = LocalNav.current
    val task = rememberTask()
    val channel = store.channel(channelId) ?: return Loading()
    val serverId = channel.serverId ?: return
    var name by rememberSaveable { mutableStateOf(channel.name) }
    var deleting by remember { mutableStateOf(false) }
    val loaded by rememberLoaded(channelId) { store.api.channelAccess(channelId) }
    Screen("Editar canal", channel.name) {
        val access = loaded ?: return@Screen Loading()
        var private by rememberSaveable { mutableStateOf(access.private) }
        val roles = remember { access.roles.toMutableStateList() }
        val people = remember { access.members.toMutableStateList() }
        val next = ChannelAccess(private, if (private) roles.toList() else emptyList(), if (private) people.toList() else emptyList())
        val changed = private != access.private || (private && (roles.toSet() != access.roles.toSet() || people.toSet() != access.members.toSet()))
        Scrolling {
            OutlinedTextField(name, { name = channelName(it) }, Modifier.fillMaxWidth(), label = { Text("Nome do canal") }, singleLine = true, shape = MaterialTheme.shapes.medium)
            AccessFields(serverId, private, { private = it }, roles, people)
            BrandButton("Salvar alterações", Modifier.fillMaxWidth(), name.isNotBlank() && (changed || name.trim() != channel.name), task.busy) {
                task {
                    if (name.trim() != channel.name) store.api.renameChannel(channelId, name.trim())
                    if (changed) store.api.setChannelAccess(channelId, next)
                    store.loadServer(serverId)
                    nav.popBackStack()
                }
            }
            Group { Item("Excluir canal", "O canal some para todo mundo, com todas as mensagens.", Icons.Rounded.Delete, danger = true) { deleting = true } }
        }
    }
    if (deleting) Confirm("Excluir ${channel.name}?", "O canal some para todo mundo, com todas as mensagens. Não dá para desfazer.", "Excluir canal", busy = task.busy, onDismiss = { deleting = false }) {
        task { store.api.deleteChannel(channelId); deleting = false; nav.popBackStack(ServerHome(serverId), false); store.loadServer(serverId) }
    }
}
