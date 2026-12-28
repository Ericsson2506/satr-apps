import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:satr/api.dart';
import 'package:satr/home_page.dart';
import 'package:satr/login_page.dart';
import 'package:satr/notices.dart';
import 'package:satr/ome_player.dart';
import 'package:satr/share.dart';
import 'package:satr/share_dialog.dart';
import 'package:satr/stream_grid.dart';
import 'package:satr/stream_window.dart';
import 'package:satr/tv_scanner_page.dart';
import 'package:satr/update.dart';
import 'package:satr/version.dart';
import 'package:satr/whats_new.dart';
import 'package:satr/widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';

Api apiWith(Map<String, Object> answers, {int status = 200}) => Api(
  server: 'https://example.com',
  token: 'key',
  client: MockClient((request) async {
    expect(request.headers['Authorization'], 'Bearer key');
    return http.Response.bytes(utf8.encode(jsonEncode(answers[request.url.path] ?? {})), status);
  }),
);

LiveStream live(int id, {String owner = 'Ola'}) => LiveStream.fromJson({'id': id, 'name': 'Stream $id', 'is_active': true, 'owner_display_name': owner});

/// Stands in for the phone and collects what the app asks it for.
List<String> mockPhone(WidgetTester tester) {
  final calls = <String>[];
  tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('satr/phone'), (call) async {
    calls.add(call.arguments == null ? call.method : '${call.method} ${call.arguments}');
    return call.method == 'askForNotices' ? true : null;
  });
  return calls;
}

void main() {
  test('the signalling address keeps the stream and carries the token', () {
    final url = signallingUrl('wss://example.com:3334/app/kuba', 'a+b/c=', 'relay');
    expect(url.path, '/app/kuba');
    expect(url.queryParameters, {'transport': 'relay', 't': 'a+b/c='});
    expect(url.toString(), contains('t=a%2Bb%2Fc%3D'));
    expect(signallingUrl('wss://example.com:3334/app/kuba', 'x', '').query, 't=x');
  });

  test('stereo is asked for once', () {
    const sdp = 'a=rtpmap:111 opus/48000/2\r\na=fmtp:111 minptime=10;useinbandfec=1\r\na=mid:1\r\n';
    final stereo = withStereo(sdp);
    expect(stereo, contains('a=fmtp:111 minptime=10;useinbandfec=1;stereo=1\r\n'));
    expect(withStereo(stereo), stereo);
    expect(withStereo('a=rtpmap:96 H264/90000\r\n'), 'a=rtpmap:96 H264/90000\r\n');
  });

  test('a candidate without sdpMid never carries a null, which crashes Android', () {
    final candidate = candidateFrom({'candidate': 'candidate:0 1 UDP 50 192.0.2.250 10000 typ host', 'sdpMLineIndex': 1});
    expect(candidate.sdpMid, '');
    expect(candidate.sdpMLineIndex, 1);
  });

  test('attempts slow down, but not without end', () {
    expect([for (var i = 0; i < 6; i++) retryDelay(i).inSeconds], [2, 4, 8, 15, 15, 15]);
  });

  test('a shared screen uses only H.264 and keeps its packets that repeat', () {
    const offer =
        'v=0\r\nm=video 9 UDP/TLS/RTP/SAVPF 98 99 100 101\r\na=rtpmap:98 VP8/90000\r\na=rtcp-fb:98 nack\r\na=rtpmap:99 rtx/90000\r\na=fmtp:99 apt=98\r\n'
        'a=rtpmap:100 H264/90000\r\na=rtcp-fb:100 nack\r\na=rtpmap:101 rtx/90000\r\na=fmtp:101 apt=100\r\nm=audio 9 UDP/TLS/RTP/SAVPF 98\r\na=rtpmap:98 OPUS/48000/2\r\n';
    expect(
      withOnly('H264', offer),
      'v=0\r\nm=video 9 UDP/TLS/RTP/SAVPF 100 101\r\na=rtpmap:100 H264/90000\r\na=rtcp-fb:100 nack\r\na=rtpmap:101 rtx/90000\r\na=fmtp:101 apt=100\r\n'
      'm=audio 9 UDP/TLS/RTP/SAVPF 98\r\na=rtpmap:98 OPUS/48000/2\r\n',
    );
    final vp8 = offer.replaceAll('H264', 'VP9');
    expect(withOnly('H264', vp8), vp8);
    expect(withOnly('VP9', vp8), isNot(vp8));
  });

  test('asks for the Main profile only when the server does not offer it', () {
    expect(
      withMainProfile('a=fmtp:100 packetization-mode=1;profile-level-id=42e01f;level-asymmetry-allowed=1'),
      'a=fmtp:100 packetization-mode=1;profile-level-id=4d0034;level-asymmetry-allowed=1',
    );
    const browser = 'a=fmtp:1 profile-level-id=42001f\r\na=fmtp:2 profile-level-id=4d001f';
    expect(withMainProfile(browser), browser);
  });

  test('the start value is added to H.264 only', () {
    expect(
      withStartBitrate('H264', 'a=rtpmap:98 VP8/90000\r\na=rtpmap:100 H264/90000\r\na=fmtp:100 packetization-mode=1\r\n', 7000),
      'a=rtpmap:98 VP8/90000\r\na=rtpmap:100 H264/90000\r\na=fmtp:100 packetization-mode=1;x-google-start-bitrate=7000\r\n',
    );
    expect(withStartBitrate('H264', 'a=rtpmap:100 H264/90000\r\n', 7000), 'a=rtpmap:100 H264/90000\r\na=fmtp:100 x-google-start-bitrate=7000\r\n');
  });

  test('only a later version is an update', () {
    expect(isNewer('0.10.0', '0.9.9'), true);
    expect(isNewer('1.0.0', '0.9.9'), true);
    expect(isNewer('0.5.0', '0.5.0'), false);
    expect(isNewer('0.4.9', '0.5.0'), false);
    expect(isNewer('', '0.5.0'), false);
    expect(isNewer('../1.0.0', '0.5.0'), false);
  });

  test('the version in the app is the one it is built with', () {
    expect(File('pubspec.yaml').readAsStringSync(), contains('\nversion: $appVersion+'));
  });

  test('a download that ends too early is not installed', () async {
    final folder = Directory.systemTemp.createTempSync();
    final target = File('${folder.path}/app');
    final api = Api(server: 'https://example.com', client: MockClient((request) async => http.Response.bytes([1, 2, 3], request.url.path == '/download/android' ? 200 : 404)));
    await api.download(const AppFile(platform: 'android', version: '1.0.0', size: 3), target, (_) => true);
    expect(target.readAsBytesSync(), [1, 2, 3]);
    await expectLater(api.download(const AppFile(platform: 'android', version: '1.0.0', size: 4), target, (_) => true), throwsA(isA<ApiException>()));
    await expectLater(api.download(const AppFile(platform: 'windows', version: '1.0.0', size: 3), target, (_) => true), throwsA(isA<ApiException>()));
    folder.deleteSync(recursive: true);
  });

  test('the picture shrinks to the chosen height and never grows', () {
    expect(scaleFor(2160, 1080), 2);
    expect(scaleFor(720, 1080), 1);
    expect(scaleFor(1440, 0), 1);
    expect(bitrateFor(1080, 60, ShareQuality.normal), 12000000);
    expect(bitrateFor(1080, 30, ShareQuality.normal), 8000000);
  });

  test('the address of a server follows its ports and the site', () {
    const server = {'ip': 'ome.example', 'port_ws': 3333, 'port_wss': 3334};
    expect(serverAddress(server, secureSite: false), 'wss://ome.example:3334');
    expect(serverAddress({...server, 'port_wss': 0}, secureSite: false), 'ws://ome.example:3333');
    expect(serverAddress({...server, 'port_wss': null}, secureSite: true), 'wss://ome.example:3333');
  });

  test('a stream goes to the chosen server, or to any', () async {
    final servers = await apiWith({
      '/api/ome/servers': [
        {'id': 1, 'name': 'Oracle', 'ip': 'a.example', 'port_ws': 3333, 'port_wss': 3334},
        {'id': 4, 'name': 'Dom', 'ip': 'b.example', 'port_ws': 3333, 'port_wss': 0},
      ],
    }).servers();
    expect([for (final server in serversToTry(servers, 4)) server.address], ['wss://b.example:3333']);
    expect(serversToTry(servers, anyServer).length, 2);
    expect(serversToTry(servers, 9), isEmpty);
    expect(serversToTry([servers.first], 9).single.name, 'Oracle');
  });

  testWidgets('the server is chosen only when there are more, and remembered', (tester) async {
    SharedPreferences.setMockInitialValues({'share-server': 4});
    const servers = [ShareServer(id: 1, name: 'Oracle', address: 'a'), ShareServer(id: 4, name: 'Dom', address: 'b')];
    Future<void> show(List<ShareServer> list) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ServerChoice(key: UniqueKey(), load: () async => list),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    await show([servers.first]);
    expect(find.text('Serwer'), findsNothing);

    await show(servers);
    expect(find.widgetWithText(TextField, 'Dom'), findsOneWidget);
    await tester.tap(find.byType(DropdownMenu<int>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Oracle').last);
    await tester.pumpAndSettle();
    expect((await SharedPreferences.getInstance()).getInt('share-server'), 1);
  });

  test('a window for one stream starts from its arguments', () {
    expect(parseStreamWindow(const []), isNull);
    expect(parseStreamWindow(const ['--stream=x']), isNull);
    expect(parseStreamWindow(const ['--stream=7', '--name=Ekran: Ola = 1', '--muted']), (id: 7, name: 'Ekran: Ola = 1', muted: true));
  });

  test('streams share the window without covering each other', () {
    const wide = Size(1600, 900);
    expect([for (var count = 1; count <= 6; count++) bestColumns(count, wide)], [1, 2, 2, 2, 3, 3]);
    expect(bestColumns(2, const Size(600, 900)), 1);
    for (var count = 1; count <= 9; count++) {
      final cells = gridCells(count, wide);
      expect(cells.length, count);
      for (final (index, cell) in cells.indexed) {
        expect((Offset.zero & wide).inflate(.01).contains(cell.bottomRight), isTrue);
        expect(cells.skip(index + 1).any(cell.overlaps), isFalse);
      }
    }
  });

  test('colors that are not colors are ignored', () {
    expect(parseColor('#1971c2'), const Color(0xff1971c2));
    expect(parseColor(''), isNull);
    expect(parseColor('red'), isNull);
    expect(textOn(const Color(0xfffcc419)), Colors.black);
  });

  test('a refused key means signed out', () {
    expect(apiWith({}, status: 401).streams(), throwsA(isA<SignedOutException>()));
  });

  test('only codes from a TV signing in to this site are opened', () {
    final site = Uri.parse('https://example.com/tv');
    expect(tvLoginPage('https://example.com/tv?code=KTPM-RXQD', site).toString(), 'https://example.com/tv?code=KTPM-RXQD');
    for (final other in [
      null,
      '',
      'KTPM-RXQD',
      'https://example.com/tv',
      'https://example.com/settings?code=A',
      'https://evil.com/tv?code=KTPM-RXQD',
      'http://example.com/tv?code=KTPM-RXQD',
      'https://example.com@evil.com/tv?code=A',
      'mailto:a@example.com',
    ]) {
      expect(tvLoginPage(other, site), isNull, reason: '$other');
    }
  });

  test('streams that start and end are news, but not the first ones', () {
    final news = LiveNews();
    ({List<int> started, List<int> ended}) update(List<int> ids) {
      final (:started, :ended) = news.update([for (final id in ids) live(id)]);
      return (started: [for (final stream in started) stream.id], ended: [for (final stream in ended) stream.id]);
    }

    void expectNews(List<int> now, {List<int> started = const [], List<int> ended = const []}) {
      final result = update(now);
      expect(result.started, started, reason: 'started in $now');
      expect(result.ended, ended, reason: 'ended in $now');
    }

    expectNews([1]);
    expectNews([1, 2], started: [2]);
    expectNews([2]);
    expectNews([1, 2]); // Missing once is not an end.
    expectNews([2]);
    expectNews([2], ended: [1]);
    expectNews([2]);
    expectNews([1, 2], started: [1]);
  });

  test('a notice says who streams', () {
    expect(describeNews([], []), isNull);
    expect(describeNews([live(1)], [live(2)]), (title: 'Ola nadaje na żywo', text: 'Stream 1', quiet: false));
    expect(describeNews([live(1, owner: '')], []), (title: 'Nowy stream', text: 'Stream 1', quiet: false));
    expect(describeNews([live(1), live(2, owner: '')], []), (title: 'Nowe streamy', text: 'Ola: Stream 1\nStream 2', quiet: false));
    expect(describeNews([], [live(1)]), (title: 'Koniec streamu', text: 'Ola: Stream 1', quiet: true));
  });

  testWidgets('the icon of a server looks like on the site', (tester) async {
    Future<void> show(Map<String, Object?> json) => tester.pumpWidget(
      MaterialApp(
        home: ServerIcon(stream: LiveStream.fromJson({'id': 1, 'server_name': 'S', ...json}), api: apiWith({})),
      ),
    );
    await show({'server_icon': 'e'});
    expect(find.text('E'), findsOneWidget, reason: 'a site before 1.9.0');
    await show({
      'server_icon': 'i1',
      'server_look': {'text': 'D1', 'symbol': null, 'image_url': null, 'color': '#c2255c'},
    });
    expect(find.text('D1'), findsOneWidget);
    await show({
      'server_look': {'text': null, 'symbol': null, 'image_url': '/uploads/avatars/icon.webp', 'color': null},
    });
    expect((tester.widget<Image>(find.byType(Image)).image as NetworkImage).url, 'https://example.com/uploads/avatars/icon.webp');
    await show({'server_icon': 'i2'});
    expect(find.byIcon(Icons.dns_outlined), findsOneWidget);
  });

  test('a key and a name say what is shared, in the way the site accepts', () {
    // The same rule as isShareKey on the site.
    final accepted = RegExp(r'^(screen|camera)-[a-z0-9]{6,32}$');
    for (final kind in ShareKind.values) {
      expect('${kind.keyPrefix}abc1234567', matches(accepted));
    }
    expect(ShareKind.camera.keyPrefix, isNot(ShareKind.screen.keyPrefix));
    expect(ShareKind.camera.title, 'Kamera');
    expect(ShareKind.window.title, 'Ekran');
  });

  testWidgets('a photo without a background gets the color of its owner', (tester) async {
    Future<Color?> background(String color) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Avatar(name: 'Ola', photo: 'http://localhost/photo.png', color: color),
        ),
      );
      final circle = tester.widget<Container>(find.descendant(of: find.byType(Avatar), matching: find.byType(Container)).first);
      return (circle.decoration! as BoxDecoration).color;
    }

    expect(await background('#ff0000'), const Color(0xffff0000));
    // Without a color of their own it still must not be see-through.
    expect((await background(''))?.a, 1);
  });

  testWidgets('a phone asks once about notices', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final calls = mockPhone(tester);
    Future<void> open() async {
      await tester.pumpWidget(
        MaterialApp(
          home: HomePage(
            key: UniqueKey(),
            api: apiWith({
              '/api/streams': [],
              '/api/live': {'streams': []},
              '/api/devices/me': {'name': 'Ola', 'username': 'ola'},
            }),
            onSignedOut: ({String notice = ''}) {},
          ),
        ),
      );
      await tester.pumpAndSettle(const Duration(milliseconds: 100), EnginePhase.sendSemanticsUpdate, const Duration(seconds: 3));
    }

    await open();
    await tester.tap(find.text('Włącz powiadomienia'));
    await tester.pumpAndSettle();
    expect(calls, containsAllInOrder(['askForNotices', 'startNotices https://example.com']));
    expect(find.text('Powiadomienia o streamach są włączone.'), findsOneWidget);
    calls.clear();
    await open();
    expect(find.text('Włącz powiadomienia'), findsNothing);
    expect(calls, contains('startNotices https://example.com'));
    await tester.pumpWidget(const SizedBox());
  });

  test('every platform reads its own news, also of the current version', () {
    final json = File('assets/whats_new.json').readAsStringSync();
    for (final platform in ['android', 'windows', 'webos']) {
      expect(readNews(json, platform).first.version, appVersion, reason: platform);
    }
    expect(readNews(json, 'windows').map((item) => item.version), isNot(contains('0.8.0')));
    expect(
      newsSince([
        (version: '99.0.0', news: ['x']),
        (version: appVersion, news: ['x']),
        (version: '0.1.0', news: ['x']),
      ], '0.8.0').map((item) => item.version),
      [appVersion],
    );
  });

  testWidgets('an updated app tells once what is new, and a new app does not', (tester) async {
    mockPhone(tester);
    Future<void> open() async {
      await tester.pumpWidget(
        MaterialApp(
          home: HomePage(
            key: UniqueKey(),
            api: apiWith({
              '/api/streams': [],
              '/api/devices/me': {'name': 'Ola', 'username': 'ola'},
            }),
            onSignedOut: ({String notice = ''}) {},
          ),
        ),
      );
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 200)));
      await tester.pumpAndSettle(const Duration(milliseconds: 100), EnginePhase.sendSemanticsUpdate, const Duration(seconds: 3));
    }

    SharedPreferences.setMockInitialValues({'notices': false});
    await prepareNews(await SharedPreferences.getInstance(), signedIn: false);
    await open();
    expect(find.text('Co nowego'), findsNothing);

    SharedPreferences.setMockInitialValues({'notices': false});
    await prepareNews(await SharedPreferences.getInstance(), signedIn: true);
    await open();
    expect(find.text('Co nowego'), findsOneWidget);
    expect(find.text('Wersja $appVersion'), findsOneWidget);
    await tester.tap(find.text('Gotowe'));
    await tester.pumpAndSettle();
    expect(find.text('Co nowego'), findsNothing);
    await open();
    expect(find.text('Co nowego'), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('people have the devices they are on, and older sites send none', (tester) async {
    final people = [
      Person.fromJson({
        'userId': 1,
        'displayName': 'Ola',
        'devices': [
          {'device': 'web', 'count': 1},
          {'device': 'android', 'count': 2},
          {'device': 'fridge', 'count': 1},
        ],
      }),
      Person.fromJson({
        'userId': 2,
        'displayName': 'Kuba',
        'streaming': true,
        'game': {'name': 'Cyberpunk 2077', 'since': DateTime.now().subtract(const Duration(minutes: 65, seconds: 9)).millisecondsSinceEpoch + .5},
      }),
    ];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: PeopleList(people: people, api: apiWith({}), empty: ''),
        ),
      ),
    );
    expect(find.byTooltip('Strona'), findsOneWidget);
    expect(find.byTooltip('Android ×2'), findsOneWidget);
    expect(find.text('Kuba'), findsOneWidget);
    expect(find.text('Cyberpunk 2077'), findsOneWidget);
    expect(find.byTooltip('Gra w Cyberpunk 2077, 1 godz. 5 min'), findsOneWidget);
    expect(find.byType(Icon), findsNWidgets(3));
    expect(find.byWidgetPredicate((widget) => widget is Semantics && widget.properties.label == 'Nadaje na żywo'), findsOneWidget);
  });

  testWidgets('only live streams are listed', (tester) async {
    SharedPreferences.setMockInitialValues({'notices': false});
    mockPhone(tester);
    final api = apiWith({
      '/api/streams': [
        {'id': 1, 'name': 'Wieczorne granie', 'stream_url': 'wss://x/app/a', 'is_active': true, 'owner_display_name': 'Żaneta', 'server_name': 'S', 'server_icon': 'oracle'},
        {'id': 2, 'name': 'Wyłączony', 'stream_url': 'wss://x/app/b', 'is_active': false},
      ],
      '/api/devices/me': {'name': 'Ola', 'username': 'ola'},
    });
    await tester.pumpWidget(
      MaterialApp(
        home: HomePage(api: api, onSignedOut: ({String notice = ''}) {}),
      ),
    );
    await tester.pump();
    await tester.pump();
    expect(find.text('Wieczorne granie'), findsOneWidget);
    expect(find.text('Żaneta'), findsOneWidget);
    expect(find.text('Wyłączony'), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('the login page fits a small phone with large text', (tester) async {
    tester.view.physicalSize = const Size(320, 480);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MediaQuery(
        data: const MediaQueryData(size: Size(320, 480), textScaler: TextScaler.linear(1.6)),
        child: MaterialApp(
          home: LoginPage(api: apiWith({}), onSignedIn: (_) async {}, notice: 'To urządzenie zostało wylogowane.'),
        ),
      ),
    );
    expect(find.text('Otwórz stronę logowania'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
