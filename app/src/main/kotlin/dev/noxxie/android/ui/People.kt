package dev.noxxie.android.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.rounded.ArrowBack
import androidx.compose.material.icons.automirrored.rounded.Chat
import androidx.compose.material.icons.rounded.*
import androidx.compose.material3.*
import androidx.compose.material3.pulltorefresh.PullToRefreshBox
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import coil3.compose.AsyncImage
import dev.noxxie.android.data.describe
import dev.noxxie.api.*
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.delay

@Composable
fun MessagesScreen() {
    val store = LocalStore.current
    val nav = LocalNav.current
    val refresh = rememberTask()
    var query by rememberSaveable { mutableStateOf("") }
    Scaffold(
        topBar = { TopAppBar({ Text("Mensagens", style = MaterialTheme.typography.headlineSmall) }, actions = { IconButton({ nav.navigate(SearchAll) }) { Icon(Icons.Rounded.Search, "Buscar") } }) },
        floatingActionButton = { FloatingActionButton({ nav.navigate(NewMessageRoute) }) { Icon(Icons.Rounded.Edit, "Nova mensagem") } },
        contentWindowInsets = WindowInsets.statusBars,
    ) { padding ->
        PullToRefreshBox(refresh.busy, { refresh { store.refreshDms() } }, Modifier.padding(padding).fillMaxSize()) {
            val all = store.dms
            val shown = all.orEmpty().filter { it.user.name.matches(query) }
            LazyColumn(Modifier.fillMaxSize(), contentPadding = PaddingValues(bottom = 96.dp)) {
                if (all == null) item { Loading() }
                else if (all.isEmpty()) item { Empty(Icons.AutoMirrored.Rounded.Chat, "Nenhuma conversa ainda", "Converse em particular com as pessoas dos seus servidores.") { Button({ nav.navigate(NewMessageRoute) }) { Text("Nova mensagem") } } }
                else {
                    item { SearchField(query, "Encontrar conversa", Modifier.padding(16.dp, 4.dp, 16.dp, 8.dp)) { query = it } }
                    if (shown.isEmpty()) item { Text("Nenhuma conversa com “$query”.", Modifier.padding(24.dp), MaterialTheme.colorScheme.onSurfaceVariant) }
                }
                items(shown, { it.channel.id }) { dm ->
                    val unread = store.unread[dm.channel.id]?.unread ?: 0
                    val last = dm.lastMessage
                    ListItem(
                        { Text(dm.user.name, style = MaterialTheme.typography.titleMedium, fontWeight = if (unread > 0) FontWeight.Bold else FontWeight.SemiBold, maxLines = 1, overflow = TextOverflow.Ellipsis) },
                        Modifier.clickable { nav.navigate(Chat(dm.channel.id)) },
                        supportingContent = {
                            val text = last?.let { mentionText(it.content, listOf(dm.user) + listOfNotNull(store.me)).ifEmpty { "Anexo" } } ?: "Nenhuma mensagem ainda"
                            Text(if (last != null && last.authorId == store.me?.id) "Você: $text" else text, maxLines = 1, overflow = TextOverflow.Ellipsis, color = if (unread > 0) MaterialTheme.colorScheme.onSurface else MaterialTheme.colorScheme.onSurfaceVariant)
                        },
                        leadingContent = { Avatar(dm.user, 50.dp, presence(dm.user.id)) },
                        trailingContent = { Column(horizontalAlignment = Alignment.End, verticalArrangement = Arrangement.spacedBy(6.dp)) { last?.let { Text(shortDate(it.createdAt), color = if (unread > 0) noxxie.brandText else noxxie.subtle, style = MaterialTheme.typography.labelSmall) }; Badge(unread) } },
                    )
                }
            }
        }
    }
}

/** Pessoas dos servidores em comum, pela busca da API. */
@Composable
private fun PeopleSearch(placeholder: String, emptyText: String, trailing: (@Composable (User) -> Unit)? = null, start: LazyListContent = {}, onPick: (User) -> Unit) {
    val store = LocalStore.current
    var query by rememberSaveable { mutableStateOf("") }
    var found by remember { mutableStateOf<List<User>?>(null) }
    val focus = remember { FocusRequester() }
    LaunchedEffect(Unit) { focus.requestFocus() }
    LaunchedEffect(query) {
        found = null
        if (query.isBlank()) return@LaunchedEffect
        delay(300)
        try { found = store.api.search(query.trim().take(100)).people.filter { it.id != store.me?.id } }
        catch (error: CancellationException) { throw error }
        catch (error: Exception) { found = emptyList(); store.notify(describe(error)) }
    }
    SearchField(query, placeholder, Modifier.padding(16.dp, 8.dp).focusRequester(focus)) { query = it }
    LazyColumn(Modifier.fillMaxSize().imePadding()) {
        val people = found
        when {
            query.isBlank() -> start()
            people == null -> item { Loading() }
            people.isEmpty() -> item { Text(emptyText, Modifier.padding(24.dp), MaterialTheme.colorScheme.onSurfaceVariant) }
            else -> items(people, { it.id }) { user -> Item(user.name, user.pronouns.ifEmpty { null }, leading = { Avatar(user, status = presence(user.id)) }, trailing = trailing?.let { { it(user) } }) { onPick(user) } }
        }
    }
}

private typealias LazyListContent = androidx.compose.foundation.lazy.LazyListScope.() -> Unit

@Composable
fun NewMessageScreen() {
    val store = LocalStore.current
    val nav = LocalNav.current
    val task = rememberTask()
    fun open(user: User) = task { nav.navigate(Chat(store.openDm(user.id))) { popUpTo(Messages) } }
    val friends = store.friends?.friends.orEmpty()
    Screen("Nova mensagem") {
        PeopleSearch("Buscar pelo nome", "Ninguém encontrado nos seus servidores.", start = {
            if (friends.isEmpty()) item { Text("Converse em particular com alguém dos seus servidores.", Modifier.padding(24.dp), MaterialTheme.colorScheme.onSurfaceVariant) }
            else {
                item { Heading("Amigos") }
                items(friends, { it.user.id }) { Item(it.user.name, it.status.label, leading = { Avatar(it.user, status = it.status) }) { open(it.user) } }
            }
        }) { open(it) }
    }
}

@Composable
fun FriendsScreen() {
    val store = LocalStore.current
    val nav = LocalNav.current
    val refresh = rememberTask()
    val task = rememberTask()
    var filter by rememberSaveable { mutableIntStateOf(0) }
    var removing by remember { mutableStateOf<User?>(null) }
    val all = store.friends
    val online = all?.friends.orEmpty().filter { it.status != PresenceStatus.OFFLINE }
    val pending = (all?.incoming?.size ?: 0) + (all?.outgoing?.size ?: 0)
    fun change(block: suspend () -> Unit) = task { block(); store.refreshFriends() }
    Scaffold(
        topBar = { TopAppBar({ Text("Amigos", style = MaterialTheme.typography.headlineSmall) }, actions = { IconButton({ nav.navigate(SearchAll) }) { Icon(Icons.Rounded.Search, "Buscar") } }) },
        floatingActionButton = { ExtendedFloatingActionButton({ Text("Adicionar amigo") }, { Icon(Icons.Rounded.PersonAdd, "Adicionar amigo") }, { nav.navigate(AddFriend) }) },
        contentWindowInsets = WindowInsets.statusBars,
    ) { padding ->
        Column(Modifier.padding(padding)) {
            Row(Modifier.horizontalScroll(rememberScrollState()).padding(horizontal = 16.dp), Arrangement.spacedBy(8.dp)) {
                listOf("Online · ${online.size}", "Todos · ${all?.friends?.size ?: 0}", if (pending > 0) "Pedidos · $pending" else "Pedidos").forEachIndexed { i, label -> FilterChip(filter == i, { filter = i }, { Text(label) }) }
            }
            PullToRefreshBox(refresh.busy, { refresh { store.refreshFriends() } }, Modifier.fillMaxSize()) {
                LazyColumn(Modifier.fillMaxSize(), contentPadding = PaddingValues(top = 8.dp, bottom = 96.dp)) {
                    if (all == null) return@LazyColumn item { Loading() }
                    if (filter == 2) {
                        if (pending == 0) item { Empty(Icons.Rounded.MarkEmailRead, "Nenhum pedido pendente") }
                        if (all.incoming.isNotEmpty()) item { Heading("Recebidos · ${all.incoming.size}") }
                        items(all.incoming, { it.user.id }) { request ->
                            Item(request.user.name, "Quer ser seu amigo", leading = { Avatar(request.user) }, trailing = {
                                Row(horizontalArrangement = Arrangement.spacedBy(4.dp)) {
                                    FilledIconButton({ change { store.api.acceptFriend(request.user.id) } }, colors = IconButtonDefaults.filledIconButtonColors(Brand, OnBrand)) { Icon(Icons.Rounded.Check, "Aceitar pedido de ${request.user.name}") }
                                    FilledTonalIconButton({ change { store.api.removeFriend(request.user.id) } }, colors = IconButtonDefaults.filledTonalIconButtonColors(MaterialTheme.colorScheme.surfaceContainerHighest, MaterialTheme.colorScheme.onSurface)) { Icon(Icons.Rounded.Close, "Recusar pedido de ${request.user.name}") }
                                }
                            }) { nav.navigate(Profile(request.user.id)) }
                        }
                        if (all.outgoing.isNotEmpty()) item { Heading("Enviados · ${all.outgoing.size}") }
                        items(all.outgoing, { it.user.id }) { request ->
                            Item(request.user.name, "Pedido enviado", leading = { Avatar(request.user) }, trailing = { TextButton({ change { store.api.removeFriend(request.user.id) } }) { Text("Cancelar") } }) { nav.navigate(Profile(request.user.id)) }
                        }
                    } else {
                        val shown = (if (filter == 0) online else all.friends).sortedBy { fold(it.user.name) }
                        if (shown.isEmpty()) item { Empty(Icons.Rounded.Group, if (filter == 0) "Nenhum amigo online agora" else "Você ainda não tem amigos por aqui", if (filter == 0) null else "Adicione pessoas dos seus servidores.") }
                        items(shown, { it.user.id }) { friend ->
                            var menu by remember { mutableStateOf(false) }
                            Item(friend.user.name, store.activities[friend.user.id]?.let(::activityText) ?: friend.status.label, leading = { Avatar(friend.user, 48.dp, friend.status) }, maxLines = 1, trailing = {
                                Row {
                                    IconButton({ task { nav.navigate(Chat(store.openDm(friend.user.id))) } }) { Icon(Icons.AutoMirrored.Rounded.Chat, "Mensagem para ${friend.user.name}") }
                                    Box {
                                        IconButton({ menu = true }) { Icon(Icons.Rounded.MoreVert, "Opções de ${friend.user.name}") }
                                        DropdownMenu(menu, { menu = false }) {
                                            store.call.room?.let { room -> DropdownMenuItem({ Text("Chamar para ${room.name}") }, { menu = false; store.call.ring(friend.user.id) }) }
                                            DropdownMenuItem({ Text("Remover amigo", color = MaterialTheme.colorScheme.error) }, { menu = false; removing = friend.user })
                                        }
                                    }
                                }
                            }) { nav.navigate(Profile(friend.user.id)) }
                        }
                    }
                }
            }
        }
    }
    removing?.let { user -> Confirm("Remover ${user.name}?", "Vocês deixam de ser amigos. A conversa continua em Mensagens.", "Remover", onDismiss = { removing = null }) { change { store.api.removeFriend(user.id) }; removing = null } }
}

@Composable
fun AddFriendScreen() {
    val store = LocalStore.current
    val nav = LocalNav.current
    val task = rememberTask()
    Screen("Adicionar amigo") {
        PeopleSearch("Buscar pelo nome", "Ninguém encontrado nos seus servidores.", trailing = { user ->
            val all = store.friends
            val incoming = all?.incoming?.any { it.user.id == user.id } == true
            when {
                all?.friends?.any { it.user.id == user.id } == true -> Tag("Já são amigos")
                all?.outgoing?.any { it.user.id == user.id } == true -> Tag("Pedido enviado", MaterialTheme.colorScheme.surfaceContainerHighest, MaterialTheme.colorScheme.onSurfaceVariant)
                else -> FilledTonalButton({ task { if (incoming) store.api.acceptFriend(user.id) else store.api.addFriend(user.id); store.refreshFriends() } }, enabled = !task.busy) { Text(if (incoming) "Aceitar" else "Adicionar") }
            }
        }, start = { item { Empty(Icons.Rounded.PersonSearch, "Quem você quer adicionar?", "Encontre pessoas dos seus servidores pelo nome e envie um pedido de amizade.") } }) { nav.navigate(Profile(it.id)) }
    }
}

fun bannerColor(name: String) = when (name) {
    "green" -> Color(0xFF2DC56C); "amber" -> Color(0xFFF0B232); "red" -> Color(0xFFD12A37); "graphite" -> Color(0xFF4A4C50); else -> Brand
}

@Composable
fun Banner(user: User, modifier: Modifier = Modifier) {
    val store = LocalStore.current
    Box(modifier.background(bannerColor(user.banner))) { user.bannerGif?.let { AsyncImage(store.api.mediaUrl(it), null, Modifier.fillMaxSize(), contentScale = ContentScale.Crop) } }
}

@Composable
fun RoleDot(role: Role) = Box(Modifier.size(24.dp).padding(5.dp).background(role.color?.let { Color(0xFF000000 or it.toLong()) } ?: noxxie.offline, androidx.compose.foundation.shape.CircleShape))

@Composable
fun ProfileScreen(userId: String, serverId: String?) {
    val store = LocalStore.current
    val nav = LocalNav.current
    val task = rememberTask()
    var version by remember { mutableIntStateOf(0) }
    val profile by rememberLoaded(userId, version) { store.api.profile(userId) }
    var shown by remember { mutableStateOf<UserProfile?>(null) }
    LaunchedEffect(profile) { profile?.let { shown = it } }
    var banning by remember { mutableStateOf(false) }
    var reason by rememberSaveable { mutableStateOf("") }
    val data = shown
    val mine = userId == store.me?.id
    val server = store.server(serverId)
    val member = store.members[serverId]?.firstOrNull { it.user.id == userId }
    Box(Modifier.fillMaxSize()) {
        if (data == null) Loading(Modifier.align(Alignment.Center)) else Column(Modifier.verticalScroll(rememberScrollState()).navigationBarsPadding()) {
            val status = data.status ?: presence(userId)
            Box {
                Banner(data.user, Modifier.fillMaxWidth().height(190.dp))
                Box(Modifier.padding(start = 20.dp, top = 138.dp).background(MaterialTheme.colorScheme.surface, androidx.compose.foundation.shape.CircleShape).padding(5.dp)) { Avatar(data.user, 100.dp, status) }
            }
            Column(Modifier.padding(20.dp, 12.dp, 20.dp, 24.dp), Arrangement.spacedBy(18.dp)) {
                Column {
                    Text(data.user.name, style = MaterialTheme.typography.headlineMedium)
                    Text(listOfNotNull(data.user.pronouns.ifEmpty { null }, status?.label).joinToString(" · "), color = MaterialTheme.colorScheme.onSurfaceVariant)
                }
                if (mine) BrandButton("Editar perfil", Modifier.fillMaxWidth(), icon = Icons.Rounded.Edit) { nav.navigate(EditProfile) }
                else if (!data.user.removed) Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                    BrandButton("Mensagem", Modifier.weight(1f), icon = Icons.AutoMirrored.Rounded.Chat, busy = task.busy) { task { nav.navigate(Chat(store.openDm(userId))) } }
                    fun change(block: suspend () -> Unit) = task { block(); store.refreshFriends(); version++ }
                    val (label, action) = when (data.friendship) {
                        Friendship.NONE -> "Adicionar" to { change { store.api.addFriend(userId) } }
                        Friendship.OUTGOING -> "Cancelar pedido" to { change { store.api.removeFriend(userId) } }
                        Friendship.INCOMING -> "Aceitar pedido" to { change { store.api.acceptFriend(userId) } }
                        Friendship.FRIENDS -> "Amigos" to null
                    }
                    OutlinedButton({ action?.invoke() }, Modifier.heightIn(min = 52.dp), action != null && !task.busy) { if (action == null) Icon(Icons.Rounded.Check, null, Modifier.padding(end = 6.dp).size(18.dp)); Text(label) }
                }
                store.call.room?.let { room -> if (!mine) OutlinedButton({ store.call.ring(userId) }, Modifier.fillMaxWidth().heightIn(min = 52.dp)) { Icon(Icons.Rounded.Call, null, Modifier.size(20.dp)); Spacer(Modifier.width(8.dp)); Text("Chamar para ${room.name}") } }
                store.activities[userId]?.let { activity ->
                    Group("Agora") { Item(activityText(activity), activity.state, when (activity.kind) { "listening" -> Icons.Rounded.MusicNote; "watching", "streaming" -> Icons.Rounded.Tv; else -> Icons.Rounded.SportsEsports }) }
                }
                Group("Sobre mim") { Text(data.user.bio.ifEmpty { "Ainda não escreveu nada por aqui." }, Modifier.padding(16.dp), if (data.user.bio.isEmpty()) MaterialTheme.colorScheme.onSurfaceVariant else MaterialTheme.colorScheme.onSurface) }
                Group("Membro desde") { Text(longDate(data.memberSince), Modifier.padding(16.dp)) }
                if (server != null && member != null) ManageRoles(server, member)
                if (data.mutualServers.isNotEmpty() && !mine) Group("Servidores em comum · ${data.mutualServers.size}") {
                    data.mutualServers.forEach { Item(it.name, it.roles.filter { r -> !r.everyone }.joinToString { r -> r.name }.ifEmpty { null }, leading = { ServerIcon(it.name, it.icon, 40.dp) }) { nav.navigate(ServerHome(it.id)) } }
                }
                if (server != null && member != null && !mine && !member.owner && store.can(server.id, Permission.BAN_MEMBERS)) Group { Item("Banir de ${server.name}", icon = Icons.Rounded.Gavel, danger = true) { banning = true } }
            }
        }
        FilledIconButton({ nav.popBackStack() }, Modifier.statusBarsPadding().padding(8.dp).size(44.dp), colors = IconButtonDefaults.filledIconButtonColors(Color(0x99000000), Color.White)) { Icon(Icons.AutoMirrored.Rounded.ArrowBack, "Voltar") }
    }
    if (banning && server != null && data != null) Confirm("Banir ${data.user.name}", "${data.user.name} sai de ${server.name} na hora e não consegue voltar pelo convite até ser desbanido.", "Banir", busy = task.busy, onDismiss = { banning = false }, extra = {
        OutlinedTextField(reason, { reason = it.take(512) }, label = { Text("Motivo (opcional)") }, shape = MaterialTheme.shapes.medium)
    }) { task { store.api.ban(server.id, userId, reason.trim()); banning = false; nav.popBackStack() } }
}

@Composable
private fun ManageRoles(server: Server, member: ServerMember) {
    val store = LocalStore.current
    val task = rememberTask()
    var editing by remember { mutableStateOf(false) }
    val roles = store.roles[server.id].orEmpty().filter { !it.everyone }.sortedByDescending { it.position }
    val held = roles.filter { it.id in member.roles }
    val manage = store.can(server.id, Permission.MANAGE_ROLES)
    if (held.isEmpty() && !manage) return
    Group("Cargos em ${server.name}") {
        held.forEach { Item(it.name, leading = { RoleDot(it) }) }
        if (manage) Item(if (held.isEmpty()) "Dar um cargo" else "Editar cargos", icon = Icons.Rounded.Edit) { editing = true }
    }
    if (editing) ModalBottomSheet({ editing = false }) {
        Column(Modifier.verticalScroll(rememberScrollState()).padding(bottom = 24.dp)) {
            Text("Cargos de ${member.user.name}", Modifier.padding(16.dp, 0.dp, 16.dp, 8.dp), style = MaterialTheme.typography.titleLarge)
            if (roles.isEmpty()) Text("Este servidor ainda não tem cargos.", Modifier.padding(16.dp))
            roles.forEach { role -> CheckRow(role.name, role.id in member.roles, !task.busy && store.below(server, role), { RoleDot(role) }) { give -> task { store.api.assignRole(server.id, member.user.id, role.id, give); store.loadServer(server.id) } } }
        }
    }
}

@Composable
fun SearchScreen() {
    val store = LocalStore.current
    val nav = LocalNav.current
    var query by rememberSaveable { mutableStateOf("") }
    var results by remember { mutableStateOf<SearchResults?>(null) }
    var busy by remember { mutableStateOf(false) }
    val more = rememberTask()
    val task = rememberTask()
    val focus = remember { FocusRequester() }
    LaunchedEffect(Unit) { if (query.isEmpty()) focus.requestFocus() }
    LaunchedEffect(query) {
        if (query.isBlank()) { results = null; busy = false; return@LaunchedEffect }
        busy = true
        delay(300)
        try { results = store.api.search(query.trim().take(100)) }
        catch (error: CancellationException) { throw error }
        catch (error: Exception) { store.notify(describe(error)) }
        busy = false
    }
    Column(Modifier.fillMaxSize().statusBarsPadding()) {
        Row(Modifier.padding(4.dp, 8.dp, 16.dp, 8.dp), verticalAlignment = Alignment.CenterVertically) {
            IconButton({ nav.popBackStack() }) { Icon(Icons.AutoMirrored.Rounded.ArrowBack, "Voltar") }
            SearchField(query, "Pessoas, canais e mensagens", Modifier.focusRequester(focus)) { query = it }
        }
        if (busy) LinearProgressIndicator(Modifier.fillMaxWidth())
        LazyColumn(Modifier.fillMaxSize().imePadding(), contentPadding = WindowInsets.navigationBars.asPaddingValues()) {
            val found = results ?: return@LazyColumn item { if (!busy) Empty(Icons.Rounded.Search, "Busque em tudo", "Pessoas, servidores, canais e mensagens.") }
            val servers = store.servers.orEmpty().filter { it.name.matches(query) }
            if (!busy && servers.isEmpty() && found.people.isEmpty() && found.channels.isEmpty() && found.messages.isEmpty()) item { Empty(Icons.Rounded.SearchOff, "Nada encontrado para “$query”") }
            if (servers.isNotEmpty()) item { Heading("Servidores") }
            items(servers, { "s" + it.id }) { Item(it.name, leading = { ServerIcon(it, 40.dp) }) { nav.navigate(ServerHome(it.id)) } }
            if (found.channels.isNotEmpty()) item { Heading("Canais") }
            items(found.channels, { "c" + it.id }) { hit ->
                // O canal pode ser de um servidor ainda não aberto: carrega antes de entrar.
                Item(hit.name, hit.serverName, if (hit.type == ChannelType.VOICE) Icons.Rounded.VolumeUp else Icons.Rounded.Tag) { task { store.loadServer(hit.serverId); nav.navigate(Chat(hit.id)) } }
            }
            if (found.people.isNotEmpty()) item { Heading("Pessoas") }
            items(found.people, { "p" + it.id }) { Item(it.name, leading = { Avatar(it, 40.dp, presence(it.id)) }) { nav.navigate(Profile(it.id)) } }
            if (found.messages.isNotEmpty()) item { Heading("Mensagens") }
            items(found.messages, { "m" + it.id }) { hit ->
                Item(hit.author.name, mentionText(hit.content, hit.mentions) + "\n${hit.channelName} · ${hit.serverName} · ${shortDate(hit.createdAt)}", leading = { Avatar(hit.author, 40.dp) }, maxLines = 4) { task { store.loadServer(hit.serverId); nav.navigate(Chat(hit.channelId, hit.id)) } }
            }
            found.nextCursor?.let { cursor -> item { TextButton({ more { val next = store.api.search(query.trim(), cursor); results = found.copy(messages = found.messages + next.messages, nextCursor = next.nextCursor) } }, Modifier.fillMaxWidth(), !more.busy) { Text("Carregar mais") } } }
        }
    }
}
