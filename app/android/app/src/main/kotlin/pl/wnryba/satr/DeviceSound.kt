package pl.wnryba.satr

import android.annotation.SuppressLint
import android.media.AudioAttributes
import android.media.AudioFormat
import android.media.AudioPlaybackCaptureConfiguration
import android.media.AudioRecord
import android.media.projection.MediaProjection
import android.os.Build
import android.os.Process
import android.os.SystemClock
import android.util.Log
import org.webrtc.audio.JavaAudioDeviceModule
import java.nio.ByteBuffer
import kotlin.math.abs

/**
 * Gives WebRTC the sound of other apps in place of the microphone, which stays off.
 * WebRTC calls it in its own thread for every 10 ms, and reading here sets the pace.
 */
class DeviceSound(private val projection: MediaProjection) : JavaAudioDeviceModule.AudioBufferCallback {
    private var record: AudioRecord? = null
    private var closed = false
    private var heard = false

    @Synchronized
    override fun onBuffer(buffer: ByteBuffer, audioFormat: Int, channelCount: Int, sampleRate: Int, bytesRead: Int, captureTimeNs: Long): Long {
        if (record == null && !closed) open(audioFormat, channelCount, sampleRate)
        val size = buffer.capacity()
        val read = record?.read(buffer, size) ?: 0
        if (read < size) {
            // Also after the end: without the pause the thread would never rest.
            for (i in maxOf(read, 0) until size) buffer.put(i, 0)
            SystemClock.sleep(10)
        } else if (!heard) {
            heard = (0 until size - 1 step 2).any { abs(buffer.get(it + 1).toInt()) > 1 }
            if (heard) Log.i(TAG, "Other apps can be heard")
        }
        return System.nanoTime()
    }

    // Asked for before the sharing starts.
    @SuppressLint("MissingPermission", "NewApi")
    private fun open(encoding: Int, channelCount: Int, sampleRate: Int) {
        try {
            val apps = AudioPlaybackCaptureConfiguration.Builder(projection)
                .addMatchingUsage(AudioAttributes.USAGE_MEDIA)
                .addMatchingUsage(AudioAttributes.USAGE_GAME)
                .addMatchingUsage(AudioAttributes.USAGE_UNKNOWN)
                // Streams watched here would come back to the people who send them.
                .excludeUid(Process.myUid())
                .build()
            val format = AudioFormat.Builder()
                .setEncoding(encoding)
                .setSampleRate(sampleRate)
                .setChannelMask(if (channelCount == 2) AudioFormat.CHANNEL_IN_STEREO else AudioFormat.CHANNEL_IN_MONO)
                .build()
            record = AudioRecord.Builder().setAudioFormat(format).setAudioPlaybackCaptureConfig(apps).build().apply { startRecording() }
            Log.i(TAG, "Sharing the sound: $sampleRate Hz, $channelCount channels")
        } catch (error: RuntimeException) {
            Log.w(TAG, "The sound of other apps is not available", error)
            closed = true
        }
    }

    @Synchronized
    fun close() {
        closed = true
        record?.release()
        record = null
    }

    companion object {
        private const val TAG = "SATR"
        val isSupported get() = Build.VERSION.SDK_INT >= 29
    }
}
