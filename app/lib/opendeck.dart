import 'dart:io';

import 'package:flutter/foundation.dart';

const _name = 'pl.wnryba.satr.sdPlugin';

/// The buttons for OpenDeck. They come with the app, and go to OpenDeck only when the person wants them.
class OpenDeckPlugin {
  const OpenDeckPlugin({required this.source, required this.openDeck});

  /// The one that is installed with the app, on this computer.
  factory OpenDeckPlugin.ofApp() =>
      OpenDeckPlugin(source: Directory('${File(Platform.resolvedExecutable).parent.path}/opendeck/$_name'), openDeck: Directory('${Platform.environment['APPDATA']}/opendeck'));

  final Directory source;

  /// Where OpenDeck keeps its files. It makes the folder at its first start.
  final Directory openDeck;

  Directory get _target => Directory('${openDeck.path}/plugins/$_name');

  /// Whether there is an OpenDeck to put the buttons in.
  Future<bool> isPossible() async => await openDeck.exists() && await source.exists();

  Future<bool> isInstalled() => File('${_target.path}/manifest.json').exists();

  /// OpenDeck finds the plugin when it starts again.
  Future<void> install() async {
    await for (final item in source.list(recursive: true)) {
      if (item is! File) continue;
      final file = File('${_target.path}${item.path.substring(source.path.length)}');
      final bytes = await item.readAsBytes();
      if (await file.exists()) {
        if (listEquals(await file.readAsBytes(), bytes)) continue;
        // Windows lets a program that runs be renamed, but not changed.
        final old = File('${file.path}.old');
        if (await old.exists()) await old.delete();
        await file.rename(old.path);
      }
      await file.parent.create(recursive: true);
      await file.writeAsBytes(bytes);
    }
  }

  /// After an update of the app, OpenDeck gets the new version too. What runs now works until OpenDeck starts again.
  Future<void> update() async {
    try {
      if (await isInstalled() && await source.exists()) await install();
    } on FileSystemException catch (error) {
      // The next start of the app tries again.
      debugPrint('The plugin for OpenDeck stays old: $error');
    }
  }

  Future<void> remove() async {
    if (Platform.isWindows) {
      await Process.run('taskkill', ['/F', '/IM', 'satr-opendeck.exe']);
      // Windows lets its file go a moment later.
      await Future<void>.delayed(const Duration(milliseconds: 500));
    }
    await _target.delete(recursive: true);
  }
}
