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

/** Android lets an app capture the screen, or use the camera behind other apps, only while a service with a notification runs. */
class ShareService : Service() {
    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (intent?.action == STOP) {
            onStop?.invoke() ?: stopSelf()
            return START_NOT_STICKY
        }
        val camera = intent?.getBooleanExtra(CAMERA, false) == true
        val sound = intent?.getBooleanExtra(SOUND, false) == true
        val error = try {
            if (Build.VERSION.SDK_INT >= 29) {
                startForeground(NOTIFICATION, notification(camera, sound), typeOf(camera, sound))
            } else {
                startForeground(NOTIFICATION, notification(camera, sound))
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

    private fun typeOf(camera: Boolean, sound: Boolean) = when {
        !camera -> ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PROJECTION
        // Android 10 has no types for these and needs none.
        Build.VERSION.SDK_INT < 30 -> 0
        sound -> ServiceInfo.FOREGROUND_SERVICE_TYPE_CAMERA or ServiceInfo.FOREGROUND_SERVICE_TYPE_MICROPHONE
        else -> ServiceInfo.FOREGROUND_SERVICE_TYPE_CAMERA
    }

    private fun notification(camera: Boolean, sound: Boolean): Notification {
        val builder = if (Build.VERSION.SDK_INT >= 26) {
            getSystemService(NotificationManager::class.java)
                .createNotificationChannel(NotificationChannel(CHANNEL, "Udostępnianie ekranu i kamery", NotificationManager.IMPORTANCE_LOW))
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
            .setContentTitle(if (camera) "Nadajesz z kamery" else "Udostępniasz ekran")
            .setContentText(
                when {
                    !camera -> "Inni widzą wszystko, co jest na ekranie."
                    sound -> "Inni widzą obraz z kamery i słyszą mikrofon."
                    else -> "Inni widzą obraz z kamery. Mikrofon jest wyłączony."
                },
            )
            .setContentIntent(open)
            .setOngoing(true)
            .addAction(Notification.Action.Builder(null, "Zakończ udostępnianie", stop).build())
            .build()
    }

    companion object {
        private const val STOP = "pl.wnryba.satr.STOP"
        private const val CAMERA = "camera"
        private const val SOUND = "sound"
        private const val CHANNEL = "share"
        private const val NOTIFICATION = 1
        private var onStarted: ((String?) -> Unit)? = null

        /** Called when the person ends the sharing in the notification. */
        var onStop: (() -> Unit)? = null

        /** Answers with null when the service runs, otherwise with the reason why not. */
        fun start(context: Context, camera: Boolean, sound: Boolean, answer: (String?) -> Unit) {
            onStarted = answer
            val intent = Intent(context, ShareService::class.java).putExtra(CAMERA, camera).putExtra(SOUND, sound)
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
