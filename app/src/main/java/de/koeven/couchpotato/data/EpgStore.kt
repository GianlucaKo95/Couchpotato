package de.koeven.couchpotato.data

import android.content.Context
import android.util.Xml
import org.json.JSONArray
import org.json.JSONObject
import org.xmlpull.v1.XmlPullParser
import java.io.File
import java.io.InputStream
import java.text.SimpleDateFormat
import java.util.Locale
import java.util.zip.GZIPInputStream
import java.util.zip.GZIPOutputStream

/**
 * Roadmap AP-2.1 – our own programme guide. Once a day (background budget) or by hand: the
 * provider's whole xmltv.php plus the epg_channel_id of every channel – 2 requests instead of one
 * "Jetzt läuft" request per channel. Kept on the stick, so "Jetzt"/"Danach" cost nothing.
 *
 * Matching (measured 27.12.: only 159 of 11 465 channels match by id): first the provider's
 * epg_channel_id, then the cleaned-up name – "DE: ZDF HD" and the guide's "ZDF" / "ZDF.de" both
 * become "zdf". The names on screen stay as they are; cleaning is only for matching.
 */
class EpgStore(context: Context) {
    private val file = File(context.filesDir, "epg.json.gz")

    data class Show(val start: Long, val stop: Long, val title: String)

    data class Report(
        val loadedAt: Long, val bytes: Long, val guideChannels: Int, val shows: Int,
        val byId: Int, val byName: Int, val from: Long, val to: Long,
        val byExtra: Int = 0, val extraChannels: Int = 0, val extraError: String? = null,
    )

    @Volatile private var map: Map<Long, Int> = emptyMap()          // stream id → guide channel
    @Volatile private var shows: List<List<Show>> = emptyList()
    @Volatile var report: Report? = null; private set

    /** Reads the stored guide (cheap: a few MB, once per start). */
    fun load() {
        if (shows.isNotEmpty() || !file.exists()) return
        runCatching {
            val o = JSONObject(GZIPInputStream(file.inputStream()).bufferedReader().use { it.readText() })
            val m = HashMap<Long, Int>()
            o.getJSONObject("map").let { j -> j.keys().forEach { k -> m[k.toLong()] = j.getInt(k) } }
            val ch = o.getJSONArray("ch")
            val list = (0 until ch.length()).map { i ->
                val a = ch.getJSONArray(i)
                (0 until a.length()).map { k -> a.getJSONArray(k).let { Show(it.getLong(0), it.getLong(1), it.getString(2)) } }
            }
            map = m; shows = list
            report = o.optJSONObject("report")?.let { r ->
                Report(r.getLong("at"), r.getLong("bytes"), r.getInt("gc"), r.getInt("shows"), r.getInt("byId"), r.getInt("byName"), r.getLong("from"), r.getLong("to"),
                    r.optInt("byExtra"), r.optInt("xc"), r.optString("xerr").ifEmpty { null })
            }
        }
    }

    val loadedAt: Long get() = report?.loadedAt ?: 0L

    /** What runs now and what comes next on a channel (null = no guide for it). */
    fun nowNext(streamId: Long, now: Long = System.currentTimeMillis()): Pair<Show?, Show?>? {
        val idx = map[streamId] ?: return null
        val list = shows.getOrNull(idx) ?: return null
        val i = list.indexOfFirst { it.stop > now }
        if (i < 0) return null to null
        val cur = list[i].takeIf { it.start <= now }
        val next = list.getOrNull(if (cur != null) i + 1 else i)
        return cur to next
    }

    fun hasGuide(streamId: Long): Boolean = map.containsKey(streamId)

    data class Hit(val streamId: Long, val show: Show)

    /**
     * AP-2.7 – search the whole guide: what runs now first, then what comes, by start time; nothing
     * that is over. One stream per guide channel ([prefer] = favourites win over HD/SD twins).
     */
    fun search(query: String, prefer: Set<Long> = emptySet(), limit: Int = 40): List<Hit> {
        val q = query.trim().lowercase(Locale.GERMANY)
        if (q.length < 3) return emptyList()
        val now = System.currentTimeMillis()
        val streamOf = HashMap<Int, Long>()
        for ((sid, gi) in map) {
            val old = streamOf[gi]
            if (old == null || (sid in prefer && old !in prefer)) streamOf[gi] = sid
        }
        val hits = ArrayList<Hit>()
        shows.forEachIndexed { gi, list ->
            val sid = streamOf[gi] ?: return@forEachIndexed
            for (s in list) if (s.stop > now && s.title.lowercase(Locale.GERMANY).contains(q)) hits += Hit(sid, s)
        }
        return hits.sortedWith(compareBy<Hit> { if (it.show.start <= now) 0 else 1 }.thenBy { it.show.start }).take(limit)
    }

    /**
     * AP-3.5 – "Heute live": shows matching [terms] that run now or start until [until]
     * (default: end of today), one per title and start time (favourites win), by start.
     */
    fun matching(terms: List<String>, prefer: Set<Long> = emptySet(), until: Long = endOfToday(), limit: Int = 30): List<Hit> {
        if (terms.isEmpty()) return emptyList()
        val now = System.currentTimeMillis()
        val best = LinkedHashMap<String, Hit>()
        for ((sid, gi) in map) {
            val list = shows.getOrNull(gi) ?: continue
            for (s in list) {
                if (s.stop <= now || s.start > until || !Follows.matches(s.title, terms)) continue
                val k = s.title + "@" + s.start
                val old = best[k]
                if (old == null || (sid in prefer && old.streamId !in prefer)) best[k] = Hit(sid, s)
            }
        }
        return best.values.sortedBy { it.show.start }.take(limit)
    }

    private fun endOfToday(): Long = java.util.Calendar.getInstance().apply {
        set(java.util.Calendar.HOUR_OF_DAY, 23); set(java.util.Calendar.MINUTE, 59); set(java.util.Calendar.SECOND, 59)
    }.timeInMillis

    /** Every show of a channel (oldest first); empty = no guide. */
    fun showsFor(streamId: Long): List<Show> = map[streamId]?.let { shows.getOrNull(it) } ?: emptyList()

    /** "Jetzt läuft" titles for the given channels, from the stored guide. */
    fun nowTitles(ids: Collection<Long>): Map<Long, String> {
        val now = System.currentTimeMillis()
        return ids.mapNotNull { id -> nowNext(id, now)?.first?.let { id to it.title } }.toMap()
    }

    /**
     * Loads and matches the guide. [channels] = the live channels of the catalogue (id + name).
     * Keeps 6 hours back and everything ahead.
     */
    suspend fun download(client: XtreamClient, channels: List<Pair<Long, String>>): Report {
        val epgIds = client.liveEpgIds()
        var bytes = 0L
        val own = client.xmltv { input -> Counting(input).let { c -> parse(c).also { bytes = c.count } } }
        // backup source (measured 27.12.: the provider has ~4 shows per channel for 3 days, this one
        // ~90 for 5 days): a separate service, costs the provider nothing; failing is fine
        var extraError: String? = null
        val extra = runCatching { fetchExtra() }.onFailure { extraError = it.message ?: it.javaClass.simpleName }.getOrNull()
        val a = Lookup(own)
        val b = extra?.let { Lookup(it) }
        val offset = own.channels.size
        val m = HashMap<Long, Int>()
        var byId = 0; var byName = 0; var byExtra = 0
        for ((id, name) in channels) {
            val viaId = epgIds[id]?.let { a.exact[it.lowercase()] ?: a.clean[clean(it)] }?.takeIf { own.shows[it].isNotEmpty() }
            val viaName = if (viaId == null) a.clean[clean(name)]?.takeIf { own.shows[it].isNotEmpty() } else null
            val mine = viaId ?: viaName
            val other = b?.let { epgIds[id]?.let { e -> it.exact[e.lowercase()] ?: it.clean[clean(e)] } ?: it.clean[clean(name)] }
                ?.takeIf { extra?.shows?.get(it)?.isNotEmpty() == true }
            // the provider's own guide unless it is thin and the backup knows the channel better
            val ownCount = mine?.let { own.shows[it].size } ?: 0
            val otherCount = other?.let { extra?.shows?.get(it)?.size } ?: 0
            when {
                mine != null && (other == null || ownCount >= THIN || ownCount >= otherCount) -> {
                    m[id] = mine; if (viaId != null) byId++ else byName++
                }
                other != null -> { m[id] = offset + other; byExtra++ }
            }
        }
        val allShows = own.shows + (extra?.shows ?: emptyList())
        val total = allShows.sumOf { it.size }
        val from = allShows.flatten().minOfOrNull { it.start } ?: 0L
        val to = allShows.flatten().maxOfOrNull { it.stop } ?: 0L
        val r = Report(System.currentTimeMillis(), bytes, own.channels.size, total, byId, byName, from, to,
            byExtra, extra?.channels?.size ?: 0, extraError)
        save(m, allShows, r)
        map = m; shows = allShows; report = r
        return r
    }

    /** Channel lookup of one guide: exact id (lower case) and cleaned id/names. */
    private class Lookup(g: Guide) {
        val exact = HashMap<String, Int>()
        val clean = HashMap<String, Int>()
        init {
            g.channels.forEachIndexed { i, ch ->
                exact.putIfAbsent(ch.id.lowercase(), i)
                (listOf(ch.id) + ch.names).map(::clean).filter { it.length >= 2 }.forEach { key ->
                    val old = clean[key]
                    // the same name twice (several countries): the one with more shows wins
                    if (old == null || g.shows[i].size > g.shows[old].size) clean[key] = i
                }
            }
        }
    }

    private fun fetchExtra(): Guide {
        val c = java.net.URL(EXTRA_URL).openConnection() as java.net.HttpURLConnection
        c.connectTimeout = 20_000; c.readTimeout = 60_000
        c.setRequestProperty("User-Agent", "Couchpotato")
        try {
            if (c.responseCode !in 200..299) error("HTTP ${c.responseCode}")
            val peek = java.io.BufferedInputStream(c.inputStream)
            peek.mark(2)
            val gz = peek.read() == 0x1f && peek.read() == 0x8b
            peek.reset()
            return parse(if (gz) GZIPInputStream(peek) else peek)
        } finally {
            c.disconnect()
        }
    }

    private class Guide(val channels: List<Channel>, val shows: List<List<Show>>)
    private class Channel(val id: String, val names: List<String>)

    private fun parse(input: InputStream): Guide {
        val x = Xml.newPullParser()
        x.setInput(input, null)
        val fmt = SimpleDateFormat("yyyyMMddHHmmss Z", Locale.US)
        fun time(v: String?): Long? = v?.trim()?.let { t ->
            val s = if (t.length > 14 && t[14] != ' ') t.substring(0, 14) + " " + t.substring(14).trim() else t
            runCatching { fmt.parse(if (s.length == 14) "$s +0000" else s)?.time }.getOrNull()
        }
        val channels = ArrayList<Channel>()
        val index = HashMap<String, Int>()
        val shows = ArrayList<MutableList<Show>>()
        val keepFrom = System.currentTimeMillis() - 6 * 3_600_000L
        var curId: String? = null; val curNames = ArrayList<String>()
        var progCh: Int? = null; var progStart = 0L; var progStop = 0L; var progTitle: String? = null
        fun channelIndex(id: String): Int = index.getOrPut(id) {
            channels.add(Channel(id, emptyList())); shows.add(ArrayList()); channels.size - 1
        }
        var ev = x.eventType
        while (ev != XmlPullParser.END_DOCUMENT) {
            when (ev) {
                XmlPullParser.START_TAG -> when (x.name) {
                    "channel" -> { curId = x.getAttributeValue(null, "id"); curNames.clear() }
                    "display-name" -> if (curId != null) runCatching { x.nextText() }.getOrNull()?.trim()?.takeIf { it.isNotEmpty() }?.let { curNames.add(it) }
                    "programme" -> {
                        val ch = x.getAttributeValue(null, "channel")
                        val start = time(x.getAttributeValue(null, "start"))
                        val stop = time(x.getAttributeValue(null, "stop"))
                        progCh = if (ch != null && start != null && stop != null && stop > keepFrom) channelIndex(ch) else null
                        progStart = start ?: 0L; progStop = stop ?: 0L; progTitle = null
                    }
                    "title" -> if (progCh != null && progTitle == null) progTitle = runCatching { x.nextText() }.getOrNull()?.trim()
                }
                XmlPullParser.END_TAG -> when (x.name) {
                    "channel" -> curId?.let { id ->
                        val i = channelIndex(id)
                        channels[i] = Channel(id, curNames.toList())
                        curId = null
                    }
                    "programme" -> {
                        val i = progCh
                        val t = progTitle
                        if (i != null && !t.isNullOrEmpty()) shows[i].add(Show(progStart, progStop, t))
                        progCh = null
                    }
                }
            }
            ev = x.next()
        }
        return Guide(channels, shows.map { l -> l.sortedBy { it.start }.distinctBy { it.start } })
    }

    private fun save(m: Map<Long, Int>, list: List<List<Show>>, r: Report) {
        val o = JSONObject()
        o.put("map", JSONObject().apply { m.forEach { (k, v) -> put(k.toString(), v) } })
        o.put("ch", JSONArray().apply { list.forEach { l -> put(JSONArray().apply { l.forEach { s -> put(JSONArray().put(s.start).put(s.stop).put(s.title)) } }) } })
        o.put("report", JSONObject().put("at", r.loadedAt).put("bytes", r.bytes).put("gc", r.guideChannels).put("shows", r.shows)
            .put("byId", r.byId).put("byName", r.byName).put("from", r.from).put("to", r.to)
            .put("byExtra", r.byExtra).put("xc", r.extraChannels).put("xerr", r.extraError ?: ""))
        val tmp = File(file.path + ".tmp")
        GZIPOutputStream(tmp.outputStream()).bufferedWriter().use { it.write(o.toString()) }
        tmp.renameTo(file)
    }

    private class Counting(inner: InputStream) : java.io.FilterInputStream(inner) {
        var count = 0L
        override fun read(): Int = super.read().also { if (it >= 0) count++ }
        override fun read(b: ByteArray, off: Int, len: Int): Int = super.read(b, off, len).also { if (it > 0) count += it }
    }

    companion object {
        /** Backup guide for German channels: epgshare01 (community project, rebuilt daily, ~5 days). */
        const val EXTRA_URL = "https://epgshare01.online/epgshare01/epg_ripper_DE1.xml.gz"
        private const val THIN = 20     // fewer shows than this in the provider's guide = thin

        @Volatile private var instance: EpgStore? = null
        fun get(context: Context): EpgStore = instance ?: synchronized(this) {
            instance ?: EpgStore(context.applicationContext).also { it.load(); instance = it }
        }

        private val PREFIX = Regex("""^\s*(\|[^|]{1,12}\||\[[^\]]{1,12}]|\([^)]{1,12}\)|[A-Z]{2,3}\s*[:|▎•]\s*|[A-Z]{2,3}\s+-\s+)""")
        private val DOMAIN = Regex("""\.(de|at|ch|tv|com|uk|it|fr|tr|nl|be|pl|es)$""", RegexOption.IGNORE_CASE)
        private val TAGS = Regex("""\b(uhd|fhd|hd|sd|4k|8k|hevc|h\.?265|h\.?264|raw|backup|vip|50fps|60fps|1080p|720p)\b""")
        private val SUPER = Regex("""[ᴴᴰʰᵈᴿᴬᵂᵁˢᴴ]+""")

        /** "DE: ZDF HD" / "ZDF.de" / "|DE| ZDF ᴴᴰ" → "zdf" (only for matching). */
        fun clean(raw: String): String {
            var s = raw.replace(SUPER, " ").trim()
            s = s.replace(DOMAIN, "")
            s = s.replace(PREFIX, "")
            s = s.lowercase(Locale.ROOT)
                .replace('ä', 'a').replace('ö', 'o').replace('ü', 'u').replace("ß", "ss")
            s = s.replace(Regex("""\([^)]*\)|\[[^\]]*]"""), " ").replace(TAGS, " ")
            return s.replace(Regex("[^a-z0-9+]"), "")
        }
    }
}
