package de.koeven.couchpotato.data

import android.app.Activity
import android.app.Application
import android.content.Context
import android.os.Bundle
import org.json.JSONArray
import org.json.JSONObject

/**
 * Roadmap AP-3.3 – reminders for shows from the TV-Guide. Kept in the household file
 * "couchpotato" (key "reminders"), so one set on any TV (later also the iPhone) reaches all TVs.
 * A minute before: a note (over other apps too); at the start, when Couchpotato is in front, it
 * switches to the channel by itself.
 */
object Reminders {
    private const val KEY = "reminders"

    data class Item(val channel: LiveChannel, val start: Long, val stop: Long, val title: String)

    private fun prefs(c: Context) = c.applicationContext.getSharedPreferences("couchpotato", Context.MODE_PRIVATE)

    fun all(c: Context): List<Item> = runCatching {
        val a = JSONArray(prefs(c).getString(KEY, null) ?: "[]")
        (0 until a.length()).map { i ->
            val o = a.getJSONObject(i)
            Item(
                LiveChannel(o.getLong("ch"), o.optString("name"), o.optString("logo").ifEmpty { null }, o.optString("cat").ifEmpty { null }),
                o.getLong("start"), o.optLong("stop"), o.optString("title"),
            )
        }
    }.getOrDefault(emptyList())

    private fun save(c: Context, items: List<Item>) {
        val a = JSONArray()
        items.forEach { r ->
            a.put(JSONObject().put("ch", r.channel.id).put("name", r.channel.name).put("logo", r.channel.logo ?: "")
                .put("cat", r.channel.categoryId ?: "").put("start", r.start).put("stop", r.stop).put("title", r.title))
        }
        prefs(c).edit().putString(KEY, a.toString()).apply()
    }

    fun has(c: Context, channelId: Long, start: Long) = all(c).any { it.channel.id == channelId && it.start == start }

    /** On/off; returns whether it is on now. Old ones are cleared on the way. */
    fun toggle(c: Context, channel: LiveChannel, show: EpgStore.Show): Boolean {
        val now = System.currentTimeMillis()
        val list = all(c).filter { it.stop > now || it.start > now - 3_600_000L }
        val on = list.none { it.channel.id == channel.id && it.start == show.start }
        save(c, if (on) list + Item(channel, show.start, show.stop, show.title) else list.filterNot { it.channel.id == channel.id && it.start == show.start })
        return on
    }

    /**
     * AP-3.5 – reminders for what you follow (next 36 hours, at most 12 at a time). A reminder you
     * deleted yourself comes back only if the show moves; that is fine for now.
     */
    fun addFollowed(c: Context, hits: List<Pair<LiveChannel, EpgStore.Show>>) {
        if (hits.isEmpty()) return
        val now = System.currentTimeMillis()
        val list = all(c).filter { it.stop > now }.toMutableList()
        var added = false
        for ((ch, s) in hits) {
            if (list.size >= 12) break
            if (list.any { it.channel.id == ch.id && it.start == s.start } || list.any { it.title == s.title && it.start == s.start }) continue
            if (s.start <= now) continue
            list += Item(ch, s.start, s.stop, s.title); added = true
        }
        if (added) save(c, list)
    }

    private val noted = HashSet<String>()
    private val switched = HashSet<String>()

    /** Every 20 s from the launcher. [onNote] a minute before, [onSwitch] at the start (only in front). */
    fun check(c: Context, onNote: (Item) -> Unit, onSwitch: (Item) -> Unit) {
        val now = System.currentTimeMillis()
        for (r in all(c)) {
            val key = "${r.channel.id}@${r.start}"
            if (r.start - now in 0..75_000 && noted.add(key)) onNote(r)
            if (now >= r.start && now < r.start + 120_000 && switched.add(key) && Foreground.inFront) onSwitch(r)
        }
    }

    /** Is one of Couchpotato's screens (launcher or player) in front? */
    object Foreground : Application.ActivityLifecycleCallbacks {
        @Volatile private var resumed = 0
        val inFront get() = resumed > 0
        fun install(app: Application) = app.registerActivityLifecycleCallbacks(this)
        override fun onActivityResumed(a: Activity) { resumed++ }
        override fun onActivityPaused(a: Activity) { resumed = maxOf(0, resumed - 1) }
        override fun onActivityCreated(a: Activity, b: Bundle?) {}
        override fun onActivityStarted(a: Activity) {}
        override fun onActivityStopped(a: Activity) {}
        override fun onActivitySaveInstanceState(a: Activity, b: Bundle) {}
        override fun onActivityDestroyed(a: Activity) {}
    }
}
