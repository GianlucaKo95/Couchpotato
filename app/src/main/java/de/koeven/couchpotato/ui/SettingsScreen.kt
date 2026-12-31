@file:OptIn(androidx.compose.ui.ExperimentalComposeUiApi::class)
package de.koeven.couchpotato.ui

import androidx.compose.ui.input.key.onPreviewKeyEvent
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.focusable
import androidx.compose.ui.focus.focusProperties
import androidx.compose.ui.input.key.type
import androidx.compose.ui.input.key.key
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.OutlinedTextField
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.key
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.focus.onFocusChanged
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.input.PasswordVisualTransformation
import androidx.compose.ui.text.input.VisualTransformation
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.window.Dialog
import androidx.tv.material3.ExperimentalTvMaterial3Api
import androidx.tv.material3.ListItem
import androidx.tv.material3.ListItemDefaults
import androidx.tv.material3.MaterialTheme
import androidx.tv.material3.Text
import de.koeven.couchpotato.data.HomeRows
import de.koeven.couchpotato.data.MediaWatcher
import de.koeven.couchpotato.data.SearchEntry
import de.koeven.couchpotato.data.XtreamClient
import de.koeven.couchpotato.data.XtreamConfig
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale
import androidx.compose.material3.MaterialTheme as M3Theme
import androidx.compose.material3.Text as M3Text
import androidx.compose.material3.darkColorScheme as m3DarkColorScheme

/** Grouped by what you want to do, not by technology; rarely needed things under "Erweitert". */
/** Six places instead of nine: what belongs together is on one page (with sub-headings). */
private enum class Section(val label: String, val group: String) {
    Profiles("Profile & Kinderschutz", "Familie"),
    Home("Startbildschirm", "Fernsehen"),
    Live("Live-TV", "Fernsehen"),
    Login("IPTV-Zugang", "Verbindung"),
    Devices("Geräte & Haushalt", "Verbindung"),
    System("System & Info", "Mehr"),
}

/** One quiet line under each section in the list: how things stand, so you know where to go. */
private fun summary(s: Section, state: HomeState): String = when (s) {
    Section.Profiles -> "${state.profiles.size.coerceAtLeast(1)} " + (if (state.profiles.size == 1) "Profil" else "Profile") +
        (if (state.profiles.any { it.kid }) (if (state.hasPin) " · PIN an" else " · ohne PIN") else "")
    Section.Home -> "${state.rowOrder.size} Reihen · Weiterschauen"
    Section.Live -> if (state.favorites.isEmpty()) "Senderliste, Favoriten" else "${state.favorites.size} Favoriten"
    Section.Login -> if (state.configured) "verbunden" else "nicht eingerichtet"
    Section.Devices -> "Haushalt, Hausgeist"
    Section.System -> "Version ${de.koeven.couchpotato.BuildConfig.VERSION_NAME}"
}

/** Einstellungen (design B): sections on the left, the chosen section on the right. */
@OptIn(ExperimentalTvMaterial3Api::class, androidx.compose.foundation.ExperimentalFoundationApi::class)
@Composable
fun SettingsScreen(vm: HomeViewModel, onDone: () -> Unit) {
    val state by vm.state.collectAsState()
    var section by remember {
        mutableStateOf(
            when {
                vm.settingsSection.also { vm.settingsSection = null } == "profiles" -> Section.Profiles
                state.configured -> Section.Home
                else -> Section.Login
            }
        )
    }
    var status by remember { mutableStateOf<String?>(null) }
    var jumpToContent by remember { mutableStateOf(false) }   // OK on a section: focus goes to its settings
    val focusManager = androidx.compose.ui.platform.LocalFocusManager.current
    val navFocus = remember { FocusRequester() }
    var contentHasFocus by remember { mutableStateOf(false) }
    // When the focused row disappears (a sub-page opens or closes, a button gets disabled while
    // busy, a block is swapped), Compose drops the focus and the next press lands in the top bar.
    // Then put it back into the settings – unless the user moved it away with the arrows or Back.
    var lastNavKey by remember { mutableStateOf(0L) }
    var refocus by remember { mutableStateOf(0) }
    // into a page from the left: always to its first row (not the row at the height of the menu point)
    val topAnchor = remember { FocusRequester() }
    var anchorHit by remember { mutableStateOf(0) }
    var lastKeyUp by remember { mutableStateOf(false) }
    LaunchedEffect(anchorHit) {
        if (anchorHit == 0) return@LaunchedEffect
        // the invisible anchor at the very top hands the focus on: down to the first row,
        // or – when you came up from the first row – on up to the top bar
        focusManager.moveFocus(if (lastKeyUp) androidx.compose.ui.focus.FocusDirection.Up else androidx.compose.ui.focus.FocusDirection.Down)
    }
    // Back inside a section: to that section in the list on the left, not out of the settings
    androidx.activity.compose.BackHandler(enabled = contentHasFocus) { runCatching { navFocus.requestFocus() } }

    LaunchedEffect(Unit) {
        delay(150)
        runCatching { navFocus.requestFocus() }
    }

    LaunchedEffect(refocus) {
        if (refocus == 0) return@LaunchedEffect
        delay(150)                           // a sub-page's own first row may take it first
        if (contentHasFocus) return@LaunchedEffect
        runCatching { navFocus.requestFocus() }
        delay(60)
        focusManager.moveFocus(androidx.compose.ui.focus.FocusDirection.Right)
    }

    LaunchedEffect(jumpToContent, section) {
        if (jumpToContent) {
            delay(80)
            focusManager.moveFocus(androidx.compose.ui.focus.FocusDirection.Right)
            jumpToContent = false
        }
    }

    M3Theme(
        colorScheme = m3DarkColorScheme(
            primary = CpColors.Accent,
            surface = CpColors.Surface,
            onSurface = CpColors.Text,
            background = CpColors.Background,
        )
    ) {
        Column(Modifier.fillMaxSize().onPreviewKeyEvent { e ->
            if (e.key in NAV_KEYS) lastNavKey = android.os.SystemClock.uptimeMillis()
            if (e.type == androidx.compose.ui.input.key.KeyEventType.KeyDown && e.key in NAV_KEYS)
                lastKeyUp = e.key == androidx.compose.ui.input.key.Key.DirectionUp
            false
        }) {
            TopBar(active = NavTab.None, showContentTabs = state.configured, activeIcon = "settings")
            Spacer(Modifier.height(22.dp))
            Row(
                Modifier
                    .fillMaxSize()
                    .padding(horizontal = ScreenPadding),
                horizontalArrangement = Arrangement.spacedBy(32.dp),
            ) {
                // ---------------- section list ----------------
                Column(Modifier.width(260.dp)) {
                    Text(
                        "Einstellungen",
                        style = MaterialTheme.typography.titleLarge,
                        fontWeight = FontWeight.Medium,
                        modifier = Modifier.padding(start = 12.dp, bottom = 10.dp),
                    )
                    LazyColumn(verticalArrangement = Arrangement.spacedBy(2.dp)) {
                        items(Section.values().toList()) { s ->
                            // group heading above the first section of each group
                            if (s.ordinal == 0 || Section.values()[s.ordinal - 1].group != s.group) {
                                Text(
                                    s.group,
                                    style = MaterialTheme.typography.labelLarge,
                                    color = CpColors.TextMuted,
                                    modifier = Modifier.padding(start = 12.dp, top = if (s.ordinal == 0) 0.dp else 24.dp, bottom = 8.dp),
                                )
                            }
                            NavRow(
                                label = s.label,
                                summary = summary(s, state),
                                selected = s == section,
                                onClick = { section = s; jumpToContent = true },
                                modifier = Modifier
                                    .onFocusChanged { if (it.isFocused) section = s }
                                    .then(if (s == section) Modifier.focusRequester(navFocus) else Modifier),
                            )
                        }
                        item {
                            Spacer(Modifier.height(10.dp))
                            NavRow(label = "Zurück", selected = false, muted = true, onClick = onDone)
                        }
                    }
                }

                // ---------------- content ----------------
                // scroll only as far as needed (the TV default pulls the focused row up and cuts off the top)
                val contentScroll = rememberScrollState()
                val scrollSpec = remember(contentScroll) { MinimalScroll(contentScroll) }
                androidx.compose.runtime.CompositionLocalProvider(
                    androidx.compose.foundation.gestures.LocalBringIntoViewSpec provides scrollSpec,
                ) {
                Column(
                    Modifier
                        .onFocusChanged {
                            val lost = contentHasFocus && !it.hasFocus
                            contentHasFocus = it.hasFocus
                            if (lost && android.os.SystemClock.uptimeMillis() - lastNavKey > 400) refocus++
                        }
                        .focusProperties {
                            enter = { if (it == androidx.compose.ui.focus.FocusDirection.Right) topAnchor else FocusRequester.Default }
                        }
                        .weight(1f)
                        .verticalScroll(contentScroll)
                        .padding(bottom = 40.dp, end = 6.dp),
                    verticalArrangement = Arrangement.spacedBy(10.dp),
                ) {
                    androidx.compose.foundation.layout.Box(
                        Modifier.size(1.dp).focusRequester(topAnchor)
                            .onFocusChanged { if (it.isFocused) anchorHit++ }
                            .focusable()
                    )
                    when (section) {
                        Section.Login -> LoginSection(vm) { status = it }
                        Section.Home -> {
                            HomeSection(vm, state) { status = it }
                            FoldPage("Weiterschauen", "Was in der Reihe „Weiterschauen“ landet und wie lange") { ContinueSection(vm, state) }
                        }
                        Section.Live -> LiveSection(vm, state)
                        Section.Devices -> {
                            CloudSyncSection(vm)
                            FoldPage("Hausgeist", "Fernseher per Sprache steuern") { HausgeistSection() }
                        }
                        Section.Profiles -> ProfilesSection(vm, state)
                        Section.System -> {
                            AboutSection(state)
                            FoldPage("Wiedergabe", "Puffer, Bildrate, Tunneling – bei Stocken oder Bildfehlern") { PlaybackSection() }   // AP-4.3
                            DeviceFeatureSections()      // only what this device can do (DeviceFeatures.kt)
                            FoldPage("Katalog & Anfragen", "Abgleich, Bilder, Film-Details, Programm (EPG)") { CatalogSection(vm, state) { status = it } }
                        }
                    }
                    status?.let {
                        Text(
                            it,
                            style = MaterialTheme.typography.bodyMedium,
                            color = if (it.startsWith("Fehler")) CpColors.Error else CpColors.Accent,
                            modifier = Modifier.padding(top = 8.dp),
                        )
                    }
                }
                }
            }
        }
    }
}

// =====================================================================================
// Sections
// =====================================================================================

/**
 * Scrolls a focused row into view only when it is not fully visible – nothing moves while it is.
 * When it has to move, it moves a bit further, so the heading and text above a row (moving up) or
 * the note below it (moving down) come along; at the top of a page you see its heading again.
 */
@OptIn(androidx.compose.foundation.ExperimentalFoundationApi::class)
private class MinimalScroll(private val scroll: androidx.compose.foundation.ScrollState) : androidx.compose.foundation.gestures.BringIntoViewSpec {
    override fun calculateScrollDistance(offset: Float, size: Float, containerSize: Float): Float {
        // a row near the top of the page (the first rows under the heading): show the page from the very top
        val fromTop = offset + scroll.value
        if (fromTop + size <= containerSize * 0.85f) return -scroll.value.toFloat()
        val room = (containerSize - size).coerceAtLeast(0f)
        return when {
            offset >= 0f && offset + size <= containerSize -> 0f
            size > containerSize -> offset
            offset < 0f -> offset - room * 0.45f                       // up: row ends up a bit below the middle
            else -> offset + size - containerSize + room * 0.3f         // down: some space below the row
        }
    }
}

/** Keys that move the focus on purpose (then it may leave the settings content). */
private val NAV_KEYS = setOf(
    androidx.compose.ui.input.key.Key.DirectionUp, androidx.compose.ui.input.key.Key.DirectionDown,
    androidx.compose.ui.input.key.Key.DirectionLeft, androidx.compose.ui.input.key.Key.DirectionRight,
    androidx.compose.ui.input.key.Key.Back, androidx.compose.ui.input.key.Key.Escape,
)
