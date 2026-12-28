import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import 'api.dart';
import 'device.dart';
import 'settings.dart';

/// A game in a folder of a shop.
typedef InstalledGame = ({String key, String name, String folder});

/// Reads the text files of Steam: `"name" "value"` and `"name" { … }`.
Map<String, Object> parseVdf(String text) {
  final tokens = RegExp(r'"((?:[^"\\]|\\.)*)"|([{}])').allMatches(text).iterator;
  Map<String, Object> read() {
    final values = <String, Object>{};
    String? name;
    while (tokens.moveNext()) {
      final bracket = tokens.current.group(2);
      if (bracket == '}') return values;
      if (bracket == '{') {
        // Newer versions of Steam write some names with other letters.
        if (name != null) values[name.toLowerCase()] = read();
        name = null;
        continue;
      }
      final word = tokens.current
          .group(1)!
          .replaceAllMapped(
            RegExp(r'\\(.)'),
            (match) => switch (match.group(1)!) {
              'n' => '\n',
              't' => '\t',
              final other => other,
            },
          );
      if (name == null) {
        name = word;
      } else {
        values[name.toLowerCase()] = word;
        name = null;
      }
    }
    return values;
  }

  return read();
}

/// The folders with games from libraryfolders.vdf. Old versions of Steam write only a path.
List<String> parseSteamLibraries(String text) {
  final folders = parseVdf(text)['libraryfolders'];
  return [
    if (folders is Map<String, Object>)
      for (final MapEntry(:key, :value) in folders.entries)
        if (int.tryParse(key) != null)
          if (value is String) value else if (value case {'path': final String path}) path,
  ];
}

/// Tools that Steam keeps among the games.
const _steamTools = {'228980', '250820', '431960', '1070560', '1391110', '1628350', '1493710'};

InstalledGame? parseSteamGame(String text, String library) => switch (parseVdf(text)['appstate']) {
  {'appid': final String id, 'name': final String name, 'installdir': final String folder}
      when folder.isNotEmpty && int.tryParse(id) != null && !_steamTools.contains(id) && !name.startsWith('Proton ') =>
    (key: 'steam:$id', name: name, folder: '$library\\steamapps\\common\\$folder'),
  _ => null,
};

/// A file of the Epic Games launcher, which also lists engines and additions to games.
InstalledGame? parseEpicGame(String text) => switch (jsonDecode(text)) {
  {'AppName': final String id, 'DisplayName': final String name, 'InstallLocation': final String folder, 'AppCategories': final List<dynamic> categories}
      when folder.isNotEmpty && RegExp(r'^[\w.-]{1,100}$').hasMatch(id) && categories.contains('games') && !categories.contains('addons') =>
    (key: 'epic:$id', name: name, folder: folder),
  _ => null,
};

/// Known games from outside these shops.
const _known = {
  'league of legends.exe': 'League of Legends',
  'valorant-win64-shipping.exe': 'VALORANT',
  'lor.exe': 'Legends of Runeterra',
  'overwatch.exe': 'Overwatch 2',
  'wow.exe': 'World of Warcraft',
  'wowclassic.exe': 'World of Warcraft Classic',
  'diablo iv.exe': 'Diablo IV',
  'diablo iii64.exe': 'Diablo III',
  'd2r.exe': 'Diablo II: Resurrected',
  'hearthstone.exe': 'Hearthstone',
  'heroesofthestorm_x64.exe': 'Heroes of the Storm',
  'sc2_x64.exe': 'StarCraft II',
  'starcraft.exe': 'StarCraft',
  'warcraft iii.exe': 'Warcraft III',
  'cod.exe': 'Call of Duty',
  'minecraft.windows.exe': 'Minecraft',
  'robloxplayerbeta.exe': 'Roblox',
  'genshinimpact.exe': 'Genshin Impact',
  'starrail.exe': 'Honkai: Star Rail',
  'zenlesszonezero.exe': 'Zenless Zone Zero',
  'wuthering waves.exe': 'Wuthering Waves',
  'escapefromtarkov.exe': 'Escape from Tarkov',
  'worldoftanks.exe': 'World of Tanks',
  'worldofwarships64.exe': 'World of Warships',
  'aces.exe': 'War Thunder',
  'osu!.exe': 'osu!',
  'tibia.exe': 'Tibia',
  'metin2client.exe': 'Metin2',
  'margonem.exe': 'Margonem',
  'forzahorizon5.exe': 'Forza Horizon 5',
  'fc26.exe': 'EA SPORTS FC 26',
  'gta5.exe': 'Grand Theft Auto V',
  'gta5_enhanced.exe': 'Grand Theft Auto V',
  'rdr2.exe': 'Red Dead Redemption 2',
};

/// Parts of a game that are open without it.
final _helper = RegExp(r'crash|unins|setup|install|redist|report|update|patcher|dxweb|vc_?red', caseSensitive: false);

String _normal(String path) => path.replaceAll('/', r'\').replaceAll(RegExp(r'\\+'), r'\').toLowerCase();

/// The file of a program, as the site names it.
String programOf(String path) => path.split(RegExp(r'[\\/]')).last.toLowerCase();

/// Says which programs are games.
class GameList {
  const GameList({this.installed = const [], this.own = const {}, this.site = const []});
  final List<InstalledGame> installed;

  /// Added by the person here: names by the files of programs.
  final Map<String, String> own;
  final List<KnownGame> site;

  /// Null when the program is no game, or when the site hides it.
  PlayedGame? find(RunningProgram program) {
    final path = _normal(program.path);
    final file = programOf(program.path);
    if (_helper.hasMatch(file)) return null;
    final shop = installed.where((game) => path.startsWith('${_normal(game.folder)}\\')).firstOrNull;
    final minecraft = file == 'javaw.exe' && program.title.startsWith('Minecraft');
    final key = shop?.key ?? (minecraft ? 'exe:minecraft.exe' : 'exe:$file');
    final known = site.where((game) => game.key == key).firstOrNull;
    if (known?.hidden ?? false) return null;
    // Others may have added a program that is a game only for them, until an administrator agrees.
    final name = shop != null ? known?.name ?? shop.name : own[file] ?? ((known?.edited ?? false) ? known?.name : null) ?? (minecraft ? 'Minecraft' : _known[file]);
    return name == null ? null : (key: key, name: name, window: program.window, seconds: program.seconds);
  }
}

/// Notices the game that runs on this computer.
class GameWatcher extends ChangeNotifier {
  GameWatcher(this._api, this._settings);
  final Api _api;
  final AppSettings _settings;

  /// The game that runs, whether or not others may see it.
  PlayedGame? game;

  /// Whether the site is new enough to show games. Null until it is known.
  bool? supported;
  List<KnownGame> _site = const [];
  List<InstalledGame> _installed = const [];
  DateTime? _readAt;
  bool _disposed = false;

  Future<void> _read() async {
    final last = _readAt;
    if (last != null && DateTime.now().difference(last) < const Duration(minutes: 5)) return;
    _readAt = DateTime.now();
    try {
      final site = await _api.games();
      supported = site != null;
      _site = site ?? const [];
    } on ApiException {
      // The list from the last time is still good. Asks again soon.
      _readAt = DateTime.now().subtract(const Duration(minutes: 4));
    }
    _installed = await readInstalledGames();
  }

  /// Looks what runs now.
  Future<void> look() async {
    await _read();
    final list = GameList(installed: _installed, own: _settings.ownGames, site: _site);
    final games = [for (final program in await runningPrograms()) ?list.find(program)];
    if (_disposed) return;
    final before = game?.key;
    // With two games open, looking at the other one for a moment changes nothing.
    game = games.where((item) => item.key == before).firstOrNull ?? games.firstOrNull;
    if (game?.key != before) notifyListeners();
  }

  /// After the person has added or removed a game.
  Future<void> refresh() {
    _readAt = null;
    return look();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}

Future<List<File>> _files(String folder, String ending) async {
  try {
    return [
      await for (final item in Directory(folder).list())
        if (item is File && item.path.toLowerCase().endsWith(ending)) item,
    ];
  } on FileSystemException {
    return const [];
  }
}

/// A shop may be writing the file right now, or write it differently one day.
Future<T?> _parse<T>(File file, T? Function(String text) parse) async {
  try {
    return parse(utf8.decode(await file.readAsBytes(), allowMalformed: true));
  } on FileSystemException {
    return null;
  } on FormatException {
    return null;
  }
}

Future<List<InstalledGame>> readInstalledGames() async {
  final shops = await gameShops();
  final games = <InstalledGame>[
    for (final game in shops.gog)
      if (game.folder.isNotEmpty && game.name.isNotEmpty && int.tryParse(game.id) != null) (key: 'gog:${game.id}', name: game.name, folder: game.folder),
  ];
  if (shops.steam.isNotEmpty) {
    final libraries = await _parse(File('${shops.steam}\\steamapps\\libraryfolders.vdf'), parseSteamLibraries);
    for (final library in {shops.steam, ...?libraries}) {
      for (final file in await _files('$library\\steamapps', '.acf')) {
        if (await _parse(file, (text) => parseSteamGame(text, library)) case final game?) games.add(game);
      }
    }
  }
  final data = Platform.environment['ProgramData'] ?? r'C:\ProgramData';
  for (final file in await _files('$data\\Epic\\EpicGamesLauncher\\Data\\Manifests', '.item')) {
    if (await _parse(file, parseEpicGame) case final game?) games.add(game);
  }
  return games;
}
