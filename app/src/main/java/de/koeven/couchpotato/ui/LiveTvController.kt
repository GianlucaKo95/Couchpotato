package de.koeven.couchpotato.ui

import android.content.Context
import android.content.Intent
import android.net.Uri
import de.koeven.couchpotato.data.LiveChannel
import de.koeven.couchpotato.data.PlayItem
import de.koeven.couchpotato.data.SearchEntry
import de.koeven.couchpotato.data.XtreamClient
import de.koeven.couchpotato.player.Playback
import kotlinx.coroutines.Job
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.launch

/** Live TV: favourites, "Jetzt läuft" and starting a channel (here or in IsiPro). */
class LiveTvController(private val ctx: HomeContext) {
    private val settings get() = ctx.settings
    private var epgJob: Job? = null

    /** After a reboot: show the stored "Jetzt läuft" titles if they are recent enough. */
    fun restoreEpg() {
        ctx.scope.launch(kotlinx.coroutines.Dispatchers.IO) { guide.loadedAt; showGuideStatus() }
        if (System.currentTimeMillis() - settings.epgLoadedAt < EPG_KEEP_MS) {
            ctx.update { it.copy(nowPlaying = settings.epgTitles()) }
        }
    }

    private val guide get() = de.koeven.couchpotato.data.EpgStore.get(ctx.app)
    private var guideJob: Job? = null
    private var lastFollowCheck = 0L

    /**
     * "Jetzt läuft" for the favourites: from the own programme guide (AP-2.1, no request) where it
     * knows the channel; one request each only for the first favourites it doesn't know.
     * At most every 30 minutes, background budget.
     */
    fun refreshEpg(force: Boolean) {
        val cfg = settings.config()
        val favs = settings.favorites()
        refreshGuide(force = false, manual = false)
        if (force || System.currentTimeMillis() - lastFollowCheck > 3_600_000L) { lastFollowCheck = System.currentTimeMillis(); followReminders() }
        val fromGuide = guide.nowTitles((favs + settings.recentLive()).map { it.id })
        if (fromGuide.isNotEmpty()) ctx.update { it.copy(nowPlaying = it.nowPlaying + fromGuide) }
        if (!cfg.isValid || favs.isEmpty() || epgJob?.isActive == true) return
        if (!force && System.currentTimeMillis() - settings.epgLoadedAt < EPG_MAX_AGE_MS) return
        settings.epgLoadedAt = System.currentTimeMillis()   // also on failure: no retry before 30 min
        val missing = favs.take(EPG_MAX_CHANNELS).filterNot { guide.hasGuide(it.id) }
        if (missing.isEmpty()) return
        epgJob = ctx.scope.launch {
            val client = XtreamClient(cfg, background = true)
            val result = coroutineScope {
                // one after another (the client spaces them out); only the first ones in the row
                missing.map { ch -> ch.id to runCatching { client.nowPlaying(ch.id) }.getOrNull() }
            }
            val map = result.mapNotNull { (id, title) -> title?.let { id to it } }.toMap()
            if (map.isNotEmpty()) settings.setEpgTitles(map)
            ctx.update { it.copy(nowPlaying = it.nowPlaying + map) }
        }
    }

    /**
     * AP-2.1 – the whole programme guide: once a day in the background budget (2 requests), or by
     * hand from the settings (no hourly limit).
     */
    fun refreshGuide(force: Boolean, manual: Boolean) {
        val cfg = settings.config()
        if (!cfg.isValid || guideJob?.isActive == true) return
        if (!force && System.currentTimeMillis() - guide.loadedAt < GUIDE_MAX_AGE_MS) { showGuideStatus(); return }
        if (!manual && System.currentTimeMillis() - settings.guideTriedAt < GUIDE_RETRY_MS) { showGuideStatus(); return }
        settings.guideTriedAt = System.currentTimeMillis()
        val entries = ctx.entries ?: return
        val channels = entries.filter { it.kind == SearchEntry.KIND_LIVE }.map { it.id to it.name }
        if (channels.isEmpty()) return
        ctx.update { it.copy(guideBusy = true, guideStatus = "Lädt das Programm …") }
        guideJob = ctx.scope.launch {
            val msg = try {
                kotlinx.coroutines.withContext(kotlinx.coroutines.Dispatchers.IO) {
                    guide.download(XtreamClient(cfg, background = !manual), channels)
                }
                null
            } catch (e: Exception) {
                "Programm laden fehlgeschlagen: ${e.message ?: e.javaClass.simpleName}"
            }
            val favs = settings.favorites()
            followReminders()
            ctx.update {
                it.copy(guideBusy = false, nowPlaying = it.nowPlaying + guide.nowTitles((favs + settings.recentLive()).map { c -> c.id }))
            }
            showGuideStatus(msg)
        }
    }

    /** AP-3.5 – what you follow gets reminders by itself (next 36 hours). */
    fun followReminders() {
        val terms = de.koeven.couchpotato.data.Follows.all(ctx.app)
        if (terms.isEmpty()) return
        val favIds = settings.favorites().map { it.id }.toSet()
        val hits = guide.matching(terms, favIds, until = System.currentTimeMillis() + 36 * 3_600_000L)
        val chans = hits.mapNotNull { h -> vmChannel(h.streamId)?.let { it to h.show } }
        de.koeven.couchpotato.data.Reminders.addFollowed(ctx.app, chans)
    }

    private fun vmChannel(id: Long): de.koeven.couchpotato.data.LiveChannel? =
        ctx.entries?.firstOrNull { it.kind == SearchEntry.KIND_LIVE && it.id == id }
            ?.let { de.koeven.couchpotato.data.LiveChannel(it.id, it.name, it.image, it.categoryId) }

    /** Settings line: what the guide covers – above all, how many favourites have a programme. */
    fun showGuideStatus(error: String? = null) {
        val r = guide.report
        val favs = settings.favorites()
        val withGuide = favs.count { guide.hasGuide(it.id) }
        val day = java.text.SimpleDateFormat("EE dd.MM. HH:mm", java.util.Locale.GERMANY)
        val text = buildList {
            error?.let { add(it) }
            if (r == null) add("Noch nicht geladen · 2 Anfragen, danach einmal am Tag im Hintergrund")
            else {
                add("Favoriten mit Programm: $withGuide von ${favs.size}")
                add("Sender mit Programm: ${r.byId + r.byName + r.byExtra} (Anbieter: ${r.byId} über die Kennung, ${r.byName} über den Namen · Ersatzquelle: ${r.byExtra})")
                add("Programm: ${r.shows} Sendungen bis ${day.format(java.util.Date(r.to))} · Anbieter ${r.guideChannels} Sender, Ersatzquelle epgshare01 ${r.extraChannels} Sender" +
                    (r.extraError?.let { " (nicht erreichbar: $it)" } ?: ""))
                add("Geladen ${day.format(java.util.Date(r.loadedAt))} · ${String.format(java.util.Locale.GERMANY, "%.1f MB", r.bytes / 1_048_576.0)}")
            }
        }.joinToString("\n")
        ctx.update { it.copy(guideStatus = text) }
    }

    fun toggleFavorite(channel: LiveChannel) {
        val current = settings.favorites()
        val updated = if (current.any { it.id == channel.id }) current.filterNot { it.id == channel.id }
        else current + channel
        settings.setFavorites(updated)
        ctx.update { it.copy(favorites = updated) }
        // only the newly added channel needs "Jetzt läuft" (1 request instead of all of them)
        if (updated.size > current.size && updated.indexOfFirst { it.id == channel.id } < EPG_MAX_CHANNELS) {
            val cfg = settings.config()
            ctx.scope.launch {
                val title = runCatching { XtreamClient(cfg, background = true).nowPlaying(channel.id) }.getOrNull()
                    ?: return@launch
                ctx.update { it.copy(nowPlaying = it.nowPlaying + (channel.id to title)) }
            }
        }
    }

    /** Moves a favourite by [delta] places; returns its new index. */
    fun moveFavorite(channelId: Long, delta: Int): Int {
        val list = settings.favorites().toMutableList()
        val i = list.indexOfFirst { it.id == channelId }
        if (i < 0) return 0
        val j = (i + delta).coerceIn(0, list.lastIndex)
        if (j != i) {
            list.add(j, list.removeAt(i))
            settings.setFavorites(list)
            ctx.update { it.copy(favorites = list) }
        }
        return j
    }

    fun removeFavorite(channel: LiveChannel) {
        val updated = settings.favorites().filterNot { it.id == channel.id }
        settings.setFavorites(updated)
        ctx.update { it.copy(favorites = updated) }
    }

    fun removeRecent(channel: LiveChannel) {
        settings.removeRecentLive(channel.id)
        ctx.update { it.copy(recentLive = settings.recentLive()) }
    }

    fun setLiveInExternalApp(value: Boolean) {
        settings.liveInExternalApp = value
        ctx.update { it.copy(liveInExternalApp = value) }
    }

    /**
     * Plays [channels] starting at [index]. In Couchpotato's player you can zap through the list
     * with up/down; optionally the stream is handed to IsiPro instead.
     */
    fun play(context: Context, channels: List<LiveChannel>, index: Int) {
        val channel = channels.getOrNull(index) ?: return
        if (settings.liveInExternalApp && openInExternalApp(context, channel)) return
        Playback.start(context, channels.map { PlayItem.live(it) }, index)
    }

    private fun openInExternalApp(context: Context, channel: LiveChannel): Boolean {
        val pkg = ctx.state.value.apps.firstOrNull { it.label.contains("isipro", ignoreCase = true) }?.packageName
        if (pkg == null) {
            Notice.show("IsiPro nicht gefunden – spiele in Couchpotato")
            return false
        }
        val url = XtreamClient.streamUrl(settings.config(), PlayItem.live(channel))
        val intent = Intent(Intent.ACTION_VIEW)
            .setDataAndType(Uri.parse(url), "video/*")
            .setPackage(pkg)
            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        de.koeven.couchpotato.data.ScreenTime.leaveLauncher(context)   // kids: screen time runs from here
        return runCatching { context.startActivity(intent) }.isSuccess.also { ok ->
            if (ok) { settings.markLaunched(pkg); settings.addRecentLive(channel) }
            else Notice.show("IsiPro nimmt keine Sender-Links an – spiele in Couchpotato", long = true)
        }
    }

    private companion object {
        const val EPG_MAX_AGE_MS = 30 * 60 * 1000L             // "Jetzt läuft": every 30 minutes …
        const val EPG_MAX_CHANNELS = 8                         // … for the first 8 favourites
        const val EPG_KEEP_MS = 2 * 60 * 60 * 1000L            // show stored titles after a reboot
        const val GUIDE_MAX_AGE_MS = 24 * 60 * 60 * 1000L      // own programme guide: once a day …
        const val GUIDE_RETRY_MS = 3 * 60 * 60 * 1000L         // … and after a failure not before 3 hours
    }
}
