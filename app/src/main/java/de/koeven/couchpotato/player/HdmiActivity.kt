package de.koeven.couchpotato.player

import android.app.Activity
import android.graphics.Color
import android.media.tv.TvContract
import android.media.tv.TvInputManager
import android.media.tv.TvView
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.view.Gravity
import android.view.KeyEvent
import android.view.WindowManager
import android.widget.FrameLayout
import android.widget.TextView

/**
 * Shows an HDMI input full screen – the projector's own launcher did that with its "Signalquelle"
 * button. Opening the input via the system's TV app did nothing on the HY200, so Couchpotato draws
 * it itself in a TvView. Back or Home leaves.
 */
class HdmiActivity : Activity() {
    private lateinit var tv: TvView
    private lateinit var note: TextView
    private val main = Handler(Looper.getMainLooper())
    private var inputId = ""
    private var label = "HDMI"
    private var triedSystem = false

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        inputId = intent.getStringExtra(EXTRA_INPUT).orEmpty()
        label = intent.getStringExtra(EXTRA_LABEL) ?: "HDMI"
        tv = TvView(this)
        note = TextView(this).apply {
            setTextColor(Color.WHITE); textSize = 22f
            setBackgroundColor(0xB3000000.toInt()); setPadding(40, 24, 40, 24)
        }
        setContentView(FrameLayout(this).apply {
            setBackgroundColor(Color.BLACK)
            addView(tv, FrameLayout.LayoutParams(-1, -1))
            addView(note, FrameLayout.LayoutParams(-2, -2, Gravity.BOTTOM or Gravity.START).apply { setMargins(60, 0, 0, 60) })
        })
        tv.setCallback(object : TvView.TvInputCallback() {
            override fun onConnectionFailed(id: String) = fail("Verbindung zum Eingang fehlgeschlagen")
            override fun onDisconnected(id: String) = fail("Eingang getrennt")
            override fun onVideoAvailable(id: String) { show(null) }
            override fun onVideoUnavailable(id: String, reason: Int) {
                show(when (reason) {
                    TvInputManager.VIDEO_UNAVAILABLE_REASON_TUNING -> "$label wird geöffnet …"
                    TvInputManager.VIDEO_UNAVAILABLE_REASON_WEAK_SIGNAL -> "$label: kein Signal – ist das Gerät an?"
                    else -> "$label: kein Bild ($reason)"
                }, stay = true)
            }
        })
    }

    override fun onStart() {
        super.onStart()
        show("$label wird geöffnet …", stay = true)
        runCatching { tv.tune(inputId, TvContract.buildChannelUriForPassthroughInput(inputId)) }
            .onFailure { fail(it.message ?: "Eingang lässt sich nicht öffnen") }
    }

    override fun onStop() {
        runCatching { tv.reset() }
        super.onStop()
    }

    private fun show(text: String?, stay: Boolean = false) = main.post {
        main.removeCallbacksAndMessages(HIDE)
        if (text == null) { note.text = "$label · Zurück-Taste: Couchpotato"; main.postAtTime({ note.alpha = 0f }, HIDE, android.os.SystemClock.uptimeMillis() + 4000) }
        else note.text = text
        note.alpha = 1f
        if (!stay && text != null) main.postAtTime({ note.alpha = 0f }, HIDE, android.os.SystemClock.uptimeMillis() + 4000)
    }

    /** Our own view failed: one try with the system's TV app, otherwise say why. */
    private fun fail(why: String) {
        if (!triedSystem) {
            triedSystem = true
            val uri = TvContract.buildChannelUriForPassthroughInput(inputId)
            val ok = runCatching { startActivity(android.content.Intent(android.content.Intent.ACTION_VIEW, uri)) }.isSuccess
            if (ok) { finish(); return }
        }
        show("$label: $why\nEinstellungen → System & Info → Eingang: dort die Fenster des Beamers ausprobieren", stay = true)
    }

    override fun onKeyUp(keyCode: Int, event: KeyEvent): Boolean {
        if (keyCode == KeyEvent.KEYCODE_BACK) { finish(); return true }
        return super.onKeyUp(keyCode, event)
    }

    companion object {
        const val EXTRA_INPUT = "input"
        const val EXTRA_LABEL = "label"
        private val HIDE = Any()
    }
}
