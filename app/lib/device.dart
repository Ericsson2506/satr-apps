import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// A computer has a mouse and a window. A phone has a camera and turns around.
final isComputer = defaultTargetPlatform == TargetPlatform.windows || defaultTargetPlatform == TargetPlatform.linux;

/// The name shown on the site among the signed-in devices.
final deviceName = isComputer ? 'Komputer z Windows' : 'Telefon z Androidem';

const _window = MethodChannel('satr/window');
const _phone = MethodChannel('satr/phone');

/// Fills the screen: the window of a computer, or the phone turned sideways.
Future<void> setFullScreen(bool on) async {
  if (!isComputer) {
    return SystemChrome.setPreferredOrientations(on ? const [DeviceOrientation.landscapeLeft, DeviceOrientation.landscapeRight] : const [DeviceOrientation.portraitUp]);
  }
  await _call<void>('setFullScreen', on);
}

/// Only the Windows app has this channel.
Future<T?> _call<T>(String method, [Object? argument]) async {
  try {
    return await _window.invokeMethod<T>(method, argument);
  } on MissingPluginException {
    return null;
  }
}

/// Tells the icon next to the clock whether its menu can end the sharing.
Future<void> setSharing(bool on) => _call('setSharing', on);

/// Brings the window back when it was hidden.
Future<void> showWindow() => _call('showWindow');

Future<void> setWindowTitle(String title) => _call('setTitle', title);

/// Whether a shared window is still open.
Future<bool> windowExists(String id) async => await _call<bool>('windowExists', id) ?? true;

/// Whether the stream is in a small window over other apps. Only phones have it.
final smallPicture = ValueNotifier(false);

/// Tells the phone the proportions of the stream that plays, so that leaving the app moves it to a small window. Null when nothing plays.
/// Returns whether the phone has such a window.
Future<bool> setPicture(double? aspect) async => !isComputer && (await _phone.invokeMethod<bool>('setPicture', aspect) ?? false);

/// Moves the stream to the small window now. Returns false when the person has forbidden it in the settings of Android.
Future<bool> shrinkPicture() async => await _phone.invokeMethod<bool>('shrinkPicture') ?? false;

/// [onStop] ends the sharing from outside the app: the icon next to the clock, or the notification of a phone.
/// [onHidden] follows the window of a computer, which stays open without being seen.
/// [onOpen] gives the stream chosen in a notification of a phone.
void listenToDevice({required Future<void> Function() onStop, required void Function(bool hidden) onHidden, required void Function(int stream) onOpen}) =>
    (isComputer ? _window : _phone).setMethodCallHandler((call) async {
      if (call.method == 'stopSharing') await onStop();
      if (call.method == 'hidden') onHidden(call.arguments == true);
      if (call.method == 'smallPicture') smallPicture.value = call.arguments == true;
      if (call.method == 'openStream') onOpen(call.arguments as int);
    });

void stopListeningToDevice() => (isComputer ? _window : _phone).setMethodCallHandler(null);

/// The stream chosen in the notification that opened the app, once.
Future<int?> takeOpenedStream() async => isComputer ? null : await _phone.invokeMethod<int>('takeStream');

/// Asks a phone to let the app show notifications and stay in the background. Returns whether it may show them.
Future<bool> askForNotices() async => await _phone.invokeMethod<bool>('askForNotices') ?? false;

/// A phone waits for news about streams also when the app is closed.
Future<void> startNotices(String server) => _phone.invokeMethod('startNotices', server);

Future<void> stopNotices() => _phone.invokeMethod('stopNotices');

/// Shows a notification of a computer, unless the window is in front.
Future<void> showNotice({required String title, required String text, required bool quiet}) => _call('showNotice', {'title': title, 'text': text, 'quiet': quiet});

/// Starts the downloaded file. On a computer the app closes, and the installer opens it again.
Future<void> installUpdate(String path) async {
  if (!isComputer) return _phone.invokeMethod<void>('installUpdate', path);
  await Process.start(path, ['/SILENT', '/RELAUNCH=1'], mode: ProcessStartMode.detached);
  await _call<void>('quit');
}

/// Whether the sound of other apps can be sent: always on Windows, from Android 10 on a phone.
Future<bool> canShareSound() async => isComputer || (await _phone.invokeMethod<bool>('canShareSound') ?? false);

/// Asks for what Android wants before the screen is shared. Returns whether the sound can be sent.
Future<bool> askToShare({required bool sound}) async => await _phone.invokeMethod<bool>('askToShare', sound) ?? false;

/// What a phone lets the app use for a stream from the camera. It asks when it does not know yet.
Future<({bool camera, bool sound})> askForCamera({required bool sound}) async {
  final answer = await _phone.invokeMapMethod<String, bool>('askForCamera', sound) ?? const {};
  return (camera: answer['camera'] ?? false, sound: answer['sound'] ?? false);
}

/// Gives the microphone back after the sound of other apps was sent in its place.
Future<void> useMicrophone() => _phone.invokeMethod('useMicrophone');

/// While the camera is on, the phone can be held in any way, also when its screen normally stays upright, and the screen does not turn off.
Future<void> setFilming(bool on) async {
  if (!isComputer) await _phone.invokeMethod<void>('setFilming', on);
}

/// Android shares the screen, or lets the camera work behind other apps, only while a notification says so.
Future<void> startShareService({bool camera = false, bool sound = false}) => _phone.invokeMethod('startShareService', {'camera': camera, 'sound': sound});

/// Fits the picture to the [height] and to what the phone can send, watches for the end of the capture, and replaces the microphone with the sound of other apps.
/// Returns false when the sound is not available, and then nothing may be recorded.
Future<bool> attachToCapture({required bool sound, required int height, required int fps}) async =>
    await _phone.invokeMethod<bool>('attachToCapture', {'sound': sound, 'height': height, 'fps': fps}) ?? false;

Future<void> detachFromCapture() => _phone.invokeMethod('detachFromCapture');

Future<void> stopShareService() => _phone.invokeMethod('stopShareService');

/// Leaves the app without ending it.
Future<void> moveToBack() => _phone.invokeMethod('moveToBack');

/// Opens the stream in a window of its own. It is a separate program, so it can stay when the main one closes.
Future<void> openStreamWindow({required int id, required String name, required bool muted}) =>
    Process.start(Platform.resolvedExecutable, ['--stream=$id', '--name=$name', if (muted) '--muted'], mode: ProcessStartMode.detached);
