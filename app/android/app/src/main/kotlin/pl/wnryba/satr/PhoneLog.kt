package pl.wnryba.satr

import android.app.ActivityManager
import android.content.ContentValues
import android.content.Context
import android.os.Build
import android.provider.MediaStore
import java.io.IOException
import java.util.Date

/** What Android knows about the app, and the way to give a file to the person. */
object PhoneLog {
    fun read(context: Context): String = buildString {
        appendLine("${Build.MANUFACTURER} ${Build.MODEL}, ${Build.HARDWARE}, Android ${Build.VERSION.RELEASE} (${Build.VERSION.SDK_INT}), ${Build.SUPPORTED_ABIS.joinToString()}")
        if (Build.VERSION.SDK_INT >= 30) {
            appendLine("\n=== Why the app ended before")
            // The numbers are the reasons of ApplicationExitInfo: 3 is no memory, 4 and 5 are crashes, 6 is an app that hangs, 10 is the person.
            context.getSystemService(ActivityManager::class.java).getHistoricalProcessExitReasons(null, 0, 10).forEach {
                appendLine("${Date(it.timestamp)}: reason ${it.reason}, status ${it.status}, ${it.pss / 1024} MB, ${it.description.orEmpty()}")
            }
        }
        appendLine("\n=== Android")
        append(messages())
    }

    /** An app sees only its own messages. */
    private fun messages(): String = try {
        val process = ProcessBuilder("logcat", "-d", "-v", "time", "-t", "3000").redirectErrorStream(true).start()
        process.inputStream.bufferedReader().use { it.readText() }
    } catch (error: IOException) {
        "No messages: ${error.message}"
    }

    fun save(context: Context, name: String, text: String) {
        if (Build.VERSION.SDK_INT < 29) throw IOException("Potrzebny jest Android 10 lub nowszy.")
        val files = context.contentResolver
        val values = ContentValues().apply {
            put(MediaStore.Downloads.DISPLAY_NAME, name)
            put(MediaStore.Downloads.MIME_TYPE, "text/plain")
        }
        val file = files.insert(MediaStore.Downloads.EXTERNAL_CONTENT_URI, values) ?: throw IOException("Brak dostępu do pobranych plików.")
        files.openOutputStream(file)?.use { it.write(text.toByteArray()) } ?: throw IOException("Nie można zapisać pliku.")
    }
}
