package dev.noxxie.api

import kotlinx.serialization.Serializable

/** Uma pessoa da lista de bloqueados. */
@Serializable
data class BlockedPerson(val user: User, val createdAt: String)
