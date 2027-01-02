package de.koeven.couchpotato.ui

import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.platform.LocalContext
import de.koeven.couchpotato.player.FrameRateMatch
import de.koeven.couchpotato.player.PlaybackOptions

/** Roadmap AP-4.3 – Wiedergabe: buffer, decoder fallback, tunneling, frame rate. Applies from the next start of the player. */
@Composable
internal fun PlaybackSection() {
    val c = LocalContext.current
    var live by remember { mutableStateOf(PlaybackOptions.liveBuffer(c)) }
    var vod by remember { mutableStateOf(PlaybackOptions.vodBuffer(c)) }
    var fallback by remember { mutableStateOf(PlaybackOptions.decoderFallback(c)) }
    var tunnel by remember { mutableStateOf(PlaybackOptions.tunneling(c)) }
    var afr by remember { mutableStateOf(FrameRateMatch.enabled(c)) }

    SectionTitle("Wiedergabe", "Für Stocken oder Bildfehler · gilt ab dem nächsten Start des Players")
    fun stepLive(d: Int) { live = (live + d + 3) % 3; PlaybackOptions.setLiveBuffer(c, live) }
    SettingRow(
        title = "Puffer Live-TV",
        description = "Mehr Puffer = seltener Stocken, das Bild startet etwas später",
        value = PlaybackOptions.LIVE_LABELS[live],
        onStep = { stepLive(it) },
    ) { stepLive(1) }
    fun stepVod(d: Int) { vod = (vod + d + 3) % 3; PlaybackOptions.setVodBuffer(c, vod) }
    SettingRow(
        title = "Puffer Filme & Serien",
        description = "Klein für Sticks mit wenig Speicher, groß für langsames Internet",
        value = PlaybackOptions.VOD_LABELS[vod],
        onStep = { stepVod(it) },
    ) { stepVod(1) }
    SettingRow(
        title = "Software-Decoder als Rückfall",
        description = "Wenn der Hardware-Decoder ein Format nicht schafft, einen anderen Decoder versuchen",
        value = if (fallback) "an" else "aus",
    ) { fallback = !fallback; PlaybackOptions.setDecoderFallback(c, fallback) }
    SettingRow(
        title = "Tunneling (4K/HDR)",
        description = "Bild und Ton direkt an den Fernseher – kann 4K flüssiger machen; nicht zusammen mit Sonos",
        value = if (tunnel) "an" else "aus",
    ) { tunnel = !tunnel; PlaybackOptions.setTunneling(c, tunnel) }
    SettingRow(
        title = "Bildrate anpassen",
        description = "Fernseher auf 24/25/50 Hz des Inhalts umschalten – ruckelfreier bei Kameraschwenks. Das Bild ist dabei kurz schwarz; manche Fernseher brauchen lange oder Ton und Bild laufen danach auseinander. Standard: aus",
        value = if (afr) "an" else "aus",
    ) { afr = !afr; FrameRateMatch.setEnabled(c, afr) }
}
