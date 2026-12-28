package dev.noxxie.android.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import dev.noxxie.api.*
import java.time.Instant
import kotlinx.coroutines.delay

/** Mantém os castigos do servidor carregados, para quem pode dar. */
@Composable
fun LoadTimeouts(serverId: String?) {
    val store = LocalStore.current
    val allowed = serverId != null && store.moderation.canGive(serverId)
    LaunchedEffect(serverId, allowed, store.attempt) { if (serverId != null) store.moderation.load(serverId) }
}

/** No perfil: o castigo atual e como encerrar, ou o botão de dar. Se a hierarquia impede, fica apagado com a explicação. */
@Composable
fun TimeoutProfile(server: Server, member: ServerMember) {
    val store = LocalStore.current
    val task = rememberTask()
    var giving by rememberSaveable { mutableStateOf(false) }
    LoadTimeouts(server.id)
    if (member.user.id == store.me?.id || member.user.removed || !store.moderation.canGive(server.id)) return
    val blocked = store.moderation.blocked(server.id, member)
    val timeout = store.moderation.of(member.user.id, server.id)
    Column(Modifier.fillMaxWidth(), Arrangement.spacedBy(8.dp)) {
        if (timeout != null) {
            Column(Modifier.fillMaxWidth().clip(MaterialTheme.shapes.medium).background(noxxie.warningSoft).padding(16.dp, 12.dp), Arrangement.spacedBy(2.dp)) {
                Text("De castigo até ${Timeouts.until(timeout.expiresAt)} (faltam ${Timeouts.left(timeout.expiresAt, store.moderation.now)})", color = noxxie.warningText, style = MaterialTheme.typography.titleSmall)
                Text("Motivo: ${timeout.reason} · por ${timeout.by?.name ?: "conta excluída"}", color = noxxie.warningText, style = MaterialTheme.typography.bodyMedium)
            }
            OutlinedButton({ task { store.moderation.end(server.id, member.user) } }, Modifier.fillMaxWidth().heightIn(min = 52.dp), blocked == null && !task.busy) { Text("Encerrar castigo agora") }
        } else {
            OutlinedButton({ giving = true }, Modifier.fillMaxWidth().heightIn(min = 52.dp), blocked == null, colors = ButtonDefaults.outlinedButtonColors(contentColor = noxxie.dangerText)) {
                Icon(Icons.Rounded.Timer, null, Modifier.padding(end = 12.dp).size(20.dp))
                Column(Modifier.weight(1f)) {
                    Text("Dar castigo")
                    Text("Sem mensagens, reações e salas de voz por um tempo", style = MaterialTheme.typography.bodySmall)
                }
            }
        }
        if (blocked != null) Text("$blocked Só dá para castigar quem tem cargo abaixo do seu.", color = noxxie.subtle, style = MaterialTheme.typography.bodySmall)
    }
    if (giving) TimeoutSheet(server.id, member.user) { giving = false }
}

@Composable
fun TimeoutSheet(serverId: String, user: User, onDismiss: () -> Unit) {
    val store = LocalStore.current
    val task = rememberTask()
    var seconds by rememberSaveable { mutableIntStateOf(3_600) }
    var reason by rememberSaveable { mutableStateOf("") }
    val now by produceState(Instant.now()) { while (true) { delay(10_000); value = Instant.now() } }
    val valid = Timeouts.reason(reason)
    ModalBottomSheet(onDismiss, sheetState = rememberModalBottomSheetState(true)) {
        Column(Modifier.verticalScroll(rememberScrollState()).imePadding().padding(16.dp, 0.dp, 16.dp, 24.dp), Arrangement.spacedBy(12.dp)) {
            Text("Castigo a ${user.name}", style = MaterialTheme.typography.titleLarge)
            Text("${user.name} continua no servidor e pode ler, mas não pode mandar mensagens, reagir nem entrar nas salas de voz. Se estiver numa sala, sai dela.", color = MaterialTheme.colorScheme.onSurfaceVariant, style = MaterialTheme.typography.bodyMedium)
            Text("Duração", style = MaterialTheme.typography.titleSmall)
            Timeouts.DURATIONS.chunked(3).forEach { line ->
                Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    line.forEach { (value, label) ->
                        val chosen = value == seconds
                        Box(
                            Modifier.weight(1f).heightIn(min = 48.dp).clip(MaterialTheme.shapes.medium).background(if (chosen) noxxie.brandSoft else MaterialTheme.colorScheme.surfaceContainerHighest)
                                .then(if (chosen) Modifier.border(2.dp, noxxie.brandText, MaterialTheme.shapes.medium) else Modifier)
                                .selectable(chosen, role = androidx.compose.ui.semantics.Role.RadioButton) { seconds = value }.padding(4.dp), Alignment.Center,
                        ) { Text(label, color = if (chosen) noxxie.brandText else MaterialTheme.colorScheme.onSurface, style = MaterialTheme.typography.labelLarge, textAlign = TextAlign.Center) }
                    }
                }
            }
            Text("Termina ${Timeouts.until(now.plusSeconds(seconds.toLong()), now)}.", color = noxxie.subtle, style = MaterialTheme.typography.bodySmall)
            OutlinedTextField(
                reason, { if (it.codePointCount(0, it.length) <= Timeouts.MAX_REASON) reason = it }, Modifier.fillMaxWidth(), label = { Text("Motivo") }, placeholder = { Text("Ex.: ofensas no #geral") }, minLines = 2,
                supportingText = { Text("Obrigatório. ${user.name} vê o motivo no aviso, e ele fica registrado para a moderação.") }, shape = MaterialTheme.shapes.medium,
            )
            // O aviso da barra inferior ficaria atrás da folha.
            task.error?.let { Text(it, color = MaterialTheme.colorScheme.error, style = MaterialTheme.typography.bodyMedium) }
            FillButton("Dar castigo de ${Timeouts.duration(seconds)}", enabled = valid != null, busy = task.busy, danger = true) {
                if (valid != null) task(inline = true) { store.moderation.give(serverId, user, seconds, valid); onDismiss() }
            }
        }
    }
}

/** Ao lado do nome nas mensagens, para quem pode dar castigo. */
@Composable
fun TimeoutPill(userId: String, serverId: String?) {
    val store = LocalStore.current
    val timeout = store.moderation.of(userId, serverId) ?: return
    Text("de castigo · ${Timeouts.left(timeout.expiresAt, store.moderation.now)}", Modifier.background(noxxie.warningSoft, androidx.compose.foundation.shape.CircleShape).padding(8.dp, 1.dp), noxxie.warningText, style = MaterialTheme.typography.labelSmall, maxLines = 1)
}

/** No lugar do campo de mensagem, enquanto a pessoa está de castigo. */
@Composable
fun TimedOutNotice(timeout: OwnTimeout) {
    val store = LocalStore.current
    Row(Modifier.fillMaxWidth().background(MaterialTheme.colorScheme.background).navigationBarsPadding().padding(16.dp, 12.dp), Arrangement.spacedBy(12.dp)) {
        Icon(Icons.Rounded.Timer, null, Modifier.size(22.dp), noxxie.warningText)
        Column(Modifier.weight(1f), Arrangement.spacedBy(2.dp)) {
            Text("De castigo até ${Timeouts.until(timeout.expiresAt)}", fontWeight = FontWeight.Bold, style = MaterialTheme.typography.bodyLarge)
            Text("Faltam ${Timeouts.left(timeout.expiresAt, store.moderation.now)}. Motivo: ${timeout.reason}. Até lá você pode ler, mas não pode mandar mensagens, reagir nem entrar nas salas de voz.", color = MaterialTheme.colorScheme.onSurfaceVariant, style = MaterialTheme.typography.bodyMedium)
        }
    }
}

/** Acima do campo, com o texto que o filtro do servidor recusou de volta nele. */
@Composable
fun RefusedNotice(match: FilterMatch, server: String, edit: Boolean) = Row(
    Modifier.fillMaxWidth().padding(bottom = 8.dp).clip(MaterialTheme.shapes.medium).background(MaterialTheme.colorScheme.errorContainer).padding(12.dp), Arrangement.spacedBy(10.dp),
) {
    val color = MaterialTheme.colorScheme.onErrorContainer
    Icon(Icons.Rounded.GppMaybe, null, Modifier.size(20.dp), color)
    Column(Modifier.weight(1f)) {
        Text(if (edit) "Não salvamos a edição: foi recusada pelas regras do servidor." else "Mensagem não enviada: foi recusada pelas regras do servidor.", color = color, style = MaterialTheme.typography.titleSmall)
        Text("${match.why(server)} ${if (edit) "A mensagem continua como estava." else "Ajuste o texto e envie de novo."}", color = color, style = MaterialTheme.typography.bodyMedium)
    }
}
