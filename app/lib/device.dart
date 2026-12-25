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
  try {
    await _window.invokeMethod<void>('setFullScreen', on);
  } on MissingPluginException {
    // Only the Windows app has this channel.
  }
}
