package pl.wnryba.satr

import android.app.Activity
import android.app.PictureInPictureParams
import android.content.pm.PackageManager
import android.graphics.Rect
import android.os.Build
import android.util.Log
import android.util.Rational
import kotlin.math.roundToInt

/** The stream in a small window over other apps (picture-in-picture), from Android 8. */
class SmallPicture(private val activity: Activity) {
    private val isSupported = Build.VERSION.SDK_INT >= 26 && activity.packageManager.hasSystemFeature(PackageManager.FEATURE_PICTURE_IN_PICTURE)

    /** The proportions of the stream that plays. Without one, leaving the app shows nothing. */
    private var aspect: Double? = null

    val isShown get() = isSupported && activity.isInPictureInPictureMode

    /** Answers whether this phone can show the small window. */
    fun set(aspect: Double?): Boolean {
        this.aspect = aspect?.coerceIn(MIN_ASPECT, MAX_ASPECT)
        update()
        return isSupported
    }

    fun update() {
        // Older versions take the parameters when the window opens.
        if (!isSupported || Build.VERSION.SDK_INT < 31) return
        attempt { activity.setPictureInPictureParams(params()) }
    }

    fun show(): Boolean = isSupported && aspect != null && attempt { activity.enterPictureInPictureMode(params()) }

    /** The person goes to another app. From Android 12 the system opens the window by itself, with a better animation. */
    fun onLeave() {
        if (Build.VERSION.SDK_INT < 31) show()
    }

    private fun params(): PictureInPictureParams {
        val shape = aspect
        val builder = PictureInPictureParams.Builder()
        if (shape != null) {
            builder.setAspectRatio(Rational((shape * 1000).roundToInt(), 1000))
            if (!isShown) builder.setSourceRectHint(placeOf(shape))
        }
        if (Build.VERSION.SDK_INT >= 31) builder.setAutoEnterEnabled(shape != null).setSeamlessResizeEnabled(true)
        return builder.build()
    }

    /** The picture is in the middle of the screen, as large as fits. */
    private fun placeOf(shape: Double): Rect {
        val view = activity.window.decorView
        val width = minOf(view.width.toDouble(), view.height * shape).roundToInt()
        val height = (width / shape).roundToInt()
        val left = (view.width - width) / 2
        val top = (view.height - height) / 2
        return Rect(left, top, left + width, top + height)
    }

    /** The person can forbid the small window in the settings of Android. */
    private fun attempt(action: () -> Any): Boolean = try {
        action() != false
    } catch (error: RuntimeException) {
        Log.w("SATR", "The small picture is not available", error)
        false
    }

    private companion object {
        // Android allows proportions up to 2.39:1.
        const val MAX_ASPECT = 2.38
        const val MIN_ASPECT = 1 / MAX_ASPECT
    }
}
