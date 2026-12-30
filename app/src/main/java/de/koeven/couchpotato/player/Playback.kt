package de.koeven.couchpotato.player

import android.app.Activity
import android.content.Context
import android.content.Intent
import de.koeven.couchpotato.data.PlayItem
import de.koeven.couchpotato.data.SeriesInfo
import org.json.JSONArray

object Playback {
    const val EXTRA_ITEMS = "items"
    const val EXTRA_INDEX = "index"
    /** "launch:" key of our own player (not an app package, never shown as an app). */
    const val PLAYER_KEY = "~player"

    /** The player's task, if one is alive (it runs in its own task). */
    fun playerTask(context: Context): android.app.ActivityManager.AppTask? =
        (context.getSystemService(Context.ACTIVITY_SERVICE) as android.app.ActivityManager).appTasks.firstOrNull {
            runCatching { it.taskInfo.baseActivity?.className == PlayerActivity::class.java.name }.getOrDefault(false)
        }

    /** Starts the player with a playlist (e.g. the rest of a season, so episodes auto-advance). */
    fun start(context: Context, items: List<PlayItem>, startIndex: Int = 0) {
        if (items.isEmpty()) return
        val json = JSONArray(items.map { it.toJson() }).toString()
        val intent = Intent(context, PlayerActivity::class.java)
            .putExtra(EXTRA_ITEMS, json)
            .putExtra(EXTRA_INDEX, startIndex)
        // own task (see the manifest); a player still in the background is replaced
        intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TASK)
        de.koeven.couchpotato.data.SettingsStore(context).markLaunched(PLAYER_KEY)   // for the boot guard
        de.koeven.couchpotato.data.ScreenTime.leaveLauncher(context)   // kids: screen time runs from here
        context.startActivity(intent)
    }

    fun decode(json: String?): List<PlayItem> {
        if (json == null) return emptyList()
        val arr = JSONArray(json)
        return (0 until arr.length()).map { PlayItem.fromJson(arr.getJSONObject(it)) }
    }

    /** From the given episode to the end of the series (capped). */
    fun episodePlaylist(info: SeriesInfo, fromEpisodeId: Long, max: Int = 40): List<PlayItem> {
        val idx = info.episodes.indexOfFirst { it.id == fromEpisodeId }.coerceAtLeast(0)
        return info.episodes.drop(idx).take(max).map { PlayItem.episode(info, it) }
    }
}
