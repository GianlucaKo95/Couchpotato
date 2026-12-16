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

    /** One shell command through the device's own ADB (only when set up), null if it failed. Blocking. */
    fun run(c: Context, cmd: String): String? =
        if (!enabled(c)) null else runCatching { shell(c.applicationContext, cmd, 10_000) }.getOrNull()

    /** Power button: standby. Runs in the background; nothing happens if it is not set up. */
    fun sleep(c: Context, done: () -> Unit = {}) {
        if (!enabled(c)) return done()
        val app = c.applicationContext
        Thread({
            // A short press on the power button only opens the "Ausschalten / Neustart" menu on the
            // HY200 (and only blanks the picture on others) – so switch off the way that menu does.
            val out = runCatching { shell(app, "svc power shutdown 2>&1; echo rc=\$?", 10_000) }.getOrDefault("")
            val refused = out.isBlank() || Regex("(?i)(error|denied|exception|not allowed|unknown)").containsMatchIn(out)
            if (!refused) Thread.sleep(8_000)                   // still alive after this: it didn't work
            // fallback: the power menu, then its top entry ("Ausschalten") – only if the device is still awake
            runCatching {
                shell(app, "input keyevent KEYCODE_POWER; sleep 2; dumpsys power | grep -q 'mWakefulness=Awake' && { input keyevent KEYCODE_DPAD_UP; input keyevent KEYCODE_DPAD_UP; input keyevent KEYCODE_DPAD_CENTER; }", 15_000)
            }
            done()
        }, "device-sleep").apply { isDaemon = true; start() }
    }
}

/**
 * Sleep timer for the whole device – whatever runs (YouTube, Netflix, Couchpotato): at the time
 * the alarm presses the power button (needs [DeviceSleep] set up). Set in Settings or in the player.
 */
object GlobalSleep {
    private fun prefs(c: Context) = c.applicationContext.getSharedPreferences("devicesleep", Context.MODE_PRIVATE)
    private fun pending(c: Context) = android.app.PendingIntent.getBroadcast(
        c.applicationContext, 7, android.content.Intent(c.applicationContext, SleepAlarm::class.java),
        android.app.PendingIntent.FLAG_UPDATE_CURRENT or android.app.PendingIntent.FLAG_IMMUTABLE,
    )

    /** Wall clock of the standby, 0 = off. */
    fun at(c: Context): Long = prefs(c).getLong("at", 0L).takeIf { it > System.currentTimeMillis() } ?: 0L

    fun minutesLeft(c: Context): Long? = at(c).takeIf { it > 0 }?.let { ((it - System.currentTimeMillis() + 59_999) / 60_000).coerceAtLeast(1) }

    fun set(c: Context, minutes: Int) {
        val at = System.currentTimeMillis() + minutes * 60_000L
        prefs(c).edit().putLong("at", at).apply()
        val am = c.getSystemService(Context.ALARM_SERVICE) as android.app.AlarmManager
        val exact = Build.VERSION.SDK_INT < 31 || am.canScheduleExactAlarms()
        if (exact) am.setExactAndAllowWhileIdle(android.app.AlarmManager.RTC_WAKEUP, at, pending(c))
        else am.setAndAllowWhileIdle(android.app.AlarmManager.RTC_WAKEUP, at, pending(c))
    }

    fun cancel(c: Context) {
        prefs(c).edit().remove("at").apply()
        (c.getSystemService(Context.ALARM_SERVICE) as android.app.AlarmManager).cancel(pending(c))
    }

    internal fun fired(c: Context) = prefs(c).edit().remove("at").apply()
}

/** The global sleep timer ran out: power button. */
class SleepAlarm : android.content.BroadcastReceiver() {
    override fun onReceive(context: Context, intent: android.content.Intent) {
        GlobalSleep.fired(context)
        val result = goAsync()
        DeviceSleep.sleep(context) { result.finish() }
    }
}
