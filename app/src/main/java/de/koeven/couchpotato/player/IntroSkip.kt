package de.koeven.couchpotato.player

import android.view.Gravity
import android.view.View
import android.widget.FrameLayout
import android.view.ViewGroup
import androidx.media3.common.C
import de.koeven.couchpotato.data.IntroMarks
import de.koeven.couchpotato.data.PlayItem

/**
 * Roadmap AP-4.2 – "Intro überspringen" like Netflix, bottom right; OK presses it while the
 * controls are hidden. With a learned intro it shows during the intro and jumps to its end;
 * otherwise once near the start of an episode, jumping a fixed 85 s.
 */
internal class IntroSkip(private val a: PlayerActivity, root: FrameLayout) {
    private val button = a.pillButton("Intro überspringen").apply {
        visibility = View.GONE
        setOnClickListener { skip() }
    }
    private var target = 0L
    private var shownFor = ""          // "<media index>:<start>" – each window only once
    private var hideAt = 0L

    val visible get() = button.visibility == View.VISIBLE

    init {
        root.addView(button, FrameLayout.LayoutParams(ViewGroup.LayoutParams.WRAP_CONTENT, ViewGroup.LayoutParams.WRAP_CONTENT, Gravity.BOTTOM or Gravity.END)
            .apply { setMargins(0, 0, a.dp(56), a.dp(64)) })
    }

    private fun item(): PlayItem? = a.items.getOrNull(a.player.currentMediaItemIndex)

    /** Twice a second. */
    fun update() {
        val it = item()
        val pos = a.player.currentPosition
        if (it == null || it.kind != PlayItem.KIND_EPISODE || it.seriesId == null || a.player.duration == C.TIME_UNSET ||
            a.controls?.visible == true || a.upNext.visible) { hide(); return }
        val mark = IntroMarks.learned(a, it.seriesId)
        val (from, to) = if (mark != null) (mark.from - 2_000L).coerceAtLeast(0L) to mark.to
            else 15_000L to 15_000L + 10_000L          // fixed button: shown 10 s near the start
        val inWindow = pos in from until (to - 3_000L).coerceAtLeast(from + 1)
        val win = "${a.player.currentMediaItemIndex}:$from"
        if (inWindow && shownFor != win) {
            shownFor = win
            target = mark?.to ?: (pos + IntroMarks.FIXED_JUMP_MS)
            hideAt = if (mark != null) to else System.currentTimeMillis() + 10_000L
            button.text = "Intro überspringen"
            button.visibility = View.VISIBLE
            button.requestFocus()
        } else if (visible && ((mark != null && pos >= hideAt - 3_000L) || (mark == null && System.currentTimeMillis() > hideAt) || !inWindow && mark != null)) {
            hide()
        }
    }

    fun skip() {
        val it = item() ?: return
        val from = a.player.currentPosition
        val to = if (IntroMarks.learned(a, it.seriesId ?: return) != null) target else from + IntroMarks.FIXED_JUMP_MS
        a.player.seekTo(to)
        // a fixed jump is not "learning": only own jumps (◀▶, timeline) teach where the intro is
        hide()
    }

    /** From the controls: the user jumped from [from] to [to]. */
    fun userSeek(from: Long, to: Long) {
        val it = item() ?: return
        if (it.kind != PlayItem.KIND_EPISODE) return
        IntroMarks.observe(a, it.seriesId ?: return, it.key, from, to)
    }

    fun hide() {
        if (!visible) return
        val hadFocus = button.hasFocus()
        button.visibility = View.GONE
        if (hadFocus) a.playerView.requestFocus()
    }
}
