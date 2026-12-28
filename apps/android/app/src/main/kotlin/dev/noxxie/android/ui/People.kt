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
import androidx.compose.material.icons.outlined.ChatBubbleOutline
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
import androidx.compose.ui.unit.sp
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
        topBar = { TopBar() },
        floatingActionButton = { BrandFab(Icons.Rounded.Edit, "Nova mensagem") { nav.navigate(NewMessageRoute) } },
        contentWindowInsets = WindowInsets.statusBars,
    ) { padding ->
        PullToRefreshBox(refresh.busy, { refresh { store.refreshDms() } }, Modifier.padding(padding).fillMaxSize()) {
            val all = store.dms
            val shown = all.orEmpty().filter { it.user.name.matches(query) }
            LazyColumn(Modifier.fillMaxSize(), contentPadding = PaddingValues(bottom = 96.dp)) {
                item { LargeTitle("Mensagens") }
                item { PillSearch(query, "Encontrar conversa", Modifier.padding(bottom = 16.dp)) { query = it } }
                when {
                    all == null -> item { Loading() }
                    all.isEmpty() -> item { EmptyNote("Abra uma conversa pela aba Amigos.") }
                    shown.isEmpty() -> item { EmptyNote("Nenhuma conversa com esse nome.") }
                }
                items(shown, { it.channel.id }) { dm ->
                    val unread = store.unread[dm.channel.id]?.unread ?: 0
                    val last = dm.lastMessage
                    ListRow(minHeight = 72.dp, vertical = 10.dp, onClick = { nav.navigate(Chat(dm.channel.id)) }) {
                        Avatar(dm.user, 40.dp, presence(dm.user.id))
                        Column(Modifier.weight(1f)) {
                            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                                Text(dm.user.name, Modifier.weight(1f), fontSize = 17.sp, lineHeight = 22.sp, fontWeight = if (unread > 0) FontWeight.Bold else FontWeight.SemiBold, maxLines = 1, overflow = TextOverflow.Ellipsis)
                                last?.let { Text(shortDate(it.createdAt), color = if (unread > 0) noxxie.brandText else noxxie.subtle, fontSize = 13.sp, lineHeight = 18.sp) }
                            }
                            Row(Modifier.padding(top = 2.dp), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                                val text = last?.let { mentionText(it.content, listOf(dm.user) + listOfNotNull(store.me)).ifEmpty { "Anexo" } } ?: "Diga oi!"
                                Text(if (last != null && last.authorId == store.me?.id) "Você: $text" else text, Modifier.weight(1f), if (unread > 0) MaterialTheme.colorScheme.onSurface else noxxie.subtle, fontSize = 15.sp, lineHeight = 20.sp, maxLines = 1, overflow = TextOverflow.Ellipsis)
                                Badge(unread)
                            }
                        }
                    }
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
    val joinRoom = rememberJoinCall()
    var filter by rememberSaveable { mutableIntStateOf(0) }
    var removing by remember { mutableStateOf<User?>(null) }
    val all = store.friends
    val sorted = all?.friends.orEmpty().sortedWith(compareBy({ it.status == PresenceStatus.OFFLINE }, { fold(it.user.name) }))
    val online = sorted.filter { it.status != PresenceStatus.OFFLINE }
    val pending = (all?.incoming?.size ?: 0) + (all?.outgoing?.size ?: 0)
    fun change(block: suspend () -> Unit) = task { block(); store.refreshFriends() }
    Scaffold(
        topBar = { TopBar() },
        floatingActionButton = { BrandFab(Icons.Rounded.PersonAddAlt, "Adicionar amigo") { nav.navigate(AddFriend) } },
        contentWindowInsets = WindowInsets.statusBars,
    ) { padding ->
        PullToRefreshBox(refresh.busy, { refresh { store.refreshFriends() } }, Modifier.padding(padding).fillMaxSize()) {
            LazyColumn(Modifier.fillMaxSize(), contentPadding = PaddingValues(bottom = 96.dp)) {
                item { LargeTitle("Amigos") }
                item {
                    Segments(listOf(0 to "Online · ${online.size}", 1 to "Todos · ${sorted.size}", 2 to (if (pending > 0) "Pedidos · $pending" else "Pedidos")), filter, Modifier.padding(horizontal = 16.dp)) { filter = it }
                }
                if (all == null) return@LazyColumn item { Loading() }
                if (filter == 2) {
                    if (all.incoming.isNotEmpty()) item { GroupHeader("Recebidos") }
                    items(all.incoming, { it.user.id }) { request ->
                        ListRow(minHeight = 72.dp, onClick = { nav.navigate(Profile(request.user.id)) }) {
                            Avatar(request.user, 40.dp)
                            RowText(request.user.name, "Quer ser seu amigo", weight = FontWeight.SemiBold)
                            BrandIconButton(Icons.Rounded.Check, "Aceitar pedido de ${request.user.name}", enabled = !task.busy) { change { store.api.acceptFriend(request.user.id) } }
                            BarButton(Icons.Rounded.Close, "Recusar pedido de ${request.user.name}") { change { store.api.removeFriend(request.user.id) } }
                        }
                    }
                    if (all.outgoing.isNotEmpty()) item { GroupHeader("Enviados") }
                    items(all.outgoing, { it.user.id }) { request ->
                        ListRow(minHeight = 72.dp, onClick = { nav.navigate(Profile(request.user.id)) }) {
                            Avatar(request.user, 40.dp)
                            RowText(request.user.name, "Pedido enviado", weight = FontWeight.SemiBold)
                            CapsuleButton("Cancelar", enabled = !task.busy) { change { store.api.removeFriend(request.user.id) } }
                        }
                    }
                    if (pending == 0) item { EmptyNote("Nenhum pedido de amizade por enquanto.") }
                } else {
                    val shown = if (filter == 0) online else sorted
                    if (shown.isEmpty()) item { EmptyNote(if (filter == 0) "Ninguém online agora." else "Você ainda não tem amigos por aqui.") }
                    else item { GroupHeader(if (filter == 0) "Online agora" else "Todos os amigos") }
                    items(shown, { it.user.id }) { friend ->
                        var menu by remember { mutableStateOf(false) }
                        val roomId = store.voice.entries.firstOrNull { (_, people) -> people.any { it.user.id == friend.user.id } }?.key
                        val room = roomId?.let(store::channel)
                        ListRow(minHeight = 68.dp, onClick = { nav.navigate(Profile(friend.user.id)) }) {
                            Avatar(friend.user, 40.dp, friend.status)
                            if (room != null) RowText(friend.user.name, "Na ${room.name}", weight = FontWeight.SemiBold, subtitleColor = noxxie.successText)
                            else RowText(friend.user.name, store.activities[friend.user.id]?.let(::activityText) ?: friend.status.label, weight = FontWeight.SemiBold)
                            BarButton(Icons.Outlined.ChatBubbleOutline, "Mensagem para ${friend.user.name}") { task { nav.navigate(Chat(store.openDm(friend.user.id))) } }
                            if (room != null && store.call.room?.id != room.id) BarButton(Icons.Rounded.Headphones, "Entrar na sala de ${friend.user.name}") { joinRoom(room) }
                            Box {
                                BarButton(Icons.Rounded.MoreVert, "Opções de ${friend.user.name}") { menu = true }
                                DropdownMenu(menu, { menu = false }) {
                                    store.call.room?.let { room -> DropdownMenuItem({ Text("Chamar para ${room.name}") }, { menu = false; store.call.ring(friend.user.id) }) }
                                    DropdownMenuItem({ Text("Remover amigo", color = MaterialTheme.colorScheme.error) }, { menu = false; removing = friend.user })
                                }
                            }
                        }
                    }
                }
            }
        }
    }
    removing?.let { user -> Confirm("Remover ${user.name}?", "Vocês deixam de ser amigos. A conversa continua em Mensagens.", "Remover", onDismiss = { removing = null }) { change { store.api.removeFriend(user.id) }; removing = null } }
}

/** Adicionar amigo (`AndroidAddFriend` do protótipo). Sem nomes de usuário na API, a busca é pelo nome. */
@Composable
fun AddFriendScreen() {
    val store = LocalStore.current
    val nav = LocalNav.current
    val task = rememberTask()
    var query by rememberSaveable { mutableStateOf("") }
    var found by remember { mutableStateOf<List<User>?>(null) }
    LaunchedEffect(query) {
        found = null
        if (query.isBlank()) return@LaunchedEffect
        delay(300)
        try { found = store.api.search(query.trim().take(100)).people.filter { it.id != store.me?.id } }
        catch (error: CancellationException) { throw error }
        catch (error: Exception) { found = emptyList(); store.notify(describe(error)) }
    }
    val all = store.friends
    val known = all?.friends.orEmpty().map { it.user.id }.toSet() + all?.outgoing.orEmpty().map { it.user.id } + all?.incoming.orEmpty().map { it.user.id }
    // Gente dos servidores já abertos que ainda não é amiga, com os servidores em comum.
    val suggestions = store.members.flatMap { (serverId, members) -> members.orEmpty().map { it to serverId } }
        .filter { (member, _) -> member.user.id != store.me?.id && member.user.id !in known }
        .groupBy { it.first.user.id }.values.map { pairs -> pairs.first().first to pairs.map { it.second }.distinct() }
        .sortedByDescending { it.second.size }.take(5)

    @Composable
    fun Action(user: User) {
        val incoming = all?.incoming?.any { it.user.id == user.id } == true
        when {
            all?.friends?.any { it.user.id == user.id } == true -> CapsuleButton("Amigos", enabled = false) {}
            all?.outgoing?.any { it.user.id == user.id } == true -> CapsuleButton("Enviado", enabled = false) {}
            else -> CapsuleButton(if (incoming) "Aceitar" else "Adicionar", filled = true, enabled = !task.busy) {
                task { if (incoming) store.api.acceptFriend(user.id) else store.api.addFriend(user.id); store.refreshFriends() }
            }
        }
    }

    Screen("Adicionar amigo", close = true) {
        Scrolling(spacing = 8.dp) {
            Text("Digite o nome de quem você quer adicionar. A pessoa recebe o pedido e escolhe se aceita.", color = MaterialTheme.colorScheme.onSurfaceVariant, style = MaterialTheme.typography.bodyLarge)
            Spacer(Modifier.height(4.dp))
            SearchField(query, "Nome da pessoa") { query = it }
            if (query.isNotBlank()) {
                val people = found
                when {
                    people == null -> Loading()
                    people.isEmpty() -> GroupFooter("Ninguém com esse nome nos seus servidores.")
                    else -> Group("Resultados") {
                        people.forEach { user ->
                            ListRow(minHeight = 68.dp, onClick = { nav.navigate(Profile(user.id)) }) {
                                Avatar(user, 40.dp, presence(user.id))
                                RowText(user.name, user.pronouns.ifEmpty { null })
                                Action(user)
                            }
                        }
                    }
                }
            } else if (suggestions.isNotEmpty()) {
                Group("Talvez você conheça", "Pessoas dos seus servidores que ainda não são suas amigas.") {
                    suggestions.forEach { (member, servers) ->
                        ListRow(minHeight = 68.dp, onClick = { nav.navigate(Profile(member.user.id)) }) {
                            Avatar(member.user, 40.dp, member.status)
                            RowText(member.user.name, if (servers.size == 1) "${store.server(servers.first())?.name ?: "Um servidor"} em comum" else count(servers.size, "servidor em comum", "servidores em comum"))
                            Action(member.user)
                        }
                    }
                }
            }
        }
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
    var reporting by remember { mutableStateOf(false) }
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
                else if (!data.user.removed && !store.isBlocked(userId)) Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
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
                store.call.room?.let { room -> if (!mine && !store.isBlocked(userId)) OutlinedButton({ store.call.ring(userId) }, Modifier.fillMaxWidth().heightIn(min = 52.dp)) { Icon(Icons.Rounded.Call, null, Modifier.size(20.dp)); Spacer(Modifier.width(8.dp)); Text("Chamar para ${room.name}") } }
                store.activities[userId]?.let { activity ->
                    Group("Agora") { Item(activityText(activity), activity.state, when (activity.kind) { "listening" -> Icons.Rounded.MusicNote; "watching", "streaming" -> Icons.Rounded.Tv; else -> Icons.Rounded.SportsEsports }) }
                }
                Group("Sobre mim") { Text(data.user.bio.ifEmpty { "Ainda não escreveu nada por aqui." }, Modifier.padding(16.dp), if (data.user.bio.isEmpty()) MaterialTheme.colorScheme.onSurfaceVariant else MaterialTheme.colorScheme.onSurface) }
                Group("Membro desde") { Text(longDate(data.memberSince), Modifier.padding(16.dp)) }
                if (server != null && member != null) { TimeoutProfile(server, member); ManageRoles(server, member) }
                if (data.mutualServers.isNotEmpty() && !mine) Group("Servidores em comum · ${data.mutualServers.size}") {
                    data.mutualServers.forEach { Item(it.name, it.roles.filter { r -> !r.everyone }.joinToString { r -> r.name }.ifEmpty { null }, leading = { ServerIcon(it.name, it.icon, 40.dp) }) { nav.navigate(ServerHome(it.id)) } }
                }
                if (server != null && member != null && !mine && !member.owner && store.can(server.id, Permission.BAN_MEMBERS)) Group { Item("Banir de ${server.name}", icon = Icons.Rounded.Gavel, danger = true) { banning = true } }
                if (data.user.reportable(store.me)) Group {
                    BlockItem(data.user) { version++ }
                    Item("Denunciar pessoa", icon = Icons.Rounded.Flag, danger = true) { reporting = true }
                }
            }
        }
        FilledIconButton({ nav.popBackStack() }, Modifier.statusBarsPadding().padding(8.dp).size(44.dp), colors = IconButtonDefaults.filledIconButtonColors(Color(0x99000000), Color.White)) { Icon(Icons.AutoMirrored.Rounded.ArrowBack, "Voltar") }
    }
    if (reporting && data != null) ReportSheet(data.user) { reporting = false }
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
    var filter by rememberSaveable { mutableStateOf(SearchFilter.ALL) }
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
        SearchFilters(filter) { filter = it }
        if (busy) LinearProgressIndicator(Modifier.fillMaxWidth())
        LazyColumn(Modifier.fillMaxSize().imePadding(), contentPadding = WindowInsets.navigationBars.asPaddingValues()) {
            val all = results ?: return@LazyColumn item { if (!busy) Empty(Icons.Rounded.Search, "Busque em tudo", "Pessoas, servidores, canais e mensagens.") }
            // O filtro esconde os outros grupos; pessoas só aparecem em "Tudo".
            val inServers = filter != SearchFilter.DIRECT
            val found = all.copy(
                channels = if (inServers) all.channels else emptyList(), people = if (filter == SearchFilter.ALL) all.people else emptyList(),
                messages = if (inServers) all.messages else emptyList(), directMessages = if (filter != SearchFilter.SERVERS) all.directMessages else emptyList(),
            )
            val servers = if (inServers) store.servers.orEmpty().filter { it.name.matches(query) } else emptyList()
            if (!busy && found.directMessages.isEmpty() && servers.isEmpty() && found.people.isEmpty() && found.channels.isEmpty() && found.messages.isEmpty()) item { Empty(Icons.Rounded.SearchOff, "Nada encontrado para “$query”") }
            if (servers.isNotEmpty()) item { Heading("Servidores") }
            items(servers, { "s" + it.id }) { Item(it.name, leading = { ServerIcon(it, 40.dp) }) { nav.navigate(ServerHome(it.id)) } }
            if (found.channels.isNotEmpty()) item { Heading("Canais") }
            items(found.channels, { "c" + it.id }) { hit ->
                // O canal pode ser de um servidor ainda não aberto: carrega antes de entrar.
                Item(hit.name, hit.serverName, if (hit.type == ChannelType.VOICE) Icons.Rounded.VolumeUp else Icons.Rounded.Tag) { task { store.loadServer(hit.serverId); nav.navigate(Chat(hit.id)) } }
            }
            if (found.people.isNotEmpty()) item { Heading("Pessoas") }
            items(found.people, { "p" + it.id }) { Item(it.name, leading = { Avatar(it, 40.dp, presence(it.id)) }) { nav.navigate(Profile(it.id)) } }
            if (found.directMessages.isNotEmpty()) item { Heading("Conversas diretas") }
            items(found.directMessages, { "d" + it.id }) { hit ->
                FoundMessage(hit.user.name, "Conversa direta", hit.createdAt, hit.author, mentionText(hit.content, hit.mentions), query, { Avatar(hit.user, 40.dp) }) {
                    task { if (store.dm(hit.channelId) == null) store.refreshDms(); nav.navigate(Chat(hit.channelId, hit.id)) }
                }
            }
            if (found.directMessages.isNotEmpty()) all.nextDirectCursor?.let { cursor -> item { TextButton({ more { val next = store.api.search(query.trim().take(100), beforeDirect = cursor); if (results === all) results = all.copy(directMessages = (all.directMessages + next.directMessages).distinctBy { it.id }, nextDirectCursor = next.nextDirectCursor) } }, Modifier.fillMaxWidth(), !more.busy) { Text("Mais conversas diretas") } } }
            if (found.messages.isNotEmpty()) item { Heading("Mensagens nos servidores") }
            items(found.messages, { "m" + it.id }) { hit ->
                FoundMessage("#${hit.channelName}", hit.serverName, hit.createdAt, hit.author, mentionText(hit.content, hit.mentions), query, { store.server(hit.serverId)?.let { ServerIcon(it, 40.dp) } ?: Avatar(hit.author, 40.dp) }) { task { store.loadServer(hit.serverId); nav.navigate(Chat(hit.channelId, hit.id)) } }
            }
            if (found.messages.isNotEmpty()) all.nextCursor?.let { cursor -> item { TextButton({ more { val next = store.api.search(query.trim().take(100), cursor); if (results === all) results = all.copy(messages = (all.messages + next.messages).distinctBy { it.id }, nextCursor = next.nextCursor) } }, Modifier.fillMaxWidth(), !more.busy) { Text("Mais mensagens dos servidores") } } }
            if (filter != SearchFilter.SERVERS && !busy) item { Text("Conversas diretas aparecem só para quem participa delas.", Modifier.fillMaxWidth().padding(24.dp, 20.dp), noxxie.subtle, style = MaterialTheme.typography.bodySmall, textAlign = androidx.compose.ui.text.style.TextAlign.Center) }
        }
    }
}
