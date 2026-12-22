package dev.noxxie.android.ui

import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalUriHandler
import androidx.compose.ui.unit.dp

const val TERMS_URL = "https://noxxie.io/pt-BR/terms"
const val PRIVACY_URL = "https://noxxie.io/pt-BR/privacy"

/** Links para as páginas legais do site. */
@Composable
fun LegalLinks(modifier: Modifier = Modifier) {
    val links = LocalUriHandler.current
    FlowRow(modifier, Arrangement.Center) {
        TextButton({ links.openUri(TERMS_URL) }) { Text("Termos de Serviço") }
        TextButton({ links.openUri(PRIVACY_URL) }) { Text("Política de Privacidade") }
    }
}

/** No lugar do app enquanto a conta não aceitou os termos em vigor. Quem não aceita pode sair da conta ou excluí-la. */
@Composable
fun TermsScreen() {
    val store = LocalStore.current
    val task = rememberTask()
    var agreed by rememberSaveable { mutableStateOf(false) }
    var oldEnough by rememberSaveable { mutableStateOf(false) }
    var deleting by remember { mutableStateOf(false) }
    Column(Modifier.fillMaxSize().safeDrawingPadding().verticalScroll(rememberScrollState()).padding(24.dp), Arrangement.spacedBy(20.dp)) {
        Spacer(Modifier.height(24.dp))
        Mark(56.dp)
        Text("Antes de continuar", style = MaterialTheme.typography.headlineMedium)
        Text("Para usar o Noxxie, aceite as regras que valem para todo mundo.", color = MaterialTheme.colorScheme.onSurfaceVariant)
        Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
            listOf(
                "Assédio, ameaças e discurso de ódio não são tolerados.",
                "Conteúdo ilegal ou que explore menores leva à exclusão da conta.",
                "A equipe do Noxxie pode remover conteúdo e suspender contas que quebrem as regras.",
            ).forEach { Text("• $it") }
        }
        LegalLinks()
        Group {
            CheckRow("Li e aceito os Termos de Serviço e a Política de Privacidade.", agreed) { agreed = it }
            CheckRow("Tenho 13 anos ou mais e, se for menor de 18, tenho autorização dos meus pais ou responsáveis.", oldEnough) { oldEnough = it }
        }
        task.error?.let { Text(it, color = MaterialTheme.colorScheme.error) }
        BrandButton("Aceitar e continuar", Modifier.fillMaxWidth(), agreed && oldEnough, task.busy) { task(inline = true) { store.acceptTerms() } }
        Row(Modifier.fillMaxWidth(), Arrangement.SpaceBetween) {
            TextButton({ store.signOut() }, enabled = !task.busy) { Text("Sair da conta") }
            TextButton({ deleting = true }, enabled = !task.busy, colors = ButtonDefaults.textButtonColors(contentColor = MaterialTheme.colorScheme.error)) { Text("Excluir conta") }
        }
    }
    if (deleting) Confirm(
        "Excluir sua conta?",
        "Seu perfil, amizades, conversas diretas e os arquivos que você enviou serão apagados. Servidores em que só você está são excluídos junto. Não dá para desfazer.",
        "Excluir conta", busy = task.busy, onDismiss = { deleting = false },
    ) { deleting = false; task(inline = true) { store.deleteAccount() } }
}
