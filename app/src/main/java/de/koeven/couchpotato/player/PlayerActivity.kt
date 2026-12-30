package de.koeven.couchpotato.player

import android.app.Activity
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.view.KeyEvent
import android.widget.FrameLayout
import android.widget.Toast
import androidx.media3.common.C
import androidx.media3.common.MediaItem
import androidx.media3.common.MediaMetadata
import androidx.media3.common.PlaybackException
import androidx.media3.common.Player
import androidx.media3.common.TrackSelectionParameters
import androidx.media3.common.Tracks
import androidx.media3.datasource.DefaultDataSource
import androidx.media3.datasource.DefaultHttpDataSource
import androidx.media3.exoplayer.ExoPlayer
import androidx.media3.exoplayer.source.DefaultMediaSourceFactory
import androidx.media3.ui.PlayerView
import de.koeven.couchpotato.R
import de.koeven.couchpotato.data.Handoff
import de.koeven.couchpotato.data.PlayItem
import de.koeven.couchpotato.data.ProgressStore
import de.koeven.couchpotato.data.ScreenTime
import de.koeven.couchpotato.data.SettingsStore
import de.koeven.couchpotato.data.XtreamClient
import de.koeven.couchpotato.data.XtreamConfig
import de.koeven.couchpotato.sonos.SonosLink
import de.koeven.couchpotato.sonos.SonosPrefs
import de.koeven.couchpotato.sonos.SonosSpeaker

/**
 * Fullscreen player for films, series and live TV. Saves the position every 10 s and when
 * leaving, so "Weiterschauen" on the home screen always knows where you stopped.
 *
 * The parts live in their own files: [VodControls] (Netflix-like controls), [UpNextPanel],
 * [LiveSession] (timeshift, last channel, zapping), [PlayerOverlays] (notices, ≡ menu),
 * [SleepTimer] and [TrackMemory].
 */
class PlayerActivity : Activity() {

    internal lateinit var player: ExoPlayer
    internal lateinit var playerView: PlayerView
    internal lateinit var progress: ProgressStore
    internal lateinit var cfg: XtreamConfig
    internal var items: List<PlayItem> = emptyList()
    private var currentIndex = 0
    private var ended = false
    internal val isLive: Boolean get() = items.firstOrNull()?.kind == PlayItem.KIND_LIVE

    internal val handler = Handler(Looper.getMainLooper())
    internal val sleep = SleepTimer()
    internal var controls: VodControls? = null
    internal lateinit var live: LiveSession
    internal lateinit var overlays: PlayerOverlays
    internal lateinit var split: TwitchSplit
    internal lateinit var channels: ChannelPanel
    internal lateinit var upNext: UpNextPanel
    internal var intro: IntroSkip? = null
    private lateinit var tracks: TrackMemory
    /** Sound on Sonos speakers instead of the stick (see [SonosAudioSink]). */
    internal lateinit var sonos: SonosLink
    private var sonosSink: SonosAudioSink? = null
    internal var sonosSearching = false

    private val saveTask = object : Runnable {
        override fun run() {
            saveCurrent()
            handler.postDelayed(this, SAVE_INTERVAL_MS)
        }
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        setContentView(R.layout.activity_player)
        playerView = findViewById(R.id.player_view)
        progress = ProgressStore(this)

        cfg = SettingsStore(this).config()
        items = runCatching { Playback.decode(intent.getStringExtra(Playback.EXTRA_ITEMS)) }.getOrDefault(emptyList())
        if (items.isEmpty() || !cfg.isValid) {
            finish()
            return
        }
        currentIndex = intent.getIntExtra(Playback.EXTRA_INDEX, 0).coerceIn(0, items.lastIndex)

        val http = DefaultHttpDataSource.Factory()
            .setUserAgent(XtreamClient.USER_AGENT)
            .setAllowCrossProtocolRedirects(true)   // Xtream panels often redirect to other hosts
            .setConnectTimeoutMs(15_000)
            .setReadTimeoutMs(30_000)

        val upstream = DefaultDataSource.Factory(this, http)
        // films & series: through the cache on the stick (rewinding needs no new request), bigger read-ahead
        val sourceFactory = if (isLive) upstream else {
            androidx.media3.datasource.cache.CacheDataSource.Factory()
                .setCache(PlayerCache.get(this))
                .setUpstreamDataSourceFactory(upstream)
                .setFlags(androidx.media3.datasource.cache.CacheDataSource.FLAG_IGNORE_CACHE_ON_ERROR)
        }
        sonos = SonosLink(object : SonosLink.Listener {
            override fun failed(message: String) = runOnUiThread { onSonosFailed(message) }
            override fun playing() = runOnUiThread { toast("Ton über Sonos · ${sonos.speakers.joinToString(" + ") { it.room }}") }
            override fun recovering() = runOnUiThread { toast("Sonos hat ausgesetzt – verbinde neu …") }
        })
        sonos.trimMs = SonosPrefs.trimMs(this)
        val renderers = SonosRenderersFactory(this, sonos)
            .also { it.setEnableDecoderFallback(PlaybackOptions.decoderFallback(this)) }   // AP-4.3
        player = ExoPlayer.Builder(this, renderers)
            .setMediaSourceFactory(DefaultMediaSourceFactory(sourceFactory))
            .setLoadControl(PlaybackOptions.loadControl(this, isLive))
            .setSeekBackIncrementMs(10_000)
            .setSeekForwardIncrementMs(30_000)
            .build()

        sonosSink = renderers.sink
        // AP-4.3 – tunneling (4K/HDR) only while the sound stays on the Fire TV
        if (PlaybackOptions.tunneling(this) && SonosPrefs.selected(this).isEmpty())
            (player.trackSelector as? androidx.media3.exoplayer.trackselection.DefaultTrackSelector)?.let {
                it.parameters = it.buildUponParameters().setTunnelingEnabled(true).build()
            }
        // the sound stays on the Sonos rooms picked last time, until "Fire TV" is picked again
        SonosPrefs.selected(this).takeIf { it.isNotEmpty() }?.let { startSonos(it) }

        playerView.player = player
        playerView.keepScreenOn = true
        playerView.setShowSubtitleButton(true)
        tracks = TrackMemory(this, player).also { it.apply() }
        frameRate = FrameRateMatch(this, player)
        player.addListener(listener)
        val root = playerView.parent as FrameLayout
        if (!isLive) {
            // films & series: our own Netflix-like controls instead of the standard ones
            playerView.useController = false
            controls = VodControls(this, root)
        }
        live = LiveSession(this)
        upNext = UpNextPanel(this, root)
        if (!isLive) intro = IntroSkip(this, root)   // AP-4.2
        overlays = PlayerOverlays(this, root)
        split = TwitchSplit(this, root)
        channels = ChannelPanel(this, root)
        handler.post(tick)

        if (isLive) {
            live.start(currentIndex)
            playerView.requestFocus()
            return
        }

        val mediaItems = items.map { item ->
            MediaItem.Builder()
                .setUri(XtreamClient.streamUrl(cfg, item))
                .setMediaId(item.key)
                .setMediaMetadata(
                    MediaMetadata.Builder()
                        .setTitle(item.title)
                        .setSubtitle(item.subtitle)
                        .build()
                )
                .build()
        }
        player.setMediaItems(mediaItems, currentIndex, startPositionFor(items[currentIndex]))
        player.prepare()
        player.playWhenReady = true
        playerView.requestFocus()
    }

    /** Live: the session switched to another channel. */
    internal fun onChannel(index: Int) {
        currentIndex = index
        if (::frameRate.isInitialized) frameRate.reset()
    }

    /**
     * TEST: the channel keeps running as a small window on top of other apps; the player closes.
     * The stream here is stopped first, so the provider still sees one connection.
     */
    internal fun floatAway() {
        if (!FloatingPlayer.allowed(this)) {
            toast("Erst freigeben: adb shell appops set de.koeven.couchpotato SYSTEM_ALERT_WINDOW allow")
            return
        }
        val i = live.index.coerceAtLeast(0)
        if (items.getOrNull(i) == null) return
        live.release()
        player.stop()
        FloatingPlayer.start(this, items, i)
        finish()
    }

    // ---------- sound on Sonos ----------

    internal val soundLabel: String
        get() = if (sonos.active) "Sonos · " + sonos.speakers.joinToString(" + ") { it.room } else "Fire TV"

    /** Sound to [list] (empty = back to the stick). Remembered for the next films. */
    internal fun useSonos(list: List<SonosSpeaker>) {
        SonosPrefs.setSelected(this, list.map { it.uuid })
        if (list.isEmpty()) {
            sonos.stop()          // the stick's clock again: the picture delay is gone at once
            toast("Ton wieder über den Fire TV")
            return
        }
        startSonos(list)
    }

    private fun startSonos(list: List<SonosSpeaker>) {
        sonos.title = items.getOrNull(if (isLive && ::live.isInitialized) live.index.coerceAtLeast(0) else player.currentMediaItemIndex)?.title ?: "Couchpotato"
        val wasPassthrough = sonosSink?.passthrough == true
        val playing = player.playbackState != Player.STATE_IDLE && player.currentMediaItem != null
        sonos.start(list)
        when {
            !playing -> {}
            // Dolby/DTS went to HDMI undecoded: open the stream again, decoded, so the sound can go to Sonos
            wasPassthrough -> restartForSound()
            // switched on while playing: start from the picture you see (like a fresh start)
            else -> resyncForSound()
        }
    }

    private fun resyncForSound() {
        if (player.isCurrentMediaItemSeekable) player.seekTo(player.currentPosition)
        else if (isLive && ::live.isInitialized) live.restart()
    }

    private fun restartForSound() {
        if (isLive) { if (::live.isInitialized) live.restart(); return }
        val index = player.currentMediaItemIndex
        val pos = player.currentPosition
        player.stop()
        player.prepare()
        player.seekTo(index, pos)
    }

    internal val sonosStatus: String get() = sonos.status(sonosSink?.delayMs)

    private fun onSonosFailed(message: String) {
        toast("$message – Ton wieder über den Fire TV")
        if (::overlays.isInitialized) overlays.refreshMenu()
    }

    internal fun findSonos(done: () -> Unit) {
        if (sonosSearching) return
        sonosSearching = true
        Thread {
            val found = SonosPrefs.discover(applicationContext)
            runOnUiThread {
                sonosSearching = false
                if (found.isEmpty()) toast("Keine Sonos gefunden – ist der Fire TV im selben WLAN?")
                done()
            }
        }.start()
    }

    internal fun shiftSonos(ms: Int) {
        sonos.trimMs = (sonos.trimMs + ms).coerceIn(-1_000, 1_000)
        SonosPrefs.setTrimMs(this, sonos.trimMs)
    }

    internal fun sonosVolume(delta: Int) {
        sonos.volume(delta) { v -> runOnUiThread { toast(if (v != null) "Sonos-Lautstärke $v" else "Sonos-Lautstärke nicht änderbar") } }
    }

    internal fun toast(text: String) {
        if (!::overlays.isInitialized) {
            Toast.makeText(this, text, Toast.LENGTH_SHORT).show(); return
        }
        overlays.toast(text)
    }

    // ---------- sleep timer ----------

    internal fun cycleSleep() {
        val episode = !isLive && items.getOrNull(player.currentMediaItemIndex)?.kind == PlayItem.KIND_EPISODE
        val step = sleep.cycle(episode)
        // with standby set up the minutes run as the device-wide timer: it switches off even if you
        // leave for YouTube; "nach dieser Folge" stays the player's own
        if (DeviceSleep.enabled(this)) { if (step > 0) GlobalSleep.set(this, step) else GlobalSleep.cancel(this) }
        if (!sleep.endOfEpisode && !upNext.stillWatching) player.pauseAtEndOfMediaItems = false
        if (sleep.endOfEpisode) player.pauseAtEndOfMediaItems = true
        toast(SleepTimer.message(step))
        overlays.updateLabel()
        overlays.refreshMenu()
    }

    /** Sleep timer: stop, and let the Hausgeist switch the projector off (if one is set for this TV). */
    private fun sleepTimerEnded(afterEpisode: Boolean) {
        HausgeistLink.sleepTimerEnded { off ->
            if (off != null) de.koeven.couchpotato.ui.Notice.show("Gute Nacht – Beamer wird ausgeschaltet", long = true)
        }
        val app = applicationContext
        goToSleep("Sleep-Timer: Gute Nacht")
        // "nach dieser Folge": the device into standby (smart projector: off), after the player closed.
        // Minutes run as the device-wide alarm, which presses the power button itself (twice = on again).
        if (afterEpisode && DeviceSleep.enabled(app)) android.os.Handler(android.os.Looper.getMainLooper()).postDelayed({ DeviceSleep.sleep(app) }, 1_500L)
    }

    private fun goToSleep(message: String) {
        saveCurrent()
        player.playWhenReady = false
        de.koeven.couchpotato.ui.Notice.show(message, long = true)   // shown in the launcher
        finish()
    }

    // ---------- every 0.5 s: up next, controls; every 2 s: sleep timer, screen time ----------

    private val tick = object : Runnable {
        override fun run() {
            onTick()
            handler.postDelayed(this, 500)
        }
    }

    private fun onTick() {
        if (!::player.isInitialized) return
        frameRate.tick()
        overlays.updateInfo()
        periodicChecks()
        controls?.takeIf { it.visible }?.refresh()
        if (!isLive) upNext.update()
        intro?.update()
    }

    private var digits = ""
    private val digitsDone = Runnable {
        val n = digits.toIntOrNull() ?: 0
        digits = ""
        when {
            n == 0 -> live.backToPrevious()
            n <= items.size -> live.switchTo(n - 1)
            else -> toast("Es gibt nur ${items.size} Sender in dieser Liste")
        }
    }

    private fun digit(d: Int) {
        digits = (digits + d).takeLast(4)
        toast(digits)
        handler.removeCallbacks(digitsDone)
        handler.postDelayed(digitsDone, 1_500L)
    }

    private var reconnects = 0
    private val RECONNECT_WAIT_MS = longArrayOf(3_000L, 8_000L, 20_000L)
    internal lateinit var frameRate: FrameRateMatch

    /** AP-1.2 – films and series: 0.75× … 2×, back to 1× with the next title. */
    internal fun cycleSpeed() {
        val steps = floatArrayOf(1f, 1.25f, 1.5f, 2f, 0.75f)
        val cur = player.playbackParameters.speed
        val next = steps.getOrNull(steps.indexOfFirst { kotlin.math.abs(it - cur) < 0.01f } + 1) ?: 1f
        player.setPlaybackSpeed(next)
        toast("Tempo ${speedLabel(next)}")
    }

    internal fun speedLabel(v: Float = player.playbackParameters.speed): String =
        (if (v == v.toInt().toFloat()) v.toInt().toString() else "%.2f".format(java.util.Locale.GERMANY, v).trimEnd('0')) + "×"

    private var lastChecks = 0L
    private var warned5 = false

    /** Every few seconds: sleep timer, kids' screen time, the "behind live" label. */
    private fun periodicChecks() {
        val now = System.currentTimeMillis()
        if (now - lastChecks < 2_000L) return
        lastChecks = now
        overlays.updateLabel()
        overlays.updateSoundStatus()
        if (sleep.due()) { sleepTimerEnded(afterEpisode = false); return }
        when (val st = ScreenTime.state(this)) {
            is ScreenTime.State.LimitReached -> goToSleep(if (st.evening) "Schlafenszeit – gute Nacht!" else "Bildschirmzeit für heute ist vorbei")
            is ScreenTime.State.Bedtime -> goToSleep("Schlafenszeit – ab ${st.at} Uhr ist Schluss")
            is ScreenTime.State.Allowed -> if (st.remainingMin == 5 && !warned5) { warned5 = true; toast("Noch 5 Minuten Bildschirmzeit") }
        }
    }

    private fun startPositionFor(item: PlayItem): Long {
        if (item.kind == PlayItem.KIND_LIVE) return C.TIME_UNSET   // live edge
        val e = progress.get(item.key) ?: return 0L
        if (e.upNext) return 0L
        if (ProgressStore.isFinished(e.positionMs, e.durationMs)) return 0L
        return e.positionMs
    }

    private val listener = object : Player.Listener {
        override fun onMediaItemTransition(mediaItem: MediaItem?, reason: Int) {
            frameRate.reset()
            if (player.playbackParameters.speed != 1f) player.setPlaybackSpeed(1f)   // every new title starts at 1×
            if (!isLive && reason == Player.MEDIA_ITEM_TRANSITION_REASON_AUTO && currentIndex in items.indices) {
                // previous episode played to the end
                progress.finished(items[currentIndex], items.getOrNull(currentIndex + 1))
                upNext.autoInARow++
            }
            if (::upNext.isInitialized && upNext.visible) upNext.hide()
            currentIndex = player.currentMediaItemIndex
        }

        override fun onTrackSelectionParametersChanged(parameters: TrackSelectionParameters) = tracks.onParametersChanged()

        override fun onTracksChanged(tracks: Tracks) = this@PlayerActivity.tracks.onTracksChanged(tracks)

        override fun onPlayWhenReadyChanged(playWhenReady: Boolean, reason: Int) {
            // sleep timer "nach dieser Folge": the player stopped at the end of the episode
            if (!playWhenReady && reason == Player.PLAY_WHEN_READY_CHANGE_REASON_END_OF_MEDIA_ITEM && sleep.endOfEpisode) {
                sleep.endOfEpisode = false
                sleepTimerEnded(afterEpisode = true)
            }
        }

        override fun onPlaybackStateChanged(playbackState: Int) {
            if (playbackState == Player.STATE_READY) reconnects = 0
            if (playbackState == Player.STATE_ENDED && isLive) {
                // live stream ended (provider hiccup): start the channel again
                live.restart()
                return
            }
            if (playbackState == Player.STATE_ENDED) {
                ended = true
                if (!isLive) items.getOrNull(currentIndex)?.let { progress.finished(it, null) }
                finish()
            }
        }

        override fun onPlayerError(error: PlaybackException) {
            saveCurrent()
            if (!isLive) {
                de.koeven.couchpotato.ui.Notice.show("Wiedergabe fehlgeschlagen (${error.errorCodeName})", long = true)
                finish()
                return
            }
            // Live: first without the buffer, then (AP-1.6) the same channel again with growing pauses –
            // 3, 8, 20 s; you can zap away at any time.
            if (live.fallbackToDirect()) return
            val wait = RECONNECT_WAIT_MS.getOrNull(reconnects)
            if (wait == null) { toast("Sender antwortet nicht (${error.errorCodeName}) – bitte umschalten"); return }
            reconnects++
            toast("Verbindung weg – neuer Versuch in ${wait / 1000} s")
            val ch = live.index
            handler.postDelayed({ if (!isFinishing && live.index == ch) live.restart() }, wait)
        }
    }

    internal fun saveCurrent() {
        if (!::player.isInitialized || ended || isLive) return
        val i = player.currentMediaItemIndex
        val item = items.getOrNull(i) ?: return
        val pos = player.currentPosition
        val dur = player.duration.takeIf { it != C.TIME_UNSET && it > 0 } ?: 0L
        when {
            ProgressStore.isFinished(pos, dur) -> progress.finished(item, items.getOrNull(i + 1))
            pos > 5_000 -> progress.save(item, pos, dur)
        }
    }

    /** What was playing goes into the household right away, so the iPhone can continue from here. */
    private fun handOver() {
        if (!::player.isInitialized) return
        runCatching {
            if (isLive) {
                if (!::live.isInitialized) return
                items.getOrNull(live.index)?.let { Handoff.record(this, it, 0, 0) }
            } else {
                val item = items.getOrNull(player.currentMediaItemIndex) ?: return
                val pos = player.currentPosition
                val dur = player.duration.takeIf { it != C.TIME_UNSET && it > 0 } ?: 0L
                if (ended || ProgressStore.isFinished(pos, dur)) Handoff.clear(this)
                else if (pos > 5_000) Handoff.record(this, item, pos, dur)
                else return
            }
            Handoff.pushNow(this)
        }
    }

    // saved here too: onPause runs before the launcher comes back, onStop only afterwards
    override fun onPause() {
        saveCurrent()
        super.onPause()
    }

    private var stoppedAt = 0L

    override fun onStart() {
        super.onStart()
        // back within seconds (the boot guard brought us back): just go on playing
        if (stoppedAt > 0 && android.os.SystemClock.elapsedRealtime() - stoppedAt < 15_000L && !isLive && ::player.isInitialized)
            player.playWhenReady = true
        stoppedAt = 0L
        handler.postDelayed(saveTask, SAVE_INTERVAL_MS)
        if (isLive && ::live.isInitialized) live.resume()
    }

    override fun onStop() {
        stoppedAt = android.os.SystemClock.elapsedRealtime()
        handler.removeCallbacks(saveTask)
        saveCurrent()
        handOver()
        if (::player.isInitialized) player.playWhenReady = false
        // live in the background: close the provider connection (most allow only one or two)
        if (isLive && ::live.isInitialized) live.pause()
        if (::split.isInitialized) split.stop()            // Twitch doesn't keep running in the background
        super.onStop()
    }

    override fun onDestroy() {
        handler.removeCallbacks(digitsDone)
        handler.removeCallbacks(saveTask)
        handler.removeCallbacks(tick)
        if (::overlays.isInitialized) overlays.release()
        if (::live.isInitialized) live.release()
        if (::player.isInitialized) player.release()
        if (::sonos.isInitialized) sonos.release()   // the speakers stop with the player
        super.onDestroy()
    }

    /** AP-4.1 – fetch subtitles for the current title and add them to its media item. */
    internal fun loadOpenSubtitles() {
        val index = player.currentMediaItemIndex
        val item = items.getOrNull(index) ?: return
        val lang = player.trackSelectionParameters.preferredTextLanguages.firstOrNull()?.take(2)?.ifBlank { null } ?: "de"
        toast("Suche Untertitel …")
        Thread {
            val r = runCatching { OpenSubtitles.fetch(this, item, lang) }
            runOnUiThread {
                if (isFinishing || !::player.isInitialized) return@runOnUiThread
                r.onFailure { toast(it.message ?: "Keine Untertitel gefunden") }
                r.onSuccess { found ->
                    if (player.currentMediaItemIndex != index) return@onSuccess
                    val cur = player.currentMediaItem ?: return@onSuccess
                    val sub = MediaItem.SubtitleConfiguration.Builder(android.net.Uri.fromFile(found.file))
                        .setMimeType(androidx.media3.common.MimeTypes.TEXT_VTT)
                        .setLanguage(found.lang)
                        .setLabel("OpenSubtitles")
                        .setSelectionFlags(C.SELECTION_FLAG_DEFAULT)
                        .build()
                    val pos = player.currentPosition
                    player.replaceMediaItem(index, cur.buildUpon().setSubtitleConfigurations(listOf(sub)).build())
                    player.seekTo(index, pos)
                    player.trackSelectionParameters = player.trackSelectionParameters.buildUpon()
                        .setTrackTypeDisabled(C.TRACK_TYPE_TEXT, false)
                        .setPreferredTextLanguage(found.lang).build()
                    toast("Untertitel geladen" + (found.name.takeIf { it.isNotBlank() }?.let { " · $it" } ?: ""))
                }
            }
        }.start()
    }

    override fun dispatchKeyEvent(event: KeyEvent): Boolean {
        // AP-1.4 – live: digits pick the n-th channel of the list (as numbered in the channel list), 0 = previous one
        if (isLive && event.keyCode in KeyEvent.KEYCODE_0..KeyEvent.KEYCODE_9 && !overlays.menuVisible) {
            if (event.action == KeyEvent.ACTION_DOWN) digit(event.keyCode - KeyEvent.KEYCODE_0)
            return true
        }
        if (isLive && event.keyCode == KeyEvent.KEYCODE_LAST_CHANNEL) {
            if (event.action == KeyEvent.ACTION_DOWN) live.backToPrevious()
            return true
        }
        if (!::player.isInitialized) return super.dispatchKeyEvent(event)
        if (event.action == KeyEvent.ACTION_DOWN) upNext.autoInARow = 0   // someone is on the couch
        // sound on Sonos: the volume keys (if the remote sends them to the stick) change the Sonos volume
        if (sonos.active && (event.keyCode == KeyEvent.KEYCODE_VOLUME_UP || event.keyCode == KeyEvent.KEYCODE_VOLUME_DOWN)) {
            if (event.action == KeyEvent.ACTION_DOWN) sonosVolume(if (event.keyCode == KeyEvent.KEYCODE_VOLUME_UP) 2 else -2)
            return true
        }
        // "Nächste Folge" panel: D-pad moves between its buttons, Back closes it
        if (upNext.visible) {
            if (event.keyCode == KeyEvent.KEYCODE_BACK) {
                if (event.action == KeyEvent.ACTION_UP) upNext.dismiss()
                return true
            }
            if (event.keyCode == KeyEvent.KEYCODE_MEDIA_PLAY_PAUSE || event.keyCode == KeyEvent.KEYCODE_MEDIA_FAST_FORWARD ||
                event.keyCode == KeyEvent.KEYCODE_MEDIA_REWIND) {
                upNext.hide()
            } else {
                return super.dispatchKeyEvent(event)
            }
        }
        // Twitch channel picker: the keyboard and its buttons get the keys, Back closes it
        if (split.pickerVisible) {
            if (event.keyCode == KeyEvent.KEYCODE_BACK) {
                if (event.action == KeyEvent.ACTION_UP) split.hidePicker()
                return true
            }
            return super.dispatchKeyEvent(event)
        }
        // channel list: D-pad moves through categories and channels, Back closes it
        if (channels.visible) {
            if (event.keyCode == KeyEvent.KEYCODE_BACK || event.keyCode == KeyEvent.KEYCODE_MENU) {
                if (event.action == KeyEvent.ACTION_UP) channels.hide()
                return true
            }
            return super.dispatchKeyEvent(event)
        }
        // live: OK opens the channel list (switch channels without leaving the player)
        if (isLive && !playerView.isControllerFullyVisible && !overlays.menuVisible &&
            (event.keyCode == KeyEvent.KEYCODE_DPAD_CENTER || event.keyCode == KeyEvent.KEYCODE_ENTER)
        ) {
            if (event.action == KeyEvent.ACTION_UP) channels.show()
            return true
        }
        // ≡ menu panel: last channel, live, sleep timer
        if (overlays.menuVisible) {
            if (event.keyCode == KeyEvent.KEYCODE_BACK || event.keyCode == KeyEvent.KEYCODE_MENU) {
                if (event.action == KeyEvent.ACTION_UP) overlays.hideMenu()
                return true
            }
            return super.dispatchKeyEvent(event)
        }
        if (event.keyCode == KeyEvent.KEYCODE_MENU) {
            if (event.action == KeyEvent.ACTION_UP) overlays.showMenu()
            return true
        }
        // AP-4.2 – "Intro überspringen": OK presses it, Back hides it
        intro?.takeIf { it.visible && controls?.visible != true }?.let { i ->
            when (event.keyCode) {
                KeyEvent.KEYCODE_DPAD_CENTER, KeyEvent.KEYCODE_ENTER -> { if (event.action == KeyEvent.ACTION_UP) i.skip(); return true }
                KeyEvent.KEYCODE_BACK -> { if (event.action == KeyEvent.ACTION_UP) i.hide(); return true }
                else -> i.hide()
            }
        }
        // films & series: Netflix-like controls
        controls?.let { c ->
            if (c.handleKey(event)) return true
            if (c.visible) return super.dispatchKeyEvent(event)      // D-pad between the buttons
        }
        // Splitscreen: ◀ ▶ moves the sound to Twitch / the TV, Back ends the split (not the player)
        if (split.active && !playerView.isControllerFullyVisible) {
            when (event.keyCode) {
                KeyEvent.KEYCODE_DPAD_LEFT, KeyEvent.KEYCODE_DPAD_RIGHT -> {
                    if (event.action == KeyEvent.ACTION_DOWN) split.setSound(event.keyCode == KeyEvent.KEYCODE_DPAD_LEFT)
                    return true
                }
                KeyEvent.KEYCODE_BACK -> {
                    if (event.action == KeyEvent.ACTION_UP) split.stop()
                    return true
                }
            }
        }
        if (isLive && event.keyCode == KeyEvent.KEYCODE_LAST_CHANNEL) {
            if (event.action == KeyEvent.ACTION_DOWN) live.backToPrevious()
            return true
        }
        // Live timeshift: ⏪ / ⏩ always, ◀ / ▶ while the controls are hidden – 30 s back / towards live
        if (isLive) {
            val dpad = !playerView.isControllerFullyVisible
            val delta = when (event.keyCode) {
                KeyEvent.KEYCODE_MEDIA_REWIND -> -30_000L
                KeyEvent.KEYCODE_MEDIA_FAST_FORWARD -> 30_000L
                KeyEvent.KEYCODE_DPAD_LEFT -> if (dpad) -30_000L else 0L
                KeyEvent.KEYCODE_DPAD_RIGHT -> if (dpad) 30_000L else 0L
                else -> 0L
            }
            if (delta != 0L) {
                if (event.action == KeyEvent.ACTION_DOWN) live.shiftBy(delta)
                return true
            }
        }
        // Live: up/down (while the controls are hidden) and channel keys zap through the list.
        if (isLive) {
            val step = when (event.keyCode) {
                KeyEvent.KEYCODE_CHANNEL_UP -> 1
                KeyEvent.KEYCODE_CHANNEL_DOWN -> -1
                KeyEvent.KEYCODE_DPAD_UP -> if (playerView.isControllerFullyVisible) 0 else 1
                KeyEvent.KEYCODE_DPAD_DOWN -> if (playerView.isControllerFullyVisible) 0 else -1
                else -> 0
            }
            if (step != 0) {
                if (event.action == KeyEvent.ACTION_DOWN) live.zap(step)
                return true
            }
        }
        // Let the PlayerView show its controls on D-pad and handle play/pause/seek keys.
        if (playerView.dispatchKeyEvent(event)) return true
        return super.dispatchKeyEvent(event)
    }

    private companion object {
        const val SAVE_INTERVAL_MS = 10_000L
    }
}
