package de.koeven.couchpotato.data

import android.content.Context
import org.json.JSONObject
import java.security.MessageDigest

/**
 * Roadmap AP-4.5 – groundwork for a second provider later (e.g. as a reserve), still without any
 * screen: every provider gets a short id (SHA-256 of server + user, first 8 hex digits – the same
 * on Fire TV, Samsung and iPhone), the household keeps a list of them ("providers") and which one
 * is in use ("providerActive"), and new progress entries carry it ("prov").
 * Nothing reads it yet; it only makes sure the data from now on can be told apart.
 */
object Providers {
    fun id(c: XtreamConfig): String? {
        val base = c.baseUrl.trim().trimEnd('/').lowercase()
        val user = c.user.trim().lowercase()
        if (base.isEmpty() || user.isEmpty()) return null
        val d = MessageDigest.getInstance("SHA-256").digest("$base|$user".toByteArray())
        return d.take(4).joinToString("") { "%02x".format(it) }
    }

    private fun prefs(ctx: Context) = ctx.applicationContext.getSharedPreferences("couchpotato", Context.MODE_PRIVATE)

    /** Id of the provider in use (from the saved login). */
    fun active(ctx: Context): String? = id(SettingsStore(ctx).config())

    /** After a login is saved (and once at start): registers it in the household list. */
    fun register(ctx: Context, c: XtreamConfig) {
        val id = id(c) ?: return
        val p = prefs(ctx)
        val all = runCatching { JSONObject(p.getString("providers", null) ?: "{}") }.getOrDefault(JSONObject())
        val host = runCatching { java.net.URI(c.baseUrl.trim()).host }.getOrNull() ?: c.baseUrl.trim()
        val changed = !all.has(id) || p.getString("providerActive", null) != id
        if (!changed) return
        if (!all.has(id)) all.put(id, JSONObject().put("host", host).put("at", System.currentTimeMillis()))
        p.edit().putString("providers", all.toString()).putString("providerActive", id).apply()
    }
}
