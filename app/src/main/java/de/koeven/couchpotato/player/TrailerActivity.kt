package de.koeven.couchpotato.player

import android.annotation.SuppressLint
import android.app.Activity
import android.content.Context
import android.content.Intent
import android.graphics.Color
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.view.KeyEvent
import android.view.WindowManager
import android.webkit.JavascriptInterface
import android.webkit.WebChromeClient
import android.webkit.WebView
import org.json.JSONObject

/**
 * Plays a trailer inside Couchpotato with the official YouTube player (docs/player/trailer.html, the
 * same page the iPhone and Samsung use). The page gets its GitHub Pages address as base URL, so
 * YouTube sees a referrer. If the video may not be embedded or nothing plays, the YouTube app opens.
 * OK / ⏯ pause, ◀ ▶ (and ⏪ ⏩) jump 10 s, Back closes.
 */
class TrailerActivity : Activity() {
    private lateinit var web: WebView
    private val main = Handler(Looper.getMainLooper())
    private var id = ""
    private var started = false
    private var done = false

    @SuppressLint("SetJavaScriptEnabled")
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        id = intent.getStringExtra(EXTRA_ID).orEmpty()
        val title = intent.getStringExtra(EXTRA_TITLE).orEmpty()
        web = WebView(this).apply {
            setBackgroundColor(Color.BLACK)
            isFocusable = false              // keys stay with the activity, the page is driven by cmd()
            isFocusableInTouchMode = false
            settings.javaScriptEnabled = true
            settings.domStorageEnabled = true
            settings.mediaPlaybackRequiresUserGesture = false
            webChromeClient = WebChromeClient()
            addJavascriptInterface(Bridge(), "CP")
        }
        setContentView(web)
        val start = JSONObject().put("id", id).put("title", title).put("controls", 0)
        val html = runCatching { assets.open("trailer.html").bufferedReader().use { it.readText() } }.getOrNull()
        if (html == null) { fallback(); return }
        web.loadDataWithBaseURL(BASE, html.replace("/*CP_INIT*/", "window.CP_START=$start;"), "text/html", "utf-8", null)
        // nothing playing after a while (old WebView, blocked network …) → YouTube app instead
        main.postDelayed({ if (!started) fallback() }, 20_000)
    }

    private inner class Bridge {
        @JavascriptInterface
        fun event(json: String) {
            val ev = runCatching { JSONObject(json).optString("ev") }.getOrNull() ?: return
            main.post {
                when (ev) {
                    "playing" -> started = true
                    "ended" -> finish()
                    "error" -> if (!started) fallback() else finish()
                }
            }
        }
    }

    private fun cmd(name: String, arg: Int = 0) = web.evaluateJavascript("window.cmd&&cmd('$name',$arg)", null)

    override fun dispatchKeyEvent(event: KeyEvent): Boolean {
        if (event.action != KeyEvent.ACTION_DOWN) return when (event.keyCode) {
            KeyEvent.KEYCODE_BACK -> true.also { if (event.action == KeyEvent.ACTION_UP) finish() }
            else -> super.dispatchKeyEvent(event)
        }
        when (event.keyCode) {
            KeyEvent.KEYCODE_DPAD_CENTER, KeyEvent.KEYCODE_ENTER, KeyEvent.KEYCODE_NUMPAD_ENTER,
            KeyEvent.KEYCODE_MEDIA_PLAY_PAUSE -> cmd("toggle")
            KeyEvent.KEYCODE_MEDIA_PLAY -> cmd("play")
            KeyEvent.KEYCODE_MEDIA_PAUSE -> cmd("pause")
            KeyEvent.KEYCODE_DPAD_LEFT, KeyEvent.KEYCODE_MEDIA_REWIND -> cmd("seek", -10)
            KeyEvent.KEYCODE_DPAD_RIGHT, KeyEvent.KEYCODE_MEDIA_FAST_FORWARD -> cmd("seek", 10)
            KeyEvent.KEYCODE_BACK -> {}
            else -> return super.dispatchKeyEvent(event)
        }
        return true
    }

    private fun fallback() {
        if (done) return
        done = true
        openInYouTube(this, id, note = true)
        finish()
    }

    override fun onDestroy() {
        main.removeCallbacksAndMessages(null)
        runCatching { web.destroy() }
        super.onDestroy()
    }

    companion object {
        private const val EXTRA_ID = "id"
        private const val EXTRA_TITLE = "title"
        private const val BASE = "https://gianlucako95.github.io/Couchpotato/player/trailer.html"

        fun start(context: Context, id: String, title: String) {
            val ok = runCatching {
                context.startActivity(
                    Intent(context, TrailerActivity::class.java).putExtra(EXTRA_ID, id).putExtra(EXTRA_TITLE, title)
                        .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                )
            }.isSuccess
            if (!ok) openInYouTube(context, id, note = false)
        }

        /** The YouTube app (or whatever opens YouTube links here). */
        fun openInYouTube(context: Context, id: String, note: Boolean) {
            val ok = runCatching {
                de.koeven.couchpotato.data.ScreenTime.leaveLauncher(context)
                context.startActivity(
                    Intent(Intent.ACTION_VIEW, android.net.Uri.parse("https://www.youtube.com/watch?v=$id"))
                        .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                )
            }.isSuccess
            when {
                !ok -> de.koeven.couchpotato.ui.Notice.show("Trailer lässt sich nicht abspielen – keine YouTube-App installiert")
                note -> de.koeven.couchpotato.ui.Notice.show("Dieser Trailer läuft nur in YouTube")
            }
        }
    }
}
