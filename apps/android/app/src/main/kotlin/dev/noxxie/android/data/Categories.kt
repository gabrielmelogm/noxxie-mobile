package dev.noxxie.android.data

import androidx.compose.runtime.mutableStateMapOf
import dev.noxxie.api.*
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Job
import kotlinx.coroutines.async
import kotlinx.coroutines.coroutineScope

/**
 * Categorias e ordem dos canais. As mudanças aparecem na hora e vão para a API uma de cada
 * vez; se ela recusar, a lista volta ao que o servidor tem.
 */
class Categories(private val store: Store) {
    val lists = mutableStateMapOf<String, List<ChannelCategory>>()
    private var pending = 0
    /** Muda a cada movimento: uma lista pedida antes dele não vale mais. */
    private var revision = 0
    private var last: Job? = null
    /** Muda ao trocar de conta: o que sobrou da anterior não conta mais. */
    private var account = 0
    /** Movimentos recusados desde que o app abriu. */
    var refused = 0; private set

    fun of(serverId: String) = lists[serverId].orEmpty()
    fun layout(serverId: String) = ChannelLayout(store.channels[serverId].orEmpty(), of(serverId))

    fun clear() { lists.clear(); last?.cancel(); last = null; pending = 0; revision++; account++ }

    /** Canais e categorias juntos, para um nunca aparecer sem o outro. */
    suspend fun load(serverId: String) = coroutineScope {
        if (pending > 0) return@coroutineScope
        val started = revision
        val found = async { loadCategories(serverId) }
        val channels = store.api.channels(serverId)
        val categories = found.await()
        // Alguém moveu algo enquanto carregava: a lista é pedida de novo depois do envio.
        if (started != revision) return@coroutineScope
        if (categories != null) lists[serverId] = categories
        store.channels[serverId] = channels
    }

    /** Vazio numa instância antiga, sem categorias; null quando não deu para saber: ficam as de antes. */
    private suspend fun loadCategories(serverId: String): List<ChannelCategory>? =
        try { store.api.categories(serverId) }
        catch (error: CancellationException) { throw error }
        catch (error: Exception) { if (error is ApiException && error.status == 404) emptyList() else null }

    fun move(serverId: String, move: ChannelMove) {
        val next = layout(serverId).apply(move)
        store.channels[serverId] = next.channels
        lists[serverId] = next.categories
        val mine = account
        revision++
        pending++
        val before = last
        last = store.act {
            before?.join()
            try { store.api.moveChannel(serverId, move) }
            catch (error: CancellationException) { throw error }
            catch (error: Exception) { refused++; throw error }
            finally {
                // Confere com o servidor: outra pessoa pode ter mudado algo no meio.
                if (mine == account && --pending == 0) store.act { load(serverId) }
            }
        }
    }

    /** Espera o que ainda está indo para a API. */
    suspend fun settled() { last?.join() }

    fun collapse(category: ChannelCategory, collapsed: Boolean) {
        show(category.serverId, category.id, collapsed)
        store.act {
            try { store.api.collapseCategory(category.id, collapsed) }
            catch (error: Exception) { show(category.serverId, category.id, !collapsed); throw error }
        }
    }

    fun show(serverId: String, categoryId: String, collapsed: Boolean) {
        val list = lists[serverId] ?: return
        lists[serverId] = list.map { if (it.id == categoryId) it.copy(collapsed = collapsed) else it }
    }
}
