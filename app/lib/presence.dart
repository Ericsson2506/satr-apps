import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart';

import 'api.dart';

const presenceEvery = Duration(seconds: 10);

/// Tells the site that this app is open and what it plays, and learns who else is there.
class Presence extends ChangeNotifier {
  Presence(this._api, {this.game});
  final Api _api;

  /// The game that others may see, or null.
  final Future<PlayedGame?> Function()? game;
  final String _clientId = () {
    final random = Random.secure();
    return List.generate(32, (_) => random.nextInt(16).toRadixString(16)).join();
  }();

  /// Null when the site does not say it, as before 1.7.0.
  List<Person>? people;
  List<int> _watched = const [];
  Timer? _timer;
  bool _disposed = false;

  void start() {
    _timer?.cancel();
    _timer = Timer.periodic(presenceEvery, (_) => unawaited(_send()));
    unawaited(_send());
  }

  /// The site forgets this app after half a minute.
  void stop() => _timer?.cancel();

  void watch(Iterable<int> streams) {
    final next = streams.toList();
    if (listEquals(next, _watched)) return;
    _watched = next;
    if (_timer?.isActive == true) unawaited(_send());
  }

  Future<void> _send() async {
    try {
      people = await _api.presence(clientId: _clientId, watched: _watched, game: await game?.call());
      if (!_disposed) notifyListeners();
    } catch (_) {
      // Nobody has to see that. An old site answers the same way as after signing out, which the list of streams notices.
    }
  }

  @override
  void dispose() {
    _disposed = true;
    stop();
    super.dispose();
  }
}
