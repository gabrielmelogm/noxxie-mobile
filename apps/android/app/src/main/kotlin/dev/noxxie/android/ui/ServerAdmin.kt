package dev.noxxie.android.ui

import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.PickVisualMediaRequest
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.rounded.Logout
import androidx.compose.material.icons.rounded.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalUriHandler
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import dev.noxxie.api.*

@Composable
fun ServerSettingsScreen(serverId: String) {
    val store = LocalStore.current
    val nav = LocalNav.current
    val server = store.server(serverId) ?: return Loading()
    LaunchedEffect(serverId, store.attempt) { if (store.members[serverId] == null) store.act { store.loadServer(serverId) } }
    Screen("Configurações", server.name) {
        Scrolling {
            Column(Modifier.fillMaxWidth(), Arrangement.spacedBy(8.dp), Alignment.CenterHorizontally) {
                ServerIcon(server, 84.dp)
                Text(server.name, style = MaterialTheme.typography.headlineSmall)
                server.memberCount?.let { Text(count(it, "membro", "membros"), color = MaterialTheme.colorScheme.onSurfaceVariant) }
            }
            Group {
                if (store.can(serverId, Permission.MANAGE_SERVER)) Item("Visão geral", "Nome, ícone e descrição", Icons.Rounded.Tune, chevron = true) { nav.navigate(ServerOverview(serverId)) }
                if (store.can(serverId, Permission.MANAGE_ROLES)) Item("Cargos", store.roles[serverId]?.count { !it.everyone }?.let { count(it, "cargo", "cargos") }, Icons.Rounded.Shield, chevron = true) { nav.navigate(ServerRoles(serverId)) }
                Item("Pessoas", icon = Icons.Rounded.Group, chevron = true) { nav.navigate(Members(serverId)) }
                if (store.can(serverId, Permission.CREATE_INVITE)) Item("Convites", icon = Icons.Rounded.Link, chevron = true) { nav.navigate(ServerInvites(serverId)) }
                if (store.can(serverId, Permission.BAN_MEMBERS)) Item("Banimentos", icon = Icons.Rounded.Gavel, chevron = true) { nav.navigate(ServerBans(serverId)) }
                if (store.can(serverId, Permission.MANAGE_FILTER) || store.moderation.canGive(serverId)) Item("Moderação", "Filtro de palavras e castigos", Icons.Rounded.GppMaybe, chevron = true) { nav.navigate(ServerModeration(serverId)) }
                if (store.can(serverId, Permission.MANAGE_SERVER)) Item("Discord", "Trazer canais e mensagens", Icons.Rounded.CloudSync, chevron = true) { nav.navigate(ServerDiscord(serverId)) }
            }
            Group { Item("Sair do servidor", icon = Icons.AutoMirrored.Rounded.Logout, danger = true) { nav.navigate(LeaveServer(serverId)) } }
        }
    }
}

@Composable
fun ServerOverviewScreen(serverId: String) {
    val store = LocalStore.current
    val nav = LocalNav.current
    val context = LocalContext.current
    val task = rememberTask()
    val server = store.server(serverId) ?: return Loading()
    var name by rememberSaveable { mutableStateOf(server.name) }
    var description by rememberSaveable { mutableStateOf(server.description) }
    var deleting by remember { mutableStateOf(false) }
    var typed by remember { mutableStateOf("") }
    val pick = rememberLauncherForActivityResult(ActivityResultContracts.PickVisualMedia()) { uri ->
        if (uri != null) task {
            val info = FileInfo.read(context, uri) ?: throw java.io.IOException("Não foi possível abrir a imagem.")
            if (info.size > 15L * 1024 * 1024) throw java.io.IOException("A imagem passa de 15 MB.")
            store.api.updateServer(serverId, icon = Change(store.upload(info.name, info.body(context, uri)).id))
            store.refreshServers()
        }
    }
    Screen("Visão geral", server.name) {
        Scrolling {
            Row(horizontalArrangement = Arrangement.spacedBy(16.dp), verticalAlignment = Alignment.CenterVertically) {
                ServerIcon(server, 88.dp)
                Column {
                    FilledTonalButton({ pick.launch(PickVisualMediaRequest(ActivityResultContracts.PickVisualMedia.ImageOnly)) }, enabled = !task.busy) { Text("Alterar ícone") }
                    if (server.icon != null) TextButton({ task { store.api.updateServer(serverId, icon = Change(null)); store.refreshServers() } }, enabled = !task.busy) { Text("Remover ícone") }
                }
            }
            OutlinedTextField(name, { name = it.take(100) }, Modifier.fillMaxWidth(), label = { Text("Nome do servidor") }, singleLine = true, shape = MaterialTheme.shapes.medium)
            OutlinedTextField(description, { description = it.take(300) }, Modifier.fillMaxWidth(), label = { Text("Descrição") }, placeholder = { Text("Conte do que se trata este servidor.") }, minLines = 3, supportingText = { Text("${description.length}/300") }, shape = MaterialTheme.shapes.medium)
            BrandButton("Salvar alterações", Modifier.fillMaxWidth(), name.isNotBlank() && (name != server.name || description != server.description), task.busy) {
                task { store.api.updateServer(serverId, name.trim(), description.trim()); store.refreshServers(); store.notify("Alterações salvas.") }
            }
            if (server.ownerId == store.me?.id) Group { Item("Excluir servidor", "Apaga o servidor para todo mundo, com canais, mensagens, cargos e convites.", Icons.Rounded.DeleteForever, danger = true) { deleting = true } }
        }
    }
    if (deleting) Confirm("Excluir ${server.name}?", "Apaga o servidor para todo mundo. Não dá para desfazer. Digite ${server.name} para confirmar.", "Excluir servidor", busy = task.busy, onDismiss = { deleting = false; typed = "" }, enabled = typed.trim() == server.name, extra = {
        OutlinedTextField(typed, { typed = it }, singleLine = true, shape = MaterialTheme.shapes.medium)
    }) { task { store.api.deleteServer(serverId); deleting = false; store.refreshServers(); nav.popBackStack(Servers, false) } }
}

@Composable
fun ServerRolesScreen(serverId: String) {
    val store = LocalStore.current
    val nav = LocalNav.current
    val task = rememberTask()
    val server = store.server(serverId) ?: return Loading()
    LaunchedEffect(serverId, store.attempt) { store.act { store.loadServer(serverId) } }
    Screen("Cargos", server.name, floating = {
        ExtendedFloatingActionButton({ Text("Criar cargo") }, { Icon(Icons.Rounded.Add, "Criar cargo") }, { task { val made = store.api.createRole(serverId); store.loadServer(serverId); nav.navigate(RoleEditor(serverId, made.id)) } })
    }) {
        val all = store.roles[serverId] ?: return@Screen Loading()
        val roles = all.filter { !it.everyone }.sortedByDescending { it.position }
        val members = store.members[serverId].orEmpty()
        fun move(index: Int, by: Int) = task {
            val ids = roles.map { it.id }.toMutableList().apply { add(index + by, removeAt(index)) }
            store.api.reorderRoles(serverId, ids); store.loadServer(serverId)
        }
        Scrolling {
            Text("Cargos de cima vêm antes na lista de pessoas e mandam nos de baixo.", color = MaterialTheme.colorScheme.onSurfaceVariant)
            Group {
                roles.forEachIndexed { i, role ->
                    val movable = store.below(server, role)
                    Item(role.name, count(members.count { role.id in it.roles }, "pessoa", "pessoas"), leading = { RoleDot(role) }, trailing = if (movable) ({
                        Row {
                            IconButton({ move(i, -1) }, enabled = !task.busy && i > 0 && store.below(server, roles[i - 1])) { Icon(Icons.Rounded.KeyboardArrowUp, "Subir ${role.name}") }
                            IconButton({ move(i, 1) }, enabled = !task.busy && i < roles.lastIndex) { Icon(Icons.Rounded.KeyboardArrowDown, "Descer ${role.name}") }
                        }
                    }) else null) { nav.navigate(RoleEditor(serverId, role.id)) }
                }
                all.firstOrNull { it.everyone }?.let { Item("@everyone", "Permissões de todo mundo", Icons.Rounded.Public, chevron = true) { nav.navigate(RoleEditor(serverId, it.id)) } }
            }
            Spacer(Modifier.height(72.dp))
        }
    }
}

private val COLORS = listOf(null, 0xD4F542, 0x2DC56C, 0x1ABC9C, 0x3498DB, 0x9B59B6, 0xE91E63, 0xF0B232, 0xE67E22, 0xD12A37, 0x95A5A6)
private val PERMISSIONS = listOf(
    Triple(Permission.MANAGE_SERVER, "Gerenciar servidor", "Mudar o nome e a descrição e revogar convites de qualquer pessoa."),
    Triple(Permission.MANAGE_CHANNELS, "Gerenciar canais", "Criar, renomear e excluir canais de texto e salas de voz."),
    Triple(Permission.MANAGE_ROLES, "Gerenciar cargos", "Criar, editar, excluir e dar cargos abaixo do mais alto que a pessoa tem."),
    Triple(Permission.CREATE_INVITE, "Criar convite", "Criar e compartilhar convites e revogar os próprios."),
    Triple(Permission.BAN_MEMBERS, "Banir membros", "Banir e desbanir pessoas com cargos abaixo."),
    Triple(Permission.MANAGE_MESSAGES, "Gerenciar mensagens", "Excluir mensagens de outras pessoas."),
    Triple(Permission.PIN_MESSAGES, "Fixar mensagens", "Fixar e desafixar mensagens nos canais."),
    Triple(Permission.MENTION_EVERYONE, "Mencionar @everyone", "Avisar todo mundo do servidor de uma vez."),
    Triple(Permission.CALL_MEMBERS, "Chamar para a sala de voz", "Chamar outras pessoas para a sala em que está."),
    Triple(Permission.MUTE_MEMBERS, "Silenciar membros", "Desligar o microfone de pessoas com cargos abaixo."),
    Triple(Permission.MOVE_MEMBERS, "Mover membros", "Mover pessoas de sala ou desconectá-las da chamada."),
    Triple(Permission.TIMEOUT_MEMBERS, "Dar castigo", "Impedir pessoas com cargos abaixo de falar, reagir e entrar nas salas de voz por um tempo."),
    Triple(Permission.MANAGE_FILTER, "Gerenciar filtro de palavras", "Ver e mudar as palavras e os links bloqueados e quem fica de fora do filtro."),
)

@Composable
fun RoleEditorScreen(serverId: String, roleId: String) {
    val store = LocalStore.current
    val nav = LocalNav.current
    val task = rememberTask()
    val server = store.server(serverId) ?: return Loading()
    val role = store.roles[serverId]?.firstOrNull { it.id == roleId } ?: return Loading()
    var tab by rememberSaveable { mutableIntStateOf(if (role.everyone) 1 else 0) }
    var name by rememberSaveable { mutableStateOf(role.name) }
    var color by rememberSaveable { mutableStateOf(role.color) }
    var permissions by rememberSaveable { mutableLongStateOf(role.permissions) }
    var deleting by remember { mutableStateOf(false) }
    val editable = role.everyone || store.below(server, role)
    val changed = name.trim() != role.name || color != role.color || permissions != role.permissions
    Screen(if (role.everyone) "@everyone" else role.name, server.name, bottom = {
        if (editable && tab != 2) Surface(color = MaterialTheme.colorScheme.surface) {
            BrandButton("Salvar alterações", Modifier.navigationBarsPadding().padding(16.dp, 8.dp).fillMaxWidth(), changed && name.isNotBlank(), task.busy) {
                task {
                    if (role.everyone) store.api.updateRole(serverId, roleId, permissions = permissions)
                    else store.api.updateRole(serverId, roleId, name.trim(), Change(color), permissions)
                    store.loadServer(serverId); store.notify("Cargo salvo.")
                }
            }
        }
    }) {
        if (!role.everyone) Segments(listOf(0 to "Exibição", 1 to "Permissões", 2 to "Pessoas"), tab, Modifier.padding(16.dp, 4.dp)) { tab = it }
        key(tab) {
            Scrolling {
                if (!editable) Text("Você só pode editar cargos abaixo do seu cargo mais alto.", color = noxxie.warningText)
                when (tab) {
                    0 -> {
                        OutlinedTextField(name, { name = it.take(100) }, Modifier.fillMaxWidth(), editable, label = { Text("Nome do cargo") }, singleLine = true, shape = MaterialTheme.shapes.medium)
                        Text("Cor do cargo", style = MaterialTheme.typography.titleSmall)
                        FlowRow(horizontalArrangement = Arrangement.spacedBy(12.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
                            (COLORS + listOfNotNull(role.color).filter { it !in COLORS }).forEach { option ->
                                Box(
                                    Modifier.size(48.dp).clip(CircleShape).background(option?.let { Color(0xFF000000 or it.toLong()) } ?: MaterialTheme.colorScheme.surfaceContainerHighest)
                                        .then(if (option == color) Modifier.border(3.dp, MaterialTheme.colorScheme.onSurface, CircleShape) else Modifier).clickable(editable) { color = option }
                                        .semantics { contentDescription = option?.let { "Cor #%06X".format(it) } ?: "Sem cor" }, Alignment.Center,
                                ) { if (option == null) Icon(Icons.Rounded.FormatColorReset, null) else if (option == color) Icon(Icons.Rounded.Check, null, tint = OnBrand) }
                            }
                        }
                        if (editable) Group { Item("Excluir cargo", icon = Icons.Rounded.Delete, danger = true) { deleting = true } }
                    }
                    1 -> Group {
                        PERMISSIONS.forEach { (permission, title, text) ->
                            // Só o dono mexe em permissões que ele mesmo não tem.
                            Toggle(title, text, checked = permissions and permission.bit != 0L, enabled = editable && store.can(serverId, permission)) { permissions = permissions xor permission.bit }
                        }
                    }
                    2 -> Group {
                        store.members[serverId].orEmpty().sortedBy { fold(it.user.name) }.forEach { member ->
                            CheckRow(member.user.name, roleId in member.roles, editable && !task.busy, { Avatar(member.user, 36.dp) }) { give -> task { store.api.assignRole(serverId, member.user.id, roleId, give); store.loadServer(serverId) } }
                        }
                    }
                }
            }
        }
    }
    if (deleting) Confirm("Excluir ${role.name}?", "Quem tem este cargo perde as permissões dele. Não dá para desfazer.", "Excluir cargo", busy = task.busy, onDismiss = { deleting = false }) {
        task { store.api.deleteRole(serverId, roleId); deleting = false; nav.popBackStack(); store.loadServer(serverId) }
    }
}

@Composable
fun ServerBansScreen(serverId: String) {
    val store = LocalStore.current
    val task = rememberTask()
    var bans by rememberLoaded(serverId) { store.api.bans(serverId) }
    var freeing by remember { mutableStateOf<Ban?>(null) }
    Screen("Banimentos", store.server(serverId)?.name) {
        val all = bans ?: return@Screen Loading()
        if (all.isEmpty()) return@Screen Empty(Icons.Rounded.Gavel, "Ninguém foi banido", "Para banir alguém, abra o perfil da pessoa na lista do servidor.")
        Scrolling { Group { all.forEach { ban -> Item(ban.user.name, "${ban.reason.ifEmpty { "Sem motivo informado" }} · ${shortDate(ban.createdAt)}", leading = { Avatar(ban.user) }, trailing = { TextButton({ freeing = ban }) { Text("Desbanir") } }) } } }
    }
    freeing?.let { ban -> Confirm("Desbanir ${ban.user.name}?", "A pessoa poderá voltar ao servidor com um convite.", "Desbanir", false, task.busy, { freeing = null }) { task { store.api.unban(serverId, ban.user.id); bans = bans.orEmpty() - ban; freeing = null } } }
}

@Composable
fun ServerInvitesScreen(serverId: String) {
    val store = LocalStore.current
    val context = LocalContext.current
    val task = rememberTask()
    var invites by rememberLoaded(serverId) { store.api.invites(serverId) }
    var creating by remember { mutableStateOf(false) }
    var lifetime by rememberSaveable { mutableStateOf(InviteLifetime.MONTH) }
    var uses by rememberSaveable { mutableIntStateOf(0) }
    Screen("Convites", store.server(serverId)?.name, floating = { ExtendedFloatingActionButton({ Text("Criar convite") }, { Icon(Icons.Rounded.Add, "Criar convite") }, { creating = true }) }) {
        val all = invites ?: return@Screen Loading()
        if (all.isEmpty()) return@Screen Empty(Icons.Rounded.Link, "Nenhum convite ativo", "Crie um para chamar alguém.")
        Scrolling(12.dp) {
            all.forEach { invite ->
                Surface(shape = MaterialTheme.shapes.large, color = MaterialTheme.colorScheme.surfaceContainer) {
                    Column(Modifier.padding(start = 16.dp, top = 14.dp, end = 8.dp, bottom = 4.dp)) {
                        Text(invite.author?.name ?: "Conta excluída", style = MaterialTheme.typography.titleMedium)
                        Text(listOf(invite.maxUses?.let { "${invite.uses} de ${count(it, "uso", "usos")}" } ?: count(invite.uses, "uso", "usos"), invite.expiresAt?.let { "expira ${untilText(it)}" } ?: "nunca expira").joinToString(" · "), color = MaterialTheme.colorScheme.onSurfaceVariant)
                        Row(Modifier.fillMaxWidth(), Arrangement.End) {
                            TextButton({ task { store.api.revokeInvite(serverId, invite.code); invites = invites.orEmpty() - invite } }, enabled = !task.busy, colors = ButtonDefaults.textButtonColors(contentColor = MaterialTheme.colorScheme.error)) { Text("Revogar") }
                            TextButton({ copy(context, invite.url); store.notify("Link copiado!") }) { Text("Copiar link") }
                            TextButton({ share(context, invite.url) }) { Text("Compartilhar") }
                        }
                    }
                }
            }
            Spacer(Modifier.height(72.dp))
        }
    }
    if (creating) ModalBottomSheet({ creating = false }) {
        Column(Modifier.padding(16.dp, 0.dp, 16.dp, 24.dp), Arrangement.spacedBy(16.dp)) {
            Text("Novo convite", style = MaterialTheme.typography.titleLarge)
            Dropdown("Expira em", LIFETIMES, lifetime) { lifetime = it }
            Dropdown("Limite de usos", MAX_USES, uses) { uses = it }
            BrandButton("Criar convite", Modifier.fillMaxWidth(), busy = task.busy) { task { val made = store.api.createInvite(serverId, InviteOptions(lifetime, uses.takeIf { it > 0 })); invites = listOf(made) + invites.orEmpty(); creating = false } }
        }
    }
}

@Composable
fun ServerDiscordScreen(serverId: String) {
    val store = LocalStore.current
    val links = LocalUriHandler.current
    val task = rememberTask()
    var version by remember { mutableIntStateOf(0) }
    val loaded by rememberLoaded(serverId, version, store.foreground) { store.api.serverDiscord(serverId) }
    var shown by remember { mutableStateOf<DiscordServer?>(null) }
    LaunchedEffect(loaded) { loaded?.let { shown = it } }
    var unlinking by remember { mutableStateOf<DiscordGuild?>(null) }
    fun change(block: suspend () -> Unit) = task { block(); version++ }
    Screen("Discord", store.server(serverId)?.name) {
        val data = shown ?: return@Screen Loading()
        Scrolling {
            Text("Traz canais e mensagens de um servidor do Discord que você gerencia para este servidor.", color = MaterialTheme.colorScheme.onSurfaceVariant)
            BrandButton(if (data.guilds.isEmpty()) "Conectar servidor do Discord" else "Conectar outro servidor", Modifier.fillMaxWidth(), busy = task.busy) { task { links.openUri(store.api.installDiscord(serverId)) } }
            if (data.messageContent == false) Text("O bot ainda não pode ler o texto das mensagens no Discord.", color = noxxie.warningText)
            data.guilds.forEach { guild ->
                Group(guild.name, guild.error) {
                    guild.channels.forEach { channel ->
                        val import = channel.import
                        Item(channel.name, when {
                            import == null -> if (channel.readable) channel.category else "O bot não tem acesso a este canal"
                            import.status == "error" -> import.error ?: "A importação parou"
                            import.phase == "done" -> "Importado · ${import.imported} mensagens"
                            else -> "Importando… ${import.imported} mensagens"
                        }, Icons.Rounded.Tag, trailing = when {
                            import == null && channel.readable -> ({ FilledTonalButton({ change { store.api.importDiscordChannel(serverId, guild.id, channel.id) } }, enabled = !task.busy) { Text("Importar") } })
                            import?.status == "error" -> ({ FilledTonalButton({ change { store.api.retryDiscordImport(import.channelId) } }, enabled = !task.busy) { Text("Tentar de novo") } })
                            import?.phase == "done" -> ({ Icon(Icons.Rounded.CheckCircle, "Importado", tint = noxxie.successText) })
                            else -> null
                        })
                    }
                    Item("Desconectar ${guild.name}", icon = Icons.Rounded.LinkOff, danger = true) { unlinking = guild }
                }
            }
        }
    }
    unlinking?.let { guild -> Confirm("Desconectar ${guild.name}?", "As mensagens já importadas continuam aqui.", "Desconectar", busy = task.busy, onDismiss = { unlinking = null }) { change { store.api.unlinkGuild(serverId, guild.id); unlinking = null } } }
}

@Composable
fun ImportDiscordScreen() {
    val store = LocalStore.current
    val nav = LocalNav.current
    val links = LocalUriHandler.current
    val task = rememberTask()
    // Volta do navegador: confere de novo se a conta já foi conectada.
    val status by rememberLoaded(store.foreground) { store.api.discord() }
    Screen("Importar do Discord") {
        val data = status ?: return@Screen Loading()
        when {
            !data.enabled -> Empty(Icons.Rounded.CloudOff, "Discord indisponível", "A integração com o Discord não está configurada neste servidor do Noxxie.")
            data.account?.canListGuilds != true -> Empty(Icons.Rounded.Link, if (data.account == null) "Conecte sua conta do Discord" else "Reconecte o Discord", "Assim vemos os servidores que você gerencia.") {
                BrandButton("Continuar no navegador", busy = task.busy) { task { links.openUri(store.api.linkDiscord()) } }
            }
            else -> {
                val guilds = rememberLoaded(Unit) { store.api.discordGuilds() }.value ?: return@Screen Loading()
                if (guilds.isEmpty()) return@Screen Empty(Icons.Rounded.Dns, "Nenhum servidor para importar", "Você precisa gerenciar um servidor no Discord.")
                Scrolling {
                    Text("Nome, ícone e canais viram um servidor novo no Noxxie.", color = MaterialTheme.colorScheme.onSurfaceVariant)
                    Group {
                        guilds.forEach { guild ->
                            Item(guild.name, if (guild.importedServerId != null) "Já importado" else null, leading = { ServerIcon(guild.name, guild.icon, 44.dp) }, trailing = {
                                FilledTonalButton({
                                    val existing = guild.importedServerId
                                    if (existing != null && store.server(existing) != null) nav.navigate(ServerHome(existing)) { popUpTo(Servers) }
                                    else task {
                                        val made = store.api.importDiscordGuild(guild.id)
                                        store.refreshServers()
                                        made.warning?.let(store::notify)
                                        nav.navigate(ServerHome(made.server.server.id)) { popUpTo(Servers) }
                                        made.installUrl?.let(links::openUri)
                                    }
                                }, enabled = !task.busy) { Text(if (guild.importedServerId != null) "Abrir" else "Importar") }
                            })
                        }
                    }
                }
            }
        }
    }
}
