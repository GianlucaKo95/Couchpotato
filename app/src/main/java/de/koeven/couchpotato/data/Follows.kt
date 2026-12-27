package de.koeven.couchpotato.data

import android.content.Context
import org.json.JSONArray
import java.util.Locale

/**
 * Roadmap AP-3.5 – "Team folgen": words you follow ("Bayern", "Formel 1", "Tatort"), per profile in
 * the household file "couchpotato" (key "follow" + profile) – the same on Fire TV, Samsung and iPhone.
 * They fill the start-screen row "Heute live" and set reminders by themselves. Without any, the
 * row shows the big sports (see [DEFAULTS]) but sets no reminders.
 */
object Follows {
    val DEFAULTS = listOf("Bundesliga", "Champions League", "Europa League", "DFB-Pokal", "Länderspiel", "Formel 1", "Handball", "Darts", "Boxen", "NFL")

    private fun prefs(c: Context) = c.applicationContext.getSharedPreferences("couchpotato", Context.MODE_PRIVATE)
    private fun key(c: Context) = "follow" + Profiles.suffix(c)

    fun all(c: Context): List<String> = runCatching {
        val a = JSONArray(prefs(c).getString(key(c), null) ?: "[]")
        (0 until a.length()).map { a.getString(it) }.filter { it.isNotBlank() }
    }.getOrDefault(emptyList())

    fun follows(c: Context, term: String) = all(c).any { it.equals(term.trim(), ignoreCase = true) }

    /** On/off; returns whether it is followed now. */
    fun toggle(c: Context, term: String): Boolean {
        val t = term.trim().take(40)
        val list = all(c)
        val on = list.none { it.equals(t, ignoreCase = true) }
        val next = if (on) list + t else list.filterNot { it.equals(t, ignoreCase = true) }
        prefs(c).edit().putString(key(c), JSONArray(next).toString()).apply()
        return on
    }

    fun matches(title: String, terms: List<String>): Boolean {
        val t = title.lowercase(Locale.GERMANY)
        return terms.any { t.contains(it.lowercase(Locale.GERMANY)) }
    }
}
