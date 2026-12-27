package de.koeven.couchpotato.player

import android.content.Context
import de.koeven.couchpotato.BuildConfig
import de.koeven.couchpotato.data.PlayItem
import org.json.JSONObject
import java.io.File
import java.io.IOException
import java.net.HttpURLConnection
import java.net.URL

/**
 * Roadmap AP-4.1 – subtitles from OpenSubtitles when the stream has none, through our own edge
 * function (the API key stays on the server, a subtitle loaded once is kept there for all devices).
 * Kept on the stick too, so the same episode never asks twice. Started only by hand.
 */
object OpenSubtitles {
    class Found(val file: File, val lang: String, val name: String)

    private fun cacheFile(c: Context, item: PlayItem, lang: String) =
        File(File(c.cacheDir, "subs").apply { mkdirs() }, item.key.replace(':', '_') + "_$lang.vtt")

    /** TMDB id from the details already on the stick (no request). */
    private fun tmdbId(c: Context, item: PlayItem): Long? {
        val f = if (item.kind == PlayItem.KIND_EPISODE) item.seriesId?.let { File(c.filesDir, "tmdb/s_$it.json") }
            else File(c.filesDir, "tmdb/m_${item.streamId}.json")
        return f?.takeIf { it.exists() }?.let { runCatching { JSONObject(it.readText()).optLong("id").takeIf { id -> id > 0 } }.getOrNull() }
    }

    /** Blocking – call off the main thread. Throws IOException with a German message. */
    fun fetch(c: Context, item: PlayItem, lang: String): Found {
        cacheFile(c, item, lang).takeIf { it.exists() && it.length() > 20 }?.let { return Found(it, lang, "") }
        if (BuildConfig.SUPABASE_URL.isBlank()) throw IOException("Untertitel-Suche nicht eingerichtet")
        val body = JSONObject().put("v", 1).put("lang", lang)
            .put("kind", if (item.kind == PlayItem.KIND_EPISODE) "episode" else "movie")
            .put("query", item.title)
        tmdbId(c, item)?.let { body.put("tmdb", it) }
        if (item.kind == PlayItem.KIND_EPISODE) {
            val m = Regex("S(\\d+)\\s*E(\\d+)").find(item.subtitle.orEmpty()) ?: throw IOException("Staffel und Folge unbekannt")
            body.put("season", m.groupValues[1].toInt()).put("episode", m.groupValues[2].toInt())
        }
        val conn = URL("${BuildConfig.SUPABASE_URL}/functions/v1/couchpotato-subtitles").openConnection() as HttpURLConnection
        try {
            conn.requestMethod = "POST"
            conn.connectTimeout = 15_000
            conn.readTimeout = 45_000
            conn.doOutput = true
            conn.setRequestProperty("Content-Type", "application/json")
            conn.setRequestProperty("apikey", BuildConfig.SUPABASE_PUBLISHABLE_KEY)
            conn.setRequestProperty("Authorization", "Bearer ${BuildConfig.SUPABASE_PUBLISHABLE_KEY}")
            conn.outputStream.use { it.write(body.toString().toByteArray()) }
            val ok = conn.responseCode in 200..299
            val text = (if (ok) conn.inputStream else conn.errorStream)?.bufferedReader()?.use { it.readText() }.orEmpty()
            val o = runCatching { JSONObject(text) }.getOrNull()
            if (!ok || o == null || !o.has("vtt")) throw IOException(o?.optString("error")?.ifBlank { null } ?: "Untertitel-Suche fehlgeschlagen (${conn.responseCode})")
            val f = cacheFile(c, item, lang)
            f.writeText(o.getString("vtt"))
            return Found(f, lang, o.optString("name"))
        } finally {
            conn.disconnect()
        }
    }
}
