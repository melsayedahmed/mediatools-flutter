package app.mediatools.mobile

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

/**
 * Keeps work going after the user leaves the app, with a notification that
 * shows how far it is. While the app is on screen there is no notification:
 * the app itself shows the progress.
 */
class WorkService : Service() {
    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        running = this
        val type = if (Build.VERSION.SDK_INT >= 35 && !network) ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PROCESSING else ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC
        runCatching { startForeground(ID, notification(this), type) }
        // The work may have ended before the system got round to starting this.
        if (!active || !hidden) end()
        return START_NOT_STICKY
    }

    override fun onTimeout(startId: Int, fgsType: Int) = end()

    private fun end() {
        running = null
        stopForeground(STOP_FOREGROUND_REMOVE)
        stopSelf()
    }

    override fun onDestroy() {
        running = null
    }

    /** All called on the main thread. */
    companion object {
        private const val ID = 1
        private const val CHANNEL = "work"
        private var running: WorkService? = null
        private var title = ""
        private var percent = 0
        private var active = false
        private var hidden = false
        private var network = false

        fun begin(context: Context, title: String, channel: String, network: Boolean) {
            this.title = title
            this.network = network
            percent = 0
            active = true
            context.getSystemService(NotificationManager::class.java).createNotificationChannel(NotificationChannel(CHANNEL, channel, NotificationManager.IMPORTANCE_LOW))
            if (hidden) launch(context)
        }

        fun progress(context: Context, value: Int) {
            if (value == percent) return
            percent = value
            if (running != null) context.getSystemService(NotificationManager::class.java).notify(ID, notification(context))
        }

        /** [message] is shown only when the user isn't looking. */
        fun finish(context: Context, message: String?) {
            active = false
            running?.end()
            if (hidden && message != null) {
                val n = Notification.Builder(context, CHANNEL).setSmallIcon(R.drawable.ic_work).setContentTitle(message).setContentIntent(open(context)).setAutoCancel(true).build()
                context.getSystemService(NotificationManager::class.java).notify(ID + 1, n)
            }
        }

        fun left(context: Context) {
            hidden = true
            if (active) launch(context)
        }

        fun returned(context: Context) {
            hidden = false
            running?.end()
            context.getSystemService(NotificationManager::class.java).cancel(ID + 1)
        }

        // Refused when the app has been away for a while; the work then goes on for as long as the system lets it.
        private fun launch(context: Context) {
            runCatching { context.startForegroundService(Intent(context, WorkService::class.java)) }
        }

        private fun open(context: Context) = PendingIntent.getActivity(context, 0, Intent(context, MainActivity::class.java), PendingIntent.FLAG_IMMUTABLE)

        private fun notification(context: Context): Notification = Notification.Builder(context, CHANNEL)
            .setSmallIcon(R.drawable.ic_work).setContentTitle(title).setContentIntent(open(context))
            .setOngoing(true).setOnlyAlertOnce(true).setProgress(100, percent, percent == 0).build()
    }
}
