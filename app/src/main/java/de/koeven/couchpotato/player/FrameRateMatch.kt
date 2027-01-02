package de.koeven.couchpotato.player

import android.app.Activity
import android.content.Context
import android.os.Build
import android.os.SystemClock
import androidx.media3.common.Format
import androidx.media3.exoplayer.ExoPlayer
import androidx.media3.exoplayer.video.VideoFrameMetadataListener
import kotlin.math.abs

/**
 * Roadmap AP-1.1 – the TV runs at the film's frame rate: 50 Hz for European TV and football,
 * 24 Hz for films, 60 Hz for US material. Without it a 50 fps pan judders on a 60 Hz screen.
 *
 * The rate comes from the stream (Format.frameRate) or, when a TS stream doesn't say, from the
 * frames' own timestamps. Switching makes the HDMI picture go black for a moment, so it only
 * happens after [SETTLE_MS] on the same title/channel – never while zapping – and only to a mode
 * with the same resolution. Fire OS / Android TV keep the mode only for this activity's window,
 * so the launcher goes back to its normal rate by itself.
 */
internal class FrameRateMatch(private val a: Activity, private val player: ExoPlayer) : VideoFrameMetadataListener {
    private val stamps = LongArray(SAMPLES)
    @Volatile private var n = 0
    @Volatile private var lastStamp = Long.MIN_VALUE
    @Volatile private var streamFps = 0f
    private var since = SystemClock.elapsedRealtime()
    private var applied = 0f
    private var playedMs = 0L      // time actually played since the start of this title/channel
    var measuredFps = 0f; private set     // shown in "Stream-Info"

    init { player.setVideoFrameMetadataListener(this) }

    /** New title or channel: measure again, don't switch before it settled. */
    fun reset() {
        n = 0; lastStamp = Long.MIN_VALUE; streamFps = 0f; measuredFps = 0f
        since = SystemClock.elapsedRealtime()
        playedMs = 0L
    }

    override fun onVideoFrameAboutToBeRendered(presentationTimeUs: Long, releaseTimeNs: Long, format: Format, mediaFormat: android.media.MediaFormat?) {
        if (format.frameRate > 0) streamFps = format.frameRate
        if (n >= SAMPLES) return
        if (lastStamp != Long.MIN_VALUE && presentationTimeUs > lastStamp) stamps[n++] = presentationTimeUs - lastStamp
        lastStamp = presentationTimeUs
    }

    /** From the player's 0.5 s tick (main thread). */
    private var resyncAt = 0L

    fun tick() {
        if (!enabled(a)) return
        if (player.isPlaying) playedMs += 500
        // after the TV switched its rate, sound and picture can drift apart: a seek to the same
        // spot lines them up again (only films and episodes – live just plays on)
        if (resyncAt > 0 && SystemClock.elapsedRealtime() >= resyncAt) {
            resyncAt = 0
            if (!player.isCurrentMediaItemLive && player.isCurrentMediaItemSeekable) player.seekTo(player.currentPosition)
        }
        if (measuredFps == 0f) measuredFps = when {
            streamFps > 0 -> snap(streamFps)
            n >= SAMPLES -> stamps.sorted()[SAMPLES / 2].takeIf { it > 0 }?.let { snap(1_000_000f / it) } ?: 0f
            else -> 0f
        }
        if (measuredFps == 0f || measuredFps == applied) return
        if (SystemClock.elapsedRealtime() - since < SETTLE_MS) return
        // the switch blacks out the picture for a moment: only right at the start, or while the
        // picture stands still anyway (paused, buffering) – never in the middle of watching, e.g.
        // right after "Play" when the film stuttered at the start and the rate wasn't known yet
        if (playedMs > LATE_MS && player.isPlaying) return
        applied = measuredFps
        if (apply(measuredFps)) resyncAt = SystemClock.elapsedRealtime() + RESYNC_MS
    }

    /** true when the TV is asked to switch. */
    private fun apply(fps: Float): Boolean {
        val display = (if (Build.VERSION.SDK_INT >= 30) a.display else null) ?: @Suppress("DEPRECATION") a.windowManager.defaultDisplay ?: return false
        val cur = display.mode
        val best = display.supportedModes
            .filter { it.physicalWidth == cur.physicalWidth && it.physicalHeight == cur.physicalHeight }
            .mapNotNull { m -> score(m.refreshRate, fps)?.let { m to it } }
            .minByOrNull { it.second }?.first ?: return false
        if (best.modeId == cur.modeId) return false
        val lp = a.window.attributes
        lp.preferredDisplayModeId = best.modeId
        a.window.attributes = lp
        return true
    }

    companion object {
        private const val SAMPLES = 90
        private const val SETTLE_MS = 5_000L
        private const val LATE_MS = 20_000L
        private const val RESYNC_MS = 3_000L
        private val RATES = floatArrayOf(23.976f, 24f, 25f, 29.97f, 30f, 50f, 59.94f, 60f)

        fun snap(fps: Float): Float = RATES.minByOrNull { abs(it - fps) }?.takeIf { abs(it - fps) < 1.5f } ?: 0f

        /** How well a display rate fits: exact = 0, twice the rate = 1, otherwise no fit (null). */
        fun score(refresh: Float, fps: Float): Float? {
            for (k in 1..2) {
                val d = abs(refresh - fps * k)
                if (d < 0.05f) return (k - 1) + d
            }
            return null
        }

        private const val PREFS = "player"
        fun enabled(c: Context) = c.getSharedPreferences(PREFS, Context.MODE_PRIVATE).getBoolean("matchFrameRate2", false)
        fun setEnabled(c: Context, on: Boolean) = c.getSharedPreferences(PREFS, Context.MODE_PRIVATE).edit().putBoolean("matchFrameRate2", on).apply()

    }
}
