import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:material_ui/material_ui.dart';

import 'api.dart';
import 'device.dart';
import 'ome_player.dart';

const _controlsVisibleFor = Duration(seconds: 4);

/// One stream with its controls. A phone shows one, a computer can show many next to each other.
class StreamView extends StatefulWidget {
  const StreamView({
    super.key,
    required this.api,
    required this.stream,
    required this.fullScreen,
    required this.onFullScreen,
    required this.onSignedOut,
    this.muted = false,
    this.onBack,
    this.onClose,
    this.onPopOut,
  });

  final Api api;
  final LiveStream stream;
  final bool fullScreen;
  final VoidCallback onFullScreen;
  final void Function({String notice}) onSignedOut;

  /// How the stream starts. Later the person decides.
  final bool muted;
  final VoidCallback? onBack;
  final VoidCallback? onClose;

  /// Moves the stream to a window of its own.
  final void Function(LiveStream stream, {required bool muted})? onPopOut;

  @override
  State<StreamView> createState() => _StreamViewState();
}

class _StreamViewState extends State<StreamView> with WidgetsBindingObserver {
  late final _player = OmePlayer(widget.api, widget.stream)..muted = widget.muted;
  final _zoom = TransformationController();
  bool _controls = true;
  Timer? _hide;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _player.addListener(_onPlayer);
    unawaited(_player.start());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _hide?.cancel();
    _player.removeListener(_onPlayer);
    _player.dispose();
    _zoom.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused) unawaited(_player.stop());
    if (state == AppLifecycleState.resumed) unawaited(_player.start());
  }

  void _onPlayer() {
    if (!mounted) return;
    if (_player.status == PlayerStatus.signedOut) return widget.onSignedOut(notice: const SignedOutException().message);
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
    widget.onFullScreen();
    _showControls();
  }

  void _toggleMute() {
    _player.setMuted(!_player.muted);
    _showControls();
  }

  @override
  Widget build(BuildContext context) {
    final playing = _player.status == PlayerStatus.playing;
    final showControls = _controls || !playing;
    return MouseRegion(
      cursor: showControls ? MouseCursor.defer : SystemMouseCursors.none,
      onHover: (event) {
        if (event.kind == PointerDeviceKind.mouse) _showControls();
      },
      child: Material(
        color: Colors.black,
        child: Stack(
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
                if (widget.onBack != null) IconButton(tooltip: 'Wróć', onPressed: widget.onBack, icon: const Icon(Icons.arrow_back)) else const SizedBox(width: 12),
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
                  tooltip: widget.fullScreen ? 'Zamknij pełny ekran' : 'Na cały ekran',
                  onPressed: _toggleFullScreen,
                  icon: Icon(widget.fullScreen ? Icons.fullscreen_exit : Icons.fullscreen),
                ),
                if (widget.onPopOut != null)
                  IconButton(
                    tooltip: 'W osobnym oknie',
                    onPressed: () => widget.onPopOut!(_player.stream, muted: _player.muted),
                    icon: const Icon(Icons.open_in_new),
                  ),
                if (widget.onClose != null) IconButton(tooltip: 'Zamknij', onPressed: widget.onClose, icon: const Icon(Icons.close)),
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
    child: SingleChildScrollView(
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
