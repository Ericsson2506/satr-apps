import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:satr/log.dart';
import 'package:satr/ome_player.dart';

void main() {
  test('takes addresses and keys out, and keeps the rest', () {
    expect(
      withoutSecrets('12:34:56.789 GET wss://host.pl:3334/app/key?t=abc from 192.168.1.20:10002, [2a02:a31b::12:1] token=xyz&a=1 Bearer q1 a=ice-pwd:secret'),
      '12:34:56.789 GET [adres streamu] from [IP]:10002, [[IP]] token=[klucz]&a=1 Bearer [klucz] a=ice-pwd:[klucz]',
    );
  });

  test('writes lines to the file', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    final folder = Directory.systemTemp.createTempSync('satr-test');
    startLog(folder: folder);
    writeLog('from 10.0.0.1');
    final text = File('${folder.path}/satr-log.txt').readAsStringSync();
    expect(text, contains('SATR'));
    expect(text, contains('from [IP]'));
    folder.deleteSync(recursive: true);
  });

  test('describes the picture in one line', () {
    final reports = [
      StatsReport('a', 'inbound-rtp', 0, {'kind': 'audio', 'packetsLost': 9}),
      StatsReport('v', 'inbound-rtp', 0, {'kind': 'video', 'framesPerSecond': 60.0, 'packetsLost': 2}),
      StatsReport('p', 'candidate-pair', 0, {'nominated': true, 'currentRoundTripTime': 0.004}),
    ];
    expect(playbackLine(reports), 'framesPerSecond=60.0 packetsLost=2 roundTrip=0.004');
  });
}
