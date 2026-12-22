package dev.noxxie.android.ui

import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Modifier
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import dev.noxxie.api.*

private val ReportReason.label get() = when (this) {
    ReportReason.SPAM -> "Spam ou golpe"
    ReportReason.HARASSMENT -> "Assédio ou bullying"
    ReportReason.HATE -> "Discurso de ódio"
    ReportReason.SEXUAL -> "Conteúdo sexual indesejado"
    ReportReason.MINORS -> "Abuso ou exploração de menores"
    ReportReason.VIOLENCE -> "Violência ou ameaça"
    ReportReason.IMPERSONATION -> "Fingir ser outra pessoa"
    ReportReason.OTHER -> "Outro motivo"
}

/** Dá para denunciar: não é a própria pessoa, conta excluída nem autor que só existe no Discord. */
fun User.reportable(me: User?) = id != me?.id && !removed && discord == null

/** Denúncia de [message], ou de [user] quando ela é nula. */
@Composable
fun ReportSheet(user: User, message: ChatMessage? = null, onDismiss: () -> Unit) {
    val store = LocalStore.current
    val task = rememberTask()
    var reason by rememberSaveable { mutableStateOf<ReportReason?>(null) }
    var details by rememberSaveable { mutableStateOf("") }
    var sent by rememberSaveable { mutableStateOf(false) }
    ModalBottomSheet(onDismiss, sheetState = rememberModalBottomSheetState(true)) {
        Column(Modifier.verticalScroll(rememberScrollState()).imePadding().padding(bottom = 24.dp), Arrangement.spacedBy(12.dp)) {
            val side = Modifier.padding(horizontal = 16.dp)
            if (sent) {
                Text("Denúncia enviada. Obrigado por avisar.", side, style = MaterialTheme.typography.titleLarge)
                if (!store.isBlocked(user.id)) {
                    Text("Se quiser, bloqueie a pessoa para não receber mais nada dela.", side, MaterialTheme.colorScheme.onSurfaceVariant)
                    BlockItem(user)
                }
                BrandButton("Concluir", side.fillMaxWidth(), onClick = onDismiss)
                return@Column
            }
            Text(if (message == null) "Denunciar pessoa" else "Denunciar mensagem", side, style = MaterialTheme.typography.titleLarge)
            Text(
                listOfNotNull(user.name, message?.let { mentionText(it.content, it.mentions) }?.ifEmpty { null }).joinToString(": "),
                side, MaterialTheme.colorScheme.onSurfaceVariant, maxLines = 3, overflow = TextOverflow.Ellipsis,
            )
            Column { ReportReason.entries.forEach { option -> Choice(option.label, null, reason == option) { reason = option } } }
            OutlinedTextField(
                details, { details = it.take(ReportReason.MAX_DETAILS) }, side.fillMaxWidth(),
                label = { Text("Detalhes (opcional)") }, minLines = 2, maxLines = 6, shape = MaterialTheme.shapes.medium,
            )
            Text("A equipe do Noxxie analisa cada denúncia. A pessoa não fica sabendo quem denunciou.", side, noxxie.subtle, style = MaterialTheme.typography.bodySmall)
            task.error?.let { Text(it, side, MaterialTheme.colorScheme.error) }
            BrandButton("Enviar denúncia", side.fillMaxWidth(), reason != null, task.busy) {
                val picked = reason ?: return@BrandButton
                task(inline = true) {
                    if (message != null) store.api.reportMessage(message.channelId, message.id, picked, details) else store.api.reportUser(user.id, picked, details)
                    sent = true
                }
            }
        }
    }
}
