package de.koeven.couchpotato.data

import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.pm.PackageInstaller
import android.net.Uri
import android.os.Build
import android.provider.Settings
import android.widget.Toast
import de.koeven.couchpotato.BuildConfig
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import org.json.JSONObject
import java.io.File
import java.io.IOException
import okhttp3.HttpUrl.Companion.toHttpUrl
import java.security.MessageDigest

/**
 * In-app updates straight from this repo's GitHub releases (read-only token from the build).
 * Couchpotato looks at most once an hour, downloads the APK, checks its SHA-256 (when GitHub
 * provides one) and hands it to Android's installer – no adb needed any more.
 */
object Updater {
    data class Release(val build: Int, val url: String, val size: Long, val sha256: String?)

    private const val PREFS = "updater"
    private const val CHECK_GAP_MS = 1 * 3600_000L      // GitHub only, never the IPTV provider
    private const val API = "https://api.github.com/repos/GianlucaKo95/Couchpotato"

    val configured: Boolean get() = true          // with the key while the repo is private, without once it is public
    val currentBuild: Int get() = BuildConfig.VERSION_CODE

    private fun prefs(c: Context) = c.applicationContext.getSharedPreferences(PREFS, Context.MODE_PRIVATE)

    /** What went wrong last time (search, download or Android's installer) – shown in the settings. */
    fun lastProblem(c: Context): String? = prefs(c).getString("problem", null)
    fun setProblem(c: Context, text: String?) = prefs(c).edit().putString("problem", text).apply()

    /** Last known newer release (from the last check), or null. */
    fun known(c: Context): Release? = prefs(c).getString("latest", null)?.let { parse(it) }?.takeIf { it.build > currentBuild }

    /** Looks for a newer build. [force] ignores the 1-hour gap (button in the settings). */
    suspend fun check(c: Context, force: Boolean = false): Release? = withContext(Dispatchers.IO) {
        if (!configured) return@withContext null
        val p = prefs(c)
        if (!force && System.currentTimeMillis() - p.getLong("checkedAt", 0L) < CHECK_GAP_MS) return@withContext known(c)
        p.edit().putLong("checkedAt", System.currentTimeMillis()).apply()
        // the highest build number wins. GitHub sorts the list by tag NAME ("build-99" before
        // "build-115"), so look at a whole page plus the release flagged "latest"
        val list = org.json.JSONArray(get("$API/releases?per_page=100"))
        val latest = runCatching { JSONObject(get("$API/releases/latest")) }.getOrNull()
        val best = ((0 until list.length()).map { list.getJSONObject(it) } + listOfNotNull(latest))
            .filter { !it.optBoolean("draft") }
            .maxByOrNull { it.optString("tag_name").removePrefix("build-").toIntOrNull() ?: -1 }
            ?.toString() ?: return@withContext null
        p.edit().putString("latest", best).apply()
        parse(best)?.takeIf { it.build > currentBuild }
    }

    private fun parse(text: String): Release? = runCatching {
        val o = JSONObject(text)
        val build = o.getString("tag_name").removePrefix("build-").toInt()
        val assets = o.getJSONArray("assets")
        val apk = (0 until assets.length()).map { assets.getJSONObject(it) }.first { it.optString("name") == "couchpotato.apk" }
        Release(
            build = build,
            url = "$API/releases/assets/${apk.getLong("id")}",
            size = apk.optLong("size"),
            sha256 = apk.optString("digest").takeIf { it.startsWith("sha256:") }?.removePrefix("sha256:"),
        )
    }.getOrNull()

    /** May Couchpotato install apps? (Fire TV: Einstellungen → Mein Fire TV → Entwickleroptionen.) */
    fun canInstall(c: Context): Boolean =
        Build.VERSION.SDK_INT < 26 || c.packageManager.canRequestPackageInstalls()

    fun openInstallPermission(c: Context) {
        runCatching {
            c.startActivity(
                Intent(Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES, Uri.parse("package:${c.packageName}"))
                    .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            )
        }.onFailure {
            runCatching { c.startActivity(Intent(Settings.ACTION_SETTINGS).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)) }
        }
    }

    private fun updateFile(c: Context) = File(File(c.cacheDir, "updates").apply { mkdirs() }, "couchpotato.apk")

    /**
     * Downloads, verifies and starts the installation (Android then asks once to confirm).
     * Call with the visible activity as [c]: the installer screen is opened straight from it.
     */
    suspend fun install(c: Context, r: Release, onProgress: (Int) -> Unit = {}) = withContext(Dispatchers.IO) {
        File(c.cacheDir, "update.apk").delete()          // left over from older builds
        val file = updateFile(c)
        val first = http.newCall(okhttp3.Request.Builder().url(r.url).apply {
            if (BuildConfig.UPDATE_TOKEN.isNotBlank()) header("Authorization", "Bearer ${BuildConfig.UPDATE_TOKEN}")
            header("Accept", "application/octet-stream")
            header("User-Agent", "Couchpotato-Updater")
        }.build()).execute()
        val resp = if (first.code in 300..399) {
            // the signed download link must be fetched without our token
            val location = first.header("Location") ?: run { first.close(); throw IOException("Download-Link fehlt") }
            first.close()
            http.newBuilder().followRedirects(true).followSslRedirects(true).build().newCall(okhttp3.Request.Builder().url(location).header("User-Agent", "Couchpotato-Updater").build()).execute()
        } else first
        val digest = MessageDigest.getInstance("SHA-256")
        resp.use { conn ->
            if (!conn.isSuccessful) throw IOException("Download fehlgeschlagen (HTTP ${conn.code})")
            val body = conn.body ?: throw IOException("Download leer")
            val total = body.contentLength().takeIf { it > 0 } ?: r.size
            body.byteStream().use { input ->
                file.outputStream().use { out ->
                    val buf = ByteArray(64 * 1024)
                    var done = 0L
                    var lastPct = -1
                    while (true) {
                        val n = input.read(buf)
                        if (n < 0) break
                        out.write(buf, 0, n); digest.update(buf, 0, n)
                        done += n
                        val pct = if (total > 0) (done * 100 / total).toInt() else 0
                        if (pct != lastPct) { lastPct = pct; withContext(Dispatchers.Main) { onProgress(pct) } }
                    }
                }
            }
        }
        val hash = digest.digest().joinToString("") { "%02x".format(it) }
        val sizeWrong = r.size > 0 && file.length() != r.size
        if (sizeWrong || (r.sha256 != null && !hash.equals(r.sha256, ignoreCase = true))) {
            file.delete(); throw IOException("Download beschädigt – bitte noch einmal")
        }

        // 1. Fire TV's own installer screen, opened from the visible launcher – works on every Fire OS.
        //    (The PackageInstaller session below needs a confirmation started from a broadcast, which
        //    newer Fire OS versions silently block as a "background activity start".)
        val opened = withContext(Dispatchers.Main) {
            runCatching {
                val uri = androidx.core.content.FileProvider.getUriForFile(c, "${c.packageName}.updates", file)
                @Suppress("DEPRECATION")
                val view = Intent(Intent.ACTION_INSTALL_PACKAGE)
                    .setDataAndType(uri, "application/vnd.android.package-archive")
                    .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                    .putExtra(Intent.EXTRA_RETURN_RESULT, false)
                if (c !is android.app.Activity) view.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                c.startActivity(view)
            }.isSuccess
        }
        if (opened) {
            setProblem(c, null)
            return@withContext                            // the file stays until the next update
        }

        // 2. fallback: installer session
        val installer = c.packageManager.packageInstaller
        val params = PackageInstaller.SessionParams(PackageInstaller.SessionParams.MODE_FULL_INSTALL)
        params.setAppPackageName(c.packageName)
        val id = installer.createSession(params)
        installer.openSession(id).use { session ->
            session.openWrite("couchpotato.apk", 0, file.length()).use { out ->
                file.inputStream().use { it.copyTo(out) }
                session.fsync(out)
            }
            val flags = PendingIntent.FLAG_UPDATE_CURRENT or (if (Build.VERSION.SDK_INT >= 31) PendingIntent.FLAG_MUTABLE else 0)
            val pi = PendingIntent.getBroadcast(c, id, Intent(c, UpdateResultReceiver::class.java), flags)
            session.commit(pi.intentSender)
        }
        file.delete()
    }

    private fun get(url: String): String {
        val req = okhttp3.Request.Builder().url(url).apply {
            if (BuildConfig.UPDATE_TOKEN.isNotBlank()) header("Authorization", "Bearer ${BuildConfig.UPDATE_TOKEN}")
            header("Accept", "application/vnd.github+json")
            header("User-Agent", "Couchpotato-Updater")
        }.build()
        http.newCall(req).execute().use { conn ->
            if (!conn.isSuccessful) throw IOException(if (conn.code == 401) "Update-Schlüssel ungültig oder abgelaufen" else "GitHub antwortet mit HTTP ${conn.code}")
            return conn.body?.string() ?: ""
        }
    }

    /**
     * Some projectors' and routers' name servers don't know api.github.com ("Unable to resolve host"):
     * then the address is asked from Cloudflare or Google over HTTPS instead.
     */
    private object FallbackDns : okhttp3.Dns {
        private val bootstrap = okhttp3.OkHttpClient()
        private fun doh(url: String, vararg ips: String) = okhttp3.dnsoverhttps.DnsOverHttps.Builder().client(bootstrap)
            .url(url.toHttpUrl()).bootstrapDnsHosts(ips.map { java.net.InetAddress.getByName(it) }).build()
        private val resolvers by lazy {
            listOf(
                doh("https://cloudflare-dns.com/dns-query", "1.1.1.1", "1.0.0.1"),
                doh("https://dns.google/dns-query", "8.8.8.8", "8.8.4.4"),
            )
        }

        override fun lookup(hostname: String): List<java.net.InetAddress> {
            val first = runCatching { okhttp3.Dns.SYSTEM.lookup(hostname) }
            first.getOrNull()?.takeIf { it.isNotEmpty() }?.let { return it }
            for (r in resolvers) runCatching { r.lookup(hostname) }.getOrNull()?.takeIf { it.isNotEmpty() }?.let { return it }
            throw first.exceptionOrNull() ?: java.net.UnknownHostException(hostname)
        }
    }

    private val http by lazy {
        okhttp3.OkHttpClient.Builder()
            .dns(FallbackDns)
            .followRedirects(false).followSslRedirects(false)
            .connectTimeout(15, java.util.concurrent.TimeUnit.SECONDS)
            .readTimeout(30, java.util.concurrent.TimeUnit.SECONDS)
            .build()
    }
}

/** Android's installer reports back here; the confirmation dialog is started from here. */
class UpdateResultReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        val status = intent.getIntExtra(PackageInstaller.EXTRA_STATUS, PackageInstaller.STATUS_FAILURE)
        when (status) {
            PackageInstaller.STATUS_PENDING_USER_ACTION -> {
                @Suppress("DEPRECATION")
                val confirm = intent.getParcelableExtra<Intent>(Intent.EXTRA_INTENT)
                // some projector firmwares have no confirmation screen for app installs: say so instead of nothing
                val ok = confirm != null && runCatching { context.startActivity(confirm.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)) }.isSuccess
                if (!ok) problem(context, "Dieses Gerät zeigt keinen Installationsdialog an – Update bitte einmal per adb einspielen.")
            }
            PackageInstaller.STATUS_SUCCESS -> Updater.setProblem(context, null)   // the new version starts as the launcher
            else -> problem(context, "Android hat das Update nicht installiert: " +
                (intent.getStringExtra(PackageInstaller.EXTRA_STATUS_MESSAGE) ?: "abgebrochen") + " (Status $status)")
        }
    }

    private fun problem(context: Context, text: String) {
        Updater.setProblem(context, text)
        Toast.makeText(context, text, Toast.LENGTH_LONG).show()
    }
}
