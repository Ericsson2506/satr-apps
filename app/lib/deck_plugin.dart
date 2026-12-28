import 'dart:io';

import 'package:flutter/foundation.dart';

const _name = 'pl.wnryba.satr.sdPlugin';

/// The buttons for a program that runs plugins of Stream Deck. They come with the app, and go there only when the person wants them.
class DeckPlugin {
  const DeckPlugin({required this.program, required this.source, required this.data});

  /// One for each program that the app knows, whether it is on this computer or not.
  static List<DeckPlugin> ofApp() {
    final source = Directory('${File(Platform.resolvedExecutable).parent.path}\\opendeck\\$_name');
    return [
      for (final (program, folder) in [('OpenDeck', 'opendeck'), ('HubDeck', 'dev.hubdeck.app')])
        DeckPlugin(program: program, source: source, data: Directory('${Platform.environment['APPDATA']}\\$folder')),
    ];
  }

  final String program;
  final Directory source;

  /// Where the program keeps its files. It makes the folder at its first start.
  final Directory data;

  Directory get _target => Directory([data.path, 'plugins', _name].join(Platform.pathSeparator));

  /// Whether the program is here to put the buttons in.
  Future<bool> isPossible() async => await data.exists() && await source.exists();

  Future<bool> isInstalled() => File('${_target.path}/manifest.json').exists();

  /// The program finds the plugin when it starts again.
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

  /// After an update of the app, the buttons get the new version too. What runs now works until the program starts again.
  Future<void> update() async {
    try {
      if (await isInstalled() && await source.exists()) await install();
    } on FileSystemException catch (error) {
      // The next start of the app tries again.
      debugPrint('The plugin for $program stays old: $error');
    }
  }

  Future<void> remove() async {
    if (Platform.isWindows) {
      // Only the one from this folder, because another program may use its own.
      const stop =
          r'Get-Process satr-opendeck -ErrorAction SilentlyContinue | Where-Object { $_.Path -and $_.Path.StartsWith($env:SATR_BUTTONS, "OrdinalIgnoreCase") } | Stop-Process -Force';
      await Process.run('powershell', ['-NoProfile', '-Command', stop], environment: {'SATR_BUTTONS': _target.path});
      // Windows lets its file go a moment later.
      await Future<void>.delayed(const Duration(milliseconds: 500));
    }
    await _target.delete(recursive: true);
  }
}
