import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

import 'api.dart';
import 'device.dart';
import 'ome_player.dart';

enum ShareState { idle, starting, live, reconnecting }

enum ShareQuality {
  low('Oszczędna', .6),
  normal('Zwykła', 1),
  high('Wysoka', 1.6);

  const ShareQuality(this.label, this.factor);
  final String label;
  final double factor;
}

class ShareSettings {
  const ShareSettings({
    required this.sourceId,
    required this.sourceName,
    required this.isWindow,
    this.height = 1080,
    this.fps = 60,
    this.quality = ShareQuality.normal,
    this.sound = true,
  });

  final String sourceId;
  final String sourceName;
  final bool isWindow;

  /// The largest height of the picture, or width when it is taller than wide. 0 keeps the size of the screen.
  final int height;
  final int fps;
  final ShareQuality quality;
  final bool sound;
}

/// How much data the picture needs, in bits per second.
int bitrateFor(int height, int fps, ShareQuality quality) {
  final base = switch (height) {
    <= 720 => 4000000,
    <= 1080 => 8000000,
    <= 1440 => 13000000,
    _ => 20000000,
  };
  return (base * (fps > 30 ? 1.5 : 1) * quality.factor).round();
}

/// How many times smaller the picture gets. It never grows.
double scaleFor(int sourceHeight, int wantedHeight) => wantedHeight <= 0 || sourceHeight <= wantedHeight ? 1 : sourceHeight / wantedHeight;

/// Leaves one video format in the offer. Returns the offer as it is when it does not have it.
String withOnly(String codec, String sdp) {
  final formats = {for (final match in RegExp('a=rtpmap:(\\d+) $codec/90000', caseSensitive: false).allMatches(sdp)) match.group(1)!};
  if (formats.isEmpty) return sdp;
  // The packets that repeat lost ones belong to a format too.
  for (final match in RegExp(r'a=fmtp:(\d+) apt=(\d+)').allMatches(sdp)) {
    if (formats.contains(match.group(2))) formats.add(match.group(1)!);
  }
  var video = false;
  final lines = <String>[];
  for (final line in sdp.split('\r\n')) {
    if (line.startsWith('m=')) {
      video = line.startsWith('m=video');
      if (video) {
        final parts = line.split(' ');
        lines.add([...parts.take(3), ...parts.skip(3).where(formats.contains)].join(' '));
        continue;
      }
    }
    final format = video ? RegExp(r'^a=(?:rtpmap|fmtp|rtcp-fb):(\d+) ').firstMatch(line)?.group(1) : null;
    if (format == null || formats.contains(format)) lines.add(line);
  }
  return lines.join('\r\n');
}

/// Without a start value the picture stays small and blurred for the first half a minute.
String withStartBitrate(String codec, String sdp, int kbps) {
  for (final match in RegExp('a=rtpmap:(\\d+) $codec/90000', caseSensitive: false).allMatches(sdp).toList()) {
    final format = match.group(1)!;
    final parameters = RegExp('a=fmtp:$format [^\r\n]*');
    sdp = parameters.hasMatch(sdp)
        ? sdp.replaceFirstMapped(parameters, (line) => '${line.group(0)};x-google-start-bitrate=$kbps')
        : sdp.replaceFirst(match.group(0)!, '${match.group(0)}\r\na=fmtp:$format x-google-start-bitrate=$kbps');
  }
  return sdp;
}

/// Every device can play H.264, but some phones cannot make it. VP8 they all can.
Future<String> _bestCodec() async {
  final codecs = (await getRtpSenderCapabilities('video')).codecs ?? const <RTCRtpCodecCapability>[];
  return codecs.any((codec) => codec.mimeType.toLowerCase() == 'video/h264') ? 'H264' : 'VP8';
}

/// What really goes to the server.
class ShareStats {
  const ShareStats({required this.width, required this.height, required this.fps, required this.kbps, required this.codec, required this.limitedBy});
  final int width;
  final int height;
  final int fps;
  final int kbps;
  final String codec;

  /// "cpu" or "bandwidth" when the computer or the network is too slow, otherwise "none".
  final String limitedBy;
}

/// Like the one for watching, but other apps keep playing.
final _quietAudio = AndroidAudioConfiguration(
  manageAudioFocus: false,
  androidAudioMode: AndroidAudioMode.normal,
  androidAudioStreamType: AndroidAudioStreamType.music,
  androidAudioAttributesUsageType: AndroidAudioAttributesUsageType.media,
  androidAudioAttributesContentType: AndroidAudioAttributesContentType.unknown,
);

const _transports = ['', 'tcp', 'relay'];
const _connectTimeout = Duration(seconds: 8);
const _lostAfter = Duration(seconds: 8);

/// Seconds without a single picture sent, after which something else is tried.
const _noPictureLimit = 5;
const _reconnectFor = Duration(minutes: 2);
const _reconnectEvery = Duration(seconds: 2);

class _ConnectError implements Exception {
  const _ConnectError({required this.tryNextTransport});

  /// False when the server itself does not answer, so another way through the network cannot help.
  final bool tryNextTransport;
}

/// Sends the screen or a window to the server and keeps it on the list of streams, until it is stopped.
class ScreenShare extends ChangeNotifier {
  ScreenShare(this._api);
  final Api _api;

  ShareState state = ShareState.idle;
  ShareStats? stats;
  ShareSettings? settings;

  /// Why the last sharing ended by itself.
  String error = '';

  /// Grows with each sharing, so late events of an old one are ignored.
  int _run = 0;
  MediaStream? _media;

  /// On a phone the sound is recorded apart from the picture.
  MediaStream? _sound;
  RTCPeerConnection? _peer;
  WebSocketChannel? _socket;
  Timer? _statsTimer;
  int? _streamId;
  late Account _account;
  double _scale = 1;
  int _bytes = 0;
  DateTime _bytesAt = DateTime.now();

  /// The connection broke before it was in use.
  bool _lost = false;

  /// Null until the first connection.
  String? _codec;
  int _noPicture = 0;
  bool _disposed = false;

  bool get isActive => state != ShareState.idle;

  void _set(ShareState next) {
    state = next;
    if (!_disposed) notifyListeners();
  }

  Future<void> start(ShareSettings next, Account account) async {
    if (isActive) return;
    final run = ++_run;
    settings = next;
    _account = account;
    error = '';
    stats = null;
    _codec = null;
    _set(ShareState.starting);
    try {
      final media = isComputer ? await _captureComputer(next) : await _capturePhone(next, run);
      if (media == null) return;
      if (run != _run) return await _release(media);
      _media = media;
      await _removeOldShares();
      if (run == _run) await _publishAndSave(run);
    } on _ConnectError {
      if (run == _run) await _reconnect(run);
    } on ApiException catch (failure) {
      if (run == _run) await _fail(failure.message);
    } catch (failure) {
      debugPrint('Sharing failed: $failure');
      if (run == _run) await _fail(isComputer ? 'Nie udało się udostępnić ekranu. Spróbuj wybrać inne okno.' : 'Nie udało się udostępnić ekranu.');
    }
  }

  Future<MediaStream> _captureComputer(ShareSettings next) => navigator.mediaDevices.getDisplayMedia({
    'video': {
      'deviceId': {'exact': next.sourceId},
      'mandatory': {'frameRate': next.fps.toDouble()},
    },
    'audio': next.sound,
  });

  /// Returns null when the person did not agree, or stopped the sharing in the meantime.
  Future<MediaStream?> _capturePhone(ShareSettings next, int run) async {
    final sound = await askToShare(sound: next.sound);
    // The whole screen: a single app would go black after switching to another one.
    final agreed = run == _run && await Helper.requestCapturePermission(fullScreenOnly: true);
    if (run != _run) return null;
    if (!agreed) {
      await stop();
      return null;
    }
    // Android wants the service after the consent and before the capture.
    await startShareService();
    // Otherwise the sound of the game or the film being shared would stop.
    await Helper.setAndroidAudioConfiguration(_quietAudio);
    final media = await navigator.mediaDevices.getDisplayMedia({'video': true, 'audio': false});
    if (run != _run) {
      await _release(media);
      return null;
    }
    _media = media;
    // Without the replaced sound there is no track, so the microphone never reaches the stream.
    if (await attachToCapture(sound: next.sound && sound, height: next.height, fps: next.fps) && run == _run) {
      final recording = await navigator.mediaDevices.getUserMedia({
        'audio': {'echoCancellation': false, 'noiseSuppression': false, 'autoGainControl': false},
        'video': false,
      });
      if (run != _run) {
        await _release(recording);
        return null;
      }
      _sound = recording;
    }
    return media;
  }

  /// Ends when the stream is off the list of the site.
  Future<void> stop() async {
    if (!isActive) return;
    _run++;
    final id = _streamId;
    final media = _media;
    final sound = _sound;
    _streamId = null;
    _media = null;
    _sound = null;
    await _disconnect();
    if (sound != null) await _release(sound);
    if (!isComputer) await detachFromCapture();
    if (media != null) await _release(media);
    if (!isComputer) {
      await stopShareService();
      await Helper.setAndroidAudioConfiguration(AndroidAudioConfiguration.media);
    }
    if (id != null) await _api.removeStream(id).catchError((_) {});
    stats = null;
    _set(ShareState.idle);
  }

  Future<void> _fail(String message) async {
    // Set first: the listeners decide what to do with a hidden window when the sharing ends.
    error = message;
    await stop();
  }

  Future<void> _release(MediaStream media) async {
    for (final track in media.getTracks()) {
      await track.stop();
    }
    await media.dispose();
  }

  Future<void> _disconnect() async {
    _statsTimer?.cancel();
    final socket = _socket;
    final peer = _peer;
    _socket = null;
    _peer = null;
    unawaited(socket?.sink.close().catchError((_) {}));
    await peer?.close();
    await peer?.dispose();
  }

  /// A computer that lost power leaves its stream on the list.
  Future<void> _removeOldShares() async {
    try {
      final old = (await _api.streams()).where((stream) => stream.ownerId == _account.id && !stream.isLive && stream.key.startsWith('screen-'));
      for (final stream in old) {
        await _api.removeStream(stream.id);
      }
    } on ApiException {
      // The old entry does not disturb the new one.
    }
  }

  Future<void> _publishAndSave(int run) async {
    final url = await _publish(run);
    if (url == null || run != _run) return;
    final name = 'Ekran: ${_account.name}';
    final id = await _api.saveStream(id: _streamId, name: name, url: url);
    if (run != _run) return await _api.removeStream(id);
    _streamId = id;
    if (_lost) throw const _ConnectError(tryNextTransport: true);
    _set(ShareState.live);
  }

  Future<void> _reconnect(int run) async {
    _set(ShareState.reconnecting);
    final deadline = DateTime.now().add(_reconnectFor);
    while (run == _run) {
      try {
        await _disconnect();
        return await _publishAndSave(run);
      } on SignedOutException catch (failure) {
        return _fail(failure.message);
      } catch (failure) {
        if (run != _run) return;
        if (DateTime.now().isAfter(deadline)) return _fail('Połączenie z serwerem nie wróciło, więc udostępnianie się skończyło.');
        await Future<void>.delayed(_reconnectEvery);
      }
    }
  }

  /// Tries every server and way through the network. Returns the address of the stream, or null when sharing was stopped.
  Future<String?> _publish(int run) async {
    final servers = await _api.servers();
    if (servers.isEmpty) throw const ApiException('Nie ma jeszcze żadnego serwera. Administrator może go dodać w ustawieniach strony.');
    for (final server in servers) {
      for (final transport in _transports) {
        // A new key each time: the server may still hold the previous attempt.
        final random = Random.secure();
        final key = 'screen-${List.generate(10, (_) => random.nextInt(36).toRadixString(36)).join()}';
        final token = await _api.publishToken(key);
        if (run != _run) return null;
        final url = '$server/app/$key';
        try {
          await _connect(run, url, token, transport);
          return url;
        } on _ConnectError catch (failure) {
          await _disconnect();
          if (run != _run) return null;
          if (!failure.tryNextTransport) break;
        }
      }
    }
    throw const ApiException('Nie udało się połączyć z serwerem streamów. Spróbuj ponownie za chwilę.');
  }

  /// Ends when the picture can reach the server.
  Future<void> _connect(int run, String url, String token, String transport) async {
    final connected = Completer<void>();
    var offered = false;
    _lost = false;
    Timer? lost;
    final uri = signallingUrl(url, token, transport);
    final socket = WebSocketChannel.connect(uri.replace(queryParameters: {'direction': 'send', ...uri.queryParameters}));
    _socket = socket;
    bool current() => run == _run && identical(_socket, socket);

    void fail(bool tryNextTransport) {
      lost?.cancel();
      if (!connected.isCompleted) return connected.completeError(_ConnectError(tryNextTransport: tryNextTransport));
      if (!current()) return;
      _lost = true;
      if (state == ShareState.live) unawaited(_reconnect(run));
    }

    Future<void> onOffer(Map<String, dynamic> offer) async {
      offered = true;
      final relays = [
        for (final server in (offer['ice_servers'] as List? ?? const []))
          {'urls': server['urls'], 'username': server['user_name'] ?? server['username'], 'credential': server['credential']},
      ];
      final peer = await createPeerConnection({'sdpSemantics': 'unified-plan', 'iceServers': relays, if (relays.isNotEmpty) 'iceTransportPolicy': 'relay'});
      if (!current()) {
        await peer.close();
        return peer.dispose();
      }
      _peer = peer;
      void send(Map<String, dynamic> message) => socket.sink.add(jsonEncode({'id': offer['id'], 'peer_id': offer['peer_id'], ...message}));
      peer.onIceCandidate = (candidate) {
        if (!current() || (candidate.candidate ?? '').isEmpty) return;
        send({
          'command': 'candidate',
          'candidates': [candidate.toMap()],
        });
      };
      peer.onIceConnectionState = (ice) {
        if (!current()) return;
        lost?.cancel();
        switch (ice) {
          case RTCIceConnectionState.RTCIceConnectionStateConnected || RTCIceConnectionState.RTCIceConnectionStateCompleted:
            if (!connected.isCompleted) connected.complete();
          case RTCIceConnectionState.RTCIceConnectionStateFailed:
            fail(true);
          case RTCIceConnectionState.RTCIceConnectionStateDisconnected:
            // Short breaks often end by themselves.
            lost = Timer(_lostAfter, () => fail(true));
          default:
        }
      };

      final sdp = offer['sdp'] as Map<String, dynamic>;
      final media = _media!;
      final codec = _codec ??= await _bestCodec();
      final video = withStartBitrate(codec, withOnly(codec, sdp['sdp'] as String), _maxBitrate() * 6 ~/ 10000);
      await peer.setRemoteDescription(RTCSessionDescription(video, sdp['type'] as String));
      for (final track in [...media.getTracks(), ...?_sound?.getTracks()]) {
        await peer.addTrack(track, media);
      }
      final answer = await peer.createAnswer();
      final local = RTCSessionDescription(withStereo(answer.sdp!), answer.type);
      await peer.setLocalDescription(local);
      if (!current()) return;
      send({'command': 'answer', 'sdp': local.toMap()});
      for (final candidate in (offer['candidates'] as List? ?? const [])) {
        await peer.addCandidate(candidateFrom(candidate as Map<String, dynamic>));
      }
      _scale = 1;
      await _applyLimits();
      _bytes = 0;
      _noPicture = 0;
      _statsTimer = Timer.periodic(const Duration(seconds: 1), (_) => unawaited(_readStats(run, peer)));
    }

    socket.stream.listen(
      (data) {
        if (!current()) return;
        final message = jsonDecode(data as String) as Map<String, dynamic>;
        if (message['command'] == 'ping') return socket.sink.add(jsonEncode({'command': 'pong'}));
        if (message['error'] != null) return fail(false);
        if (message['command'] != 'offer') return;
        unawaited(
          onOffer(message).catchError((Object failure) {
            debugPrint('Sharing failed: $failure');
            fail(false);
          }),
        );
      },
      onError: (_) => fail(false),
      onDone: () => fail(false),
    );
    unawaited(
      socket.ready.then((_) {
        if (current()) socket.sink.add(jsonEncode({'command': 'request_offer'}));
      }, onError: (_) => fail(false)),
    );
    await connected.future.timeout(_connectTimeout, onTimeout: () => throw _ConnectError(tryNextTransport: offered));
  }

  int _maxBitrate() => bitrateFor(settings!.height == 0 ? 2160 : settings!.height, settings!.fps, settings!.quality);

  Future<void> _applyLimits() async {
    // Asked for each time: the plugin does not refresh the parameters of a sender, and old ones are refused.
    final sender = (await _peer?.getSenders())?.where((sender) => sender.track?.kind == 'video').firstOrNull;
    final wanted = settings;
    if (sender == null || wanted == null) return;
    final parameters = sender.parameters;
    // Movement matters more than sharp edges when the computer cannot keep up.
    parameters.degradationPreference = RTCDegradationPreference.MAINTAIN_FRAMERATE;
    for (final encoding in parameters.encodings ?? const <RTCRtpEncoding>[]) {
      encoding.maxBitrate = _maxBitrate();
      encoding.maxFramerate = wanted.fps;
      encoding.scaleResolutionDownBy = _scale;
      // The plugin reads these as empty values, which it then refuses to set.
      encoding.scalabilityMode = null;
      encoding.minBitrate = null;
    }
    if (!await sender.setParameters(parameters)) debugPrint('The limits of the picture were refused.');
  }

  Future<void> _readStats(int run, RTCPeerConnection peer) async {
    bool current() => run == _run && identical(_peer, peer);
    final wanted = settings!;
    if (wanted.isWindow && !await windowExists(wanted.sourceId)) {
      if (current()) await _fail('Udostępniane okno zostało zamknięte.');
      return;
    }
    final List<StatsReport> reports;
    try {
      reports = await peer.getStats();
    } catch (_) {
      return;
    }
    if (!current()) return;
    num number(StatsReport report, String key) => num.tryParse('${report.values[key]}') ?? 0;
    for (final report in reports) {
      if (report.values['kind'] != 'video') continue;
      if (report.type == 'media-source') {
        // The size of a window can change at any time.
        final scale = scaleFor(min(number(report, 'width'), number(report, 'height')).toInt(), wanted.height);
        if ((scale - _scale).abs() > .01) {
          _scale = scale;
          await _applyLimits();
        }
      } else if (report.type == 'outbound-rtp') {
        final bytes = number(report, 'bytesSent').toInt();
        final now = DateTime.now();
        final milliseconds = max(1, now.difference(_bytesAt).inMilliseconds);
        final kbps = _bytes == 0 ? 0 : (bytes - _bytes) * 8 ~/ milliseconds;
        _bytes = bytes;
        _bytesAt = now;
        // Some phones say that they can make H.264 and then give no picture, without any error.
        _noPicture = number(report, 'framesEncoded') > 0 ? 0 : _noPicture + 1;
        stats = ShareStats(
          width: number(report, 'frameWidth').toInt(),
          height: number(report, 'frameHeight').toInt(),
          fps: number(report, 'framesPerSecond').round(),
          kbps: kbps,
          codec: _codec ?? '',
          limitedBy: '${report.values['qualityLimitationReason'] ?? 'none'}',
        );
      }
    }
    if (_noPicture >= _noPictureLimit && state == ShareState.live) {
      if (_codec == 'VP8') return _fail('Nie udało się wysłać obrazu ekranu. Spróbuj ponownie.');
      debugPrint('No picture in $_codec, trying VP8');
      _codec = 'VP8';
      return _reconnect(run);
    }
    if (current() && !_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    unawaited(stop());
    super.dispose();
  }
}
