package de.koeven.couchpotato.data

import android.content.Context
import org.json.JSONObject
import kotlin.math.abs

/**
 * Roadmap AP-4.2 – where a series' intro is. Learned from what people do: jumping forward by
 * 20 s – 4 min in the first 10 minutes of an episode is noted; the same jump (± 20 s) in two
 * different episodes and the series has a known intro, offered from then on.
 * Household file "couchpotato", key "intro": { "<seriesId>": {from, to, n, ep} } – the TVs and
 * the iPhone share it, so what one learns, all offer.
 */
object IntroMarks {
    private const val KEY = "intro"
    const val FIXED_JUMP_MS = 85_000L

    data class Mark(val from: Long, val to: Long, val n: Int, val ep: String)

    private fun prefs(c: Context) = c.applicationContext.getSharedPreferences("couchpotato", Context.MODE_PRIVATE)
    private fun all(c: Context) = runCatching { JSONObject(prefs(c).getString(KEY, null) ?: "{}") }.getOrDefault(JSONObject())

    fun get(c: Context, seriesId: Long): Mark? = all(c).optJSONObject(seriesId.toString())?.let {
        Mark(it.optLong("from"), it.optLong("to"), it.optInt("n"), it.optString("ep"))
    }

    /** The intro to offer – only once seen in two episodes. */
    fun learned(c: Context, seriesId: Long): Mark? = get(c, seriesId)?.takeIf { it.n >= 2 && it.to > it.from }

    fun observe(c: Context, seriesId: Long, episodeKey: String, from: Long, to: Long) {
        val jump = to - from
        if (from > 10 * 60_000L || jump < 20_000L || jump > 4 * 60_000L) return
        val o = all(c)
        val old = get(c, seriesId)
        val m = when {
            old == null -> Mark(from, to, 1, episodeKey)
            old.ep == episodeKey -> Mark(from, to, old.n, episodeKey)            // same episode: just correct
            abs(old.from - from) <= 20_000L && abs(old.to - to) <= 20_000L ->
                Mark((old.from + from) / 2, (old.to + to) / 2, old.n + 1, episodeKey)
            old.n >= 3 -> old                                                    // a one-off jump doesn't undo a known intro
            else -> Mark(from, to, 1, episodeKey)
        }
        o.put(seriesId.toString(), JSONObject().put("from", m.from).put("to", m.to).put("n", m.n).put("ep", m.ep))
        prefs(c).edit().putString(KEY, o.toString()).apply()
    }
}
