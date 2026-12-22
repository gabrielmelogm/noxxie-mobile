package dev.noxxie.api

/** Motivos que a API aceita numa denúncia, na ordem da tela. */
enum class ReportReason(val id: String) {
    SPAM("spam"), HARASSMENT("harassment"), HATE("hate"), SEXUAL("sexual"),
    MINORS("minors"), VIOLENCE("violence"), IMPERSONATION("impersonation"), OTHER("other");

    companion object { const val MAX_DETAILS = 1000 }
}
