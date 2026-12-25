import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:satr/api.dart';
import 'package:satr/home_page.dart';
import 'package:satr/login_page.dart';
import 'package:satr/ome_player.dart';
import 'package:satr/stream_grid.dart';
import 'package:satr/tv_scanner_page.dart';
import 'package:satr/widgets.dart';

Api apiWith(Map<String, Object> answers, {int status = 200}) => Api(
  server: 'https://example.com',
  token: 'key',
  client: MockClient((request) async {
    expect(request.headers['Authorization'], 'Bearer key');
    return http.Response.bytes(utf8.encode(jsonEncode(answers[request.url.path] ?? {})), status);
  }),
);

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

  testWidgets('only live streams are listed', (tester) async {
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
