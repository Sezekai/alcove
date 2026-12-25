package com.sezekai.alcove

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.IBinder
import android.os.PowerManager

/** Keeps saving and copying going while Alcove isn't on the screen, and shows how far it's got. */
class WorkService : Service() {
    private var wake: PowerManager.WakeLock? = null

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        val n = build(this, title, text, percent)
        if (Build.VERSION.SDK_INT >= 29) startForeground(ID, n, ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC) else startForeground(ID, n)
        if (wake == null) {
            wake = (getSystemService(Context.POWER_SERVICE) as PowerManager).newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "alcove:work").apply { acquire(5 * 60 * 60 * 1000L) }
        }
        return START_NOT_STICKY
    }

    // Android allows this kind of work for a limited time each day; what's left carries on when Alcove is opened.
    override fun onTimeout(startId: Int, fgsType: Int) { stopSelf() }

    override fun onDestroy() {
        running = false
        wake?.let { if (it.isHeld) it.release() }
        wake = null
        super.onDestroy()
    }

    companion object {
        private const val ID = 41
        private var title = ""
        private var text = ""
        private var percent = -1
        private var running = false

        private fun manager(c: Context) = c.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager

        private fun build(c: Context, title: String, text: String, percent: Int, channel: String = "work"): Notification {
            manager(c).createNotificationChannel(NotificationChannel("work", "Saving and copying", NotificationManager.IMPORTANCE_LOW))
            manager(c).createNotificationChannel(NotificationChannel("news", "News", NotificationManager.IMPORTANCE_LOW))
            val open = PendingIntent.getActivity(c, 0, c.packageManager.getLaunchIntentForPackage(c.packageName), PendingIntent.FLAG_IMMUTABLE)
            val b = Notification.Builder(c, channel).setSmallIcon(R.drawable.ic_note).setContentTitle(title).setContentText(text).setContentIntent(open).setOnlyAlertOnce(true)
            // Shown at once; Android otherwise waits ten seconds.
            if (channel == "work" && Build.VERSION.SDK_INT >= 31) b.setForegroundServiceBehavior(Notification.FOREGROUND_SERVICE_IMMEDIATE)
            if (channel == "work") b.setOngoing(true).setProgress(100, if (percent < 0) 0 else percent, percent < 0) else b.setAutoCancel(true)
            return b.build()
        }

        fun show(c: Context, t: String, x: String, p: Int) {
            title = t; text = x; percent = p
            if (running) {
                manager(c).notify(ID, build(c, t, x, p))
                return
            }
            running = true
            try {
                c.startForegroundService(Intent(c, WorkService::class.java))
            } catch (e: Exception) {
                running = false // not allowed from the background; it starts when Alcove is next on the screen
            }
        }

        fun stop(c: Context) {
            if (running) c.stopService(Intent(c, WorkService::class.java))
            running = false
        }

        fun tell(c: Context, t: String, x: String) = manager(c).notify(42, build(c, t, x, -1, "news"))
    }
}
