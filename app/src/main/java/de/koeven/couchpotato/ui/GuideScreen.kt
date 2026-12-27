package de.koeven.couchpotato.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.focusable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableLongStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.focus.onFocusChanged
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.input.key.Key
import androidx.compose.ui.input.key.KeyEventType
import androidx.compose.ui.input.key.key
import androidx.compose.ui.input.key.onPreviewKeyEvent
import androidx.compose.ui.input.key.type
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.tv.material3.MaterialTheme
import androidx.tv.material3.Text
import coil.compose.AsyncImage
import de.koeven.couchpotato.data.EpgStore
import de.koeven.couchpotato.data.LiveChannel
import de.koeven.couchpotato.data.Reminders
import de.koeven.couchpotato.data.SearchEntry
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale

/**
 * Roadmap AP-2.4 – TV-Guide: channels down, time across (3 hours visible), from the own
 * programme guide (EpgStore, no request). Favourites first, or every channel that has a guide.
 *
 * The grid is ONE focus target that moves a cursor (row + point in time) itself: Compose's own
 * focus search can't keep rows of different-length shows aligned. ◀ ▶ previous/next show (the
 * window follows), ▲ ▼ the show at the same time on the next channel, OK on a running show =
 * watch, on a future one = reminder (AP-3.3) on/off.
 */
@Composable
fun GuideScreen(vm: HomeViewModel) {
    val state by vm.state.collectAsState()
    val context = LocalContext.current
    val guide = remember { EpgStore.get(context) }
    // "fav", "all" or the name of an own channel list (AP-2.3)
    var filter by remember { mutableStateOf("fav") }
    val favs = state.favorites
    val lists = remember { de.koeven.couchpotato.data.ChannelLists.all(context) }
    val channels: List<LiveChannel> = remember(filter, favs, guide.loadedAt) {
        val withGuide = favs.filter { guide.hasGuide(it.id) }
        when (filter) {
            "fav" -> if (withGuide.isNotEmpty()) withGuide else vm.liveChannelsWithGuide()
            "all" -> withGuide + vm.liveChannelsWithGuide().filter { c -> favs.none { it.id == c.id } }
            else -> lists.firstOrNull { it.name == filter }?.channels.orEmpty().filter { guide.hasGuide(it.id) }
        }
    }
    val now = System.currentTimeMillis()
    var t0 by remember { mutableLongStateOf(floorHalfHour(now)) }
    var cursor by remember { mutableLongStateOf(now) }
    var row by remember { mutableIntStateOf(0) }
    var focused by remember { mutableStateOf(false) }
    var reminderTick by remember { mutableIntStateOf(0) }
    val list = rememberLazyListState()
    val grid = remember { FocusRequester() }
    LaunchedEffect(row) { if (channels.isNotEmpty()) list.animateScrollToItem(maxOf(0, row - 2)) }
    LaunchedEffect(channels) { row = row.coerceIn(0, maxOf(0, channels.size - 1)); runCatching { grid.requestFocus() } }

    val hm = remember { SimpleDateFormat("HH:mm", Locale.GERMANY) }
    val dayFmt = remember { SimpleDateFormat("EEEE, d. MMMM", Locale.GERMANY) }
    fun showsOf(c: LiveChannel) = guide.showsFor(c.id)
    fun at(c: LiveChannel, t: Long) = showsOf(c).firstOrNull { it.start <= t && it.stop > t }
    val current = channels.getOrNull(row)
    val show = current?.let { at(it, cursor) }

    Column(Modifier.fillMaxSize()) {
        TopBar(active = NavTab.Live)
        Row(
            Modifier.fillMaxWidth().padding(horizontal = ScreenPadding, vertical = 10.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            Text("TV-Guide", style = MaterialTheme.typography.headlineSmall, fontWeight = FontWeight.Medium)
            Text("  ·  " + dayFmt.format(Date(t0)), style = MaterialTheme.typography.bodyMedium, color = CpColors.TextMuted)
            Spacer(Modifier.weight(1f))
            TabPill("Favoriten", selected = filter == "fav") { filter = "fav"; row = 0 }
            lists.forEach { l -> TabPill(l.name, selected = filter == l.name) { filter = l.name; row = 0 } }
            TabPill("Alle mit Programm", selected = filter == "all") { filter = "all"; row = 0 }
        }
        // what the cursor is on
        Column(Modifier.padding(horizontal = ScreenPadding).height(78.dp)) {
            if (show != null && current != null) {
                val running = show.start <= now && show.stop > now
                val reminded = reminderTick >= 0 && Reminders.has(context, current.id, show.start)
                Text(show.title, style = MaterialTheme.typography.titleLarge, fontWeight = FontWeight.Medium, maxLines = 1, overflow = TextOverflow.Ellipsis)
                Text(
                    "${current.name}  ·  ${hm.format(Date(show.start))}–${hm.format(Date(show.stop))}" +
                        when {
                            running -> "  ·  läuft · OK: ansehen"
                            show.start > now -> if (reminded) "  ·  Erinnerung an · OK: aus" else "  ·  OK: erinnern"
                            else -> "  ·  vorbei"
                        },
                    style = MaterialTheme.typography.bodyMedium, color = CpColors.TextSecondary,
                )
            } else if (channels.isEmpty()) {
                Text(
                    if (guide.loadedAt == 0L) "Noch kein Programm geladen – Einstellungen → Verbindung → IPTV → Programm (EPG)."
                    else "Keiner deiner Favoriten hat Programm – „Alle mit Programm“ zeigt die Sender, die eins haben.",
                    color = CpColors.TextMuted,
                )
            } else Text("Kein Programm zu dieser Zeit", color = CpColors.TextMuted)
        }
        if (channels.isEmpty()) return@Column
        BoxWithConstraints(
            Modifier
                .fillMaxSize()
                .padding(start = ScreenPadding, end = ScreenPadding, bottom = 24.dp)
                .focusRequester(grid)
                .onFocusChanged { focused = it.isFocused }
                .onPreviewKeyEvent { e ->
                    if (e.type != KeyEventType.KeyDown) return@onPreviewKeyEvent false
                    val c = channels.getOrNull(row) ?: return@onPreviewKeyEvent false
                    val cur = at(c, cursor)
                    when (e.key) {
                        Key.DirectionRight -> {
                            cursor = (cur?.stop ?: (cursor + SLOT)).coerceAtMost(now + 7 * DAY)
                            if (cursor >= t0 + WINDOW - SLOT) t0 = floorHalfHour(cursor - SLOT)
                            true
                        }
                        Key.DirectionLeft -> {
                            val prev = showsOf(c).lastOrNull { it.stop <= (cur?.start ?: cursor) }
                            cursor = maxOf(prev?.start ?: (cursor - SLOT), now - 6 * HOUR)
                            if (cursor < t0) t0 = floorHalfHour(cursor)
                            true
                        }
                        Key.DirectionDown -> { if (row < channels.size - 1) row++; true }
                        Key.DirectionUp -> if (row > 0) { row--; true } else false   // first row: up into the pills
                        Key.DirectionCenter, Key.Enter, Key.NumPadEnter -> {
                            val s = cur
                            when {
                                s == null -> {}
                                s.start <= now && s.stop > now -> vm.live.play(context, channels, row)
                                s.start > now -> {
                                    val on = Reminders.toggle(context, c, s)
                                    reminderTick++
                                    Notice.show(if (on) "Erinnerung: ${s.title} um ${hm.format(Date(s.start))}" else "Erinnerung gelöscht")
                                }
                            }
                            true
                        }
                        else -> false
                    }
                }
                .focusable(),
        ) {
            val chW = 230.dp
            val gridW = maxWidth - chW
            fun x(t: Long) = gridW * ((t - t0).toFloat() / WINDOW)
            Column {
                // time ruler
                Row(Modifier.height(28.dp)) {
                    Spacer(Modifier.width(chW))
                    Box(Modifier.width(gridW)) {
                        for (k in 0 until (WINDOW / SLOT).toInt()) {
                            val t = t0 + k * SLOT
                            Text(hm.format(Date(t)), style = MaterialTheme.typography.labelMedium, color = CpColors.TextMuted, modifier = Modifier.offset(x = x(t)))
                        }
                    }
                }
                Box {
                    LazyColumn(state = list, verticalArrangement = Arrangement.spacedBy(6.dp)) {
                        itemsIndexed(channels, key = { _, c -> c.id }) { i, c ->
                            Row(Modifier.height(58.dp), verticalAlignment = Alignment.CenterVertically) {
                                Row(Modifier.width(chW).padding(end = 12.dp), verticalAlignment = Alignment.CenterVertically) {
                                    Box(Modifier.size(64.dp, 36.dp).clip(RoundedCornerShape(6.dp)).background(CpColors.SurfaceHigh), contentAlignment = Alignment.Center) {
                                        if (c.logo != null) AsyncImage(model = c.logo, contentDescription = null, contentScale = ContentScale.Fit, modifier = Modifier.fillMaxSize().padding(4.dp))
                                    }
                                    Text(c.name, maxLines = 1, overflow = TextOverflow.Ellipsis, style = MaterialTheme.typography.bodyMedium,
                                        fontWeight = if (i == row) FontWeight.SemiBold else FontWeight.Normal, modifier = Modifier.padding(start = 10.dp))
                                }
                                Box(Modifier.width(gridW).fillMaxHeight().clip(RoundedCornerShape(8.dp))) {
                                    for (s in showsOf(c)) {
                                        if (s.stop <= t0 || s.start >= t0 + WINDOW) continue
                                        val a = maxOf(s.start, t0); val b = minOf(s.stop, t0 + WINDOW)
                                        val sel = focused && i == row && s.start <= cursor && s.stop > cursor
                                        val running = s.start <= now && s.stop > now
                                        val reminded = reminderTick >= 0 && s.start > now && Reminders.has(context, c.id, s.start)
                                        Box(
                                            Modifier
                                                .offset(x = x(a))
                                                .width(maxOf(x(b) - x(a) - 3.dp, 2.dp))
                                                .fillMaxHeight()
                                                .clip(RoundedCornerShape(8.dp))
                                                .background(
                                                    when {
                                                        sel -> CpColors.Text
                                                        running -> Color.White.copy(alpha = 0.16f)
                                                        else -> Color.White.copy(alpha = 0.07f)
                                                    },
                                                )
                                                .then(if (sel) Modifier.border(2.dp, CpColors.Accent, RoundedCornerShape(8.dp)) else Modifier)
                                                .padding(horizontal = 10.dp),
                                            contentAlignment = Alignment.CenterStart,
                                        ) {
                                            Text(
                                                (if (reminded) "⏰ " else "") + s.title,
                                                maxLines = 1, overflow = TextOverflow.Ellipsis,
                                                style = MaterialTheme.typography.bodyMedium,
                                                color = if (sel) CpColors.Background else CpColors.Text,
                                            )
                                        }
                                    }
                                }
                            }
                        }
                    }
                    // now line
                    if (now in t0 until t0 + WINDOW) {
                        Box(Modifier.offset(x = chW + x(now)).width(2.dp).fillMaxHeight().background(CpColors.Accent))
                    }
                }
            }
        }
    }
}

private const val HOUR = 3_600_000L
private const val DAY = 24 * HOUR
private const val SLOT = HOUR / 2
private const val WINDOW = 3 * HOUR

private fun floorHalfHour(t: Long): Long = t - Math.floorMod(t, SLOT)
