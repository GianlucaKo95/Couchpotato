package de.koeven.couchpotato.data

import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.media.tv.TvContract
import android.media.tv.TvInputInfo
import android.media.tv.TvInputManager

/**
 * HDMI & co. on smart projectors. Their own launcher has a "Signalquelle" button – with Couchpotato
 * as launcher it is gone, so Couchpotato finds the inputs itself:
 *  1. Android's TV input framework (passthrough inputs, opened by the system's TV app),
 *  2. otherwise a "source"/"signal"/"HDMI" window of the projector maker's apps.
 * Windows the maker did not open to other apps are started through the device's ADB when the
 * sleep timer's "Gerät ausschalten" is set up.
 */
object Inputs {
    data class Source(val key: String, val label: String, val exported: Boolean = true)

    private val VENDOR = listOf("com.htc.", "com.hysd.", "com.softwinner.", "com.allwinner.", "com.magcubic.", "com.xgimi.",
        "com.dangbei.", "com.android.tv", "com.mediatek.", "com.mstar.", "com.amlogic.", "com.droidlogic.", "com.hisilicon.", "com.realtek.")
    private val WINDOW = Regex("(?i)(source|signal|hdmi|tvinput|inputselect|inputsource|channelsource|tvd)")
    private val NOT = Regex("(?i)(method|keyboard|ime|password|resource|datasource|opensource)")

    @Volatile private var cached: List<Source>? = null

    fun find(c: Context, fresh: Boolean = false): List<Source> {
        if (!fresh) cached?.let { return it }
        val out = ArrayList<Source>()
        // 1. TV input framework
        val tim = runCatching { c.getSystemService(Context.TV_INPUT_SERVICE) as? TvInputManager }.getOrNull()
        val all = runCatching { tim?.tvInputList.orEmpty() }.getOrDefault(emptyList())
            .filter { it.isPassthroughInput && runCatching { !it.isHidden(c) }.getOrDefault(true) }
        fun name(i: TvInputInfo) = runCatching { i.loadCustomLabel(c)?.toString() }.getOrNull()?.takeIf { it.isNotBlank() }
            ?: runCatching { i.loadLabel(c).toString() }.getOrNull()?.takeIf { it.isNotBlank() }
        // a device seen over HDMI-CEC ("PlayStation 5") is a child of the port – the port itself is
        // what can be opened; the device's name goes in brackets
        val ports = all.filter { it.parentId == null }.sortedBy { name(it) ?: "" }
        for (i in ports) {
            val base = name(i) ?: if (i.type == TvInputInfo.TYPE_HDMI) "HDMI" else "Eingang"
            val child = all.firstOrNull { it.parentId == i.id }?.let { name(it) }
            out += Source("input:tif:${i.id}", if (child != null && child != base) "$base ($child)" else base)
        }
        // 2. the maker's source window
        if (out.isEmpty()) out += vendorWindows(c)
        return out.also { cached = it }
    }

    private fun vendorWindows(c: Context): List<Source> {
        val pm = c.packageManager
        val pkgs = runCatching { pm.getInstalledPackages(0) }.getOrDefault(emptyList()).map { it.packageName }
            .filter { n -> VENDOR.any { n.startsWith(it) } }
        val found = ArrayList<Source>()
        for (pkg in pkgs) {
            val pi = runCatching { pm.getPackageInfo(pkg, PackageManager.GET_ACTIVITIES) }.getOrNull() ?: continue
            for (ai in pi.activities.orEmpty()) {
                val name = ai.name.substringAfterLast('.')
                if (!WINDOW.containsMatchIn(name) || NOT.containsMatchIn(name)) continue
                found += Source("input:act:" + ComponentName(pkg, ai.name).flattenToShortString(), "HDMI / Quelle", ai.exported)
            }
            // a whole app for the input ("…tvd", "…source", "…hdmi"): its start window
            val tail = pkg.substringAfterLast('.')
            if (WINDOW.containsMatchIn(tail) && !NOT.containsMatchIn(tail)) {
                val launch = pm.getLeanbackLaunchIntentForPackage(pkg) ?: pm.getLaunchIntentForPackage(pkg)
                launch?.component?.let { found.add(0, Source("input:act:" + it.flattenToShortString(), "HDMI / Quelle")) }
            }
        }
        // exported first (open without ADB), at most three
        return found.distinctBy { it.key }.sortedBy { if (it.exported) 0 else 1 }.take(3)
    }

    /** Switches to [key]; runs the ADB part in the background. */
    fun open(c: Context, key: String): Boolean {
        val app = c.applicationContext
        when {
            key.startsWith("input:tif:") -> {
                // shown by Couchpotato itself (TvView); the system's TV app did nothing on the HY200
                val id = key.removePrefix("input:tif:")
                val label = cached?.firstOrNull { it.key == key }?.label ?: "HDMI"
                val view = Intent(c, de.koeven.couchpotato.player.HdmiActivity::class.java)
                    .putExtra(de.koeven.couchpotato.player.HdmiActivity.EXTRA_INPUT, id)
                    .putExtra(de.koeven.couchpotato.player.HdmiActivity.EXTRA_LABEL, label)
                    .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                if (runCatching { c.startActivity(view) }.isSuccess) return true
                val uri = TvContract.buildChannelUriForPassthroughInput(id)
                return adb(app, "am start -a android.intent.action.VIEW -d '$uri'")
            }
            key.startsWith("input:act:") -> {
                val comp = key.removePrefix("input:act:")
                val cn = ComponentName.unflattenFromString(comp) ?: return false
                val intent = Intent(Intent.ACTION_MAIN).setComponent(cn).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                if (runCatching { c.startActivity(intent) }.isSuccess) return true
                return adb(app, "am start -n '$comp'")
            }
        }
        return false
    }

    /** Other start screens on the device (the projector maker's launcher), without Android's fallback. */
    fun otherHomes(c: Context): List<ComponentName> = runCatching {
        c.packageManager.queryIntentActivities(Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_HOME), 0)
            .map { it.activityInfo }
            .filter { it.packageName != c.packageName && it.packageName != "com.android.settings" && it.packageName != "com.android.tv.settings" }
            .map { ComponentName(it.packageName, it.name) }
    }.getOrDefault(emptyList())

    private val BROAD = Regex("(?i)(source|signal|hdmi|input|tvd|tvplay|tvactivity|livetv|channel|passthrough|tvview|external)")

    /**
     * Every window of the maker's apps that might switch the input – for trying them out in Settings
     * (Android's own way failed on the HY200: "Verbindung zum Eingang fehlgeschlagen").
     */
    fun candidates(c: Context): List<Source> {
        val pm = c.packageManager
        val pkgs = runCatching { pm.getInstalledPackages(0) }.getOrDefault(emptyList()).map { it.packageName }
            .filter { n -> VENDOR.any { n.startsWith(it) } }
        val out = ArrayList<Source>()
        val homes = otherHomes(c).map { it.packageName }.toSet()
        for (pkg in (homes + pkgs).distinct()) {
            val pi = runCatching { pm.getPackageInfo(pkg, PackageManager.GET_ACTIVITIES) }.getOrNull() ?: continue
            for (ai in pi.activities.orEmpty()) {
                val name = ai.name.substringAfterLast('.')
                // the maker's launcher: every window (one of them switches the source)
                if (pkg !in homes && !BROAD.containsMatchIn(name) && !BROAD.containsMatchIn(pkg.substringAfterLast('.'))) continue
                if (NOT.containsMatchIn(name)) continue
                out += Source("input:act:" + ComponentName(pkg, ai.name).flattenToShortString(), "$name · ${pkg.removePrefix("com.")}", ai.exported)
            }
        }
        return out.sortedBy { if (it.exported) 0 else 1 }.take(40)
    }

    /** Source key on the remote: the first input. */
    fun openFirst(c: Context): Boolean = find(c).firstOrNull()?.let { open(c, it.key) } ?: false

    private fun adb(app: Context, cmd: String): Boolean {
        if (!de.koeven.couchpotato.player.DeviceSleep.enabled(app)) return false
        Thread({ de.koeven.couchpotato.player.DeviceSleep.run(app, cmd) }, "input-switch").apply { isDaemon = true; start() }
        return true
    }

    fun vendorPackages(c: Context): String = runCatching { c.packageManager.getInstalledPackages(0) }.getOrDefault(emptyList())
        .map { it.packageName }.filter { n -> VENDOR.any { n.startsWith(it) } }.joinToString(", ").ifEmpty { "keine" }

    /** For Settings: what this device offers (helps with unknown projector models). */
    fun describe(c: Context): String {
        val s = find(c, fresh = true)
        if (s.isNotEmpty()) return s.joinToString(" · ") { it.label + if (it.exported) "" else " (über ADB)" }
        val vendor = runCatching { c.packageManager.getInstalledPackages(0) }.getOrDefault(emptyList()).map { it.packageName }
            .filter { n -> VENDOR.any { n.startsWith(it) } }
        return "Nichts gefunden. Hersteller-Apps: " + (vendor.joinToString(", ").ifEmpty { "keine" })
    }
}
