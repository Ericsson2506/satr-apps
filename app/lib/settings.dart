import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'api.dart';
import 'device.dart';

/// A key of the whole computer, with the numbers Windows knows it by.
typedef Hotkey = ({int key, int modifiers, String label});

const _alt = 1, _control = 2, _shift = 4, _windows = 8;

/// Reads what the person has just pressed. Returns null for a key that would get in the way of writing, or that is only half of a shortcut.
Hotkey? hotkeyFor(LogicalKeyboardKey key, {bool control = false, bool alt = false, bool shift = false, bool windows = false}) {
  final id = key.keyId;
  final name = key.keyLabel.toUpperCase();
  final function = RegExp(r'^F(\d{1,2})$').firstMatch(name);
  final int code;
  if (function != null) {
    code = 0x6f + int.parse(function.group(1)!);
  } else if ((id >= 0x61 && id <= 0x7a) || (id >= 0x30 && id <= 0x39)) {
    code = name.codeUnitAt(0);
  } else if (_otherKeys[key] case final other?) {
    code = other;
  } else {
    return null;
  }
  // Keys that write something, or that every program uses, need another one with them.
  if (function == null && !control && !alt && !windows) return null;
  return (
    key: code,
    modifiers: (alt ? _alt : 0) | (control ? _control : 0) | (shift ? _shift : 0) | (windows ? _windows : 0),
    label: [if (control) 'Ctrl', if (alt) 'Alt', if (shift) 'Shift', if (windows) 'Win', name].join(' + '),
  );
}

final _otherKeys = {
  LogicalKeyboardKey.home: 0x24,
  LogicalKeyboardKey.end: 0x23,
  LogicalKeyboardKey.insert: 0x2d,
  LogicalKeyboardKey.delete: 0x2e,
  LogicalKeyboardKey.pageUp: 0x21,
  LogicalKeyboardKey.pageDown: 0x22,
  LogicalKeyboardKey.pause: 0x13,
};

/// What the person has chosen in the app of a computer.
class AppSettings extends ChangeNotifier {
  AppSettings._(this._preferences, Map<String, dynamic> json)
    : _showGames = json['showGames'] as bool?,
      _hiddenGames = Map<String, String>.from(json['hiddenGames'] as Map? ?? const {}),
      _ownGames = Map<String, String>.from(json['ownGames'] as Map? ?? const {}),
      _tellGames = json['tellGames'] as bool? ?? false,
      _offerGames = json['offerGames'] as bool? ?? false,
      _priority = json['priority'] as int? ?? 1,
      _hotkey = switch (json['hotkey']) {
        {'key': final int key, 'modifiers': final int modifiers, 'label': final String label} => (key: key, modifiers: modifiers, label: label),
        _ => null,
      };

  static const _key = 'computer';
  static const _startKey = 'startsWithWindows';

  /// The app starts with Windows until the person turns that off, which only the first start writes down.
  static Future<AppSettings> load() async {
    final preferences = await SharedPreferences.getInstance();
    if (preferences.getBool(_startKey) == null) {
      await setStartsWithWindows(true);
      await preferences.setBool(_startKey, true);
    }
    var json = <String, dynamic>{};
    try {
      json = jsonDecode(preferences.getString(_key) ?? '{}') as Map<String, dynamic>;
      return AppSettings._(preferences, json);
    } catch (_) {
      return AppSettings._(preferences, {});
    }
  }

  final SharedPreferences _preferences;

  /// Whether others may see what the person plays. Null until the person answers.
  bool? get showGames => _showGames;
  bool? _showGames;
  set showGames(bool? value) => _change(() => _showGames = value);

  /// Games that nobody may see: names by keys.
  Map<String, String> get hiddenGames => _hiddenGames;
  final Map<String, String> _hiddenGames;
  void hideGame(PlayedGame game) => _change(() => _hiddenGames[game.key] = game.name);
  void unhideGame(String key) => _change(() => _hiddenGames.remove(key));

  /// Games added by the person: names by the files of programs.
  Map<String, String> get ownGames => _ownGames;
  final Map<String, String> _ownGames;
  void addGame(String program, String name) => _change(() => _ownGames[program] = name);
  void removeGame(String program) => _change(() => _ownGames.remove(program));

  /// Notices about games that others start.
  bool get tellGames => _tellGames;
  bool _tellGames;
  set tellGames(bool value) => _change(() => _tellGames = value);

  /// A notice that offers to share a game that has just started here.
  bool get offerGames => _offerGames;
  bool _offerGames;
  set offerGames(bool value) => _change(() => _offerGames = value);

  /// How much the app is preferred over other programs while it shares: 0, 1 or 2.
  int get priority => _priority;
  int _priority;
  set priority(int value) => _change(() => _priority = value);

  /// Starts and ends the sharing of the screen.
  Hotkey? get hotkey => _hotkey;
  Hotkey? _hotkey;
  set hotkey(Hotkey? value) => _change(() => _hotkey = value);

  /// The game that others may see.
  PlayedGame? visible(PlayedGame? game) => _showGames == true && !_hiddenGames.containsKey(game?.key) ? game : null;

  void _change(VoidCallback change) {
    change();
    final hotkey = _hotkey;
    unawaited(
      _preferences.setString(
        _key,
        jsonEncode({
          'showGames': _showGames,
          'hiddenGames': _hiddenGames,
          'ownGames': _ownGames,
          'tellGames': _tellGames,
          'offerGames': _offerGames,
          'priority': _priority,
          if (hotkey != null) 'hotkey': {'key': hotkey.key, 'modifiers': hotkey.modifiers, 'label': hotkey.label},
        }),
      ),
    );
    notifyListeners();
  }
}
