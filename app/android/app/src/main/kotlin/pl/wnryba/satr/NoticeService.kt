package pl.wnryba.satr

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.SharedPreferences
import android.content.pm.ServiceInfo
import android.net.ConnectivityManager
import android.net.Network
import android.os.Build
import android.os.IBinder
import android.os.PowerManager
import org.json.JSONObject
import java.io.IOException
import java.net.HttpURLConnection
import java.net.URL

/**
 * Tells about streams that start and end, also when the app is closed. The site answers when something changes,
 * so the phone sleeps in between. Android keeps such a service only with a notification of its own.
 */
class NoticeService : Service() {
    private var watch: Watch? = null

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        try {
            if (Build.VERSION.SDK_INT >= 34) {
                startForeground(NOTIFICATION, waiting(), ServiceInfo.FOREGROUND_SERVICE_TYPE_SPECIAL_USE)
            } else {
                startForeground(NOTIFICATION, waiting())
            }
        } catch (failure: RuntimeException) {
            // Android refuses some starts in the background. The next start of the app tries again.
            android.util.Log.w("SATR", "Cannot wait for streams", failure)
            stopSelf()
            return START_NOT_STICKY
        }
        if (watch == null) watch = Watch().also { it.start() }
        return START_STICKY
    }

    override fun onDestroy() {
        watch?.end()
        watch = null
        super.onDestroy()
    }

    private fun builder(channel: String, name: String, importance: Int): Notification.Builder {
        if (Build.VERSION.SDK_INT < 26) {
            @Suppress("DEPRECATION")
            return Notification.Builder(this).setPriority(if (channel == WAITING) Notification.PRIORITY_MIN else Notification.PRIORITY_DEFAULT)
        }
        manager().createNotificationChannel(NotificationChannel(channel, name, importance))
        return Notification.Builder(this, channel)
    }

    private fun waiting() = builder(WAITING, "Czekanie na streamy", NotificationManager.IMPORTANCE_MIN)
        .setSmallIcon(R.drawable.ic_live)
        .setContentTitle("Powiadomienia o streamach są włączone")
        .setContentIntent(open(null))
        .setOngoing(true)
        .setShowWhen(false)
        .setGroup(WAITING)
        .build()

    private fun open(stream: Int?): PendingIntent {
        val intent = Intent(this, MainActivity::class.java)
        if (stream != null) intent.putExtra(MainActivity.STREAM, stream)
        return PendingIntent.getActivity(this, stream ?: 0, intent, PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT)
    }

    private fun manager() = getSystemService(NotificationManager::class.java)

    private fun tellStarted(stream: Stream) {
        val notice = builder(STARTED, "Nowe streamy", NotificationManager.IMPORTANCE_DEFAULT)
        if (Build.VERSION.SDK_INT < 26) {
            @Suppress("DEPRECATION")
            notice.setDefaults(Notification.DEFAULT_ALL)
        }
        notice.setSmallIcon(R.drawable.ic_live)
            .setContentTitle(if (stream.owner.isEmpty()) "Nowy stream" else "${stream.owner} nadaje na żywo")
            .setContentText(stream.name)
            .setContentIntent(open(stream.id))
            // Otherwise Android puts it together with the constant one, and a touch opens only the app.
            .setGroup("$TAG ${stream.id}")
            .setAutoCancel(true)
        manager().notify(TAG, stream.id, notice.build())
    }

    /** Takes the place of the notice about the start, without a sound. */
    private fun tellEnded(stream: Stream) {
        manager().cancel(TAG, stream.id)
        val notice = builder(ENDED, "Zakończone streamy", NotificationManager.IMPORTANCE_LOW)
            .setSmallIcon(R.drawable.ic_live)
            .setContentTitle("Koniec streamu")
            .setContentText(if (stream.owner.isEmpty()) stream.name else "${stream.owner}: ${stream.name}")
            .setContentIntent(open(null))
            .setGroup("$TAG ${stream.id}")
            .setAutoCancel(true)
        if (Build.VERSION.SDK_INT >= 26) notice.setTimeoutAfter(ENDED_SHOWN_MS)
        manager().notify(TAG, stream.id, notice.build())
    }

    private class Stream(val id: Int, val name: String, val owner: String, val own: Boolean)

    private inner class Watch : Thread("streams") {
        private val settings = settings(this@NoticeService)
        private val signal = Object()
        private val awake = getSystemService(PowerManager::class.java).newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "satr:streams").apply { setReferenceCounted(false) }
        private val network = object : ConnectivityManager.NetworkCallback() {
            override fun onAvailable(network: Network) = synchronized(signal) { signal.notifyAll() }
        }

        @Volatile private var ended = false
        @Volatile private var connection: HttpURLConnection? = null

        /** What the person has been told about. A name is unknown for streams from before a restart of the phone. */
        private var known: Map<Int, Stream?>? = settings.getString(KNOWN, null)?.split(',')?.mapNotNull { it.toIntOrNull() }?.associateWith { null }

        override fun run() {
            val networks = getSystemService(ConnectivityManager::class.java)
            networks.registerDefaultNetworkCallback(network)
            var failures = 0
            try {
                while (!ended) {
                    try {
                        val live = ask(WAIT_SECONDS)
                        failures = 0
                        if (live != null) compare(live) else pause(OLD_SITE_MS)
                    } catch (_: SignedOut) {
                        stopSelf()
                        return
                    } catch (failure: Exception) {
                        // No network, or the site is being updated.
                        if (ended) return
                        android.util.Log.i("SATR", "No news about streams: $failure")
                        pause(minOf(MAX_PAUSE_MS, 5_000L shl minOf(failures++, 6)))
                    }
                }
            } finally {
                networks.unregisterNetworkCallback(network)
                if (awake.isHeld) awake.release()
            }
        }

        fun end() {
            ended = true
            synchronized(signal) { signal.notifyAll() }
            // Closing a connection counts as using the network, which the main thread may not do.
            Thread { connection?.disconnect() }.start()
        }

        private fun pause(time: Long) = synchronized(signal) { if (!ended) signal.wait(time) }

        private fun compare(first: List<Stream>) {
            var live = first
            val before = known
            if (before != null && before.keys.any { id -> live.none { it.id == id } }) {
                // A short break in the connection of the server is not an end.
                awake.acquire(CONFIRM_MS + 5_000)
                sleep(CONFIRM_MS)
                live = ask(0) ?: return
            }
            if (ended) return
            if (before != null) {
                live.filter { it.id !in before && !it.own }.forEach(::tellStarted)
                before.filter { (id, stream) -> stream != null && !stream.own && live.none { it.id == id } }.values.forEach { tellEnded(it!!) }
            }
            known = live.associateBy { it.id }
            if (before?.keys != known?.keys) settings.edit().putString(KNOWN, live.joinToString(",") { "${it.id}" }).apply()
        }

        /** The live streams once they differ from the known ones, or after [wait] seconds. Null when the site is too old. */
        private fun ask(wait: Int): List<Stream>? {
            // Long enough to send the question. The answer wakes the phone.
            awake.acquire(3_000)
            // The place where the app keeps its key.
            val token = getSharedPreferences("FlutterSharedPreferences", MODE_PRIVATE).getString("flutter.token", null) ?: throw SignedOut()
            val query = known?.let { "?wait=$wait&known=${it.keys.joinToString(",")}" } ?: ""
            val next = URL(settings.getString(SERVER, "") + "/api/live" + query).openConnection() as HttpURLConnection
            connection = next
            try {
                next.connectTimeout = 15_000
                next.readTimeout = (wait + 20) * 1000
                next.instanceFollowRedirects = false
                next.useCaches = false
                next.setRequestProperty("Authorization", "Bearer $token")
                val code = next.responseCode
                awake.acquire(3_000)
                if (code == 401) throw SignedOut()
                if (code == 404) return null
                if (code != 200) throw IOException("The site answered $code")
                val streams = JSONObject(next.inputStream.bufferedReader().use { it.readText() }).getJSONArray("streams")
                return (0 until streams.length()).map(streams::getJSONObject).map { Stream(it.getInt("id"), it.optString("name"), it.optString("owner"), it.optBoolean("own")) }
            } finally {
                next.disconnect()
            }
        }
    }

    private class SignedOut : Exception()

    /** Goes on after the phone starts and after an update of the app. */
    class Restart : BroadcastReceiver() {
        override fun onReceive(context: Context, intent: Intent) {
            if (intent.action != Intent.ACTION_BOOT_COMPLETED && intent.action != Intent.ACTION_MY_PACKAGE_REPLACED) return
            if (settings(context).getBoolean(ON, false)) launch(context)
        }
    }

    companion object {
        private const val WAITING = "waiting"
        private const val STARTED = "started"
        private const val ENDED = "ended"
        private const val TAG = "stream"
        private const val NOTIFICATION = 2

        private const val ON = "on"
        private const val SERVER = "server"
        private const val KNOWN = "known"

        private const val WAIT_SECONDS = 50
        private const val CONFIRM_MS = 8_000L
        private const val MAX_PAUSE_MS = 300_000L
        private const val OLD_SITE_MS = 1_800_000L
        private const val ENDED_SHOWN_MS = 1_800_000L

        private fun settings(context: Context): SharedPreferences = context.getSharedPreferences("notices", Context.MODE_PRIVATE)

        private fun launch(context: Context) {
            val intent = Intent(context, NoticeService::class.java)
            try {
                if (Build.VERSION.SDK_INT >= 26) context.startForegroundService(intent) else context.startService(intent)
            } catch (failure: RuntimeException) {
                android.util.Log.w("SATR", "Cannot wait for streams", failure)
            }
        }

        /** Called with the app open, where the person sees what is live now. */
        fun start(context: Context, server: String) {
            settings(context).edit().putBoolean(ON, true).putString(SERVER, server).remove(KNOWN).commit()
            launch(context)
        }

        fun stop(context: Context) {
            settings(context).edit().clear().commit()
            context.stopService(Intent(context, NoticeService::class.java))
        }
    }
}
