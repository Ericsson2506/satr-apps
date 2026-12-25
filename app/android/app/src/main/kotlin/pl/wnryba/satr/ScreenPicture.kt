package pl.wnryba.satr

import android.media.MediaCodecInfo
import android.media.MediaCodecList
import android.media.MediaFormat
import android.os.Build
import android.util.Log
import com.cloudwebrtc.webrtc.OrientationAwareScreenCapturer
import org.webrtc.CapturerObserver
import org.webrtc.SurfaceTextureHelper
import org.webrtc.VideoFrame
import kotlin.math.max
import kotlin.math.min

/**
 * Makes the captured screen fit the encoder, and keeps the picture coming while nothing on the screen moves.
 * Without the second one a person who opens the stream of a still screen would see nothing.
 */
class ScreenPicture(
    private val helper: SurfaceTextureHelper,
    private val target: CapturerObserver,
) : CapturerObserver {
    private var lastTimestamp = 0L
    private var lastAt = 0L
    @Volatile private var closed = false

    private val repeat = object : Runnable {
        override fun run() {
            if (closed) return
            if (System.nanoTime() - lastAt >= STILL_NS) helper.forceFrame()
            helper.handler.postDelayed(this, STILL_NS / 1_000_000)
        }
    }

    fun start() {
        helper.handler.post(repeat)
    }

    fun close() {
        closed = true
        helper.handler.removeCallbacks(repeat)
    }

    override fun onCapturerStarted(success: Boolean) = target.onCapturerStarted(success)

    override fun onCapturerStopped() {
        close()
        target.onCapturerStopped()
    }

    override fun onFrameCaptured(frame: VideoFrame) {
        val now = System.nanoTime()
        if (frame.timestampNs != lastTimestamp) {
            lastTimestamp = frame.timestampNs
            lastAt = now
            return target.onFrameCaptured(frame)
        }
        // A repeated picture has its old time, and WebRTC drops frames that are not newer.
        val time = lastTimestamp + (now - lastAt)
        lastTimestamp = time
        lastAt = now
        target.onFrameCaptured(VideoFrame(frame.buffer, frame.rotation, time))
    }

    companion object {
        private const val STILL_NS = 200_000_000L

        /** Sizes that every encoder takes are multiples of this. */
        private const val STEP = 16

        /** "1080p" means a picture that fits in 1920x1080, whichever way the phone is held. */
        fun fit(capturer: OrientationAwareScreenCapturer, width: Int, height: Int, wantedHeight: Int, fps: Int) {
            val short = min(width, height)
            val long = max(width, height)
            var scale = if (wantedHeight <= 0) 1.0 else minOf(1.0, wantedHeight.toDouble() / short, wantedHeight * 16.0 / 9 / long)
            fun size(side: Int) = max(STEP, (side * scale).toInt() / STEP * STEP)
            val encoder = encoder()
            while (encoder != null && size(short) > 320 && !encoder.takes(size(short), size(long), fps)) scale *= .95
            val portrait = height > width
            val newWidth = size(if (portrait) short else long)
            val newHeight = size(if (portrait) long else short)
            Log.i(TAG, "Sharing the screen: ${newWidth}x$newHeight of ${width}x$height, H.264 encoder: ${encoder != null}")
            capturer.changeCaptureFormat(newWidth, newHeight, fps)
        }

        /** The phone may be turned while it shares. */
        private fun MediaCodecInfo.VideoCapabilities.takes(short: Int, long: Int, fps: Int) =
            areSizeAndRateSupported(short, long, fps.toDouble()) && areSizeAndRateSupported(long, short, fps.toDouble())

        /** The encoder WebRTC picks: the first one for H.264 made in hardware. */
        private fun encoder(): MediaCodecInfo.VideoCapabilities? = MediaCodecList(MediaCodecList.ALL_CODECS).codecInfos.firstOrNull { codec ->
            codec.isEncoder && codec.supportedTypes.any { it.equals(MediaFormat.MIMETYPE_VIDEO_AVC, ignoreCase = true) } &&
                if (Build.VERSION.SDK_INT >= 29) codec.isHardwareAccelerated else codec.name.startsWith("OMX.qcom.") || codec.name.startsWith("OMX.Exynos.")
        }?.getCapabilitiesForType(MediaFormat.MIMETYPE_VIDEO_AVC)?.videoCapabilities

        private const val TAG = "SATR"
    }
}
