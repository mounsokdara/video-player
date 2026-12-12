package com.mounsokdara.video_player

import android.content.Context
import android.media.audiofx.BassBoost
import android.media.audiofx.Equalizer
import android.media.audiofx.Virtualizer
import android.os.Handler
import android.os.Looper
import com.mounsokdara.video_player.engine.PlayerHolder
import java.io.File

/**
 * The one equalizer of the whole app process.
 *
 * Every screen is its own activity, so the effects cannot belong to an
 * activity: a second activity that attached its own effect to the same audio
 * session took control away from the player's effect, and closing it switched
 * the sound effect off. Here the effects and the wanted settings live in one
 * place. While the equalizer is on, a light check keeps them attached to the
 * player's current audio session and puts the settings back whenever the
 * session changed, control was lost or the effect was switched off.
 */
object EqualizerHub {
    private class Config(
        val enabled: Boolean,
        val bands: List<Int>,
        val bassOn: Boolean,
        val bass: Int,
        val surroundOn: Boolean,
        val surround: Int,
    )

    private val main = Handler(Looper.getMainLooper())
    private var appContext: Context? = null
    private var config: Config? = null
    private var needPush = false
    private var equalizer: Equalizer? = null
    private var bassBoostFx: BassBoost? = null
    private var virtualizerFx: Virtualizer? = null
    private var attachedSession = 0
    private var hintSession = 0

    private var blocked = false

    private val watcher = object : Runnable {
        override fun run() {
            val wantsOn = config?.enabled == true
            val session = reconcile()
            if (wantsOn) {
                main.postDelayed(this, if (session > 0) NativeConstants.EQ_RETRY_MS else IDLE_CHECK_MS)
            }
        }
    }

    private const val IDLE_CHECK_MS = 1500L

    private fun dirtyFile(): File? = appContext?.let { File(it.filesDir, NativeConstants.FILE_EQ_DIRTY) }

    private fun note(text: String) {
        appContext?.let { NativeCrashLog.breadcrumb(it, text) }
    }

    /** Safe to call from every activity, only the first call does anything. */
    fun init(context: Context) {
        if (appContext != null) return
        appContext = context.applicationContext
        val dirty = dirtyFile() ?: return
        if (dirty.exists()) {
            blocked = true
            try { dirty.delete() } catch (_: Exception) {}
            note("equalizer blocked after previous crash")
        }
    }

    /** The audio session the player is using right now, or the last known one. */
    fun currentSession(): Int {
        val own = PlayerHolder.player?.audioSessionId() ?: 0
        return if (own > 0) own else hintSession
    }

    fun apply(
        enabled: Boolean,
        bands: List<Int>,
        bassOn: Boolean,
        bass: Int,
        surroundOn: Boolean,
        surround: Int,
        sessionHint: Int,
    ) {
        if (sessionHint > 0) hintSession = sessionHint
        config = Config(enabled, bands.toList(), bassOn, bass, surroundOn, surround)
        needPush = true
        main.removeCallbacks(watcher)
        watcher.run()
    }

    /** Frees the effects, but only when no player is left to use them. */
    fun releaseIfIdle() {
        if (PlayerHolder.player != null) return
        main.removeCallbacks(watcher)
        freeEffects()
    }

    private fun freeEffects() {
        try { equalizer?.enabled = false } catch (_: Throwable) {}
        try { bassBoostFx?.enabled = false } catch (_: Throwable) {}
        try { virtualizerFx?.enabled = false } catch (_: Throwable) {}
        try { equalizer?.release() } catch (_: Throwable) {}
        try { bassBoostFx?.release() } catch (_: Throwable) {}
        try { virtualizerFx?.release() } catch (_: Throwable) {}
        equalizer = null
        bassBoostFx = null
        virtualizerFx = null
        attachedSession = 0
    }

    /** Brings the effects in line with the wanted settings. Returns the session it worked with. */
    private fun reconcile(): Int {
        val cfg = config ?: return 0
        if (!cfg.enabled) {
            try { equalizer?.enabled = false } catch (_: Throwable) {}
            try { bassBoostFx?.enabled = false } catch (_: Throwable) {}
            try { virtualizerFx?.enabled = false } catch (_: Throwable) {}
            needPush = false
            return 0
        }
        if (blocked) return 0
        val session = currentSession()
        if (session <= 0) return 0
        val lost = try { equalizer?.hasControl() == false } catch (_: Throwable) { true }
        if (equalizer == null || attachedSession != session || lost) {
            if (!attach(session)) return 0
            needPush = true
        }
        val drifted = try { equalizer?.enabled != true } catch (_: Throwable) { true }
        if (needPush || drifted) {
            push(cfg)
            needPush = false
        }
        return session
    }

    private fun attach(session: Int): Boolean {
        freeEffects()
        val dirty = dirtyFile()
        return try {
            dirty?.writeText("eq")
            val eq = Equalizer(0, session)
            equalizer = eq
            attachedSession = session
            try { bassBoostFx = BassBoost(0, session) } catch (_: Throwable) {}
            try { virtualizerFx = Virtualizer(0, session) } catch (_: Throwable) {}
            dirty?.delete()
            note("equalizer attached session=$session bands=${eq.numberOfBands}")
            true
        } catch (t: Throwable) {
            blocked = true
            try { dirty?.delete() } catch (_: Exception) {}
            freeEffects()
            appContext?.let {
                NativeCrashLog.write(it, "equalizer attach: ${t.message}\n${android.util.Log.getStackTraceString(t)}")
            }
            false
        }
    }

    private fun push(cfg: Config) {
        val eq = equalizer ?: return
        try {
            eq.enabled = true
            val n = eq.numberOfBands.toInt()
            val range = eq.bandLevelRange
            val low = range[0].toInt()
            val high = range[1].toInt()
            for (i in 0 until n) {
                val hz = eq.getCenterFreq(i.toShort()) / 1000
                val milli = interpolate(hz, cfg.bands).coerceIn(low, high)
                eq.setBandLevel(i.toShort(), milli.toShort())
            }
        } catch (t: Throwable) {
            note("eq bands: ${t.message}")
        }
        try {
            bassBoostFx?.setStrength(cfg.bass.coerceIn(0, NativeConstants.BASS_MAX).toShort())
            bassBoostFx?.enabled = cfg.bassOn
        } catch (_: Throwable) {
        }
        try {
            virtualizerFx?.setStrength(cfg.surround.coerceIn(0, NativeConstants.BASS_MAX).toShort())
            virtualizerFx?.enabled = cfg.surroundOn
        } catch (_: Throwable) {
        }
    }

    /** Maps the ten app bands onto the device's own band centre. */
    private fun interpolate(hz: Int, bands: List<Int>): Int {
        val hzs = NativeConstants.TEN_BAND_HZ
        val last = minOf(bands.size, hzs.size) - 1
        if (last < 0) return 0
        if (hz <= hzs[0]) return bands[0]
        if (hz >= hzs[last]) return bands[last]
        for (i in 0 until last) {
            val a = hzs[i]
            val b = hzs[i + 1]
            if (hz in a..b) {
                val t = (hz - a).toFloat() / (b - a).coerceAtLeast(1).toFloat()
                return (bands[i] + (bands[i + 1] - bands[i]) * t).toInt()
            }
        }
        return 0
    }
}
