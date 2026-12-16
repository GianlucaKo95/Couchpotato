package de.koeven.couchpotato.ui

import androidx.compose.ui.input.key.onPreviewKeyEvent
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

/** In-app update: look for a newer build, download it, let Android install it. */
@Composable
internal fun UpdateRow() {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    var release by remember { mutableStateOf(de.koeven.couchpotato.data.Updater.known(context)) }
    var status by remember { mutableStateOf<String?>(de.koeven.couchpotato.data.Updater.lastProblem(context)) }
    var busy by remember { mutableStateOf(false) }
    val updater = de.koeven.couchpotato.data.Updater
    if (!updater.configured) return
    // opening "Über Couchpotato" always asks GitHub for the newest build (1 small request) –
    // otherwise an older build found hours ago would be offered here
    androidx.compose.runtime.LaunchedEffect(Unit) {
        runCatching { updater.check(context, force = true) }
            .onSuccess { release = it }
            .onFailure { status = "Suche fehlgeschlagen: ${it.message ?: it.javaClass.simpleName}" }
    }
    val r = release
    SettingRow(
        title = if (r != null) "Update verfügbar: Build ${r.build}" else "Updates",
        description = status ?: if (r != null) "Du hast Build ${updater.currentBuild}. Deine Daten bleiben beim Update erhalten."
            else "Build ${updater.currentBuild} – sucht stündlich selbst nach neuen Versionen",
        value = when {
            busy -> "…"
            r == null -> "Jetzt suchen"
            !updater.canInstall(context) -> "Installieren erlauben"
            else -> "Installieren"
        },
    ) {
        if (busy) return@SettingRow
        when {
            r == null -> scope.launch {
                busy = true
                status = try {
                    release = updater.check(context, force = true)
                    if (release == null) "Couchpotato ist aktuell." else null
                } catch (e: Exception) { "Fehler: ${e.message ?: "Update-Server nicht erreichbar"}" }
                busy = false
            }
            !updater.canInstall(context) -> {
                status = "Bei Couchpotato „Apps unbekannter Herkunft“ einschalten, dann zurück und noch einmal OK."
                updater.openInstallPermission(context)
            }
            else -> scope.launch {
                busy = true
                status = try {
                    // the newest build, not the one found earlier
                    val newest = runCatching { updater.check(context, force = true) }.getOrNull() ?: r
                    release = newest
                    updater.install(context, newest) { pct -> status = "Lade herunter … $pct %" }
                    "Gleich fragt Fire TV, ob installiert werden soll – mit „Installieren“ bestätigen."
                } catch (e: Exception) {
                    "Fehler: ${e.message ?: e.javaClass.simpleName}".also { updater.setProblem(context, it) }
                }
                busy = false
            }
        }
    }
}

@Composable
internal fun AboutSection(state: HomeState) {
    val context = LocalContext.current
    val version = remember {
        runCatching { context.packageManager.getPackageInfo(context.packageName, 0).versionName }.getOrNull() ?: "?"
    }
    SectionTitle("Über Couchpotato", "Dein eigener Startbildschirm für Fire TV – ohne Werbung.")
    UpdateRow()
    Hint(
        "Film- und Serieninfos: Dieses Produkt nutzt die TMDB-API, ist aber nicht von TMDB " +
            "unterstützt oder zertifiziert (themoviedb.org)."
    )
    Row(horizontalArrangement = Arrangement.spacedBy(12.dp)) {
        StatCard("Version", version, " ", Modifier.weight(1f))
        StatCard("IPTV", if (state.configured) "verbunden" else "nicht eingerichtet", " ", Modifier.weight(1f))
    }
    Hint(
        "Schutz vor Sperren: Anfragen gehen einzeln mit 2,5 s Pause raus, höchstens " +
            "${XtreamClient.MAX_PER_HOUR} pro Stunde (Hintergrund 20). Antwortet der Anbieter mit einer Sperre, " +
            "pausiert Couchpotato 15 Minuten – auch über einen Neustart hinweg."
    )
    // last crash (if any) – the reason, readable on the TV
    var crash by remember { mutableStateOf(de.koeven.couchpotato.data.CrashLog.last(context)) }
    crash?.let { report ->
        Text(
            "Letzter Absturz",
            style = MaterialTheme.typography.titleSmall,
            fontWeight = FontWeight.Medium,
            color = CpColors.Error,
            modifier = Modifier.padding(top = 10.dp),
        )
        Text(
            report.lineSequence().take(14).joinToString("\n"),
            style = MaterialTheme.typography.bodyMedium,
            color = CpColors.TextMuted,
        )
        SettingRow(title = "Absturzbericht löschen", value = "Löschen") {
            de.koeven.couchpotato.data.CrashLog.clear(context)
            crash = null
        }
    }
}

// =====================================================================================
// Building blocks
// =====================================================================================

/** HDMI & co. on projectors: what Couchpotato found, and a way to switch. */
@Composable
internal fun InputSection() {
    val context = LocalContext.current
    val found = remember { de.koeven.couchpotato.data.Inputs.find(context, fresh = true) }
    val info = remember { de.koeven.couchpotato.data.Inputs.describe(context) }
    if (found.isEmpty() && android.os.Build.MANUFACTURER.equals("Amazon", true)) return   // Fire TV stick: no inputs
    SectionTitle("Eingang (HDMI)", "Wechselt zum HDMI-Eingang des Beamers – auch mit der Quelle-Taste der Fernbedienung oder der Kachel „Beamer · HDMI“ bei den Apps")
    if (found.isEmpty()) {
        SettingRow(title = "HDMI-Eingang", description = info, value = "nicht gefunden") {}
    }
    for (src in found) {
        SettingRow(
            title = src.label,
            description = "OK: umschalten. Zurück zu Couchpotato mit der Zurück- oder Home-Taste",
            value = "wechseln",
        ) { de.koeven.couchpotato.data.Inputs.open(context, src.key) }
    }
    for (home in remember { de.koeven.couchpotato.data.Inputs.otherHomes(context) }) {
        SettingRow(
            title = "Startseite des Beamers",
            description = "Öffnet den alten Startbildschirm (${home.packageName}) – dort geht die Signalquelle. Zurück mit der Home-Taste",
            value = "öffnen",
        ) { de.koeven.couchpotato.data.AppsRepository.launch(context, home.flattenToShortString()) }
    }
    // the projector's own windows: one of them is its "Signalquelle" – try them out
    val windows = remember { de.koeven.couchpotato.data.Inputs.candidates(context) }
    if (windows.isEmpty()) Hint("Hersteller-Apps auf diesem Gerät: " + remember { de.koeven.couchpotato.data.Inputs.vendorPackages(context) })
    if (windows.isNotEmpty()) {
        Hint("Klappt HDMI oben nicht, ist es meist eins dieser Fenster des Beamers. Durchprobieren und mir sagen, welches das HDMI-Bild zeigt:")
        for (w in windows) {
            SettingRow(
                title = w.label.substringBefore(" · "),
                description = w.label.substringAfter(" · ") + if (w.exported) "" else " · nur über ADB (Sleep-Timer „Gerät ausschalten“)",
                value = "öffnen",
            ) {
                if (!de.koeven.couchpotato.data.Inputs.open(context, w.key)) {
                    android.widget.Toast.makeText(context, "Lässt sich nicht öffnen" + if (w.exported) "" else " – erst „Gerät ausschalten (Standby)“ einrichten", android.widget.Toast.LENGTH_LONG).show()
                }
            }
        }
    }
}

/** Sleep timer → the device's power button (smart projector: standby, lamp off). */
@Composable
internal fun DeviceSleepSection() {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    var on by remember { mutableStateOf(de.koeven.couchpotato.player.DeviceSleep.enabled(context)) }
    var note by remember { mutableStateOf<String?>(null) }
    var busy by remember { mutableStateOf(false) }
    SectionTitle("Sleep-Timer", "Schaltet den Beamer aus – egal ob gerade Couchpotato, YouTube oder Netflix läuft")
    val choices = listOf(0, 15, 30, 45, 60, 90, 120)
    var left by remember { mutableStateOf(de.koeven.couchpotato.player.GlobalSleep.minutesLeft(context)) }
    androidx.compose.runtime.LaunchedEffect(Unit) {
        while (true) { kotlinx.coroutines.delay(20_000); left = de.koeven.couchpotato.player.GlobalSleep.minutesLeft(context) }
    }
    fun pick(step: Int) {
        // from the running time to the next/previous choice
        val cur = left?.let { l -> choices.lastOrNull { it in 1..l.toInt() } ?: 15 } ?: 0
        val next = choices[(choices.indexOf(cur) + step + choices.size) % choices.size]
        if (next == 0) de.koeven.couchpotato.player.GlobalSleep.cancel(context) else de.koeven.couchpotato.player.GlobalSleep.set(context, next)
        left = de.koeven.couchpotato.player.GlobalSleep.minutesLeft(context)
    }
    SettingRow(
        title = "Sleep-Timer",
        description = if (!on) "Erst unten „Gerät ausschalten“ einrichten – sonst kann der Timer den Beamer nicht ausschalten"
            else if (left != null) "Beamer geht in $left Min. aus – egal welche App läuft. ◀ ▶ ändern"
            else "◀ ▶ oder OK: 15, 30, 45, 60, 90 oder 120 Minuten",
        value = left?.let { "noch $it Min." } ?: "aus",
        onStep = { d -> if (on) pick(d) },
    ) { if (on) pick(1) }
    SettingRow(
        title = "Gerät ausschalten (Standby)",
        description = note ?: if (on) "An: der Beamer schaltet sich danach aus, wie mit „Ausschalten“ im Power-Menü"
            else "Aus: nur die Wiedergabe stoppt. Braucht einmalig „ADB über Netzwerk“ in den Entwickleroptionen des Beamers.",
        value = when { busy -> "warte auf Bestätigung …"; on -> "an"; else -> "aus" },
    ) {
        if (busy) return@SettingRow
        if (on) {
            de.koeven.couchpotato.player.DeviceSleep.disable(context)
            on = false
            note = null
            return@SettingRow
        }
        busy = true
        note = "Der Beamer fragt gleich, ob er Couchpotato vertrauen soll: „Immer zulassen“ anhaken und OK."
        scope.launch {
            val err = kotlinx.coroutines.withContext(kotlinx.coroutines.Dispatchers.IO) { de.koeven.couchpotato.player.DeviceSleep.setup(context) }
            busy = false
            on = err == null
            note = err ?: "Eingerichtet."
        }
    }
}
