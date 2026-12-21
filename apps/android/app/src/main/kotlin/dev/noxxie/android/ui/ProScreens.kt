package dev.noxxie.android.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.TextUnit
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import dev.noxxie.android.data.describe
import dev.noxxie.api.*
import java.time.Instant
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.util.Locale

// Telas do Noxxie Pro (`AndroidPro` e `AndroidProProfile` do protótipo). Sem cobrança
// por ora: no beta o Pro é grátis (`POST /me/pro/trial`); fora dele, o botão avisa
// que a assinatura vem aí. Os números vêm da configuração remota (`store.config`).

/** Selo "PRO" na cor da marca. */
@Composable
fun ProBadge(size: TextUnit = 10.sp) = Text(
    "PRO", Modifier.background(Brand, CircleShape).padding(horizontal = (size.value * .6f).dp, vertical = (size.value * .2f).dp).semantics { contentDescription = "Pro" },
    OnBrand, fontSize = size, lineHeight = size * 1.2f, fontWeight = FontWeight.Black,
)

/** O paywall: o que muda, na prática, e o botão de assinar (ou o Pro grátis do beta). */
@Composable
fun ProScreen() {
    val store = LocalStore.current
    val nav = LocalNav.current
    val task = rememberTask()
    var comingSoon by remember { mutableStateOf(false) }
    var activated by rememberSaveable { mutableStateOf(false) }
    LaunchedEffect(Unit) { store.loadConfig() }
    val plans = store.config.plans
    val pricing = store.config.pricing
    val pro = store.me?.isPro == true
    Scaffold(
        topBar = {
            TopBar(title = {
                BarButton(Icons.Rounded.Close, "Fechar") { nav.popBackStack() }
                Spacer(Modifier.weight(1f))
            }) { if (!pro) CapsuleButton("Restaurar compra") { comingSoon = true } }
        },
        bottomBar = {
            Column(
                Modifier.fillMaxWidth().background(Brush.verticalGradient(0f to MaterialTheme.colorScheme.background.copy(alpha = 0f), .25f to MaterialTheme.colorScheme.background))
                    .navigationBarsPadding().padding(16.dp, 12.dp, 16.dp, 16.dp),
                Arrangement.spacedBy(8.dp),
            ) {
                when {
                    pro -> {
                        FillButton("Configurar selo no perfil", Modifier.height(56.dp)) { nav.navigate(ProBadgeRoute) { popUpTo(ProRoute) { inclusive = true } } }
                        if (activated) TextButton({ nav.popBackStack() }, Modifier.fillMaxWidth().height(48.dp)) { Text("Agora não", color = MaterialTheme.colorScheme.onSurface) }
                    }
                    pricing.betaFree -> {
                        Text("O Noxxie Pro fica grátis enquanto durar a versão beta do app.", Modifier.fillMaxWidth(), MaterialTheme.colorScheme.onSurface, fontSize = 15.sp, fontWeight = FontWeight.SemiBold, textAlign = TextAlign.Center)
                        Text("Depois do beta, ${pricing.formattedPrice()} ${pricing.period}.", Modifier.fillMaxWidth(), noxxie.subtle, fontSize = 13.sp, textAlign = TextAlign.Center)
                        FillButton("Experimente grátis", Modifier.height(56.dp), busy = task.busy) { task { store.startProTrial(); activated = true } }
                    }
                    else -> {
                        Text(buildPrice(pricing), Modifier.fillMaxWidth(), MaterialTheme.colorScheme.onSurfaceVariant, fontSize = 15.sp, textAlign = TextAlign.Center)
                        FillButton("Assinar Noxxie Pro", Modifier.height(56.dp)) { comingSoon = true }
                    }
                }
            }
        },
        contentWindowInsets = WindowInsets.statusBars,
    ) { padding ->
        CompositionLocalProvider(LocalBleed provides 16.dp) {
            Column(Modifier.padding(padding).fillMaxSize().verticalScroll(rememberScrollState()).padding(16.dp, 4.dp, 16.dp, 24.dp)) {
                Column(Modifier.fillMaxWidth().padding(horizontal = 8.dp), Arrangement.spacedBy(10.dp), Alignment.CenterHorizontally) {
                    Row(horizontalArrangement = Arrangement.spacedBy(10.dp), verticalAlignment = Alignment.CenterVertically) {
                        Mark(44.dp)
                        Text("Noxxie", fontSize = 38.sp, lineHeight = 44.sp, fontWeight = FontWeight.Bold)
                        ProBadge(14.sp)
                    }
                    if (pro && activated) {
                        Box(Modifier.padding(top = 8.dp).size(56.dp).background(Brand, CircleShape), Alignment.Center) { Icon(Icons.Rounded.Check, null, Modifier.size(28.dp), OnBrand) }
                        Text("Você agora é Pro", Modifier.semantics { heading() }, fontSize = 28.sp, lineHeight = 34.sp, fontWeight = FontWeight.Bold, textAlign = TextAlign.Center)
                        Text("Tudo já vale nesta conta. Escolha se o selo Pro aparece para as outras pessoas.", color = MaterialTheme.colorScheme.onSurfaceVariant, fontSize = 15.sp, lineHeight = 21.sp, textAlign = TextAlign.Center)
                    } else {
                        Text("Sua tela em alta, suas salas maiores", Modifier.padding(top = 6.dp).semantics { heading() }, fontSize = 28.sp, lineHeight = 34.sp, fontWeight = FontWeight.Bold, textAlign = TextAlign.Center)
                        Text(PlanText.summary(plans.pro), color = MaterialTheme.colorScheme.onSurfaceVariant, fontSize = 15.sp, lineHeight = 21.sp, textAlign = TextAlign.Center)
                    }
                }
                Spacer(Modifier.height(12.dp))
                Group("O que muda", "Sem o Pro, toda tela compartilhada fica em até ${plans.free.screenMaxHeight}p e fixa em ${plans.free.screenMaxFps} fps.") { Comparison(plans) }
                Spacer(Modifier.height(12.dp))
                Group("Na prática") {
                    ListRow(minHeight = 68.dp) { Tile(Icons.Rounded.DesktopWindows, brand = true); RowText("Tela mais nítida e fluida", "Código, planilhas e jogos legíveis para quem assiste") }
                    val times = (plans.pro.storageBytes / plans.free.storageBytes.coerceAtLeast(1)).toInt()
                    ListRow(minHeight = 68.dp) { Tile(Icons.Rounded.Cloud); RowText(if (times > 1) "$times× mais espaço" else "Mais espaço", "Arquivos, imagens e áudios enviados nas conversas") }
                    ListRow(minHeight = 68.dp) { Tile(Icons.Rounded.Groups); RowText("Salas maiores", "Vale para todas as salas dos servidores que você criou") }
                }
                Text(
                    if (pricing.betaFree) "Durante o beta não há cobrança. Quando a assinatura chegar, ela renova a cada ${pricing.periodDays} dias, contados da data da contratação."
                    else "A assinatura renova a cada ${pricing.periodDays} dias, contados da data da contratação, até você cancelar.",
                    Modifier.fillMaxWidth().padding(top = 24.dp), noxxie.subtle, style = MaterialTheme.typography.bodySmall, textAlign = TextAlign.Center,
                )
            }
        }
    }
    if (comingSoon) AlertDialog({ comingSoon = false }, { TextButton({ comingSoon = false }) { Text("OK") } }, title = { Text("Noxxie Pro") }, text = { Text("A assinatura chega em breve.") })
}

private fun buildPrice(pricing: Pricing) = "${pricing.formattedPrice()} ${pricing.period} · cancele quando quiser"

/** Tabela Recurso | Grátis | Pro, com a coluna Pro destacada. */
@Composable
private fun Comparison(plans: Plans) {
    val rows = listOf(
        Triple("Resolução da tela compartilhada", "${plans.free.screenMaxHeight}p", "${plans.pro.screenMaxHeight}p"),
        Triple("Quadros por segundo", "${plans.free.screenMaxFps} fps", "${plans.pro.screenMaxFps} fps"),
        Triple("Armazenamento na nuvem", PlanText.storage(plans.free.storageBytes), PlanText.storage(plans.pro.storageBytes)),
        Triple("Pessoas por sala nos servidores que você criou", "${plans.free.roomCapacity}", "Até ${plans.pro.roomCapacity}"),
        Triple("Telas compartilhadas ao mesmo tempo por sala", "${plans.free.roomScreens}", "Até ${plans.pro.roomScreens}"),
        Triple("Selo Pro no perfil", "—", "Opcional"),
    )
    Box(Modifier.height(IntrinsicSize.Min)) {
        Box(Modifier.align(Alignment.TopEnd).width(76.dp).fillMaxHeight().background(noxxie.brandSoft))
        Column {
            Row(Modifier.heightIn(min = 44.dp), verticalAlignment = Alignment.CenterVertically) {
                Text("Recurso", Modifier.weight(1f).padding(start = 16.dp, end = 8.dp), noxxie.subtle, fontSize = 13.sp)
                Text("Grátis", Modifier.width(76.dp), noxxie.subtle, fontSize = 13.sp, fontWeight = FontWeight.SemiBold, textAlign = TextAlign.Center)
                Text("Pro", Modifier.width(76.dp), noxxie.brandText, fontSize = 13.sp, fontWeight = FontWeight.Bold, textAlign = TextAlign.Center)
            }
            rows.forEach { (title, free, pro) ->
                Box(Modifier.padding(start = 16.dp).fillMaxWidth().height(1.dp).background(noxxie.line))
                Row(Modifier.heightIn(min = 52.dp).semantics(mergeDescendants = true) {}, verticalAlignment = Alignment.CenterVertically) {
                    Text(title, Modifier.weight(1f).padding(start = 16.dp, end = 8.dp, top = 12.dp, bottom = 12.dp), fontSize = 15.sp, lineHeight = 20.sp)
                    Text(free, Modifier.width(76.dp), noxxie.subtle, fontSize = 15.sp, textAlign = TextAlign.Center)
                    Text(pro, Modifier.width(76.dp), fontSize = if (pro.length > 8) 12.sp else 15.sp, fontWeight = FontWeight.Bold, textAlign = TextAlign.Center)
                }
            }
        }
    }
}

/** "Noxxie Pro" de quem assina: prévia do selo, onde ele aparece e a assinatura. */
@Composable
fun ProBadgeScreen() {
    val store = LocalStore.current
    val nav = LocalNav.current
    val me = store.me ?: return Loading()
    var comingSoon by remember { mutableStateOf(false) }
    LaunchedEffect(Unit) { store.loadConfig() }
    val pricing = store.config.pricing
    val show = me.showProBadge != false
    Screen("Noxxie Pro") {
        Scrolling(spacing = 8.dp) {
            Group("Como os outros veem você", if (!show) "Ninguém vê que você é Pro. Os recursos continuam funcionando normalmente." else null) {
                Column(Modifier.padding(horizontal = 16.dp), Arrangement.spacedBy(12.dp)) {
                    // Perfil.
                    Column(Modifier.fillMaxWidth().clip(RoundedCornerShape(16.dp)).background(MaterialTheme.colorScheme.surfaceContainer)) {
                        Banner(me, Modifier.fillMaxWidth().height(80.dp))
                        Column(Modifier.pullUp(36.dp).padding(start = 16.dp, end = 16.dp, bottom = 16.dp), Arrangement.spacedBy(8.dp)) {
                            Box(Modifier.background(MaterialTheme.colorScheme.surfaceContainer, CircleShape).padding(4.dp)) { Avatar(me, 72.dp, store.status) }
                            Row(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically) {
                                Text(me.name, Modifier.weight(1f, false), fontSize = 22.sp, lineHeight = 28.sp, fontWeight = FontWeight.Bold, maxLines = 1, overflow = TextOverflow.Ellipsis)
                                if (me.showsProBadge(ProBadgePlace.PROFILE)) ProBadge(11.sp)
                            }
                            if (me.pronouns.isNotEmpty()) Text(me.pronouns, color = noxxie.subtle, fontSize = 15.sp)
                        }
                    }
                    // Mensagem e lista de pessoas.
                    Column(Modifier.fillMaxWidth().clip(RoundedCornerShape(16.dp)).background(MaterialTheme.colorScheme.surfaceContainer).padding(16.dp, 12.dp), Arrangement.spacedBy(10.dp)) {
                        Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                            Avatar(me, 32.dp)
                            Column {
                                Row(horizontalArrangement = Arrangement.spacedBy(6.dp), verticalAlignment = Alignment.CenterVertically) {
                                    Text(me.name, fontSize = 15.sp, fontWeight = FontWeight.Bold, maxLines = 1)
                                    if (me.showsProBadge(ProBadgePlace.MESSAGES)) ProBadge(9.sp)
                                    Text("09:25", color = noxxie.subtle, fontSize = 12.sp)
                                }
                                Text("Bom dia! Entro na sala às 10h.", fontSize = 15.sp, lineHeight = 21.sp)
                            }
                        }
                        Box(Modifier.fillMaxWidth().height(1.dp).background(noxxie.line))
                        Row(horizontalArrangement = Arrangement.spacedBy(10.dp), verticalAlignment = Alignment.CenterVertically) {
                            Avatar(me, 32.dp, store.status)
                            Text(me.name, fontSize = 15.sp, fontWeight = FontWeight.SemiBold, maxLines = 1)
                            if (me.showsProBadge(ProBadgePlace.MEMBERS)) ProBadge(9.sp)
                            Spacer(Modifier.weight(1f))
                            Text("Lista de pessoas", color = noxxie.subtle, fontSize = 12.sp)
                        }
                    }
                }
            }
            Group("Selo Pro") { Toggle("Mostrar selo Pro", "Outras pessoas veem que você assina", checked = show) { store.setProBadge(show = it) } }
            if (show) Group("Onde aparece") {
                listOf(ProBadgePlace.PROFILE to "No perfil", ProBadgePlace.MESSAGES to "Ao lado do nome nas mensagens", ProBadgePlace.MEMBERS to "Na lista de pessoas").forEach { (place, title) ->
                    Toggle(title, checked = place in me.badgePlaces) { on -> store.setProBadge(places = me.badgePlaces.filter { it != place } + if (on) listOf(place) else emptyList()) }
                }
            }
            Group("Assinatura", dates(me, pricing)) {
                Item("Plano", trailing = { Text(if (me.hasBetaPro) "Grátis durante o beta" else "${pricing.formattedPrice()} ${pricing.period}", color = MaterialTheme.colorScheme.onSurfaceVariant) })
                Item("Ver o que o Pro inclui") { nav.navigate(ProRoute) }
                if (!me.hasBetaPro) Item("Gerenciar assinatura", trailing = { Text("Em breve", color = noxxie.subtle) }) { comingSoon = true }
            }
        }
    }
    if (comingSoon) AlertDialog({ comingSoon = false }, { TextButton({ comingSoon = false }) { Text("OK") } }, title = { Text("Noxxie Pro") }, text = { Text("A assinatura chega em breve.") })
}

private val DATE = DateTimeFormatter.ofPattern("d 'de' MMM 'de' yyyy", Locale.forLanguageTag("pt-BR"))
private fun date(iso: String) = runCatching { DATE.format(Instant.parse(iso).atZone(ZoneId.systemDefault())) }.getOrNull()

/** "Assinado em … · renova em … (30 dias após a contratação). Se cancelar, …" */
private fun dates(me: User, pricing: Pricing): String {
    if (me.hasBetaPro) {
        val free = "Grátis enquanto durar a versão beta do app."
        return me.proSince?.let(::date)?.let { "Ativado em $it. $free" } ?: free
    }
    val parts = listOfNotNull(
        me.proSince?.let(::date)?.let { "Assinado em $it" },
        me.proUntil?.let(::date)?.let { "renova em $it (${pricing.periodDays} dias após a contratação). Se cancelar, você continua Pro até lá." } ?: "sem data para acabar.",
    )
    return parts.joinToString(" · ").replaceFirstChar { it.uppercase() }
}
