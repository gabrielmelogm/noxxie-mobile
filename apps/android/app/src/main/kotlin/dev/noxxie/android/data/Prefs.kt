package dev.noxxie.android.data

import android.content.Context
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.Base64
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import dev.noxxie.api.NoxxieApi
import dev.noxxie.api.NoxxieJson
import dev.noxxie.api.PushClient
import java.security.KeyStore
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec
import kotlin.properties.ReadWriteProperty
import kotlin.reflect.KProperty
import kotlinx.serialization.Serializable

enum class ThemeMode(val label: String) { SYSTEM("Igual ao sistema"), LIGHT("Claro"), DARK("Escuro") }

/** Um servidor noxxie (o oficial ou um self-hosted), cada um com a própria conta. */
@Serializable
data class Instance(val url: String, val account: String? = null, val sealedToken: String? = null) {
    val host get() = url.substringAfter("://").substringBefore('/').removePrefix("api.")
    val official get() = url == NoxxieApi.DEFAULT_URL
    val signedIn get() = sealedToken != null
}

/** Este aparelho inscrito para receber notificações da instância atual. */
@Serializable
data class PushRegistration(val client: PushClient, val token: String)

/** Preferências deste aparelho. Cada uma é estado do Compose: mudar atualiza a tela. */
class Prefs(context: Context) {
    private val store = context.getSharedPreferences("noxxie", Context.MODE_PRIVATE)

    var theme by setting("theme", ThemeMode.SYSTEM, { ThemeMode.valueOf(it) }, { it.name })
    var messageSounds by flag("messageSounds", true)
    var voiceJoinNotice by flag("voiceJoinNotice", true)
    var noiseSuppression by flag("noiseSuppression", true)
    var echoCancellation by flag("echoCancellation", true)
    var autoGain by flag("autoGain", true)
    var speakerphone by flag("speakerphone", true)
    var mirrorPreview by flag("mirrorPreview", true)
    var frontCamera by flag("frontCamera", true)
    var cameraBackground by setting("cameraBackground", "none", { it }, { it })
    var instances by setting(
        "instances", listOf(Instance(NoxxieApi.DEFAULT_URL)),
        { NoxxieJson.decodeFromString<List<Instance>>(it) }, { NoxxieJson.encodeToString(it) },
    )
    var push by setting<PushRegistration?>("push", null, { NoxxieJson.decodeFromString(it) }, { NoxxieJson.encodeToString(it) })
    var currentUrl by setting("currentUrl", NoxxieApi.DEFAULT_URL, { it }, { it })

    val current get() = instances.firstOrNull { it.url == currentUrl } ?: instances.first()

    fun update(url: String, change: (Instance) -> Instance) {
        instances = instances.map { if (it.url == url) change(it) else it }
    }

    private fun flag(key: String, default: Boolean) = setting(key, default, String::toBoolean, Boolean::toString)

    private fun <T> setting(key: String, default: T, read: (String) -> T, write: (T) -> String) =
        object : ReadWriteProperty<Prefs, T> {
            private var value by mutableStateOf(
                store.getString(key, null)?.let { runCatching { read(it) }.getOrNull() } ?: default,
            )
            override fun getValue(thisRef: Prefs, property: KProperty<*>) = value
            override fun setValue(thisRef: Prefs, property: KProperty<*>, value: T) {
                this.value = value
                store.edit().putString(key, write(value)).apply()
            }
        }
}

/** Cifra o token com uma chave que nunca sai do Android Keystore. */
object Vault {
    private const val ALIAS = "noxxie.session"
    private const val IV_BYTES = 12

    private fun key(): SecretKey {
        val keys = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
        (keys.getKey(ALIAS, null) as? SecretKey)?.let { return it }
        val spec = KeyGenParameterSpec.Builder(ALIAS, KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT)
            .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
            .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
            .build()
        return KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, "AndroidKeyStore")
            .apply { init(spec) }.generateKey()
    }

    fun seal(text: String): String {
        val cipher = Cipher.getInstance("AES/GCM/NoPadding").apply { init(Cipher.ENCRYPT_MODE, key()) }
        return Base64.encodeToString(cipher.iv + cipher.doFinal(text.toByteArray()), Base64.NO_WRAP)
    }

    fun open(sealed: String): String? = runCatching {
        val bytes = Base64.decode(sealed, Base64.NO_WRAP)
        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        cipher.init(Cipher.DECRYPT_MODE, key(), GCMParameterSpec(128, bytes, 0, IV_BYTES))
        String(cipher.doFinal(bytes, IV_BYTES, bytes.size - IV_BYTES))
    }.getOrNull()
}
