package de.koeven.couchpotato.player

import android.content.Context
import androidx.media3.common.util.UnstableApi
import androidx.media3.exoplayer.DefaultLoadControl
import androidx.media3.exoplayer.LoadControl

/**
 * Roadmap AP-4.3 – playback options for people who want to tune: buffer for live and for films
 * separately, falling back to another (software) decoder when the hardware one fails, and
 * tunneling for 4K/HDR (smoother on some sticks, but no Sonos sound while it's on).
 * All only on this device (prefs "player"), defaults = how it played so far.
 */
object PlaybackOptions {
    private const val PREFS = "player"
    private fun p(c: Context) = c.getSharedPreferences(PREFS, Context.MODE_PRIVATE)

    /** Live buffer: 0 = normal (as before), 1 = more (fewer stalls, a few seconds later), 2 = a lot. */
    val LIVE_LABELS = listOf("Normal", "Mehr", "Viel")
    fun liveBuffer(c: Context) = p(c).getInt("liveBuffer", 0).coerceIn(0, 2)
    fun setLiveBuffer(c: Context, v: Int) = p(c).edit().putInt("liveBuffer", v.coerceIn(0, 2)).apply()

    /** Film buffer: 0 = normal (3 min / 64 MB), 1 = small (old sticks with little memory), 2 = big (5 min / 128 MB). */
    val VOD_LABELS = listOf("Normal", "Klein", "Groß")
    fun vodBuffer(c: Context) = p(c).getInt("vodBuffer", 0).coerceIn(0, 2)
    fun setVodBuffer(c: Context, v: Int) = p(c).edit().putInt("vodBuffer", v.coerceIn(0, 2)).apply()

    fun decoderFallback(c: Context) = p(c).getBoolean("decoderFallback", true)
    fun setDecoderFallback(c: Context, on: Boolean) = p(c).edit().putBoolean("decoderFallback", on).apply()

    fun tunneling(c: Context) = p(c).getBoolean("tunneling", false)
    fun setTunneling(c: Context, on: Boolean) = p(c).edit().putBoolean("tunneling", on).apply()

    @UnstableApi
    fun loadControl(c: Context, live: Boolean): LoadControl {
        val b = DefaultLoadControl.Builder()
        if (live) {
            when (liveBuffer(c)) {
                1 -> b.setBufferDurationsMs(30_000, 60_000, 5_000, 8_000)
                2 -> b.setBufferDurationsMs(60_000, 120_000, 10_000, 15_000)
                else -> return DefaultLoadControl()
            }
        } else {
            // the read-ahead lives in the app's memory: never more than a third of what the stick allows
            val cap = (Runtime.getRuntime().maxMemory() / 3).coerceAtMost(Int.MAX_VALUE.toLong()).toInt()
            val mb = 1024 * 1024
            when (vodBuffer(c)) {
                1 -> b.setBufferDurationsMs(20_000, 60_000, 2_500, 5_000).setTargetBufferBytes(minOf(32 * mb, cap))
                2 -> b.setBufferDurationsMs(60_000, 900_000, 2_500, 5_000).setTargetBufferBytes(minOf(256 * mb, cap))
                else -> b.setBufferDurationsMs(30_000, 600_000, 2_500, 5_000).setTargetBufferBytes(minOf(128 * mb, cap))
            }
            b.setPrioritizeTimeOverSizeThresholds(false)
        }
        return b.build()
    }

    fun summary(c: Context) = buildString {
        append("Live ${LIVE_LABELS[liveBuffer(c)]} · Filme ${VOD_LABELS[vodBuffer(c)]}")
        if (tunneling(c)) append(" · Tunneling")
    }
}
