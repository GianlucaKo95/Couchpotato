package de.koeven.couchpotato.ui

import android.content.Context
import androidx.compose.runtime.Composable
import androidx.compose.runtime.remember
import androidx.compose.ui.platform.LocalContext

/**
 * Things only some devices can do. Each one says itself whether this device has it; Settings
 * (System & Info) and the player only show what is there. A new device ability = one more
 * entry here, not another special case in Settings or the player.
 */
interface DeviceFeature {
    /** Short name, e.g. for the summary under "System & Info". */
    val title: String
    /** One line under the folded row in Settings. */
    val summary: String get() = ""
    fun available(c: Context): Boolean
    /** Its block in Settings → System & Info; null when it has none. */
    val settings: (@Composable () -> Unit)?
}

object DeviceFeatures {
    /** Sleep timer that switches the device off (through the device's own ADB). */
    val standby = object : DeviceFeature {
        override val title = "Sleep-Timer"
        override val summary = "Schaltet das Gerät nach einer Zeit aus – auch in Netflix & Co."
        override fun available(c: Context) = true          // any Android TV device with network debugging
        override val settings: (@Composable () -> Unit) = { DeviceSleepSection() }
    }

    /** HDMI inputs and the maker's start screen – projectors and TVs with inputs, not Fire TV sticks. */
    val inputs = object : DeviceFeature {
        override val title = "HDMI"
        override val summary = "Zum HDMI-Eingang wechseln"
        override fun available(c: Context) =
            !android.os.Build.MANUFACTURER.equals("Amazon", true) ||
                de.koeven.couchpotato.data.Inputs.find(c).isNotEmpty()
        override val settings: (@Composable () -> Unit) = { InputSection() }
    }

    /** Sound over Sonos speakers in the player (≡ → Ton); needs the home Wi-Fi's multicast. */
    val sonos = object : DeviceFeature {
        override val title = "Sonos"
        override fun available(c: Context) = c.packageManager.hasSystemFeature("android.hardware.wifi") ||
            c.packageManager.hasSystemFeature("android.hardware.ethernet")
        override val settings: (@Composable () -> Unit)? = null   // chosen in the player menu
    }

    val all: List<DeviceFeature> = listOf(standby, inputs, sonos)

    fun available(c: Context): List<DeviceFeature> = all.filter { runCatching { it.available(c) }.getOrDefault(false) }
}

/** Settings → System & Info: one block per ability this device has. */
@Composable
internal fun DeviceFeatureSections() {
    val context = LocalContext.current
    val here = remember { DeviceFeatures.available(context) }
    for (f in here) f.settings?.let { block -> FoldPage(f.title, f.summary) { block() } }
}
