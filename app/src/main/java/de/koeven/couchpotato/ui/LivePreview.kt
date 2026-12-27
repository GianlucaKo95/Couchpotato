package de.koeven.couchpotato.ui

import android.content.Context
import androidx.annotation.OptIn
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.viewinterop.AndroidView
import androidx.media3.common.MediaItem
import androidx.media3.common.PlaybackException
import androidx.media3.common.Player
import androidx.media3.common.util.UnstableApi
import androidx.media3.datasource.DefaultDataSource
import androidx.media3.datasource.DefaultHttpDataSource
import androidx.media3.exoplayer.ExoPlayer
import androidx.media3.exoplayer.source.DefaultMediaSourceFactory
import androidx.media3.ui.AspectRatioFrameLayout
import androidx.media3.ui.PlayerView
import androidx.tv.material3.ExperimentalTvMaterial3Api
import androidx.tv.material3.ListItem
import androidx.tv.material3.ListItemDefaults
import androidx.tv.material3.MaterialTheme
import androidx.tv.material3.Text
import coil.compose.AsyncImage
import de.koeven.couchpotato.data.LiveChannel
import de.koeven.couchpotato.data.PlayItem
import de.koeven.couchpotato.data.XtreamClient
import de.koeven.couchpotato.data.XtreamConfig

/**
 * The small running picture in Live TV (like on Samsung): a channel you stay on for a moment starts
 * by itself, OK goes full screen. One stream at a time – before the full-screen player starts, the
 * preview lets go of its connection ([stop]), so the provider never sees two.
 * The preview doesn't count as "zuletzt gesehen"; only full screen does (PlayerActivity).
 */
@OptIn(UnstableApi::class)
class LivePreview(private val context: Context) {
    var channel by mutableStateOf<LiveChannel?>(null)
        private set
    var failed by mutableStateOf(false)
        private set
    private var player: ExoPlayer? = null
    private var view: PlayerView? = null

    fun play(cfg: XtreamConfig, ch: LiveChannel) {
        if (channel?.id == ch.id && !failed) return
        channel = ch
        failed = false
        val http = DefaultHttpDataSource.Factory()
            .setUserAgent(XtreamClient.USER_AGENT)
            .setAllowCrossProtocolRedirects(true)
            .setConnectTimeoutMs(15_000)
            .setReadTimeoutMs(30_000)
        val p = player ?: ExoPlayer.Builder(context)
            .setMediaSourceFactory(DefaultMediaSourceFactory(DefaultDataSource.Factory(context, http)))
            .build().also { player = it }.apply {
                addListener(object : Player.Listener {
                    override fun onPlayerError(error: PlaybackException) { failed = true }
                    override fun onPlaybackStateChanged(state: Int) {
                        // live stream hiccup: start again
                        if (state == Player.STATE_ENDED) channel?.let { c -> channel = null; play(cfg, c) }
                    }
                })
            }
        view?.player = p
        p.setMediaItem(MediaItem.fromUri(XtreamClient.streamUrl(cfg, PlayItem.live(ch))))
        p.prepare()
        p.playWhenReady = true
    }

    /** Lets go of the stream (before full screen, leaving the screen, another app). */
    fun stop() {
        player?.release()
        player = null
        view?.player = null
        channel = null
        failed = false
    }

    fun attach(v: PlayerView) { view = v; v.player = player }
}

/** Preview picture with the channel's name and what's on now underneath. */
@Composable
fun LivePreviewPanel(
    preview: LivePreview,
    focused: LiveChannel?,
    nowPlaying: String?,
    modifier: Modifier = Modifier,
    next: de.koeven.couchpotato.data.EpgStore.Show? = null,
) {
    val playing = preview.channel
    val shown = playing ?: focused
    Column(modifier.padding(top = 26.dp)) {
        Box(
            Modifier
                .fillMaxWidth()
                .aspectRatio(16f / 9f)
                .clip(RoundedCornerShape(14.dp))
                .background(Color.Black),
            contentAlignment = Alignment.Center,
        ) {
            AndroidView(
                factory = { ctx ->
                    PlayerView(ctx).apply {
                        useController = false
                        resizeMode = AspectRatioFrameLayout.RESIZE_MODE_FIT
                        setShutterBackgroundColor(android.graphics.Color.BLACK)
                        setKeepContentOnPlayerReset(false)
                        isFocusable = false
                        preview.attach(this)
                    }
                },
                modifier = Modifier.fillMaxSize(),
            )
            when {
                preview.failed -> Text("Sender lässt sich gerade nicht abspielen", color = CpColors.TextMuted, style = MaterialTheme.typography.labelMedium)
                playing == null -> Text(
                    if (focused == null) "Sender auswählen – die Vorschau startet von selbst" else "Vorschau startet gleich …",
                    color = CpColors.TextMuted, style = MaterialTheme.typography.labelMedium,
                )
            }
        }
        if (shown != null) {
            Text(
                shown.name,
                style = MaterialTheme.typography.titleMedium,
                fontWeight = FontWeight.Medium,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
                modifier = Modifier.padding(top = 14.dp),
            )
            Text(
                nowPlaying?.let { "Jetzt: $it" } ?: " ",
                style = MaterialTheme.typography.bodyMedium,
                color = CpColors.TextSecondary,
                maxLines = 2,
                overflow = TextOverflow.Ellipsis,
                modifier = Modifier.padding(top = 4.dp),
            )
            if (next != null) {
                val hm = java.text.SimpleDateFormat("HH:mm", java.util.Locale.GERMANY)
                Text(
                    "Danach ${hm.format(java.util.Date(next.start))}: ${next.title}",
                    style = MaterialTheme.typography.bodyMedium,
                    color = CpColors.TextMuted,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                    modifier = Modifier.padding(top = 2.dp),
                )
            }
            Text(
                if (playing != null && playing.id == shown.id) "OK – Vollbild" else "OK – sofort im Vollbild",
                style = MaterialTheme.typography.labelMedium,
                color = CpColors.TextMuted,
                modifier = Modifier.padding(top = 10.dp),
            )
        }
    }
}

/** One channel in the Live TV list: logo, name, what's on now. */
@kotlin.OptIn(ExperimentalTvMaterial3Api::class)
@Composable
fun ChannelRow(
    channel: LiveChannel,
    favorite: Boolean,
    nowPlaying: String?,
    previewing: Boolean,
    onClick: () -> Unit,
    onLongClick: () -> Unit,
    modifier: Modifier = Modifier,
) {
    ListItem(
        selected = previewing,
        onClick = onClick,
        onLongClick = onLongClick,
        shape = ListItemDefaults.shape(RoundedCornerShape(12.dp)),
        colors = ListItemDefaults.colors(
            containerColor = Color.Transparent,
            contentColor = CpColors.Text,
            selectedContainerColor = Color.White.copy(alpha = 0.10f),
            selectedContentColor = CpColors.Text,
            focusedContainerColor = CpColors.Text,
            focusedContentColor = CpColors.Background,
        ),
        scale = ListItemDefaults.scale(focusedScale = 1.02f),
        leadingContent = {
            Box(
                Modifier.width(72.dp).height(40.dp).clip(RoundedCornerShape(6.dp)).background(CpColors.SurfaceHigh),
                contentAlignment = Alignment.Center,
            ) {
                if (channel.logo != null) {
                    AsyncImage(
                        model = channel.logo, contentDescription = null, contentScale = ContentScale.Fit,
                        modifier = Modifier.fillMaxSize().padding(horizontal = 6.dp, vertical = 4.dp),
                    )
                }
            }
        },
        headlineContent = {
            Text((if (favorite) "★ " else "") + channel.name, maxLines = 1, overflow = TextOverflow.Ellipsis, fontWeight = FontWeight.Medium)
        },
        supportingContent = nowPlaying?.let {
            { Text(it, maxLines = 1, overflow = TextOverflow.Ellipsis, style = MaterialTheme.typography.labelMedium) }
        },
        trailingContent = if (previewing) {
            { Row(horizontalArrangement = Arrangement.spacedBy(4.dp)) { Box(Modifier.size(8.dp).clip(RoundedCornerShape(4.dp)).background(CpColors.Accent)) } }
        } else null,
        modifier = modifier.fillMaxWidth(),
    )
}
