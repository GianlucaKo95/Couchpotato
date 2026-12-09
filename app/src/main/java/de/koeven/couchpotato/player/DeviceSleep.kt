package de.koeven.couchpotato.player

import android.content.Context
import android.os.Build
import dadb.AdbKeyPair
import dadb.Dadb
import java.io.File
import java.net.ConnectException
import java.net.SocketTimeoutException

/**
 * The sleep timer switches the device off like its power button (smart projector: real standby,
 * lamp off). Apps may not press that button – so Couchpotato asks the device's own debugging
 * interface (ADB over the network, on the device itself: 127.0.0.1:5555). The user switches that
 * on once and confirms "Couchpotato" in the system dialog. Locking the screen only blanked the
 * picture on the HY200, the lamp stayed on.
 */
object DeviceSleep {
    private const val PORT = 5555
    private fun prefs(c: Context) = c.applicationContext.getSharedPreferences("devicesleep", Context.MODE_PRIVATE)

    fun enabled(c: Context): Boolean = prefs(c).getBoolean("on", false)

    fun disable(c: Context) = prefs(c).edit().putBoolean("on", false).apply()

    private fun keys(c: Context): AdbKeyPair {
        val dir = File(c.filesDir, "adb")
        val priv = File(dir, "adbkey")
        val pub = File(dir, "adbkey.pub")
        if (!priv.exists() || !pub.exists()) AdbKeyPair.generate(priv, pub)
        return AdbKeyPair.read(priv, pub)
    }

    private fun shell(c: Context, cmd: String, timeoutMs: Int): String =
        Dadb.create("127.0.0.1", PORT, keys(c), connectTimeout = 3_000, socketTimeout = timeoutMs).use { it.shell(cmd).allOutput }

    /**
     * Blocking (call off the main thread). Connects once – the device then asks whether it may trust
     * Couchpotato. Returns null when it works, otherwise what to do.
     */
    fun setup(c: Context): String? {
        if (Build.VERSION.SDK_INT < 26) return "Auf diesem Gerät nicht möglich (Android zu alt)."
        return try {
            if (!shell(c, "echo couchpotato", 60_000).contains("couchpotato")) return "Das Gerät hat nicht geantwortet."
            prefs(c).edit().putBoolean("on", true).apply()
            null
        } catch (e: ConnectException) {
            "Netzwerk-Debugging ist aus. Am Beamer: Einstellungen → Andere Einstellungen → Entwickleroptionen → " +
                "„USB-Debugging“ bzw. „ADB über Netzwerk“ einschalten, dann hier noch einmal."
        } catch (e: SocketTimeoutException) {
            "Nicht bestätigt: Beim Einschalten fragt der Beamer, ob er Couchpotato vertrauen soll – „Immer zulassen“ anhaken und OK."
        } catch (e: Throwable) {
            "Hat nicht geklappt: ${e.message ?: e.javaClass.simpleName}"
        }
    }

    /** Power button: standby. Runs in the background; nothing happens if it is not set up. */
    fun sleep(c: Context) {
        if (!enabled(c)) return
        val app = c.applicationContext
        Thread({
            runCatching { shell(app, "input keyevent KEYCODE_POWER", 10_000) }
        }, "device-sleep").apply { isDaemon = true; start() }
    }
}
