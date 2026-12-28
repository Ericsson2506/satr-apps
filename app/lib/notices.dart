import 'package:shared_preferences/shared_preferences.dart';

import 'api.dart';

const _key = 'notices';

/// Whether the person wants notices about streams. Null means that nobody has asked yet.
Future<bool?> readNotices() async => (await SharedPreferences.getInstance()).getBool(_key);

Future<void> saveNotices(bool on) async => (await SharedPreferences.getInstance()).setBool(_key, on);

/// Compares each list of live streams with the one before, for a computer. A phone does it in NoticeService.kt.
class LiveNews {
  Map<int, LiveStream>? _known;
  final _missing = <int>{};

  /// The first list brings no news. A stream ends after it is missing twice, because one check can fail.
  ({List<LiveStream> started, List<LiveStream> ended}) update(List<LiveStream> live) {
    final before = _known;
    final now = {for (final stream in live) stream.id: stream};
    final started = [
      if (before != null)
        for (final stream in live)
          if (!before.containsKey(stream.id)) stream,
    ];
    final ended = <LiveStream>[];
    for (final stream in before?.values ?? const <LiveStream>[]) {
      if (now.containsKey(stream.id)) continue;
      if (_missing.contains(stream.id)) {
        ended.add(stream);
      } else {
        now[stream.id] = stream;
      }
    }
    _missing
      ..clear()
      ..addAll(now.keys.where((id) => live.every((stream) => stream.id != id)));
    _known = now;
    return (started: started, ended: ended);
  }
}

/// Compares each list of people with the one before and says who has started to play something.
class GameNews {
  Map<int, String?>? _known;

  ({String title, String text})? update(List<Person> people, {required int except}) {
    final before = _known;
    // Someone who goes away for a moment does not start again.
    _known = {...?before, for (final person in people) person.id: person.game?.name};
    if (before == null) return null;
    final started = [
      for (final person in people)
        if (person.id != except && person.game != null && person.game!.name != before[person.id]) person,
    ];
    if (started.isEmpty) return null;
    if (started.length == 1) return (title: '${started.single.name} zaczyna grać', text: started.single.game!.name);
    return (title: 'Nowe gry', text: started.map((person) => '${person.name}: ${person.game!.name}').join('\n'));
  }
}

/// One notice for everything that has just changed, or null when that is nothing.
({String title, String text, bool quiet})? describeNews(List<LiveStream> started, List<LiveStream> ended) {
  final streams = started.isNotEmpty ? started : ended;
  if (streams.isEmpty) return null;
  final all = streams.map((stream) => stream.ownerName.isEmpty ? stream.name : '${stream.ownerName}: ${stream.name}').join('\n');
  if (started.isEmpty) return (title: ended.length == 1 ? 'Koniec streamu' : 'Koniec streamów', text: all, quiet: true);
  if (started.length > 1) return (title: 'Nowe streamy', text: all, quiet: false);
  final owner = started.single.ownerName;
  return (title: owner.isEmpty ? 'Nowy stream' : '$owner nadaje na żywo', text: started.single.name, quiet: false);
}
