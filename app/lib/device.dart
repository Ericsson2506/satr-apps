import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// A computer has a mouse and a window. A phone has a camera and turns around.
final isComputer = defaultTargetPlatform == TargetPlatform.windows || defaultTargetPlatform == TargetPlatform.linux;

/// The name shown on the site among the signed-in devices.
final deviceName = isComputer ? 'Komputer z Windows' : 'Telefon z Androidem';

const _window = MethodChannel('satr/window');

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

/// Shows or hides the icon next to the clock. While it is there, closing the window only hides it.
Future<void> setTrayIcon(bool on) => _call('setTrayIcon', on);

/// Brings the window back when it was hidden.
Future<void> showWindow() => _call('showWindow');

Future<void> setWindowTitle(String title) => _call('setTitle', title);

/// Whether a shared window is still open.
Future<bool> windowExists(String id) async => await _call<bool>('windowExists', id) ?? true;

/// Called when the person ends sharing in the menu of the icon.
void onTrayStop(Future<void> Function() stop) => _window.setMethodCallHandler((call) async {
  if (call.method == 'stopSharing') await stop();
});

/// Opens the stream in a window of its own. It is a separate program, so it can stay when the main one closes.
Future<void> openStreamWindow({required int id, required String name, required bool muted}) =>
    Process.start(Platform.resolvedExecutable, ['--stream=$id', '--name=$name', if (muted) '--muted'], mode: ProcessStartMode.detached);
