import 'dart:io';

import 'package:flutter/foundation.dart';

import 'device.dart';
import 'version.dart';

/// Two files of this size are kept, so the oldest lines go after some hours of watching.
const _maxBytes = 1 << 20;

File? _file;

String _two(int number) => '$number'.padLeft(2, '0');

String _clock(DateTime time) => '${time.year}-${_two(time.month)}-${_two(time.day)} ${_two(time.hour)}:${_two(time.minute)}:${_two(time.second)}';

/// Takes out what must not leave the device: network addresses, keys and the addresses of streams.
String withoutSecrets(String text) => text
    .replaceAll(RegExp(r'wss?://\S+'), '[adres streamu]')
    .replaceAll(RegExp(r'Bearer \S+'), 'Bearer [klucz]')
    .replaceAllMapped(RegExp(r'\b(t|token|deviceCode)=[^&\s]+'), (match) => '${match[1]}=[klucz]')
    .replaceAllMapped(RegExp(r'ice-(ufrag|pwd):\S+'), (match) => 'ice-${match[1]}:[klucz]')
    .replaceAll(RegExp(r'\b\d{1,3}(\.\d{1,3}){3}\b'), '[IP]')
    .replaceAll(RegExp(r'(?<![\w:])(?:[0-9a-fA-F]{0,4}:){3,}[0-9a-fA-F]{0,4}(?![\w:])'), '[IP]');

/// Adds a line to the log. The log stays on the device until the person saves it.
void writeLog(String text) {
  final file = _file;
  if (file == null) return;
  final now = DateTime.now();
  try {
    if (file.existsSync() && file.lengthSync() > _maxBytes) file.renameSync('${file.path}.old');
    // At once, so the last lines are there also when the app ends suddenly.
    file.writeAsStringSync('${_clock(now)}.${'${now.millisecond}'.padLeft(3, '0')} ${withoutSecrets(text)}\n', mode: FileMode.append);
  } on FileSystemException {
    // A full disk must not stop a stream.
  }
}

/// From now on the log has the errors of the app and everything it prints.
void startLog({Directory? folder}) {
  _file = File('${(folder ?? Directory.systemTemp).path}${Platform.pathSeparator}satr-log.txt');
  final print = debugPrint;
  debugPrint = (text, {wrapWidth}) {
    if (text != null) writeLog(text);
    print(text, wrapWidth: wrapWidth);
  };
  final showError = FlutterError.onError;
  FlutterError.onError = (details) {
    writeLog('ERROR ${details.exceptionAsString()}\n${details.stack}');
    showError?.call(details);
  };
  final onError = PlatformDispatcher.instance.onError;
  PlatformDispatcher.instance.onError = (error, stack) {
    writeLog('ERROR $error\n$stack');
    return onError?.call(error, stack) ?? false;
  };
  writeLog('--- SATR $appVersion started');
}

/// The whole log: about the device first, then the lines of the app from the oldest.
Future<String> collectLog() async {
  final parts = ['SATR $appVersion, ${Platform.operatingSystem} ${Platform.operatingSystemVersion}', withoutSecrets(await deviceLog()), '=== SATR'];
  for (final name in [if (_file != null) '${_file!.path}.old', if (_file != null) _file!.path]) {
    final file = File(name);
    if (file.existsSync()) parts.add(await file.readAsString());
  }
  return parts.join('\n\n');
}

/// Puts the log in the folder of downloads. Returns the name of the file.
Future<String> saveLog() async {
  final name = 'satr-logi-${_clock(DateTime.now()).replaceAll(RegExp('[ :]'), '-')}.txt';
  await saveToDownloads(name, await collectLog());
  return name;
}
