package dev.noxxie.android.data

import android.content.Context
import android.net.Uri
import android.util.Base64
import androidx.compose.runtime.snapshotFlow
import androidx.browser.customtabs.CustomTabsIntent
import androidx.core.net.toUri
import dev.noxxie.api.AuthSession
import dev.noxxie.api.DiscordLoginStart
import dev.noxxie.api.GoogleLogin
import dev.noxxie.api.LoginPlatform
import dev.noxxie.api.NoxxieApi
import java.io.IOException
import java.net.InetAddress
import java.net.ServerSocket
import java.net.SocketTimeoutException
import java.security.MessageDigest
import java.security.SecureRandom
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.withContext

/**
 * Login pelo navegador do sistema, como no desktop: um servidor local temporário em
 * 127.0.0.1 recebe o retorno. A API só aceita esse formato (`platform: desktop`) ou o do site.
 */
class BrowserLogin(private val context: Context, private val store: Store) {
    private val api = store.api

    suspend fun google(): AuthSession {
        val clientId = api.googleConfig().desktopClientId
            ?: throw IOException("O login com Google não está configurado neste servidor.")
        val state = random(16)
        val verifier = random(48)
        val challenge = encode(MessageDigest.getInstance("SHA-256").digest(verifier.toByteArray()))
        var redirect = ""
        val reply = roundTrip(state) { port ->
            redirect = "http://127.0.0.1:$port"
            "https://accounts.google.com/o/oauth2/v2/auth".toUri().buildUpon()
                .appendQueryParameter("client_id", clientId)
                .appendQueryParameter("redirect_uri", redirect)
                .appendQueryParameter("response_type", "code")
                .appendQueryParameter("scope", "openid email profile")
                .appendQueryParameter("state", state)
                .appendQueryParameter("code_challenge", challenge)
                .appendQueryParameter("code_challenge_method", "S256")
                .appendQueryParameter("prompt", "select_account")
                .build()
        }
        reply.getQueryParameter("error")?.let {
            throw IOException(
                if (it == "access_denied") "O login com Google foi cancelado."
                else "O Google não autorizou o login. Tente novamente.",
            )
        }
        val code = reply.getQueryParameter("code") ?: throw IOException(INVALID)
        return api.googleLogin(GoogleLogin(code, verifier, redirect, LoginPlatform.DESKTOP))
    }

    suspend fun discord(): AuthSession {
        val state = random(16)
        val reply = roundTrip(state) { port ->
            api.discordAuthStart(DiscordLoginStart(LoginPlatform.DESKTOP, state, port)).toUri()
        }
        reply.getQueryParameter("error")?.let { throw IOException(it) }
        return api.discordLogin(reply.getQueryParameter("ticket") ?: throw IOException(INVALID))
    }

    /** Abre a página e espera o navegador voltar com o mesmo [state]. */
    private suspend fun roundTrip(state: String, page: suspend (port: Int) -> Uri): Uri =
        withContext(Dispatchers.IO) {
            ServerSocket(0, 4, InetAddress.getByName("127.0.0.1")).use { server ->
                val url = page(server.localPort)
                withContext(Dispatchers.Main) {
                    CustomTabsIntent.Builder().build().launchUrl(context, url)
                    // Já aqui, com o app ainda na tela: depois o Android não deixa iniciar o serviço.
                    LoginService.start(context)
                }
                val reply = try { coroutineScope { receive(server, state) { ensureActive() } } }
                finally { LoginService.stop(context) }
                // A página reabre o app. Só continua com ele na tela: em segundo plano o
                // Android pode cortar a rede, e o código do login só vale uma vez.
                snapshotFlow { store.foreground }.first { it }
                reply
            }
        }

    private fun receive(server: ServerSocket, state: String, checkActive: () -> Unit): Uri {
        val deadline = System.currentTimeMillis() + TIMEOUT_MS
        server.soTimeout = 500 // Acorda para perceber um cancelamento.
        while (System.currentTimeMillis() < deadline) {
            checkActive()
            val socket = try { server.accept() } catch (_: SocketTimeoutException) { continue }
            val reply = runCatching {
                socket.use {
                    it.soTimeout = 2_000
                    val request = it.getInputStream().bufferedReader()
                    val line = request.readLine().orEmpty()
                    // Lê o pedido todo: fechar com dados por ler faz o navegador mostrar erro.
                    while (!request.readLine().isNullOrEmpty()) Unit
                    val uri = "http://127.0.0.1${line.split(' ').getOrElse(1) { "/" }}".toUri()
                    it.getOutputStream().write(PAGE.toByteArray())
                    uri
                }
            }.getOrNull()
            // Pedidos de favicon, ou de outro app do aparelho, não têm o state certo.
            if (reply?.getQueryParameter("state") == state) return reply
        }
        throw IOException("O login expirou. Tente entrar novamente.")
    }

    private fun random(bytes: Int) = encode(ByteArray(bytes).also { SecureRandom().nextBytes(it) })
    private fun encode(bytes: ByteArray) =
        Base64.encodeToString(bytes, Base64.URL_SAFE or Base64.NO_PADDING or Base64.NO_WRAP)

    private companion object {
        const val TIMEOUT_MS = 5 * 60_000L
        const val INVALID = "Resposta de login inválida. Tente novamente."
        /** O Android não deixa um app em segundo plano voltar sozinho: quem chama é o navegador. */
        val PAGE = """
            HTTP/1.1 200 OK
            Content-Type: text/html; charset=utf-8
            Connection: close

            <!doctype html><meta name="viewport" content="width=device-width"><title>Noxxie</title>
            <body style="margin:0;height:100vh;display:grid;place-content:center;justify-items:center;gap:24px;font:600 18px sans-serif;background:#1b1b1b;color:#f5f5f2">
            Login concluído.<a href="noxxie://login" style="padding:16px 28px;border-radius:99px;background:#d4f542;color:#1b1b1b;text-decoration:none">Voltar para o Noxxie</a>
            <script>location.href = "noxxie://login"</script>
        """.trimIndent().replace("\n", "\r\n")
    }
}
