package dev.noxxie.android.ui

import android.Manifest
import android.content.pm.PackageManager
import android.os.Build
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.AnimatedContentTransitionScope
import androidx.compose.animation.AnimatedContentTransitionScope.SlideDirection
import androidx.compose.animation.core.FastOutSlowInEasing
import androidx.compose.animation.core.FiniteAnimationSpec
import androidx.compose.animation.core.LinearEasing
import androidx.compose.animation.core.tween
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.*
import androidx.compose.material.icons.rounded.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.IntOffset
import androidx.compose.ui.unit.dp
import androidx.core.content.ContextCompat
import androidx.navigation.NavBackStackEntry
import androidx.navigation.NavDestination.Companion.hasRoute
import androidx.navigation.compose.NavHost
import androidx.navigation.compose.composable
import androidx.navigation.compose.currentBackStackEntryAsState
import androidx.navigation.compose.rememberNavController
import androidx.navigation.toRoute
import dev.noxxie.android.data.CallStatus
import dev.noxxie.android.data.Ring
import dev.noxxie.android.data.Store
import dev.noxxie.api.NoxxieJson
import dev.noxxie.api.Channel
import kotlinx.serialization.Serializable

// ---- Rotas ----

@Serializable object Servers
@Serializable object Messages
@Serializable object FriendsHome
@Serializable object You
@Serializable data class ServerHome(val id: String)
@Serializable data class AddServer(val invite: String = "", val create: Boolean = false)
@Serializable object ManageServers
@Serializable data class InvitePeople(val server: String)
@Serializable data class LeaveServer(val server: String)
@Serializable data class NewChannelRoute(val server: String, val voice: Boolean = false)
@Serializable data class ChannelSettings(val channel: String)
@Serializable data class Chat(val channel: String, val message: String? = null)
@Serializable data class ChatDetails(val channel: String)
@Serializable data class Pins(val channel: String)
@Serializable data class Members(val server: String)
/** Monte com [media]: a lista vai em JSON, porque uma rota só leva valores simples. */
@Serializable data class Media(val entries: String, val start: Int = 0)
@Serializable object NewMessageRoute
@Serializable object AddFriend
@Serializable data class Profile(val user: String, val server: String? = null)
@Serializable object SearchAll
@Serializable object CallRoute
@Serializable data class ServerSettings(val server: String)
@Serializable data class ServerOverview(val server: String)
@Serializable data class ServerRoles(val server: String)
@Serializable data class RoleEditor(val server: String, val role: String)
@Serializable data class ServerBans(val server: String)
@Serializable data class ServerModeration(val server: String)
@Serializable data class ServerInvites(val server: String)
@Serializable data class ServerDiscord(val server: String)
@Serializable object Settings
@Serializable object Account
@Serializable object EditProfile
@Serializable object Notifications
@Serializable object VoiceVideo
@Serializable object CameraBackgroundRoute
@Serializable object Instances
@Serializable object Appearance
@Serializable object Language
@Serializable object DiscordRoute
@Serializable object ImportDiscord
@Serializable object Files
@Serializable object BlockedPeople
@Serializable object About
@Serializable object ProRoute
@Serializable object ProBadgeRoute

/** Conversa aberta por uma notificação: a lista de canais pode ainda não ter carregado. */
data class OpenChat(val channel: String, val server: String?)

private class Tab(val route: Any, val label: String, val icon: ImageVector?)
// Os ícones do protótipo são de contorno, nos dois estados; "Você" mostra o avatar.
private val Tabs = listOf(
    Tab(Servers, "Servidores", Icons.Outlined.GridView),
    Tab(Messages, "Mensagens", Icons.Outlined.ChatBubbleOutline),
    Tab(FriendsHome, "Amigos", Icons.Outlined.Group),
    Tab(You, "Você", null),
)

@Composable
fun App(store: Store, target: Any?, onOpened: () -> Unit) = CompositionLocalProvider(LocalStore provides store) {
    val snackbar = remember { SnackbarHostState() }
    LaunchedEffect(Unit) { for (notice in store.notices) snackbar.showSnackbar(notice) }
    Surface(Modifier.fillMaxSize()) {
        Box {
            when {
                !store.signedIn -> Login()
                store.me?.termsPending == true -> TermsScreen()
                store.askDiscordConsent -> DiscordConsent()
                else -> key(store.api) { Main(target, onOpened) }
            }
            SnackbarHost(snackbar, Modifier.align(Alignment.BottomCenter).navigationBarsPadding().imePadding().padding(bottom = 76.dp))
        }
    }
}

@Composable
private fun Main(target: Any?, onOpened: () -> Unit) {
    val store = LocalStore.current
    val nav = rememberNavController()
    val here = nav.currentBackStackEntryAsState().value?.destination
    val tab = Tabs.firstOrNull { here?.hasRoute(it.route::class) == true }
    LaunchedEffect(target) {
        when (target) {
            null -> return@LaunchedEffect
            is OpenChat -> {
                if (target.server != null && store.channel(target.channel) == null) store.act { store.channels[target.server] = store.api.channels(target.server) }.join()
                nav.navigate(Chat(target.channel)) { launchSingleTop = true }
            }
            else -> nav.navigate(target) { launchSingleTop = true }
        }
        onOpened()
    }
    if (Build.VERSION.SDK_INT >= 33) {
        // Só pede quando a instância tem o que avisar. O Android lembra a resposta.
        val ask = rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()) {}
        LaunchedEffect(store.pushReady) { if (store.pushReady == true) ask.launch(Manifest.permission.POST_NOTIFICATIONS) }
    }
    LaunchedEffect(store.answered) { if (store.answered) { store.answered = false; nav.navigate(CallRoute) { launchSingleTop = true } } }

    CompositionLocalProvider(LocalNav provides nav) {
        Column(Modifier.fillMaxSize()) {
            val call = store.call
            val inCall = here?.hasRoute(CallRoute::class) == true
            AnimatedVisibility(!store.online && !inCall) {
                Row(
                    Modifier.fillMaxWidth().background(noxxie.warningSoft).statusBarsPadding().padding(16.dp, 8.dp),
                    Arrangement.spacedBy(10.dp, Alignment.CenterHorizontally), Alignment.CenterVertically,
                ) {
                    CircularProgressIndicator(Modifier.size(14.dp), noxxie.warningText, 2.dp)
                    Text(if (store.servers == null) "Conectando…" else "Sem conexão. Reconectando…", color = noxxie.warningText, style = MaterialTheme.typography.labelLarge)
                }
            }
            val banner = !store.online && !inCall
            // Com o teclado aberto, a barra da chamada sai para a conversa caber.
            val room = call.room.takeIf { !inCall && !WindowInsets.isImeVisible }
            Box(
                Modifier.weight(1f).then(if (banner) Modifier.consumeWindowInsets(WindowInsets.statusBars) else Modifier)
                    .then(if (room != null || tab != null) Modifier.consumeWindowInsets(WindowInsets.navigationBars) else Modifier),
            ) { Screens() }
            AnimatedVisibility(room != null) { if (room != null) CallBar(room, tab == null) { nav.navigate(CallRoute) } }
            AnimatedVisibility(tab != null) {
                NavigationBar(containerColor = MaterialTheme.colorScheme.surfaceContainer, tonalElevation = 0.dp) {
                    Tabs.forEach { item ->
                        val count = when (item.route) {
                            Servers -> store.servers.orEmpty().sumOf { store.unreadIn(it.id) }
                            Messages -> store.unread.values.filter { it.serverId == null }.sumOf { it.unread }
                            FriendsHome -> store.friends?.incoming?.size ?: 0
                            else -> 0
                        }
                        val selected = item == tab
                        NavigationBarItem(
                            selected,
                            {
                                nav.navigate(item.route) {
                                    popUpTo(Servers) { saveState = true }
                                    launchSingleTop = true; restoreState = true
                                }
                            },
                            icon = {
                                BadgedBox({ if (count > 0) Badge(containerColor = noxxie.danger, contentColor = Color.White) { Text(if (count > 99) "99+" else "$count") } }) {
                                    val me = store.me
                                    if (item.icon != null) Icon(item.icon, null)
                                    else if (me != null) Avatar(me, 24.dp)
                                    else Icon(Icons.Outlined.AccountCircle, null)
                                }
                            },
                            label = { Text(item.label, maxLines = 1, fontWeight = if (selected) FontWeight.Bold else FontWeight.Medium) },
                            colors = NavigationBarItemDefaults.colors(
                                selectedIconColor = MaterialTheme.colorScheme.onSurface, selectedTextColor = MaterialTheme.colorScheme.onSurface,
                                indicatorColor = MaterialTheme.colorScheme.secondaryContainer,
                                unselectedIconColor = MaterialTheme.colorScheme.onSurfaceVariant, unselectedTextColor = MaterialTheme.colorScheme.onSurfaceVariant,
                            ),
                        )
                    }
                }
            }
        }
        IncomingCall()
    }
}

private typealias Change = AnimatedContentTransitionScope<NavBackStackEntry>
private fun NavBackStackEntry.isTab() = Tabs.any { destination.hasRoute(it.route::class) }

private val Slide = tween<IntOffset>(300, easing = FastOutSlowInEasing)
// No gesto, o avanço segue o dedo.
private val Drag = tween<IntOffset>(300, easing = LinearEasing)

// A tela sai por onde entrou: pela direita. A de baixo acompanha de leve. Entre abas, só esmaece.
private fun Change.popEnter(spec: FiniteAnimationSpec<IntOffset> = Slide) = if (initialState.isTab()) fadeIn() else slideIntoContainer(SlideDirection.End, spec) { it / 4 }
private fun Change.popExit(spec: FiniteAnimationSpec<IntOffset> = Slide) = if (initialState.isTab()) fadeOut() else slideOutOfContainer(SlideDirection.End, spec)

@Composable
private fun Screens() = NavHost(
    LocalNav.current, Servers, Modifier.fillMaxSize(),
    enterTransition = { if (targetState.isTab()) fadeIn() else slideIntoContainer(SlideDirection.Start, Slide) },
    exitTransition = { if (targetState.isTab()) fadeOut() else slideOutOfContainer(SlideDirection.Start, Slide) { it / 4 } },
    popEnterTransition = { popEnter() },
    popExitTransition = { popExit() },
    // Sem estas duas, o gesto de voltar usa a animação padrão, que encolhe a tela.
    predictivePopEnterTransition = { popEnter(Drag) },
    predictivePopExitTransition = { popExit(Drag) },
) {
    composable<Servers> { ServersScreen() }
    composable<Messages> { MessagesScreen() }
    composable<FriendsHome> { FriendsScreen() }
    composable<You> { YouScreen() }
    composable<ServerHome> { ServerScreen(it.toRoute<ServerHome>().id) }
    composable<AddServer> { it.toRoute<AddServer>().run { AddServerScreen(invite, create) } }
    composable<ManageServers> { ManageServersScreen() }
    composable<InvitePeople> { InvitePeopleScreen(it.toRoute<InvitePeople>().server) }
    composable<LeaveServer> { LeaveServerScreen(it.toRoute<LeaveServer>().server) }
    composable<ChannelOrderRoute> { ChannelOrderScreen(it.toRoute<ChannelOrderRoute>().server) }
    composable<CategoryRoute> { it.toRoute<CategoryRoute>().run { CategoryScreen(server, category) } }
    composable<NewChannelRoute> { it.toRoute<NewChannelRoute>().run { NewChannelScreen(server, voice) } }
    composable<ChannelSettings> { ChannelSettingsScreen(it.toRoute<ChannelSettings>().channel) }
    composable<Chat> { it.toRoute<Chat>().run { ChatScreen(channel, message) } }
    composable<ChatDetails> { ChatDetailsScreen(it.toRoute<ChatDetails>().channel) }
    composable<Pins> { PinsScreen(it.toRoute<Pins>().channel) }
    composable<Members> { MembersScreen(it.toRoute<Members>().server) }
    composable<Media> { it.toRoute<Media>().run { MediaScreen(remember(entries) { NoxxieJson.decodeFromString<List<MediaEntry>>(entries) }, start) } }
    composable<NewMessageRoute> { NewMessageScreen() }
    composable<AddFriend> { AddFriendScreen() }
    composable<Profile> { it.toRoute<Profile>().run { ProfileScreen(user, server) } }
    composable<SearchAll> { SearchScreen() }
    composable<CallRoute> { CallScreen() }
    composable<ServerSettings> { ServerSettingsScreen(it.toRoute<ServerSettings>().server) }
    composable<ServerOverview> { ServerOverviewScreen(it.toRoute<ServerOverview>().server) }
    composable<ServerRoles> { ServerRolesScreen(it.toRoute<ServerRoles>().server) }
    composable<RoleEditor> { it.toRoute<RoleEditor>().run { RoleEditorScreen(server, role) } }
    composable<ServerBans> { ServerBansScreen(it.toRoute<ServerBans>().server) }
    composable<ServerModeration> { ServerModerationScreen(it.toRoute<ServerModeration>().server) }
    composable<ServerInvites> { ServerInvitesScreen(it.toRoute<ServerInvites>().server) }
    composable<ServerDiscord> { ServerDiscordScreen(it.toRoute<ServerDiscord>().server) }
    composable<Settings> { SettingsScreen() }
    composable<Account> { AccountScreen() }
    composable<EditProfile> { EditProfileScreen() }
    composable<Notifications> { NotificationsScreen() }
    composable<VoiceVideo> { VoiceVideoScreen() }
    composable<CameraBackgroundRoute> { CameraBackgroundScreen() }
    composable<Instances> { InstancesScreen() }
    composable<Appearance> { AppearanceScreen() }
    composable<Language> { LanguageScreen() }
    composable<DiscordRoute> { DiscordScreen() }
    composable<ImportDiscord> { ImportDiscordScreen() }
    composable<Files> { FilesScreen() }
    composable<BlockedPeople> { BlockedPeopleScreen() }
    composable<About> { AboutScreen() }
    composable<ProRoute> { ProScreen() }
    composable<ProBadgeRoute> { ProBadgeScreen() }
}

/** Chamada em andamento, em qualquer tela. */
@Composable
private fun CallBar(room: Channel, last: Boolean, onOpen: () -> Unit) {
    val call = LocalStore.current.call
    Surface(color = noxxie.successSoft, contentColor = noxxie.successText) {
        Row(Modifier.fillMaxWidth().clickable(onClickLabel = "Voltar para a chamada", onClick = onOpen).then(if (last) Modifier.navigationBarsPadding() else Modifier).padding(start = 16.dp, end = 4.dp), verticalAlignment = Alignment.CenterVertically) {
            Icon(Icons.Rounded.GraphicEq, null)
            Column(Modifier.weight(1f).padding(12.dp, 8.dp)) {
                Text(room.name, style = MaterialTheme.typography.titleSmall, maxLines = 1, overflow = TextOverflow.Ellipsis)
                Text(
                    when (call.status) {
                        CallStatus.CONNECTING -> "Conectando áudio…"
                        CallStatus.CONNECTED -> count(call.participants.size, "pessoa", "pessoas") + " na sala"
                        CallStatus.RECONNECTING -> "Reconectando…"
                    }, style = MaterialTheme.typography.bodySmall,
                )
            }
            IconButton(call::toggleMute) { Icon(if (call.muted) Icons.Rounded.MicOff else Icons.Rounded.Mic, if (call.muted) "Ativar microfone" else "Silenciar microfone") }
            IconButton(call::leave) { Icon(Icons.Rounded.CallEnd, "Sair da chamada", tint = MaterialTheme.colorScheme.error) }
        }
    }
}

/** Executa a ação já com a permissão; avisa quando ela é negada. */
@Composable
fun rememberPermission(permission: String, denied: String, action: () -> Unit): () -> Unit {
    val context = LocalContext.current
    val store = LocalStore.current
    val run by rememberUpdatedState(action)
    val ask = rememberLauncherForActivityResult(ActivityResultContracts.RequestMultiplePermissions()) { if (it[permission] == true) run() else store.notify(denied) }
    // A chamada tem uma notificação do sistema; sem a permissão ela só não aparece.
    val wanted = if (permission == Manifest.permission.RECORD_AUDIO && Build.VERSION.SDK_INT >= 33) arrayOf(permission, Manifest.permission.POST_NOTIFICATIONS) else arrayOf(permission)
    return { if (store.demo || ContextCompat.checkSelfPermission(context, permission) == PackageManager.PERMISSION_GRANTED) run() else ask.launch(wanted) }
}

/** Entra numa sala e abre a chamada. */
@Composable
fun rememberJoinCall(): (Channel) -> Unit {
    val store = LocalStore.current
    val nav = LocalNav.current
    var target by remember { mutableStateOf<Channel?>(null) }
    val join = rememberPermission(Manifest.permission.RECORD_AUDIO, "Permita o microfone nas configurações do Android para entrar na sala.") {
        target?.let { store.call.join(it); nav.navigate(CallRoute) { launchSingleTop = true } }
    }
    return { if (!store.moderation.refusesVoice(it)) { target = it; join() } }
}

@Composable
private fun IncomingCall() {
    val store = LocalStore.current
    val ring = store.ring ?: return
    val answer = rememberPermission(Manifest.permission.RECORD_AUDIO, "Permita o microfone nas configurações do Android para atender.", store::answerRing)
    DisposableEffect(ring) {
        val tone = android.media.RingtoneManager.getRingtone(store.context, android.media.RingtoneManager.getDefaultUri(android.media.RingtoneManager.TYPE_RINGTONE))
        if (!ring.answer) runCatching { tone?.play() }
        onDispose { runCatching { tone?.stop() } }
    }
    LaunchedEffect(ring) { if (ring.answer) answer() }
    if (!ring.answer) ModalBottomSheet(store::closeRing) { RingContent(ring, store::declineRing, answer) }
}

@Composable
fun RingContent(ring: Ring, onDecline: () -> Unit, onAnswer: () -> Unit) {
    Column(Modifier.fillMaxWidth().padding(24.dp), Arrangement.spacedBy(8.dp), Alignment.CenterHorizontally) {
        Avatar(ring.caller, 96.dp, ring = true)
        Spacer(Modifier.height(8.dp))
        Text("${ring.caller.name} está chamando você", style = MaterialTheme.typography.titleLarge)
        Text("${ring.channelName} · ${ring.serverName}", color = MaterialTheme.colorScheme.onSurfaceVariant)
        Row(Modifier.padding(top = 24.dp), Arrangement.spacedBy(12.dp)) {
            Button(onDecline, Modifier.weight(1f).heightIn(min = 52.dp), colors = ButtonDefaults.buttonColors(MaterialTheme.colorScheme.errorContainer, MaterialTheme.colorScheme.onErrorContainer)) { Text("Recusar") }
            Button(onAnswer, Modifier.weight(1f).heightIn(min = 52.dp), colors = ButtonDefaults.buttonColors(Color(0xFF157A3F), Color.White)) { Text("Entrar") }
        }
    }
}
