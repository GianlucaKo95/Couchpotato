package de.koeven.couchpotato.data

import android.content.Context
import org.json.JSONArray
import org.json.JSONObject

/**
 * Roadmap AP-2.3 – own channel lists per profile ("Sport", "Nachrichten", "Kinder"), next to the
 * favourites. In the household file "couchpotato" (key "channelLists" + profile), so every TV of the
 * household has them. Shown above the provider's categories in Live TV and as filters in the
 * TV-Guide.
 */
object ChannelLists {
    const val PREFIX = "list:"

    data class Entry(val name: String, val channels: List<LiveChannel>)

    private fun prefs(c: Context) = c.applicationContext.getSharedPreferences("couchpotato", Context.MODE_PRIVATE)
    private fun key(c: Context) = "channelLists" + Profiles.suffix(c)

    fun all(c: Context): List<Entry> = runCatching {
        val a = JSONArray(prefs(c).getString(key(c), null) ?: "[]")
        (0 until a.length()).map { i ->
            val o = a.getJSONObject(i)
            val ch = o.getJSONArray("ch")
            Entry(o.getString("name"), (0 until ch.length()).map { k ->
                val x = ch.getJSONObject(k)
                LiveChannel(x.getLong("id"), ChannelNames.display(x.getLong("id"), x.optString("name")), x.optString("logo").ifEmpty { null }, x.optString("cat").ifEmpty { null })
            })
        }
    }.getOrDefault(emptyList())

    private fun save(c: Context, lists: List<Entry>) {
        val a = JSONArray()
        lists.forEach { l ->
            a.put(JSONObject().put("name", l.name).put("ch", JSONArray().apply {
                l.channels.forEach { ch -> put(JSONObject().put("id", ch.id).put("name", ch.name).put("logo", ch.logo ?: "").put("cat", ch.categoryId ?: "")) }
            }))
        }
        prefs(c).edit().putString(key(c), a.toString()).apply()
    }

    fun get(c: Context, name: String) = all(c).firstOrNull { it.name == name }

    /** Adds or removes; a new name makes a new list. Returns whether the channel is in it now. */
    fun toggle(c: Context, name: String, channel: LiveChannel): Boolean {
        val lists = all(c).toMutableList()
        val i = lists.indexOfFirst { it.name == name }
        if (i < 0) { lists += Entry(name.trim().take(30), listOf(channel)); save(c, lists); return true }
        val l = lists[i]
        val inIt = l.channels.any { it.id == channel.id }
        lists[i] = l.copy(channels = if (inIt) l.channels.filterNot { it.id == channel.id } else l.channels + channel)
        save(c, lists)
        return !inIt
    }

    fun delete(c: Context, name: String) = save(c, all(c).filterNot { it.name == name })
}
