package dev.noxxie.android

import dev.noxxie.api.RealtimeEvent
import okhttp3.Interceptor

/** A demonstração só existe na versão de desenvolvimento. */
object Demo {
    const val AVAILABLE = false
    fun interceptor(): Interceptor? = null
    fun events(): List<RealtimeEvent> = emptyList()
}
