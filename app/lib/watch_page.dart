import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:material_ui/material_ui.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

import 'api.dart';
import 'device.dart';
import 'ome_player.dart';

const _controlsVisibleFor = Duration(seconds: 4);

class WatchPage extends StatefulWidget {
  const WatchPage({super.key, required this.api, required this.stream, required this.onSignedOut});
  final Api api;
  final LiveStream stream;
  final void Function({String notice}) onSignedOut;

  @override
  State<WatchPage> createState() => _WatchPageState();
}

class _WatchPageState extends State<WatchPage> with WidgetsBindingObserver {
  late final _player = OmePlayer(widget.api, widget.stream);
  final _zoom = TransformationController();
  bool _controls = true;
  bool _fullScreen = false;
  Timer? _hide;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _player.addListener(_onPlayer);
    unawaited(WakelockPlus.enable());
    unawaited(SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky));
    unawaited(_player.start());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _hide?.cancel();
    _player.removeListener(_onPlayer);
    _player.dispose();
    _zoom.dispose();
    unawaited(WakelockPlus.disable());
    unawaited(SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge));
    if (isComputer) {
      unawaited(setFullScreen(false));
    } else {
      unawaited(SystemChrome.setPreferredOrientations(const []));
    }
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused) unawaited(_player.stop());
    if (state == AppLifecycleState.resumed) unawaited(_player.start());
  }

  void _onPlayer() {
    if (!mounted) return;
    if (_player.status == PlayerStatus.signedOut) {
      Navigator.of(context).pop();
      widget.onSignedOut(notice: const SignedOutException().message);
      return;
    }
    setState(() {});
    if (_player.status == PlayerStatus.playing && _hide == null) _showControls();
  }

  void _showControls() {
    _hide?.cancel();
    _hide = Timer(_controlsVisibleFor, () {
      if (mounted && _player.status == PlayerStatus.playing) setState(() => _controls = false);
    });
    setState(() => _controls = true);
  }

  void _toggleControls() => _controls && _player.status == PlayerStatus.playing ? setState(() => _controls = false) : _showControls();

  void _toggleFullScreen() {
    _fullScreen = !_fullScreen;
    unawaited(setFullScreen(_fullScreen));
    _showControls();
  }

  /// Escape leaves the full screen first, and then the stream.
  void _onEscape() => _fullScreen ? _toggleFullScreen() : Navigator.of(context).pop();

  void _toggleMute() {
    _player.setMuted(!_player.muted);
    _showControls();
  }

  @override
  Widget build(BuildContext context) {
    final playing = _player.status == PlayerStatus.playing;
    final showControls = _controls || !playing;
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.escape): _onEscape,
        const SingleActivator(LogicalKeyboardKey.keyF): _toggleFullScreen,
        const SingleActivator(LogicalKeyboardKey.keyM): _toggleMute,
      },
      child: Focus(
        autofocus: true,
        child: MouseRegion(
          cursor: showControls ? MouseCursor.defer : SystemMouseCursors.none,
          onHover: (event) {
            if (event.kind == PointerDeviceKind.mouse) _showControls();
          },
          child: Scaffold(
            backgroundColor: Colors.black,
            body: Stack(
              fit: StackFit.expand,
              children: [
                GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: _toggleControls,
                  onDoubleTap: isComputer ? _toggleFullScreen : () => _zoom.value = Matrix4.identity(),
                  child: InteractiveViewer(transformationController: _zoom, maxScale: 6, child: RTCVideoView(_player.renderer)),
                ),
                if (!playing) _Waiting(message: _player.message, onRetry: _player.status == PlayerStatus.waiting ? _player.retryNow : null),
                IgnorePointer(
                  ignoring: !showControls,
                  child: AnimatedOpacity(
                    opacity: showControls ? 1 : 0,
                    duration: const Duration(milliseconds: 150),
                    child: Align(alignment: Alignment.topCenter, child: _bar()),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _bar() {
    final stream = _player.stream;
    return IconButtonTheme(
      data: IconButtonThemeData(style: IconButton.styleFrom(foregroundColor: Colors.white)),
      child: DecoratedBox(
        decoration: const BoxDecoration(
          gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [Colors.black87, Colors.transparent]),
        ),
        child: SafeArea(
          bottom: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(4, 4, 4, 24),
            child: Row(
              children: [
                IconButton(tooltip: 'Wróć', onPressed: () => Navigator.of(context).pop(), icon: const Icon(Icons.arrow_back)),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        stream.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.w600),
                      ),
                      if (stream.ownerName.isNotEmpty)
                        Text(
                          stream.ownerName,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(color: Colors.white70, fontSize: 13),
                        ),
                    ],
                  ),
                ),
                IconButton(tooltip: _player.muted ? 'Włącz dźwięk' : 'Wycisz', onPressed: _toggleMute, icon: Icon(_player.muted ? Icons.volume_off : Icons.volume_up)),
                IconButton(
                  tooltip: _fullScreen ? 'Zamknij pełny ekran' : 'Na cały ekran',
                  onPressed: _toggleFullScreen,
                  icon: Icon(_fullScreen ? Icons.fullscreen_exit : Icons.fullscreen),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _Waiting extends StatelessWidget {
  const _Waiting({required this.message, required this.onRetry});
  final String message;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) => Center(
    child: Padding(
      padding: const EdgeInsets.all(32),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const CircularProgressIndicator(color: Colors.white),
          if (message.isNotEmpty) ...[
            const SizedBox(height: 20),
            Text(
              message,
              textAlign: TextAlign.center,
              style: const TextStyle(color: Colors.white),
            ),
          ],
          if (onRetry != null) ...[
            const SizedBox(height: 8),
            TextButton(
              onPressed: onRetry,
              style: TextButton.styleFrom(foregroundColor: Colors.white),
              child: const Text('Połącz teraz'),
            ),
          ],
        ],
      ),
    ),
  );
}
