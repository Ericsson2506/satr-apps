import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

import 'api.dart';
import 'log.dart';

enum PlayerStatus { connecting, playing, waiting, signedOut }

/// Tried in this order. By default the server offers direct connections. "relay" goes through its TCP relay,
/// for networks that block the rest; versions before 0.21 called it "tcp".
/// The first is tried twice: the server gives each connection its next port, and one of them may be closed.
const _transports = ['', '', 'relay', 'tcp'];

/// For the server to answer.
const _answerTimeout = Duration(seconds: 10);

/// For a way to the server. A good one is found in less than a second.
const _routeTimeout = Duration(seconds: 4);

/// For the picture once there is a way. It can start only with a key frame, and some programs send them every ten seconds or less often.
const _pictureTimeout = Duration(seconds: 25);
const _reportEvery = Duration(seconds: 5);
const _lostAfter = Duration(seconds: 5);

/// How long to wait before the next attempt.
Duration retryDelay(int attempt) => Duration(seconds: (2 << attempt.clamp(0, 3)).clamp(2, 15));

/// The address with the parameters OvenMediaEngine needs to let the viewer in.
Uri signallingUrl(String streamUrl, String token, String transport) {
  final url = Uri.parse(streamUrl);
  return url.replace(queryParameters: {...url.queryParameters, if (transport.isNotEmpty) 'transport': transport, 't': token});
}

/// OvenMediaEngine names no "sdpMid". Android ends the whole app on a null there, and an empty one means "use the line number".
RTCIceCandidate candidateFrom(Map<String, dynamic> json) =>
    RTCIceCandidate(json['candidate'] as String, json['sdpMid'] as String? ?? '', (json['sdpMLineIndex'] as num?)?.toInt() ?? 0);

/// Without this the phone would play a stereo stream in mono.
String withStereo(String sdp) {
  final opus = RegExp(r'a=rtpmap:(\d+) opus/48000', caseSensitive: false).firstMatch(sdp)?.group(1);
  if (opus == null) return sdp;
  return sdp.replaceFirstMapped(RegExp('a=fmtp:$opus ([^\r\n]*)'), (match) {
    final parameters = match.group(1)!;
    return parameters.contains(RegExp(r'(^|;)\s*stereo=')) ? match.group(0)! : 'a=fmtp:$opus $parameters;stereo=1';
  });
}

/// The state of the picture in one line of the log. All counts are since the start of the connection.
String playbackLine(Iterable<StatsReport> reports) {
  final parts = <String>[];
  for (final report in reports) {
    final values = report.values;
    if (report.type == 'inbound-rtp' && values['kind'] == 'video') {
      for (final name in const [
        'frameWidth', 'frameHeight', 'framesPerSecond', 'framesDecoded', 'framesDropped', 'keyFramesDecoded', 'freezeCount', 'totalFreezesDuration', //
        'packetsReceived', 'packetsLost', 'retransmittedPacketsReceived', 'nackCount', 'pliCount', 'jitter', 'jitterBufferDelay', 'jitterBufferEmittedCount',
        'totalDecodeTime', 'bytesReceived', 'decoderImplementation',
      ]) {
        if (values[name] != null) parts.add('$name=${values[name]}');
      }
    } else if (report.type == 'candidate-pair' && values['nominated'] == true && values['currentRoundTripTime'] != null) {
      parts.add('roundTrip=${values['currentRoundTripTime']}');
    }
  }
  return parts.join(' ');
}

/// Plays one stream and connects again after every break, until it is disposed.
class OmePlayer extends ChangeNotifier {
  OmePlayer(this._api, this._stream);

  final Api _api;
  LiveStream _stream;
  final renderer = RTCVideoRenderer();

  PlayerStatus status = PlayerStatus.connecting;
  String message = '';
  bool muted = false;

  bool _active = false;
  bool _disposed = false;
  bool _rendererReady = false;
  int _attempt = 0;
  int _transport = 0;

  /// Grows with each connection, so late events of an old one are ignored.
  int _generation = 0;
  Timer? _timer;
  Timer? _reports;
  final _sinceStart = Stopwatch();
  WebSocketChannel? _socket;
  RTCPeerConnection? _peer;
  MediaStream? _media;

  LiveStream get stream => _stream;

  Future<void> start() async {
    if (_active || _disposed) return;
    _active = true;
    if (!_rendererReady) {
      await renderer.initialize();
      if (_disposed) return unawaited(renderer.dispose());
      _rendererReady = true;
    }
    if (_active) await _connect();
  }

  /// Stops while the app is not on the screen, to save data and battery.
  Future<void> stop() async {
    _active = false;
    await _close();
    _set(PlayerStatus.connecting);
  }

  void retryNow() {
    if (!_active) return;
    _attempt = 0;
    unawaited(_connect());
  }

  void setMuted(bool value) {
    muted = value;
    _applyMute();
    notifyListeners();
  }

  void _applyMute() => _media?.getAudioTracks().forEach((track) => track.enabled = !muted);

  void _set(PlayerStatus next, [String text = '']) {
    if (_disposed) return;
    status = next;
    message = text;
    notifyListeners();
  }

  Future<void> _close() async {
    _generation++;
    _timer?.cancel();
    _reports?.cancel();
    final socket = _socket;
    final peer = _peer;
    _socket = null;
    _peer = null;
    _media = null;
    if (_rendererReady && !_disposed) renderer.srcObject = null;
    unawaited(socket?.sink.close().catchError((_) {}));
    await peer?.close();
    await peer?.dispose();
  }

  void _log(String text) => writeLog('[${_stream.id} ${_stream.name}] $text');

  /// The way to the server did not work. Another is tried at once, and after all of them there is a break.
  void _tryNextRoute() {
    if (!_active || _disposed) return;
    _log('no route, transport "${_transports[_transport]}"');
    _transport = (_transport + 1) % _transports.length;
    if (_transport == 0) return _retry('Nie ma połączenia z serwerem streamów. Próbuję dalej…');
    unawaited(_connect());
  }

  Future<void> _report(RTCPeerConnection peer, bool Function() current) async {
    final reports = await peer.getStats();
    if (current()) _log(playbackLine(reports));
  }

  void _retry(String text) {
    if (!_active || _disposed) return;
    _log('again in ${retryDelay(_attempt).inSeconds} s: $text');
    unawaited(_close());
    _set(PlayerStatus.waiting, text);
    _timer = Timer(retryDelay(_attempt++), () => unawaited(_connect()));
  }

  Future<void> _connect() async {
    await _close();
    if (!_active || _disposed) return;
    final generation = _generation;
    bool current() => generation == _generation && _active && !_disposed;
    if (status != PlayerStatus.waiting) _set(PlayerStatus.connecting);
    _sinceStart
      ..reset()
      ..start();
    _log('connecting, transport "${_transports[_transport]}"');

    try {
      // A person who shares the screen again after a break gets a new address under the same stream.
      final fresh = (await _api.streams()).where((stream) => stream.id == _stream.id).firstOrNull;
      if (!current()) return;
      if (fresh == null) return _retry('Ten stream już się skończył.');
      _stream = fresh;
      final token = await _api.playbackToken(fresh.key);
      if (!current()) return;

      final socket = WebSocketChannel.connect(signallingUrl(fresh.url, token, _transports[_transport]));
      _socket = socket;
      _timer = Timer(_answerTimeout, () {
        if (current()) _retry('Serwer streamów nie odpowiada. Próbuję dalej…');
      });
      socket.stream.listen(
        (data) => unawaited(_onMessage(data, socket, current)),
        onError: (_) {
          if (current()) _retry('Serwer streamów nie odpowiada. Próbuję dalej…');
        },
        onDone: () {
          if (current()) _retry('Stream się zatrzymał. Czekam, aż wróci…');
        },
      );
      await socket.ready;
      if (current()) socket.sink.add(jsonEncode({'command': 'request_offer'}));
    } on SignedOutException {
      if (current()) {
        _active = false;
        _set(PlayerStatus.signedOut);
      }
    } on ApiException catch (error) {
      if (current()) _retry(error.message);
    } catch (_) {
      if (current()) _retry('Serwer streamów nie odpowiada. Próbuję dalej…');
    }
  }

  Future<void> _onMessage(dynamic data, WebSocketChannel socket, bool Function() current) async {
    if (!current()) return;
    try {
      final message = jsonDecode(data as String) as Map<String, dynamic>;
      if (message['command'] == 'ping') return socket.sink.add(jsonEncode({'command': 'pong'}));
      if (message['error'] != null) return _retry('Stream jeszcze nie nadaje. Czekam, aż ruszy…');
      if (message['command'] == 'offer') await _answer(message, socket, current);
    } catch (error) {
      debugPrint('Playback failed: $error');
      if (current()) _retry('Nie udało się odtworzyć streamu. Próbuję ponownie…');
    }
  }

  Future<void> _answer(Map<String, dynamic> offer, WebSocketChannel socket, bool Function() current) async {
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
    peer.onTrack = (event) {
      if (!current() || event.streams.isEmpty) return;
      _media = event.streams.first;
      renderer.srcObject = _media;
      _applyMute();
    };
    renderer.onFirstFrameRendered = () {
      if (!current()) return;
      _timer?.cancel();
      _log('picture after ${_sinceStart.elapsedMilliseconds} ms');
      _reports?.cancel();
      _reports = Timer.periodic(_reportEvery, (_) => unawaited(_report(peer, current).catchError((Object error) => _log('no report: $error'))));
      _attempt = 0;
      _set(PlayerStatus.playing);
    };
    peer.onIceConnectionState = (state) {
      if (!current()) return;
      _log('${state.name} after ${_sinceStart.elapsedMilliseconds} ms');
      switch (state) {
        case RTCIceConnectionState.RTCIceConnectionStateFailed:
          if (status != PlayerStatus.playing) return _tryNextRoute();
          _retry('Połączenie się zerwało. Łączę ponownie…');
        case RTCIceConnectionState.RTCIceConnectionStateDisconnected:
          // Short breaks, such as moving between Wi-Fi and mobile data, often end by themselves.
          _timer?.cancel();
          _timer = Timer(_lostAfter, () {
            if (current()) _retry('Połączenie się zerwało. Łączę ponownie…');
          });
        case RTCIceConnectionState.RTCIceConnectionStateConnected || RTCIceConnectionState.RTCIceConnectionStateCompleted:
          _timer?.cancel();
          if (status == PlayerStatus.playing) return;
          _timer = Timer(_pictureTimeout, () {
            if (current()) _retry('Serwer nie przysyła obrazu. Łączę ponownie…');
          });
        default:
      }
    };

    _timer?.cancel();
    _timer = Timer(_routeTimeout, () {
      if (current()) _tryNextRoute();
    });
    // "candidate:1 1 UDP 50 192.168.1.2 10000 typ host": the port shows which one is closed.
    final routes = [
      for (final candidate in (offer['candidates'] as List? ?? const []))
        if ('${(candidate as Map)['candidate']}'.split(' ') case [_, _, final protocol, _, _, final port, ...]) '$protocol $port',
    ];
    _log('answer after ${_sinceStart.elapsedMilliseconds} ms, ways: ${routes.join(', ')}${relays.isEmpty ? '' : ', relay'}');
    final sdp = offer['sdp'] as Map<String, dynamic>;
    await peer.setRemoteDescription(RTCSessionDescription(sdp['sdp'] as String, sdp['type'] as String));
    final answer = await peer.createAnswer();
    final local = RTCSessionDescription(withStereo(answer.sdp!), answer.type);
    await peer.setLocalDescription(local);
    if (!current()) return;
    send({'command': 'answer', 'sdp': local.toMap()});
    for (final candidate in (offer['candidates'] as List? ?? const [])) {
      await peer.addCandidate(candidateFrom(candidate as Map<String, dynamic>));
    }
  }

  @override
  void dispose() {
    _active = false;
    unawaited(_close().then((_) => _rendererReady ? renderer.dispose() : null));
    _disposed = true;
    super.dispose();
  }
}
