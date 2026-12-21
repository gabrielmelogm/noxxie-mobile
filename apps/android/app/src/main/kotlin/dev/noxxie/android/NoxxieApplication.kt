package dev.noxxie.android

import android.app.Application
import coil3.ImageLoader
import coil3.PlatformContext
import coil3.SingletonImageLoader
import coil3.gif.AnimatedImageDecoder
import coil3.gif.GifDecoder
import coil3.request.crossfade
import dev.noxxie.android.data.Prefs
import dev.noxxie.android.data.Push
import dev.noxxie.android.data.Store
import kotlinx.coroutines.MainScope
import kotlinx.coroutines.launch

class NoxxieApplication : Application(), SingletonImageLoader.Factory {
    lateinit var store: Store private set

    override fun onCreate() {
        super.onCreate()
        val scope = MainScope()
        val prefs = Prefs(this)
        Push.createChannels(this)
        prefs.push?.let { Push.start(this, it.client) }
        store = Store(this, prefs, scope)
        scope.launch { store.run() }
    }

    override fun newImageLoader(context: PlatformContext) = ImageLoader.Builder(context)
        .components {
            add(if (android.os.Build.VERSION.SDK_INT >= 28) AnimatedImageDecoder.Factory() else GifDecoder.Factory())
        }
        .crossfade(true)
        .build()
}
