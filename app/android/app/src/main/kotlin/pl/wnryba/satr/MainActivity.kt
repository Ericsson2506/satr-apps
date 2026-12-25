package pl.wnryba.satr

import android.Manifest
import android.content.pm.PackageManager
import android.media.projection.MediaProjection
import android.os.Build
import android.os.Handler
import android.os.Looper
import com.cloudwebrtc.webrtc.FlutterWebRTCPlugin
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private var channel: MethodChannel? = null
    private var asked: (() -> Unit)? = null
    private var projection: MediaProjection? = null
    private var sound: DeviceSound? = null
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

    private fun stopSharing() {
        channel?.invokeMethod("stopSharing", null)
    }

    private fun onCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "canShareSound" -> result.success(DeviceSound.isSupported)
            "askToShare" -> askToShare(call.arguments == true, result)
            "startShareService" -> ShareService.start(this) { error ->
                if (error == null) result.success(null) else result.error("service", error, null)
            }
            "attachToCapture" -> result.success(attach(call.arguments == true))
            "detachFromCapture" -> {
                detach()
                result.success(null)
            }
            "stopShareService" -> {
                ShareService.stop(this)
                result.success(null)
            }
            "moveToBack" -> result.success(moveTaskToBack(true))
            "installUpdate" -> updater.install(call.arguments as String, result)
            else -> result.notImplemented()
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
        if (wanted.isEmpty() || asked != null) return answer()
        asked = answer
        requestPermissions(wanted.toTypedArray(), ASK_TO_SHARE)
    }

    override fun onRequestPermissionsResult(requestCode: Int, permissions: Array<out String>, grantResults: IntArray) {
        if (requestCode != ASK_TO_SHARE) return super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        val answer = asked
        asked = null
        answer?.invoke()
    }

    private fun attach(withSound: Boolean): Boolean {
        detach()
        val current = findProjection() ?: return false
        projection = current
        current.registerCallback(captureEnd, Handler(Looper.getMainLooper()))
        if (!withSound || !DeviceSound.isSupported) return false
        return try {
            val device = FlutterWebRTCPlugin.sharedSingleton?.audioDeviceModule ?: return false
            // The microphone is never opened, neither now nor later.
            device.setAudioRecordEnabled(false)
            val next = DeviceSound(current)
            val input = read(device, "audioInput")!!
            input.javaClass.getDeclaredField("audioBufferCallback").apply { isAccessible = true }.set(input, next)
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
    }

    /**
     * The capture the plugin has just started. Android gives one for each consent, and the plugin does not share it.
     * Without it the picture still works.
     */
    private fun findProjection(): MediaProjection? = try {
        val capturers = read(read(read(FlutterWebRTCPlugin.sharedSingleton, "methodCallHandler"), "getUserMediaImpl"), "mVideoCapturers")
        (capturers as Map<*, *>).values.firstNotNullOfOrNull { info ->
            val capturer = read(info, "capturer")
            if (capturer?.javaClass?.simpleName == "OrientationAwareScreenCapturer") read(capturer, "mediaProjection") as? MediaProjection else null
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

    private companion object {
        const val ASK_TO_SHARE = 71
    }
}
