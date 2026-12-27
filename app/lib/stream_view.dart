import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:material_ui/material_ui.dart';

import 'api.dart';
import 'device.dart';
import 'ome_player.dart';
import 'presence.dart';
import 'widgets.dart';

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
    this.small = false,
    this.onPicture,
    this.onShrink,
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

  /// In the small window of a phone there is only the picture. Android adds its own buttons.
  final bool small;

  /// Gives the proportions of the picture, or null when there is none.
  final void Function(double? aspect)? onPicture;

  /// Moves the stream to the small window of a phone.
  final VoidCallback? onShrink;

  @override
  State<StreamView> createState() => _StreamViewState();
}

class _StreamViewState extends State<StreamView> with WidgetsBindingObserver {
  late final _player = OmePlayer(widget.api, widget.stream)..muted = widget.muted;
  final _zoom = TransformationController();
  bool _controls = true;
  Timer? _hide;

  /// Null when the site does not say who watches.
  List<Person>? _viewers;
  bool _showViewers = false;
  Timer? _viewersTimer;
  double? _aspect;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _player.addListener(_onPlayer);
    _player.renderer.addListener(_onPicture);
    unawaited(_player.start());
    _followViewers();
  }

  void _followViewers() {
    _viewersTimer?.cancel();
    _viewersTimer = Timer.periodic(presenceEvery, (_) => unawaited(_loadViewers()));
    unawaited(_loadViewers());
    // By then the site knows about this app too.
    unawaited(Future<void>.delayed(const Duration(seconds: 2), _loadViewers));
  }

  Future<void> _loadViewers() async {
    if (!mounted) return;
    try {
      final viewers = await widget.api.viewers(widget.stream.id);
      if (mounted) setState(() => _viewers = viewers);
    } catch (_) {
      // The picture matters more. The player says when something is wrong.
    }
  }

  @override
  void dispose() {
    _viewersTimer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    _hide?.cancel();
    _player.removeListener(_onPlayer);
    _player.renderer.removeListener(_onPicture);
    _player.dispose();
    _zoom.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(StreamView old) {
    super.didUpdateWidget(old);
    // The enlarged part was chosen for the whole screen.
    if (widget.small && !old.small) _zoom.value = Matrix4.identity();
  }

  void _onPicture() {
    final value = _player.renderer.value;
    final aspect = _player.status == PlayerStatus.playing && value.width > 0 && value.height > 0 ? value.aspectRatio : null;
    if (aspect == _aspect) return;
    _aspect = aspect;
    widget.onPicture?.call(aspect);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused) {
      unawaited(_player.stop());
      _viewersTimer?.cancel();
      _viewersTimer = null;
    }
    // The small window of a phone is visible, but never "resumed".
    if (_viewersTimer == null && (state == AppLifecycleState.resumed || state == AppLifecycleState.inactive)) {
      unawaited(_player.start());
      _followViewers();
    }
  }

  void _onPlayer() {
    if (!mounted) return;
    _onPicture();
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
    final showControls = !widget.small && (_controls || !playing);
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
            if (!playing) _Waiting(small: widget.small, message: _player.message, onRetry: _player.status == PlayerStatus.waiting ? _player.retryNow : null),
            IgnorePointer(
              ignoring: !showControls,
              child: AnimatedOpacity(
                opacity: showControls ? 1 : 0,
                duration: const Duration(milliseconds: 150),
                child: Align(alignment: Alignment.topCenter, child: _bar()),
              ),
            ),
            if (playing && !widget.small && _viewers != null) ..._viewerWidgets(_viewers!),
          ],
        ),
      ),
    );
  }

  /// Like on the site: the number in the corner, and the names after a click.
  List<Widget> _viewerWidgets(List<Person> viewers) => [
    Positioned(
      right: 12,
      bottom: 12,
      child: SafeArea(
        child: Tooltip(
          message: 'Pokaż listę oglądających',
          child: Material(
            color: Colors.black54,
            shape: const StadiumBorder(side: BorderSide(color: Colors.white24)),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: () => setState(() => _showViewers = !_showViewers),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  spacing: 6,
                  children: [
                    const Icon(Icons.group_outlined, size: 18, color: Colors.white),
                    Text(
                      '${viewers.length}',
                      style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w600),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    ),
    if (_showViewers)
      Positioned(
        right: 12,
        // Under the bar and above the number, also in a small window.
        top: 60,
        bottom: 60,
        child: SafeArea(
          child: Align(
            alignment: Alignment.bottomRight,
            child: Container(
              width: 240,
              constraints: const BoxConstraints(maxHeight: 280),
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: Colors.black87,
                border: Border.all(color: Colors.white24),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Oglądają (${viewers.length})',
                    style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w600),
                  ),
                  const SizedBox(height: 8),
                  Flexible(
                    child: PeopleList(people: viewers, api: widget.api, color: Colors.white, size: 24, empty: 'Brak aktywnych widzów'),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
  ];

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
                if (widget.onShrink != null) IconButton(tooltip: 'Obraz w obrazie', onPressed: widget.onShrink, icon: const Icon(Icons.picture_in_picture_alt)),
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
  const _Waiting({required this.message, required this.onRetry, required this.small});
  final bool small;
  final String message;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) => Center(
    child: SingleChildScrollView(
      padding: EdgeInsets.all(small ? 8 : 32),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const CircularProgressIndicator(color: Colors.white),
          if (message.isNotEmpty) ...[
            SizedBox(height: small ? 8 : 20),
            Text(
              message,
              textAlign: TextAlign.center,
              style: TextStyle(color: Colors.white, fontSize: small ? 11 : null),
            ),
          ],
          if (onRetry != null && !small) ...[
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
