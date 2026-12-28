package dev.noxxie.android.ui

import androidx.compose.foundation.layout.*
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.rounded.VolumeUp
import androidx.compose.material.icons.rounded.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.Saver
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.unit.dp
import dev.noxxie.android.data.describe
import dev.noxxie.api.*
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.delay

private val FilterSaver = Saver<ServerFilter?, String>({ it?.let { filter -> NoxxieJson.encodeToString(filter) } }, { NoxxieJson.decodeFromString<ServerFilter>(it) })

/** Moderação do servidor: o filtro de palavras e os castigos, para quem tem as permissões. */
@Composable
fun ServerModerationScreen(serverId: String) {
    val store = LocalStore.current
    val task = rememberTask()
    val server = store.server(serverId) ?: return Loading()
    val filters = store.can(serverId, Permission.MANAGE_SERVER)
    val timeouts = store.moderation.canGive(serverId)
    var tab by rememberSaveable { mutableIntStateOf(0) }
    val shown = if (tab == 0 && filters || !timeouts) 0 else 1
    var saved by rememberLoaded(serverId, filters) { if (filters) store.api.filter(serverId) else null }
    // Null enquanto nada mudou; nada vale no servidor até salvar.
    var draft by rememberSaveable(stateSaver = FilterSaver) { mutableStateOf(null) }
    val changed = saved?.let { old -> draft?.same(old) == false } == true
    LaunchedEffect(serverId, store.attempt) { store.act { store.loadServer(serverId) } }
    LoadTimeouts(serverId)
    Screen("Moderação", server.name, bottom = {
        if (filters && shown == 0 && saved != null) Surface(color = MaterialTheme.colorScheme.surface) {
            Row(Modifier.navigationBarsPadding().padding(16.dp, 8.dp), Arrangement.spacedBy(8.dp), Alignment.CenterVertically) {
                if (changed) TextButton({ draft = null }, enabled = !task.busy) { Text("Descartar") }
                BrandButton("Salvar alterações", Modifier.weight(1f), changed, task.busy) {
                    draft?.let { task { saved = store.api.saveFilter(serverId, it); draft = null; store.notify("Filtro salvo. Vale para mensagens novas e editadas a partir de agora.") } }
                }
            }
        }
    }) {
        if (!filters && !timeouts) return@Screen Empty(Icons.Rounded.Lock, "Sem permissão", "Você não tem permissão para moderar este servidor.")
        if (filters && timeouts) Segments(listOf(0 to "Filtro", 1 to "Castigos"), shown, Modifier.padding(16.dp, 4.dp)) { tab = it }
        key(shown) {
            if (shown == 0) (draft ?: saved)?.let { FilterPage(server, it) { change -> draft = change } } ?: Loading()
            else TimeoutsPage(server)
        }
    }
}

@Composable
private fun FilterPage(server: Server, filter: ServerFilter, onChange: (ServerFilter) -> Unit) {
    val store = LocalStore.current
    fun List<String>.toggled(id: String) = if (id in this) this - id else this + id
    Scrolling {
        Text("Mensagens com estas palavras ou links não são enviadas em ${server.name}. Vale para mensagens novas e para edições. O filtro geral do Noxxie continua valendo por cima deste.", color = MaterialTheme.colorScheme.onSurfaceVariant)
        Group {
            Toggle("Filtro ligado", if (filter.enabled) null else "As listas ficam guardadas para quando você ligar de novo.", checked = filter.enabled) { onChange(filter.copy(enabled = it)) }
        }
        TermList("Palavras bloqueadas", "Digite uma palavra", "Pega a palavra inteira, sem diferenciar maiúsculas e acentos: “otário” também barra “OTARIO”.", "Use pelo menos 2 letras.", filter.words, ServerFilter::word, ServerFilter::sameWord) { onChange(filter.copy(words = it)) }
        TermList("Links bloqueados", "site.com", "Bloqueia qualquer link desse site, com ou sem https e www.", "Digite um endereço como site.com.", filter.links, ServerFilter::site, { a, b -> a == b }, KeyboardType.Uri) { onChange(filter.copy(links = it)) }
        val roles = store.roles[server.id].orEmpty().filter { !it.everyone }.sortedByDescending { it.position }
        Group("Quem e onde fica de fora", "Mensagens destes cargos e destes canais não passam pelo filtro do servidor.") {
            if (roles.isEmpty()) Text("O servidor ainda não tem cargos.", Modifier.padding(16.dp, 8.dp), noxxie.subtle, style = MaterialTheme.typography.bodyMedium)
            roles.forEach { role -> CheckRow(role.name, role.id in filter.roles, leading = { RoleDot(role) }) { onChange(filter.copy(roles = filter.roles.toggled(role.id))) } }
            HorizontalDivider(color = noxxie.line)
            store.channels[server.id].orEmpty().forEach { channel ->
                CheckRow(channel.name, channel.id in filter.channels, leading = {
                    Icon(if (channel.private) Icons.Rounded.Lock else if (channel.type == ChannelType.VOICE) Icons.AutoMirrored.Rounded.VolumeUp else Icons.Rounded.Tag, if (channel.private) "Canal privado" else null, Modifier.size(24.dp), noxxie.subtle)
                }) { onChange(filter.copy(channels = filter.channels.toggled(channel.id))) }
            }
        }
        FilterTest(server.id, filter)
    }
}

@Composable
private fun TermList(title: String, placeholder: String, help: String, invalid: String, terms: List<String>, parse: (String) -> String?, same: (String, String) -> Boolean, keyboard: KeyboardType = KeyboardType.Text, onChange: (List<String>) -> Unit) {
    var text by rememberSaveable { mutableStateOf("") }
    var error by remember { mutableStateOf<String?>(null) }
    fun add() {
        val term = parse(text)
        error = when {
            term == null -> invalid
            terms.any { same(it, term) } -> "“$term” já está na lista."
            terms.size >= ServerFilter.MAX_ITEMS -> "A lista já tem o máximo de ${ServerFilter.MAX_ITEMS}."
            else -> { onChange(terms + term); text = ""; null }
        }
    }
    Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
        Text(if (terms.isEmpty()) title else "$title · ${terms.size}", color = noxxie.brandText, style = MaterialTheme.typography.titleSmall)
        OutlinedTextField(
            text, { text = it; error = null }, Modifier.fillMaxWidth().semantics { contentDescription = title }, placeholder = { Text(placeholder) }, singleLine = true, isError = error != null,
            supportingText = { Text(error ?: help) }, shape = MaterialTheme.shapes.medium,
            trailingIcon = { TextButton(::add, Modifier.padding(end = 4.dp), text.isNotBlank()) { Text("Adicionar") } },
            keyboardOptions = KeyboardOptions(autoCorrectEnabled = false, keyboardType = keyboard, imeAction = ImeAction.Done), keyboardActions = KeyboardActions { if (text.isNotBlank()) add() },
        )
        FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            terms.forEach { term -> InputChip(true, { onChange(terms - term) }, { Text(term) }, trailingIcon = { Icon(Icons.Rounded.Close, "Remover $term", Modifier.size(16.dp)) }) }
        }
    }
}

/** Prova uma mensagem contra as listas da tela, salvas ou não. */
@Composable
private fun FilterTest(serverId: String, filter: ServerFilter) {
    val store = LocalStore.current
    var content by rememberSaveable { mutableStateOf("") }
    var matches by remember { mutableStateOf<List<FilterMatch>?>(null) }
    var error by remember { mutableStateOf<String?>(null) }
    LaunchedEffect(content, filter.enabled, filter.words, filter.links) {
        matches = null; error = null
        if (content.isBlank() || !filter.enabled) return@LaunchedEffect
        delay(500)
        try { matches = store.api.testFilter(serverId, content, filter.words, filter.links) }
        catch (failure: CancellationException) { throw failure }
        catch (failure: Exception) { error = describe(failure) }
    }
    val found = matches
    val (result, passes) = when {
        content.isBlank() -> null to true
        !filter.enabled -> "Passa: o filtro está desligado." to true
        error != null -> error to false
        found == null -> null to true
        found.isEmpty() -> "Passa no filtro." to true
        else -> "Seria recusada: ${found.joinToString { "“${it.term}”" }} ${if (found.size == 1) "está" else "estão"} na lista." to false
    }
    Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
        Text("Testar uma mensagem", color = noxxie.brandText, style = MaterialTheme.typography.titleSmall)
        OutlinedTextField(
            content, { content = it.take(4_000) }, Modifier.fillMaxWidth().semantics { contentDescription = "Testar uma mensagem" }, placeholder = { Text("Escreva como se fosse mandar no chat") }, maxLines = 4, shape = MaterialTheme.shapes.medium,
            supportingText = { Text(result.orEmpty(), color = if (passes) noxxie.successText else noxxie.dangerText) },
        )
    }
}

@Composable
private fun TimeoutsPage(server: Server) {
    val store = LocalStore.current
    val task = rememberTask()
    val all = store.moderation.timeouts[server.id]
    val active = store.moderation.active(server.id)
    val members = store.members[server.id].orEmpty()
    Scrolling {
        Text("Quem está de castigo pode ler, mas não manda mensagens, não reage e não entra nas salas de voz até o fim do prazo. Para dar um castigo, abra o perfil da pessoa no chat ou na lista de pessoas.", color = MaterialTheme.colorScheme.onSurfaceVariant)
        if (all == null) Loading() else {
            Group(if (active.isEmpty()) "Agora" else "Agora · ${active.size}") {
                if (active.isEmpty()) Text("Ninguém está de castigo agora.", Modifier.padding(16.dp, 8.dp), noxxie.subtle)
                active.forEach { item ->
                    // Quem saiu do servidor não está mais na hierarquia: a API decide.
                    val allowed = members.firstOrNull { it.user.id == item.user.id }?.let { store.moderation.blocked(server.id, it) == null } ?: true
                    ListRow(minHeight = 72.dp) {
                        Avatar(item.user, 40.dp)
                        Column(Modifier.weight(1f)) {
                            Text(item.user.name, style = MaterialTheme.typography.bodyLarge)
                            Text("Termina ${Timeouts.until(item.expiresAt)} · faltam ${Timeouts.left(item.expiresAt, store.moderation.now)}", color = noxxie.warningText, style = MaterialTheme.typography.bodyMedium)
                            Detail(item)
                            TextButton({ task { store.moderation.end(server.id, item.user) } }, Modifier.offset(x = (-12).dp).semantics { contentDescription = "Encerrar agora o castigo de ${item.user.name}" }, allowed && !task.busy) { Text("Encerrar agora") }
                        }
                    }
                }
            }
            Group("Histórico") {
                if (all.history.isEmpty()) Text("Nenhum castigo terminou ainda.", Modifier.padding(16.dp, 8.dp), noxxie.subtle)
                all.history.forEach { item ->
                    ListRow(minHeight = 72.dp) {
                        Avatar(item.user, 40.dp)
                        Column(Modifier.weight(1f)) {
                            Text(item.user.name, style = MaterialTheme.typography.bodyLarge)
                            Detail(item)
                            Text("${longDate(item.createdAt)} · ${if (item.endedAt == null) "Terminou no prazo" else "Encerrado antes por ${item.endedBy?.name ?: "conta excluída"}"}", color = noxxie.subtle, style = MaterialTheme.typography.bodyMedium)
                        }
                    }
                }
            }
        }
        val roles = store.roles[server.id].orEmpty().filter { !it.everyone }.sortedByDescending { it.position }
        Group("Quem pode dar castigo", "Cargos com a permissão Dar castigo. Só vale para quem tem cargo abaixo de quem aplica; o dono sempre pode.") {
            if (roles.isEmpty()) Text("O servidor ainda não tem cargos.", Modifier.padding(16.dp, 8.dp), noxxie.subtle)
            roles.forEach { role ->
                val editable = !task.busy && store.can(server.id, Permission.MANAGE_ROLES) && store.below(server, role) && store.moderation.canGive(server.id)
                CheckRow(role.name, role.allows(Permission.TIMEOUT_MEMBERS), editable, { RoleDot(role) }) {
                    task { store.api.updateRole(server.id, role.id, permissions = role.permissions xor Permission.TIMEOUT_MEMBERS.bit); store.loadServer(server.id) }
                }
            }
        }
    }
}

@Composable
private fun Detail(item: ServerTimeout) =
    Text("${item.reason} · ${Timeouts.duration(item.durationSeconds)} · por ${item.by?.name ?: "conta excluída"}", color = MaterialTheme.colorScheme.onSurfaceVariant, style = MaterialTheme.typography.bodyMedium)
