package de.koeven.couchpotato.data

import android.content.Context
import android.content.SharedPreferences
import org.json.JSONObject

/**
 * Roadmap AP-1.8 – own names for single live channels ("ZDF" instead of "DE: ZDF HD |FHD|").
 * Kept in the household file "couchpotato" (key "channelNames", JSON id → name), so every TV,
 * the iPhone and Samsung show the same name. The provider's name stays searchable, and nothing
 * is cut off automatically (country prefixes stay unless you rename that one channel yourself).
 */
object ChannelNames {
    const val KEY = "channelNames"
    private var prefs: SharedPreferences? = null
    @Volatile private var raw: String? = null
    @Volatile private var map: Map<Long, String> = emptyMap()

    fun init(context: Context) {
        if (prefs == null) prefs = context.applicationContext.getSharedPreferences("couchpotato", Context.MODE_PRIVATE)
    }

    /** The household sync may replace the file at any time: re-read when the text changed. */
    private fun current(): Map<Long, String> {
        val now = prefs?.getString(KEY, null)
        if (now != raw) {
            raw = now
            map = parse(now)
        }
        return map
    }

    fun display(id: Long, name: String): String = current()[id] ?: name
    fun custom(id: Long): String? = current()[id]

    /** null or blank = the provider's name again. */
    fun set(id: Long, name: String?) {
        val p = prefs ?: return
        val m = current().toMutableMap()
        val clean = name?.trim().orEmpty()
        if (clean.isEmpty()) m.remove(id) else m[id] = clean.take(60)
        val json = JSONObject().apply { m.forEach { (k, v) -> put(k.toString(), v) } }.toString()
        p.edit().putString(KEY, json).apply()
    }

    fun parse(text: String?): Map<Long, String> = runCatching {
        val o = JSONObject(text ?: return emptyMap())
        o.keys().asSequence().mapNotNull { k -> k.toLongOrNull()?.let { it to o.getString(k) } }.toMap()
    }.getOrDefault(emptyMap())
}
