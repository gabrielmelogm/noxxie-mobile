package dev.noxxie.api

import java.text.NumberFormat
import java.util.Currency
import java.util.Locale
import kotlinx.serialization.Serializable

// Plano Pro e configuração remota (`GET /config`). Os números aqui são só os padrões
// da API, usados quando o servidor ainda não manda a configuração.

/** O que um plano permite. Campo que falta fica com o padrão grátis. */
@Serializable
data class PlanLimits(
    /** Altura máxima da tela compartilhada: 360, 720 ou 1080. */
    val screenMaxHeight: Int = 720,
    /** 30 ou 60. */
    val screenMaxFps: Int = 30,
    val storageBytes: Long = 524_288_000,
    /** Pessoas por sala nos servidores de quem tem o plano. */
    val roomCapacity: Int = 10,
    /** Telas compartilhadas ao mesmo tempo por sala. */
    val roomScreens: Int = 2,
) {
    companion object {
        val FREE = PlanLimits()
        val PRO = PlanLimits(1080, 60, 5_368_709_120, 20, 5)
    }
}

@Serializable
data class Plans(val free: PlanLimits = PlanLimits.FREE, val pro: PlanLimits = PlanLimits.PRO)

/** Preço do Pro, editado pelo admin. Sem pagamento por ora ([checkoutAvailable]). */
@Serializable
data class Pricing(
    val priceCents: Int = 500,
    val currency: String = "BRL",
    val periodDays: Int = 30,
    val checkoutAvailable: Boolean = false,
    /** Pro grátis enquanto durar a versão beta (`POST /me/pro/trial`). */
    val betaFree: Boolean = true,
) {
    /** "R$ 5,00", com espaço comum. */
    fun formattedPrice(locale: Locale = Locale.forLanguageTag("pt-BR")): String =
        NumberFormat.getCurrencyInstance(locale).apply { runCatching { currency = Currency.getInstance(this@Pricing.currency) } }
            .format(priceCents / 100.0).replace('\u00A0', ' ').replace('\u202F', ' ')

    /** "a cada 30 dias". */
    val period get() = if (periodDays == 1) "a cada dia" else "a cada $periodDays dias"
}

/** `GET /config`. Servidores sem preço ainda mandam só `plans`. */
@Serializable
data class AppConfig(val plans: Plans = Plans(), val pricing: Pricing = Pricing())

/** Onde o selo Pro aparece para as outras pessoas. */
enum class ProBadgePlace(val id: String) {
    PROFILE("profile"), MESSAGES("messages"), MEMBERS("members");

    companion object {
        /** Só os lugares conhecidos, sem repetir, na ordem fixa da API. */
        fun normalized(places: Iterable<ProBadgePlace>): List<ProBadgePlace> = entries.filter { it in places.toSet() }
    }
}

/** Plano em vigor da própria conta (servidor antigo: grátis). */
val User.isPro get() = plan == "pro"

/** Pro ativado de graça durante a versão beta. */
val User.hasBetaPro get() = isPro && proSource == "beta"

/** Lugares escolhidos para o selo. Sem o campo (servidor antigo), só o perfil. */
val User.badgePlaces: List<ProBadgePlace>
    get() = proBadgeIn?.let { ids -> ProBadgePlace.normalized(ProBadgePlace.entries.filter { it.id in ids }) } ?: listOf(ProBadgePlace.PROFILE)

/**
 * Se o selo aparece neste lugar. Na própria conta (com [User.plan]) usa o plano e a
 * escolha da pessoa; nas outras, o `pro` que a API só manda quando o selo está visível.
 */
fun User.showsProBadge(place: ProBadgePlace): Boolean {
    val visible = if (plan != null) isPro && showProBadge != false else pro == true
    return visible && place in badgePlaces
}

object PlanText {
    /** "Compartilhe em 1080p a 60 fps, guarde até 5 GB na nuvem e receba até 20 pessoas por sala nos seus servidores." */
    fun summary(limits: PlanLimits) =
        "Compartilhe em ${limits.screenMaxHeight}p a ${limits.screenMaxFps} fps, guarde até ${storage(limits.storageBytes)} na nuvem e receba até ${limits.roomCapacity} pessoas por sala nos seus servidores."

    /** Bytes em MB ou GB de 1024, como a API: 524288000 → "500 MB", 5368709120 → "5 GB". */
    fun storage(bytes: Long): String {
        val mib = bytes / 1_048_576.0
        fun number(value: Double) = if (value % 1.0 == 0.0) "%.0f".format(Locale.ROOT, value) else "%.1f".format(Locale.forLanguageTag("pt-BR"), value)
        return if (mib >= 1024) "${number(mib / 1024)} GB" else "${number(mib)} MB"
    }
}
