package pl.wnryba.satr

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

/** Android lets an app capture the screen only while a service with a notification runs. */
class ShareService : Service() {
    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (intent?.action == STOP) {
            onStop?.invoke() ?: stopSelf()
            return START_NOT_STICKY
        }
        val error = try {
            if (Build.VERSION.SDK_INT >= 29) {
                startForeground(NOTIFICATION, notification(), ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PROJECTION)
            } else {
                startForeground(NOTIFICATION, notification())
            }
            null
        } catch (failure: RuntimeException) {
            stopSelf()
            failure.toString()
        }
        onStarted?.invoke(error)
        onStarted = null
        return START_NOT_STICKY
    }

    private fun notification(): Notification {
        val builder = if (Build.VERSION.SDK_INT >= 26) {
            getSystemService(NotificationManager::class.java)
                .createNotificationChannel(NotificationChannel(CHANNEL, "Udostępnianie ekranu", NotificationManager.IMPORTANCE_LOW))
            Notification.Builder(this, CHANNEL)
        } else {
            @Suppress("DEPRECATION")
            Notification.Builder(this)
        }
        val open = PendingIntent.getActivity(this, 0, Intent(this, MainActivity::class.java), PendingIntent.FLAG_IMMUTABLE)
        val stop = PendingIntent.getService(this, 0, Intent(this, ShareService::class.java).setAction(STOP), PendingIntent.FLAG_IMMUTABLE)
        if (Build.VERSION.SDK_INT >= 31) builder.setForegroundServiceBehavior(Notification.FOREGROUND_SERVICE_IMMEDIATE)
        return builder
            .setSmallIcon(R.drawable.ic_share)
            .setContentTitle("Udostępniasz ekran")
            .setContentText("Inni widzą wszystko, co jest na ekranie.")
            .setContentIntent(open)
            .setOngoing(true)
            .addAction(Notification.Action.Builder(null, "Zakończ udostępnianie", stop).build())
            .build()
    }

    companion object {
        private const val STOP = "pl.wnryba.satr.STOP"
        private const val CHANNEL = "share"
        private const val NOTIFICATION = 1
        private var onStarted: ((String?) -> Unit)? = null

        /** Called when the person ends the sharing in the notification. */
        var onStop: (() -> Unit)? = null

        /** Answers with null when the service runs, otherwise with the reason why not. */
        fun start(context: Context, answer: (String?) -> Unit) {
            onStarted = answer
            val intent = Intent(context, ShareService::class.java)
            try {
                if (Build.VERSION.SDK_INT >= 26) context.startForegroundService(intent) else context.startService(intent)
            } catch (failure: RuntimeException) {
                onStarted = null
                answer(failure.toString())
            }
        }

        fun stop(context: Context) {
            context.stopService(Intent(context, ShareService::class.java))
        }
    }
}
