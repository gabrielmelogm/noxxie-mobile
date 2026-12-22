package dev.noxxie.android.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.*
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import dev.noxxie.api.User

/** Quem a pessoa bloqueou, com o desbloqueio. */
@Composable
fun BlockedPeopleScreen() {
    val store = LocalStore.current
    val task = rememberTask()
    LaunchedEffect(Unit) { store.refreshBlocks() }
    Screen("Pessoas bloqueadas") {
        if (store.blocked.isEmpty()) Empty(Icons.Rounded.Block, "Você não bloqueou ninguém.")
        else Scrolling {
            Group {
                store.blocked.forEach { person ->
                    Item(person.user.name, "Desde ${longDate(person.createdAt)}", leading = { Avatar(person.user, 40.dp) }, trailing = {
                        TextButton({ task { store.setBlocked(person.user, false) } }, enabled = !task.busy) { Text("Desbloquear") }
                    })
                }
            }
        }
    }
}

/** Linha de bloquear, com confirmação, ou de desbloquear. */
@Composable
fun BlockItem(user: User, onChanged: () -> Unit = {}) {
    val store = LocalStore.current
    val task = rememberTask()
    var confirming by remember { mutableStateOf(false) }
    if (store.isBlocked(user.id)) Item("Desbloquear", icon = Icons.Rounded.CheckCircle) { task { store.setBlocked(user, false); onChanged() } }
    else Item("Bloquear", icon = Icons.Rounded.Block, danger = true) { confirming = true }
    if (confirming) Confirm(
        "Bloquear ${user.name}?",
        "Vocês deixam de ser amigos e não podem trocar mensagens diretas, pedir amizade nem se chamar. As mensagens dessa pessoa ficam ocultas nos canais. Ela não é avisada.",
        "Bloquear", busy = task.busy, onDismiss = { confirming = false },
    ) { task { store.setBlocked(user, true); confirming = false; onChanged() } }
}

/** No lugar do campo de mensagem, na conversa com quem foi bloqueado. */
@Composable
fun BlockedNotice(user: User) {
    val store = LocalStore.current
    val task = rememberTask()
    Column(Modifier.fillMaxWidth().background(MaterialTheme.colorScheme.background).navigationBarsPadding().padding(16.dp), horizontalAlignment = Alignment.CenterHorizontally) {
        Text("Você bloqueou ${user.name}. Desbloqueie para conversar.", color = noxxie.subtle, textAlign = TextAlign.Center, style = MaterialTheme.typography.bodyMedium)
        TextButton({ task { store.setBlocked(user, false) } }, enabled = !task.busy) { Text("Desbloquear") }
    }
}

/** Uma linha no lugar da mensagem de quem foi bloqueado, até a pessoa pedir para ver. */
@Composable
fun HiddenMessage(onShow: () -> Unit) = Row(Modifier.fillMaxWidth().padding(horizontal = 20.dp), verticalAlignment = Alignment.CenterVertically) {
    Icon(Icons.Rounded.VisibilityOff, null, Modifier.size(16.dp), noxxie.subtle)
    Text("Mensagem de alguém que você bloqueou.", Modifier.weight(1f, false).padding(start = 8.dp), noxxie.subtle, style = MaterialTheme.typography.bodySmall)
    TextButton(onShow) { Text("Mostrar") }
}
