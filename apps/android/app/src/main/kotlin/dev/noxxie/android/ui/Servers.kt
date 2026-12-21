package dev.noxxie.android.ui

import androidx.compose.foundation.clickable
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.rounded.ArrowBack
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
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import dev.noxxie.android.data.describe
import dev.noxxie.api.*
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.delay

@Composable
fun ServersScreen() {
    val store = LocalStore.current
    val nav = LocalNav.current
    val refresh = rememberTask()
    var adding by remember { mutableStateOf(false) }
    Scaffold(
        topBar = {
            TopAppBar({ Text("Servidores", style = MaterialTheme.typography.headlineSmall) }, actions = {
                IconButton({ nav.navigate(SearchAll) }) { Icon(Icons.Rounded.Search, "Buscar") }
                IconButton({ nav.navigate(ManageServers) }) { Icon(Icons.Rounded.Tune, "Gerenciar servidores") }
            })
        },
        floatingActionButton = { ExtendedFloatingActionButton({ Text("Adicionar") }, { Icon(Icons.Rounded.Add, "Adicionar") }, { adding = true }) },
        contentWindowInsets = WindowInsets.statusBars,
    ) { padding ->
        PullToRefreshBox(refresh.busy, { refresh { store.refreshServers() } }, Modifier.padding(padding).fillMaxSize()) {
            val servers = store.servers
            LazyColumn(Modifier.fillMaxSize(), contentPadding = PaddingValues(8.dp, 8.dp, 8.dp, 96.dp)) {
                when {
                    servers == null -> item { Loading() }
                    servers.isEmpty() -> item {
                        Empty(Icons.Rounded.Dns, "Nenhum servidor ainda", "Crie o seu ou entre com um convite.") { Button({ adding = true }) { Text("Criar ou entrar") } }
                    }
                    else -> items(servers, { it.id }) { server ->
                        val unread = store.unreadIn(server.id)
                        ListItem(
                            { Text(server.name, fontWeight = if (unread > 0) FontWeight.Bold else FontWeight.SemiBold, style = MaterialTheme.typography.titleMedium, maxLines = 1, overflow = TextOverflow.Ellipsis) },
                            Modifier.clickable { nav.navigate(ServerHome(server.id)) },
                            supportingContent = {
                                Text(listOfNotNull(server.memberCount?.let { count(it, "membro", "membros") }, server.onlineCount?.let { "$it online" }).joinToString(" · ").ifEmpty { server.description }, maxLines = 1, overflow = TextOverflow.Ellipsis)
                            },
                            leadingContent = { ServerIcon(server, 52.dp) },
                            trailingContent = { if (store.call.room?.serverId == server.id) Tag("Em chamada", noxxie.successSoft, noxxie.successText) else Badge(unread) },
                        )
                    }
                }
            }
        }
    }
    if (adding) ModalBottomSheet({ adding = false }) {
        Column(Modifier.padding(bottom = 24.dp)) {
            Item("Entrar com convite", "Cole o link que você recebeu.", Icons.AutoMirrored.Rounded.Login) { adding = false; nav.navigate(AddServer()) }
            Item("Criar servidor", "Você só precisa de um nome.", Icons.Rounded.AddCircle) { adding = false; nav.navigate(AddServer(create = true)) }
            Item("Importar do Discord", "Nome, ícone e canais de um servidor que você gerencia.", Icons.Rounded.CloudDownload) { adding = false; nav.navigate(ImportDiscord) }
        }
    }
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
    val manage = store.can(id, Permission.MANAGE_CHANNELS)

    Scaffold(
        topBar = {
            TopAppBar(
                {
                    Row(Modifier.clickable { nav.navigate(Members(id)) }, Arrangement.spacedBy(12.dp), Alignment.CenterVertically) {
                        ServerIcon(server, 40.dp)
                        Column {
                            Text(server.name, maxLines = 1, overflow = TextOverflow.Ellipsis)
                            store.members[id]?.let { all -> Text("${count(all.size, "pessoa", "pessoas")} · ${all.count { it.status != PresenceStatus.OFFLINE }} online", style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant) }
                        }
                    }
                },
                navigationIcon = { IconButton({ nav.popBackStack() }) { Icon(Icons.AutoMirrored.Rounded.ArrowBack, "Voltar") } },
                actions = {
                    IconButton({ nav.navigate(InvitePeople(id)) }) { Icon(Icons.Rounded.PersonAdd, "Convidar pessoas") }
                    Box {
                        IconButton({ menu = true }) { Icon(Icons.Rounded.MoreVert, "Opções do servidor") }
                        DropdownMenu(menu, { menu = false }) {
                            @Composable fun option(text: String, icon: androidx.compose.ui.graphics.vector.ImageVector, route: Any) =
                                DropdownMenuItem({ Text(text) }, { menu = false; nav.navigate(route) }, leadingIcon = { Icon(icon, null) })
                            option("Pessoas", Icons.Rounded.Group, Members(id))
                            if (manage) option("Criar canal", Icons.Rounded.Add, NewChannelRoute(id))
                            if (Permission.entries.any { it in SETTINGS_PERMISSIONS && store.can(id, it) }) option("Configurações", Icons.Rounded.Settings, ServerSettings(id))
                            option("Sair do servidor", Icons.AutoMirrored.Rounded.Logout, LeaveServer(id))
                        }
                    }
                },
            )
        },
    ) { padding ->
        LazyColumn(Modifier.fillMaxSize(), contentPadding = PaddingValues(8.dp, padding.calculateTopPadding(), 8.dp, padding.calculateBottomPadding() + 16.dp)) {
            if (channels == null) item { Loading() }
            val text = channels.orEmpty().filter { it.type == ChannelType.TEXT }
            val rooms = channels.orEmpty().filter { it.type == ChannelType.VOICE }
            if (channels != null && channels.isEmpty()) item { Empty(Icons.Rounded.Tag, "Nenhum canal por aqui ainda") }
            if (text.isNotEmpty() || manage) item { Heading("Canais de texto") { if (manage) IconButton({ nav.navigate(NewChannelRoute(id)) }) { Icon(Icons.Rounded.Add, "Criar canal de texto") } } }
            items(text, { it.id }) { channel ->
                val unread = if (channel.mute == null) store.unread[channel.id]?.unread ?: 0 else 0
                val color = if (unread > 0) MaterialTheme.colorScheme.onSurface else MaterialTheme.colorScheme.onSurfaceVariant
                Row(
                    Modifier.fillMaxWidth().clipRow().combinedClickable(
                        onLongClickLabel = "Opções do canal", onLongClick = { haptics.performHapticFeedback(HapticFeedbackType.LongPress); muting = channel },
                    ) { nav.navigate(Chat(channel.id)) }.heightIn(min = 52.dp).padding(horizontal = 16.dp),
                    Arrangement.spacedBy(14.dp), Alignment.CenterVertically,
                ) {
                    Icon(if (channel.private) Icons.Rounded.Lock else Icons.Rounded.Tag, if (channel.private) "Canal privado" else null, Modifier.size(22.dp), color)
                    Text(channel.name, Modifier.weight(1f), color, fontWeight = if (unread > 0) FontWeight.Bold else FontWeight.Medium, style = MaterialTheme.typography.bodyLarge, maxLines = 1, overflow = TextOverflow.Ellipsis)
                    if (channel.mute != null) Icon(Icons.Rounded.NotificationsOff, "Silenciado", Modifier.size(18.dp), noxxie.subtle)
                    Badge(unread)
                }
            }
            if (rooms.isNotEmpty() || manage) item { Heading("Salas de voz") { if (manage) IconButton({ nav.navigate(NewChannelRoute(id, true)) }) { Icon(Icons.Rounded.Add, "Criar canal de voz") } } }
            items(rooms, { it.id }) { room ->
                val here = store.call.room?.id == room.id
                val people = if (here) store.call.participants else store.voice[room.id].orEmpty()
                Surface(
                    Modifier.fillMaxWidth().padding(8.dp, 4.dp), MaterialTheme.shapes.large, if (here) noxxie.successSoft else MaterialTheme.colorScheme.surfaceContainer,
                ) {
                    Column(Modifier.combinedClickable(onLongClickLabel = "Opções da sala", onLongClick = { haptics.performHapticFeedback(HapticFeedbackType.LongPress); muting = room }) { nav.navigate(Chat(room.id)) }.padding(16.dp, 10.dp, 8.dp, 10.dp)) {
                        Row(verticalAlignment = Alignment.CenterVertically) {
                            Icon(if (room.private) Icons.Rounded.Lock else Icons.AutoMirrored.Rounded.VolumeUp, null, Modifier.size(22.dp), if (people.isEmpty()) noxxie.subtle else noxxie.successText)
                            Column(Modifier.weight(1f).padding(horizontal = 14.dp)) {
                                Text(room.name, style = MaterialTheme.typography.titleMedium, maxLines = 1, overflow = TextOverflow.Ellipsis)
                                if (people.isEmpty()) Text("Ninguém por aqui", style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
                            }
                            FilledTonalButton({ if (here) nav.navigate(CallRoute) else join(room) }) { Text(if (here) "Voltar" else "Entrar") }
                        }
                        people.forEach { person ->
                            Row(Modifier.padding(start = 36.dp, top = 8.dp, end = 8.dp), Arrangement.spacedBy(10.dp), Alignment.CenterVertically) {
                                Avatar(person.user, 28.dp, ring = here && person.peerId in store.call.speaking)
                                Text(person.user.name, Modifier.weight(1f), style = MaterialTheme.typography.bodyMedium, maxLines = 1, overflow = TextOverflow.Ellipsis)
                                VoiceFlags(person)
                            }
                        }
                    }
                }
            }
        }
    }
    muting?.let { ChannelSheet(it, manage) { muting = null } }
}

private val SETTINGS_PERMISSIONS = setOf(Permission.MANAGE_SERVER, Permission.MANAGE_ROLES, Permission.CREATE_INVITE, Permission.BAN_MEMBERS)

@Composable
fun VoiceFlags(person: VoiceParticipant) {
    if (person.screen) Tag("AO VIVO", MaterialTheme.colorScheme.errorContainer, MaterialTheme.colorScheme.onErrorContainer)
    if (person.camera) Icon(Icons.Rounded.Videocam, "Câmera ligada", Modifier.size(18.dp), noxxie.subtle)
    if (person.deafened) Icon(Icons.Rounded.HeadsetOff, "Áudio desativado", Modifier.size(18.dp), noxxie.subtle)
    else if (person.muted || person.serverMuted) Icon(Icons.Rounded.MicOff, if (person.serverMuted) "Silenciado pela moderação" else "Microfone desligado", Modifier.size(18.dp), if (person.serverMuted) MaterialTheme.colorScheme.error else noxxie.subtle)
}

/** Entrar com convite ou criar do zero. */
@Composable
fun AddServerScreen(invite: String, create: Boolean) {
    val store = LocalStore.current
    val nav = LocalNav.current
    val task = rememberTask()
    var creating by rememberSaveable { mutableStateOf(create) }
    var link by rememberSaveable { mutableStateOf(invite) }
    var name by rememberSaveable { mutableStateOf("") }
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
    fun open(server: Server) { nav.navigate(ServerHome(server.id)) { popUpTo(Servers) } }

    Screen("Adicionar servidor") {
        Scrolling {
            Segments(listOf(false to "Entrar com convite", true to "Criar servidor"), creating) { creating = it }
            if (creating) {
                Column(Modifier.fillMaxWidth().padding(vertical = 12.dp), horizontalAlignment = Alignment.CenterHorizontally) { ServerIcon(name.ifBlank { "?" }, null, 88.dp) }
                OutlinedTextField(name, { name = it.take(100) }, Modifier.fillMaxWidth(), label = { Text("Nome do servidor") }, placeholder = { Text("Meu servidor") }, singleLine = true, shape = MaterialTheme.shapes.medium)
                BrandButton("Criar servidor", Modifier.fillMaxWidth(), name.isNotBlank(), task.busy) {
                    task { val made = store.api.createServer(name.trim()); store.refreshServers(); open(made.server) }
                }
                OutlinedButton({ nav.navigate(ImportDiscord) }, Modifier.fillMaxWidth().heightIn(min = 52.dp)) { Text("Importar do Discord") }
            } else {
                OutlinedTextField(
                    link, { link = it }, Modifier.fillMaxWidth(), label = { Text("Link ou código do convite") }, singleLine = true, isError = problem != null, shape = MaterialTheme.shapes.medium,
                    supportingText = { Text(problem ?: if (link.isNotBlank() && code == null) "Cole o link inteiro do convite." else "Cole o link que você recebeu de um amigo.") },
                    trailingIcon = { if (link.isNotEmpty()) IconButton({ link = "" }) { Icon(Icons.Rounded.Close, "Limpar") } },
                )
                found?.let { invite ->
                    Surface(Modifier.fillMaxWidth(), MaterialTheme.shapes.large, MaterialTheme.colorScheme.surfaceContainer) {
                        Column(Modifier.padding(24.dp), Arrangement.spacedBy(8.dp), Alignment.CenterHorizontally) {
                            Text("Você foi convidado para", color = MaterialTheme.colorScheme.onSurfaceVariant)
                            ServerIcon(invite.server, 80.dp)
                            Text(invite.server.name, style = MaterialTheme.typography.headlineSmall, textAlign = TextAlign.Center)
                            invite.server.memberCount?.let { Text(count(it, "membro", "membros"), color = MaterialTheme.colorScheme.onSurfaceVariant) }
                            if (invite.server.description.isNotEmpty()) Text(invite.server.description, textAlign = TextAlign.Center)
                        }
                    }
                    val already = store.server(invite.server.id) != null
                    BrandButton(if (already) "Abrir servidor" else "Aceitar convite", Modifier.fillMaxWidth(), busy = task.busy) {
                        task { if (already) open(invite.server) else { val joined = store.api.joinInvite(invite.code); store.refreshServers(); open(joined) } }
                    }
                }
                if (code != null && found == null && problem == null) Loading()
            }
        }
    }
}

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

@Composable
fun InvitePeopleScreen(serverId: String) {
    val store = LocalStore.current
    val context = LocalContext.current
    val task = rememberTask()
    val server = store.server(serverId) ?: return Loading()
    val allowed = store.can(serverId, Permission.CREATE_INVITE)
    var query by rememberSaveable { mutableStateOf("") }
    var lifetime by rememberSaveable { mutableStateOf(InviteLifetime.WEEK) }
    var uses by rememberSaveable { mutableIntStateOf(0) }
    var link by rememberSaveable { mutableStateOf<String?>(null) }
    val sent = remember { mutableStateListOf<String>() }
    LaunchedEffect(serverId, store.attempt) { if (store.members[serverId] == null) store.act { store.loadServer(serverId) } }
    val inside = store.members[serverId].orEmpty().map { it.user.id }.toSet()
    val friends = store.friends?.friends.orEmpty().filter { it.user.id !in inside && it.user.name.matches(query) }

    Screen("Convidar pessoas", server.name) {
        if (!allowed) return@Screen Empty(Icons.Rounded.Lock, "Sem permissão", "Seu cargo não permite criar convites neste servidor.")
        LazyColumn(Modifier.imePadding(), contentPadding = PaddingValues(16.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
            item {
                Surface(shape = MaterialTheme.shapes.large, color = MaterialTheme.colorScheme.surfaceContainer) {
                    Column(Modifier.padding(16.dp), Arrangement.spacedBy(12.dp)) {
                        Text("Link de convite", style = MaterialTheme.typography.titleMedium)
                        val ready = link
                        if (ready == null) {
                            Dropdown("Expira em", LIFETIMES, lifetime) { lifetime = it }
                            Dropdown("Limite de usos", MAX_USES, uses) { uses = it }
                            BrandButton("Criar link de convite", Modifier.fillMaxWidth(), busy = task.busy) { task { link = store.api.createInvite(serverId, InviteOptions(lifetime, uses.takeIf { it > 0 })).url } }
                        } else {
                            Text(ready, color = MaterialTheme.colorScheme.primary)
                            Text("O link ${if (lifetime == InviteLifetime.NEVER) "nunca expira" else "expira em " + LIFETIMES.first { it.first == lifetime }.second} e ${if (uses == 0) "não tem limite de usos" else "vale para " + count(uses, "pessoa", "pessoas")}.", style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
                            Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                                BrandButton("Compartilhar", Modifier.weight(1f), icon = Icons.Rounded.Share) { share(context, ready) }
                                OutlinedButton({ copy(context, ready); store.notify("Link copiado!") }, Modifier.heightIn(min = 52.dp)) { Text("Copiar") }
                            }
                            TextButton({ link = null }) { Text("Configurar outro link") }
                        }
                    }
                }
            }
            item { Text("Amigos para convidar", Modifier.padding(top = 8.dp), style = MaterialTheme.typography.titleMedium) }
            item { SearchField(query, "Buscar amigos") { query = it } }
            if (friends.isEmpty()) item { Text("Nenhum amigo disponível para convidar.", Modifier.padding(8.dp), color = MaterialTheme.colorScheme.onSurfaceVariant) }
            items(friends, { it.user.id }) { friend ->
                val done = friend.user.id in sent
                Item(friend.user.name, friend.status.label, leading = { Avatar(friend.user, status = friend.status) }, trailing = {
                    FilledTonalButton({
                        sent += friend.user.id
                        store.act {
                            try { store.send(store.openDm(friend.user.id), store.api.shareInvite(serverId).url) }
                            catch (error: Exception) { sent -= friend.user.id; throw error }
                        }
                    }, enabled = !done) { Text(if (done) "Enviado" else "Convidar") }
                })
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
    Screen("Criar canal", store.server(serverId)?.name) {
        Scrolling {
            Segments(listOf(false to "Texto", true to "Voz"), voice) { voice = it }
            OutlinedTextField(
                name, { name = channelName(it) }, Modifier.fillMaxWidth(), label = { Text("Nome do canal") }, singleLine = true, shape = MaterialTheme.shapes.medium,
                leadingIcon = { Icon(if (voice) Icons.AutoMirrored.Rounded.VolumeUp else Icons.Rounded.Tag, null) },
                supportingText = { Text("Letras, números, hífens e sublinhados.") },
            )
            AccessFields(serverId, private, { private = it }, roles, people)
            BrandButton(if (private) "Criar canal privado" else "Criar canal", Modifier.fillMaxWidth(), name.isNotBlank(), task.busy) {
                task {
                    store.api.createChannel(serverId, NewChannel(name.trim(), if (voice) ChannelType.VOICE else ChannelType.TEXT, private, if (private) roles.toList() else emptyList(), if (private) people.toList() else emptyList()))
                    store.loadServer(serverId)
                    nav.popBackStack()
                }
            }
        }
    }
}

@Composable
private fun AccessFields(serverId: String, private: Boolean, onPrivate: (Boolean) -> Unit, roles: MutableList<String>, people: MutableList<String>) {
    val store = LocalStore.current
    Group("Quem pode ver") {
        Choice("Público", "Todo mundo no servidor vê e entra.", !private, { Icon(Icons.Rounded.Public, null) }) { onPrivate(false) }
        Choice("Privado", "Só os cargos e as pessoas que você escolher.", private, { Icon(Icons.Rounded.Lock, null) }) { onPrivate(true) }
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
