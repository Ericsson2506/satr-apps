package pl.wnryba.satr

import android.app.Activity
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.PackageInstaller
import android.os.Build
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.IOException
import kotlin.concurrent.thread

/** Hands a downloaded version to Android, which asks the person and checks that it has the same key as this app. */
class Updater(private val activity: Activity) {
    private var receiver: BroadcastReceiver? = null
    private var waiting: MethodChannel.Result? = null

    fun install(path: String, result: MethodChannel.Result) {
        waiting?.error("install", "Started again", null)
        waiting = result
        listen()
        thread {
            try {
                send(File(path))
            } catch (error: IOException) {
                activity.runOnUiThread { fail(error.toString()) }
            } catch (error: RuntimeException) {
                activity.runOnUiThread { fail(error.toString()) }
            }
        }
    }

    private fun send(file: File) {
        val installer = activity.packageManager.packageInstaller
        // What an earlier attempt left behind.
        installer.mySessions.forEach { runCatching { installer.abandonSession(it.sessionId) } }
        val parameters = PackageInstaller.SessionParams(PackageInstaller.SessionParams.MODE_FULL_INSTALL)
        parameters.setAppPackageName(activity.packageName)
        parameters.setSize(file.length())
        installer.openSession(installer.createSession(parameters)).use { session ->
            session.openWrite("satr.apk", 0, file.length()).use { output ->
                file.inputStream().use { it.copyTo(output, 1 shl 16) }
                session.fsync(output)
            }
            file.delete()
            // Android adds its answer to this intent, so it has to be mutable.
            val flags = PendingIntent.FLAG_UPDATE_CURRENT or if (Build.VERSION.SDK_INT >= 31) PendingIntent.FLAG_MUTABLE else 0
            val answer = PendingIntent.getBroadcast(activity, 0, Intent(ACTION).setPackage(activity.packageName), flags)
            session.commit(answer.intentSender)
        }
    }

    private fun listen() {
        if (receiver != null) return
        val next = object : BroadcastReceiver() {
            override fun onReceive(context: Context, intent: Intent) {
                when (val status = intent.getIntExtra(PackageInstaller.EXTRA_STATUS, PackageInstaller.STATUS_FAILURE)) {
                    PackageInstaller.STATUS_PENDING_USER_ACTION -> {
                        @Suppress("DEPRECATION")
                        val question = intent.getParcelableExtra<Intent>(Intent.EXTRA_INTENT)
                        if (question == null) return fail("Nothing to confirm")
                        activity.startActivity(question)
                        waiting?.success(null)
                        waiting = null
                    }
                    PackageInstaller.STATUS_SUCCESS -> Unit
                    else -> fail("$status ${intent.getStringExtra(PackageInstaller.EXTRA_STATUS_MESSAGE)}")
                }
            }
        }
        if (Build.VERSION.SDK_INT >= 33) {
            activity.registerReceiver(next, IntentFilter(ACTION), Context.RECEIVER_NOT_EXPORTED)
        } else {
            activity.registerReceiver(next, IntentFilter(ACTION))
        }
        receiver = next
    }

    private fun fail(reason: String) {
        android.util.Log.w("SATR", "Update failed: $reason")
        waiting?.error("install", reason, null)
        waiting = null
    }

    fun close() {
        receiver?.let(activity::unregisterReceiver)
        receiver = null
    }

    private companion object {
        const val ACTION = "pl.wnryba.satr.INSTALLED"
    }
}
