package com.mounsokdara.video_player

import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine

class EqualizerController(
    activity: FlutterActivity,
    private val engine: () -> FlutterEngine?
) {
    init {
        EqualizerHub.init(activity)
    }

    fun audioSessionId(): Int {
        val own = com.mounsokdara.video_player.engine.PlayerHolder.player?.audioSessionId() ?: 0
        if (own > 0) return own
        val exo = findExoPlayer() ?: return 0
        return try {
            val m = exo.javaClass.methods.firstOrNull { it.name == "getAudioSessionId" && it.parameterCount == 0 }
            (m?.invoke(exo) as? Number)?.toInt() ?: 0
        } catch (_: Throwable) {
            0
        }
    }

    /** Closing a screen must not switch the sound effect off, so this only frees it when no player is left. */
    fun release() {
        EqualizerHub.releaseIfIdle()
    }

    fun apply(
        enabled: Boolean,
        bands: List<Int>,
        bassOn: Boolean,
        bass: Int,
        surroundOn: Boolean,
        surround: Int,
    ) {
        EqualizerHub.apply(enabled, bands, bassOn, bass, surroundOn, surround, audioSessionId())
    }

    fun setStereoVolume(left: Float, right: Float) {
        val l = left.coerceIn(0f, 1f)
        val r = right.coerceIn(0f, 1f)
        val own = com.mounsokdara.video_player.engine.PlayerHolder.player
        if (own != null) {
            own.setBalance(l, r)
            return
        }
        val exo = findExoPlayer() ?: return
        try {
            val two = exo.javaClass.methods.firstOrNull {
                it.name == "setVolume" && it.parameterCount == 2
            }
            if (two != null) {
                two.invoke(exo, l, r)
                return
            }
        } catch (_: Throwable) {
        }
        try {
            val one = exo.javaClass.methods.firstOrNull {
                it.name == "setVolume" && it.parameterCount == 1
            }
            one?.invoke(exo, maxOf(l, r))
        } catch (_: Throwable) {
        }
        applyAudioTrackBalance(exo, l, r)
    }

    private fun applyAudioTrackBalance(exo: Any, left: Float, right: Float) {
        try {
            val renderers = fieldValue(exo, "renderers") as? Array<*> ?: return
            for (ren in renderers) {
                if (ren == null) continue
                val sink = fieldValue(ren, "audioSink") ?: fieldValue(ren, "sink")
                val track = if (sink != null) {
                    fieldValue(sink, "audioTrack") ?: fieldValue(sink, "track")
                } else {
                    null
                }
                if (track is android.media.AudioTrack) {
                    @Suppress("DEPRECATION")
                    track.setStereoVolume(left, right)
                }
            }
        } catch (_: Throwable) {
        }
    }

    private fun findExoPlayer(): Any? {
        val engine = engine() ?: return null
        return try {
            val registry = engine.plugins
            val map = fieldValue(registry, "map") ?: fieldValue(registry, "pluginMap") ?: fieldValue(registry, "plugins")
            val plugins: Collection<Any?> = when (map) {
                is Map<*, *> -> map.values
                else -> emptyList()
            }
            for (plugin in plugins) {
                if (plugin == null) continue
                val name = plugin.javaClass.name
                if (!name.contains("videoplayer", ignoreCase = true)) continue
                val array = fieldValue(plugin, "videoPlayers") ?: continue
                val wrapper = lastSparseValue(array) ?: continue
                val exo = fieldValue(wrapper, "exoPlayer")
                    ?: fieldValue(wrapper, "player")
                    ?: fieldValue(wrapper, "exo")
                if (exo != null) return exo
            }
            null
        } catch (_: Throwable) {
            null
        }
    }

    @Suppress("DiscouragedPrivateApi")
    private fun findField(obj: Any, name: String): java.lang.reflect.Field? {
        var c: Class<*>? = obj.javaClass
        while (c != null) {
            try {
                val f = c.getDeclaredField(name)
                @Suppress("DEPRECATION")
                f.isAccessible = true
                return f
            } catch (_: NoSuchFieldException) {
                c = c.superclass
            }
        }
        return null
    }

    private fun fieldValue(obj: Any, name: String): Any? {
        return try {
            findField(obj, name)?.get(obj)
        } catch (_: Throwable) {
            null
        }
    }

    private fun lastSparseValue(array: Any): Any? {
        return try {
            val size = array.javaClass.getMethod("size").invoke(array) as Int
            if (size <= 0) return null
            array.javaClass.getMethod("valueAt", Int::class.javaPrimitiveType)
                .invoke(array, size - 1)
        } catch (_: Throwable) {
            null
        }
    }
}
