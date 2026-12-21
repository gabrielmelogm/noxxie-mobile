package dev.noxxie.api

import kotlinx.serialization.json.Json

/**
 * Tolerante a versões diferentes da API: campos novos são ignorados e um valor de enum
 * desconhecido vira o padrão do campo. Nulos não são enviados; para limpar um campo num
 * PATCH, use [Change].
 */
val NoxxieJson = Json {
    ignoreUnknownKeys = true
    coerceInputValues = true
    explicitNulls = false
}

/** Campo de um PATCH: `null` não mexe nele; `Change(null)` o limpa; `Change(x)` o troca. */
data class Change<out T : Any>(val value: T?)
