import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:satr/api.dart';
import 'package:satr/device.dart';
import 'package:satr/deck_plugin.dart';
import 'package:satr/games.dart';
import 'package:satr/notices.dart';
import 'package:satr/settings.dart';
import 'package:satr/settings_page.dart';
import 'package:shared_preferences/shared_preferences.dart';

RunningProgram program(String path, {String title = 'Okno'}) => (window: '7', title: title, path: path, seconds: 60);

Person person(int id, String? game) => Person(id: id, name: 'P$id', avatar: '', color: '', game: game == null ? null : (name: game, since: DateTime(2026)));

void main() {
  test('reads the libraries of Steam, new and old', () {
    const now = r'''
"libraryfolders"
{
  "0" { "path" "C:\\Program Files (x86)\\Steam" "apps" { "228980" "1" } }
  "1" { "path" "D:\\Gry \"Stare\"" "label" "" }
}''';
    expect(parseSteamLibraries(now), [r'C:\Program Files (x86)\Steam', r'D:\Gry "Stare"']);
    expect(parseSteamLibraries(r'"LibraryFolders" { "TimeNextStatsReport" "1" "1" "E:\\Steam" }'), [r'E:\Steam']);
    expect(parseSteamLibraries('"libraryfolders" { "0" {'), isEmpty);
    expect(parseSteamLibraries('nic'), isEmpty);
  });

  test('takes games from Steam and Epic, without tools', () {
    String app(String id, String name) => '"AppState" { "appid" "$id" "name" "$name" "installdir" "Folder" "UserConfig" { "language" "polish" } }';
    expect(parseSteamGame(app('1091500', 'Cyberpunk 2077'), r'D:\Steam'), (key: 'steam:1091500', name: 'Cyberpunk 2077', folder: r'D:\Steam\steamapps\common\Folder'));
    expect(parseSteamGame(app('228980', 'Steamworks Common Redistributables'), ''), isNull);
    expect(parseSteamGame(app('99', 'Proton 9.0'), ''), isNull);
    expect(parseSteamGame('', ''), isNull);

    String epic(List<String> categories) => jsonEncode({'AppName': 'Fortnite', 'DisplayName': 'Fortnite', 'InstallLocation': r'C:\Epic\Fortnite', 'AppCategories': categories});
    expect(parseEpicGame(epic(['public', 'games'])), (key: 'epic:Fortnite', name: 'Fortnite', folder: r'C:\Epic\Fortnite'));
    expect(parseEpicGame(epic(['engines'])), isNull);
    expect(parseEpicGame(epic(['games', 'addons'])), isNull);
    expect(parseEpicGame('[]'), isNull);
  });

  test('says which programs are games', () {
    KnownGame known(String key, String name, {bool hidden = false, bool edited = true}) => (key: key, name: name, hidden: hidden, edited: edited);
    final list = GameList(
      installed: const [(key: 'steam:5', name: 'Gra', folder: 'c:/steam//steamapps/common/Gra')],
      own: const {'moja.exe': 'Moja gra'},
      site: [known('exe:nisza.exe', 'Nisza'), known('exe:obca.exe', 'Obca', edited: false), known('exe:cod.exe', 'COD', hidden: true)],
    );
    expect(list.find(program(r'C:\Steam\steamapps\common\Gra\bin\game.exe')), (key: 'steam:5', name: 'Gra', window: '7', seconds: 60));
    expect(list.find(program(r'C:\Steam\steamapps\common\Gra 2\game.exe')), isNull);
    expect(list.find(program(r'C:\Steam\steamapps\common\Gra\UnityCrashHandler64.exe')), isNull);
    expect(list.find(program(r'D:\Moja.exe'))?.name, 'Moja gra');
    expect(list.find(program(r'D:\NISZA.EXE'))?.key, 'exe:nisza.exe');
    // Only an administrator makes a program a game for everybody.
    expect(list.find(program(r'D:\obca.exe')), isNull);
    expect(list.find(program(r'D:\cod.exe')), isNull);
    expect(list.find(program(r'D:\osu!.exe'))?.name, 'osu!');
    expect(list.find(program(r'C:\Java\javaw.exe', title: 'Minecraft 1.21'))?.key, 'exe:minecraft.exe');
    expect(list.find(program(r'C:\Java\javaw.exe')), isNull);
    expect(list.find(program(r'C:\Windows\notepad.exe')), isNull);
    expect(
      GameList(installed: list.installed, site: [known('steam:5', 'Lepsza nazwa', edited: false)]).find(program(r'C:\Steam\steamapps\common\Gra\a.exe'))?.name,
      'Lepsza nazwa',
    );
  });

  test('tells who has started to play', () {
    final news = GameNews();
    expect(news.update([person(1, null), person(2, 'A')], except: 9), isNull);
    expect(news.update([person(1, 'B'), person(2, 'A')], except: 9), (title: 'P1 zaczyna grać', text: 'B'));
    // Gone for a moment.
    expect(news.update([person(1, 'B')], except: 9), isNull);
    expect(news.update([person(1, 'B'), person(2, 'A')], except: 9), isNull);
    expect(news.update([person(1, 'C'), person(2, null)], except: 1), isNull);
    expect(news.update([person(1, 'D'), person(2, 'A')], except: 9)?.title, 'Nowe gry');
  });

  test('puts the buttons into OpenDeck only when asked, and keeps them new', () async {
    final folder = await Directory.systemTemp.createTemp('deck');
    addTearDown(() => folder.delete(recursive: true));
    final source = await Directory('${folder.path}/app/pl.wnryba.satr.sdPlugin/icons').create(recursive: true);
    final manifest = await File('${source.parent.path}/manifest.json').writeAsString('1');
    await File('${source.path}/screen.png').writeAsString('icon');
    final deck = DeckPlugin(program: 'OpenDeck', source: source.parent, data: Directory('${folder.path}/opendeck'));
    expect(await deck.isPossible(), isFalse);

    await deck.data.create();
    expect(await deck.isPossible(), isTrue);
    await deck.update();
    expect(await deck.isInstalled(), isFalse);

    await deck.install();
    expect(await deck.isInstalled(), isTrue);
    final target = '${folder.path}/opendeck/plugins/pl.wnryba.satr.sdPlugin';
    expect(await File('$target/icons/screen.png').readAsString(), 'icon');
    for (final version in ['2', '3']) {
      await manifest.writeAsString(version);
      await deck.update();
      expect(await File('$target/manifest.json').readAsString(), version);
    }
    await deck.remove();
    expect(await Directory(target).exists(), isFalse);
  });

  test('takes only keys that do not get in the way', () {
    expect(hotkeyFor(LogicalKeyboardKey.keyS, control: true, alt: true), (key: 0x53, modifiers: 3, label: 'Ctrl + Alt + S'));
    expect(hotkeyFor(LogicalKeyboardKey.f13), (key: 0x7c, modifiers: 0, label: 'F13'));
    expect(hotkeyFor(LogicalKeyboardKey.digit1, windows: true)?.key, 0x31);
    expect(hotkeyFor(LogicalKeyboardKey.home, control: true)?.key, 0x24);
    expect(hotkeyFor(LogicalKeyboardKey.keyS, shift: true), isNull);
    expect(hotkeyFor(LogicalKeyboardKey.controlLeft, control: true), isNull);
  });

  testWidgets('settings count at once and stay', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final calls = <String>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('satr/window'), (call) async {
      calls.add('${call.method} ${call.arguments}');
      return switch (call.method) {
        'programs' => [
          {'window': '7', 'title': 'Moja gra', 'path': r'D:\Gry\Moja.exe', 'seconds': 5},
        ],
        'gameShops' => {'steam': '', 'gog': <Object>[]},
        'startsWithWindows' => true,
        'setPriority' || 'setHotkey' => true,
        _ => null,
      };
    });
    final here = Directory.systemTemp;
    final decks = [DeckPlugin(program: 'OpenDeck', source: here, data: Directory('/none')), DeckPlugin(program: 'HubDeck', source: here, data: here)];
    final settings = (await tester.runAsync(AppSettings.load))!;
    // Only the first start makes the app start with Windows.
    await tester.runAsync(AppSettings.load);
    expect(calls, ['setStartsWithWindows true']);
    final api = Api(client: MockClient((_) async => http.Response('[]', 200)));
    final games = GameWatcher(api, settings);
    addTearDown(games.dispose);
    tester.view.physicalSize = const Size(1000, 1800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        home: SettingsPage(settings: settings, games: games, sharing: () => false, decks: decks, streamNotices: true, onStreamNotices: (_) {}),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('OpenDeck'), findsNothing);

    await tester.tap(find.text('Pokazuj innym, w co gram'));
    await tester.tap(find.text('Wysoki'));
    await tester.pumpAndSettle();
    // Tried, and taken back because nothing is shared.
    expect(calls, containsAllInOrder(['setPriority 2', 'setPriority 0']));

    await tester.tap(find.text('Dodaj grę'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('moja.exe'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Dodaj'));
    await tester.pumpAndSettle();
    await tester.runAsync(games.refresh);
    await tester.pumpAndSettle();
    expect(find.text('Teraz, widzą to inni'), findsOneWidget);
    await tester.tap(find.text('Ukrywaj tę grę'));
    await tester.pumpAndSettle();
    expect(settings.visible(games.game), isNull);

    await tester.tap(find.text('Ustaw'));
    await tester.pumpAndSettle();
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.f9);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Ustaw skrót'));
    await tester.pumpAndSettle();
    expect(find.text('Ctrl + F9 zaczyna i kończy udostępnianie ekranu.'), findsOneWidget);

    final saved = (await tester.runAsync(AppSettings.load))!;
    expect((saved.showGames, saved.priority, '${saved.ownGames}', saved.hiddenGames.keys.single, saved.hotkey?.key), (true, 2, '{moja.exe: Moja gra}', 'exe:moja.exe', 0x78));
  });
}
