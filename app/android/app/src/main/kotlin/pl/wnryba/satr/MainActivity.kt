package pl.wnryba.satr

import android.Manifest
import android.annotation.SuppressLint
import android.app.NotificationManager
import android.content.Intent
import android.content.pm.ActivityInfo
import android.content.pm.PackageManager
import android.content.res.Configuration
import android.media.projection.MediaProjection
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.PowerManager
import android.provider.Settings
import android.util.DisplayMetrics
import com.cloudwebrtc.webrtc.FlutterWebRTCPlugin
import com.cloudwebrtc.webrtc.OrientationAwareScreenCapturer
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import org.webrtc.CapturerObserver
import org.webrtc.SurfaceTextureHelper
import org.webrtc.audio.JavaAudioDeviceModule
import kotlin.concurrent.thread

class MainActivity : FlutterActivity() {
    private var channel: MethodChannel? = null
    private var asked: (() -> Unit)? = null
    private var projection: MediaProjection? = null
    private var sound: DeviceSound? = null
    private var picture: ScreenPicture? = null
    private var filming = false
    private var wantedOrientation = ActivityInfo.SCREEN_ORIENTATION_UNSPECIFIED
    private val smallPicture by lazy { SmallPicture(this) }
    private val updater by lazy { Updater(this) }

    /** Android or the person ended the capture outside the app. */
    private val captureEnd = object : MediaProjection.Callback() {
        override fun onStop() = stopSharing()
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        channel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "satr/phone").apply {
            setMethodCallHandler(::onCall)
        }
        ShareService.onStop = ::stopSharing
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        detach()
        ShareService.onStop = null
        ShareService.stop(this)
        channel?.setMethodCallHandler(null)
        channel = null
        super.cleanUpFlutterEngine(flutterEngine)
    }

    override fun onDestroy() {
        updater.close()
        super.onDestroy()
    }

    override fun onStart() {
        super.onStart()
        // After the phone was locked the small picture comes back without onResume, and Flutter would think that nothing is visible.
        if (smallPicture.isShown) flutterEngine?.lifecycleChannel?.appIsInactive()
    }

    override fun onUserLeaveHint() {
        super.onUserLeaveHint()
        smallPicture.onLeave()
    }

    override fun onPictureInPictureModeChanged(isInPictureInPictureMode: Boolean, newConfig: Configuration) {
        super.onPictureInPictureModeChanged(isInPictureInPictureMode, newConfig)
        channel?.invokeMethod("smallPicture", isInPictureInPictureMode)
    }

    override fun onConfigurationChanged(newConfig: Configuration) {
        super.onConfigurationChanged(newConfig)
        // The picture is in another place after turning the phone.
        window.decorView.post { smallPicture.update() }
    }

    /** A stream chosen in a notification while the app is open. */
    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        takeStream()?.let { channel?.invokeMethod("openStream", it) }
    }

    private fun takeStream(): Int? {
        // Android gives the old intent again when it opens the app from the list of recent ones.
        val stream = intent.getIntExtra(STREAM, 0).takeIf { it != 0 && intent.flags and Intent.FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY == 0 }
        intent.removeExtra(STREAM)
        return stream
    }

    private fun setFilming(on: Boolean) {
        filming = on
        window.decorView.keepScreenOn = on
        requestedOrientation = wantedOrientation
    }

    /** The picture of the camera turns with the screen, so the screen follows the phone even when its turning is locked. */
    override fun setRequestedOrientation(orientation: Int) {
        wantedOrientation = orientation
        val free = orientation == ActivityInfo.SCREEN_ORIENTATION_UNSPECIFIED || orientation == ActivityInfo.SCREEN_ORIENTATION_PORTRAIT
        super.setRequestedOrientation(if (filming && free) ActivityInfo.SCREEN_ORIENTATION_SENSOR else orientation)
    }

    private fun stopSharing() {
        channel?.invokeMethod("stopSharing", null)
    }

    private fun onCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "canShareSound" -> result.success(DeviceSound.isSupported)
            "askToShare" -> askToShare(call.arguments == true, result)
            "askForCamera" -> askForCamera(call.arguments == true, result)
            "useMicrophone" -> {
                useMicrophone()
                result.success(null)
            }
            "setFilming" -> {
                setFilming(call.arguments == true)
                result.success(null)
            }
            "startShareService" -> ShareService.start(this, call.argument<Boolean>("camera") == true, call.argument<Boolean>("sound") == true) { error ->
                if (error == null) result.success(null) else result.error("service", error, null)
            }
            "attachToCapture" -> result.success(attach(call.argument<Boolean>("sound") == true, call.argument<Int>("height") ?: 0, call.argument<Int>("fps") ?: 30))
            "detachFromCapture" -> {
                detach()
                result.success(null)
            }
            "stopShareService" -> {
                ShareService.stop(this)
                result.success(null)
            }
            "moveToBack" -> result.success(moveTaskToBack(true))
            "takeStream" -> result.success(takeStream())
            "askForNotices" -> askForNotices(result)
            "startNotices" -> {
                NoticeService.start(this, call.arguments as String)
                result.success(null)
            }
            "stopNotices" -> {
                NoticeService.stop(this)
                result.success(null)
            }
            "setPicture" -> result.success(smallPicture.set(call.arguments as Double?))
            "shrinkPicture" -> result.success(smallPicture.show())
            "deviceLog" -> inBackground(result) { PhoneLog.read(this) }
            "saveToDownloads" -> inBackground(result) { PhoneLog.save(this, call.argument<String>("name")!!, call.argument<String>("text")!!) }
            "installUpdate" -> updater.install(call.arguments as String, result)
            else -> result.notImplemented()
        }
    }

    private fun inBackground(result: MethodChannel.Result, work: () -> Any?) {
        thread {
            val answer = runCatching(work)
            runOnUiThread { answer.fold({ result.success(it.takeIf { value -> value !is Unit }) }, { result.error("log", it.message, null) }) }
        }
    }

    /** Answers whether the sound may be recorded. The notification is useful, but not needed. */
    private fun askToShare(withSound: Boolean, result: MethodChannel.Result) {
        val wanted = buildList {
            if (withSound && DeviceSound.isSupported) add(Manifest.permission.RECORD_AUDIO)
            if (Build.VERSION.SDK_INT >= 33) add(Manifest.permission.POST_NOTIFICATIONS)
        }.filter { checkSelfPermission(it) != PackageManager.PERMISSION_GRANTED }
        val answer = {
            result.success(withSound && DeviceSound.isSupported &&
                checkSelfPermission(Manifest.permission.RECORD_AUDIO) == PackageManager.PERMISSION_GRANTED)
        }
        ask(wanted, answer)
    }

    /** Answers what may be used. */
    private fun askForCamera(withSound: Boolean, result: MethodChannel.Result) {
        val isAllowed = { permission: String -> checkSelfPermission(permission) == PackageManager.PERMISSION_GRANTED }
        val wanted = buildList {
            add(Manifest.permission.CAMERA)
            if (withSound) add(Manifest.permission.RECORD_AUDIO)
            if (Build.VERSION.SDK_INT >= 33) add(Manifest.permission.POST_NOTIFICATIONS)
        }.filterNot(isAllowed)
        ask(wanted) {
            result.success(mapOf("camera" to isAllowed(Manifest.permission.CAMERA), "sound" to (withSound && isAllowed(Manifest.permission.RECORD_AUDIO))))
        }
    }

    /** Undoes what attach did for the sound of other apps. */
    private fun useMicrophone() = try {
        val device = FlutterWebRTCPlugin.sharedSingleton?.audioDeviceModule
        if (device != null) {
            replaceSound(device, null)
            device.setAudioRecordEnabled(true)
            android.util.Log.i("SATR", "The microphone is in use")
        }
        Unit
    } catch (error: ReflectiveOperationException) {
        android.util.Log.w("SATR", "The microphone cannot be used", error)
        Unit
    }

    private fun replaceSound(device: JavaAudioDeviceModule, sound: DeviceSound?) {
        val input = read(device, "audioInput")!!
        input.javaClass.getDeclaredField("audioBufferCallback").apply { isAccessible = true }.set(input, sound)
    }

    private fun ask(wanted: List<String>, answer: () -> Unit) {
        if (wanted.isEmpty() || asked != null) return answer()
        asked = answer
        requestPermissions(wanted.toTypedArray(), ASK)
    }

    /** Answers whether notifications can be shown. Then asks Android not to end the app in the background. */
    private fun askForNotices(result: MethodChannel.Result) {
        val wanted = if (Build.VERSION.SDK_INT >= 33) listOf(Manifest.permission.POST_NOTIFICATIONS) else emptyList()
        ask(wanted.filter { checkSelfPermission(it) != PackageManager.PERMISSION_GRANTED }) {
            val allowed = getSystemService(NotificationManager::class.java).areNotificationsEnabled()
            if (allowed) askForBackground()
            result.success(allowed)
        }
    }

    // The app is not in Google Play, whose rules this check is about.
    @SuppressLint("BatteryLife")
    private fun askForBackground() {
        if (getSystemService(PowerManager::class.java).isIgnoringBatteryOptimizations(packageName)) return
        try {
            startActivity(Intent(Settings.ACTION_REQUEST_IGNORE_BATTERY_OPTIMIZATIONS, Uri.parse("package:$packageName")))
        } catch (error: RuntimeException) {
            // Some phones have no such question.
            android.util.Log.w("SATR", "Cannot ask to work in the background", error)
        }
    }

    override fun onRequestPermissionsResult(requestCode: Int, permissions: Array<out String>, grantResults: IntArray) {
        if (requestCode != ASK) return super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        val answer = asked
        asked = null
        answer?.invoke()
    }

    private fun attach(withSound: Boolean, height: Int, fps: Int): Boolean {
        detach()
        val capturer = findCapturer() ?: return false
        adjustPicture(capturer, height, fps)
        val current = read(capturer, "mediaProjection") as? MediaProjection ?: return false
        projection = current
        current.registerCallback(captureEnd, Handler(Looper.getMainLooper()))
        if (!withSound || !DeviceSound.isSupported) return false
        return try {
            val device = FlutterWebRTCPlugin.sharedSingleton?.audioDeviceModule ?: return false
            // The microphone is never opened, neither now nor later.
            device.setAudioRecordEnabled(false)
            val next = DeviceSound(current)
            replaceSound(device, next)
            sound = next
            true
        } catch (error: ReflectiveOperationException) {
            android.util.Log.w("SATR", "The sound cannot be replaced", error)
            false
        }
    }

    private fun detach() {
        projection?.unregisterCallback(captureEnd)
        projection = null
        sound?.close()
        sound = null
        picture?.close()
        picture = null
    }

    private fun adjustPicture(capturer: OrientationAwareScreenCapturer, height: Int, fps: Int) = try {
        val screen = DisplayMetrics()
        @Suppress("DEPRECATION")
        windowManager.defaultDisplay.getRealMetrics(screen)
        val helper = read(capturer, "surfaceTextureHelper") as SurfaceTextureHelper
        val next = ScreenPicture(helper, read(capturer, "capturerObserver") as CapturerObserver)
        capturer.javaClass.getDeclaredField("capturerObserver").apply { isAccessible = true }.set(capturer, next)
        // In the thread of the frames: from another one the capturer could wait for itself.
        helper.handler.post {
            try {
                ScreenPicture.fit(capturer, screen.widthPixels, screen.heightPixels, height, fps)
            } catch (error: RuntimeException) {
                android.util.Log.w("SATR", "The size of the picture cannot be changed", error)
            }
        }
        next.start()
        picture = next
    } catch (error: Exception) {
        android.util.Log.w("SATR", "The picture cannot be adjusted", error)
    }

    /**
     * The capture the plugin has just started. Android gives one for each consent, and the plugin does not share it.
     * Without it the picture still works.
     */
    private fun findCapturer(): OrientationAwareScreenCapturer? = try {
        val capturers = read(read(read(FlutterWebRTCPlugin.sharedSingleton, "methodCallHandler"), "getUserMediaImpl"), "mVideoCapturers")
        (capturers as Map<*, *>).values.firstNotNullOfOrNull { info ->
            (read(info, "capturer") as? OrientationAwareScreenCapturer)?.takeIf { read(it, "mediaProjection") != null }
        }
    } catch (error: ReflectiveOperationException) {
        android.util.Log.w("SATR", "The capture was not found", error)
        null
    }

    private fun read(owner: Any?, name: String): Any? {
        var type: Class<*>? = owner?.javaClass
        while (type != null) {
            val field = type.declaredFields.firstOrNull { it.name == name }
            if (field != null) return field.apply { isAccessible = true }.get(owner)
            type = type.superclass
        }
        throw NoSuchFieldException(name)
    }

    companion object {
        /** The stream to open, in the intent of a notification. */
        const val STREAM = "stream"
        private const val ASK = 71
    }
}
