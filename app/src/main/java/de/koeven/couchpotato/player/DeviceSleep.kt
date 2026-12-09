package de.koeven.couchpotato.player

import android.app.Activity
import android.app.admin.DeviceAdminReceiver
import android.app.admin.DevicePolicyManager
import android.content.ComponentName
import android.content.Context
import android.content.Intent

/** Needed by Android for "lock now" – does nothing itself. */
class SleepAdmin : DeviceAdminReceiver()

/**
 * The sleep timer puts the whole device into standby – on a smart projector that switches it
 * off. Apps may only do that as a (very limited) device administrator: the only right asked for
 * is "lock the screen", granted once by the user in a system dialog.
 */
object DeviceSleep {
    private fun dpm(c: Context) = c.getSystemService(Context.DEVICE_POLICY_SERVICE) as DevicePolicyManager
    private fun admin(c: Context) = ComponentName(c, SleepAdmin::class.java)

    fun enabled(c: Context): Boolean = runCatching { dpm(c).isAdminActive(admin(c)) }.getOrDefault(false)

    /** Opens the system dialog; false if this device has none (then it cannot work here). */
    fun request(activity: Activity): Boolean = runCatching {
        activity.startActivity(
            Intent(DevicePolicyManager.ACTION_ADD_DEVICE_ADMIN)
                .putExtra(DevicePolicyManager.EXTRA_DEVICE_ADMIN, admin(activity))
                .putExtra(
                    DevicePolicyManager.EXTRA_ADD_EXPLANATION,
                    "Damit der Sleep-Timer den Beamer bzw. Fernseher in den Ruhezustand schalten kann. Couchpotato darf damit nur den Bildschirm sperren.",
                ),
        )
    }.isSuccess

    fun disable(c: Context) { runCatching { dpm(c).removeActiveAdmin(admin(c)) } }

    /** Standby now. False if not allowed (then only the playback stops). */
    fun sleep(c: Context): Boolean = enabled(c) && runCatching { dpm(c).lockNow() }.isSuccess
}
