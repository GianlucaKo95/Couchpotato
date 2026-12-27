package de.koeven.couchpotato.data

import android.content.Context
import android.os.SystemClock

/**
 * Roadmap AP-4.6 – lock the launcher's layout and settings with the parents' PIN, in every profile
 * (not only in kids profiles). With the PIN entered once, things stay open for 10 minutes.
 * Only on this device; does nothing without a PIN.
 */
object LauncherLock {
    private const val OPEN_MS = 10 * 60_000L
    @Volatile private var openUntil = 0L

    private fun p(c: Context) = c.getSharedPreferences("launcher_lock", Context.MODE_PRIVATE)
    fun enabled(c: Context) = p(c).getBoolean("on", false)
    fun setEnabled(c: Context, on: Boolean) { p(c).edit().putBoolean("on", on).apply(); if (!on) openUntil = 0 }

    /** True while the PIN is still needed for settings and layout changes. */
    fun locked(c: Context) = enabled(c) && Profiles.hasPin(c) && SystemClock.elapsedRealtime() > openUntil
    fun unlock() { openUntil = SystemClock.elapsedRealtime() + OPEN_MS }
}
