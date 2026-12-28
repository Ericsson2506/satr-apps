import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'api.dart';
import 'camera.dart';
import 'device.dart';
import 'share.dart';

/// Chooses what to share and how, or shows how the sharing goes.
class ShareDialog extends StatefulWidget {
  const ShareDialog({super.key, required this.share, required this.account, required this.onSignInAgain, this.window});
  final LiveShare share;
  final Account account;
  final VoidCallback onSignInAgain;

  /// The window to choose at the start, such as the one of a game.
  final String? window;

  @override
  State<ShareDialog> createState() => _ShareDialogState();
}

class _ShareDialogState extends State<ShareDialog> {
  @override
  Widget build(BuildContext context) => switch (widget.account.sharing) {
    Sharing.allowed => ListenableBuilder(
      listenable: widget.share,
      builder: (context, _) => widget.share.isActive ? _ShareStatus(share: widget.share) : _ShareSetup(share: widget.share, account: widget.account, window: widget.window),
    ),
    Sharing.login => AlertDialog(
      title: const Text('Zaloguj się ponownie'),
      content: const Text('Ta aplikacja może na razie tylko oglądać. Po ponownym zalogowaniu udostępni też ekran i kamerę.'),
      actions: [
        TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Anuluj')),
        FilledButton(
          onPressed: () {
            Navigator.of(context).pop();
            widget.onSignInAgain();
          },
          child: const Text('Zaloguj ponownie'),
        ),
      ],
    ),
    _ => AlertDialog(
      title: const Text('To konto nie może nadawać'),
      content: const Text('Poproś administratora strony o rolę streamera.'),
      actions: [FilledButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Zamknij'))],
    ),
  };
}

// The next sharing starts with the same choice.
int _height = 1080;
// A phone often sends through a mobile network.
int _fps = isComputer ? 60 : 30;
ShareQuality _quality = ShareQuality.normal;
bool _sound = true;
ShareKind _kind = ShareKind.screen;
String _camera = isComputer ? '' : 'user';
String _microphone = defaultMicrophone;
int _cameraHeight = 1080;
int _cameraFps = 30;
int _server = anyServer;

/// The screen shared the last time, when the computer has more of them.
String _screen = '';

const _choicesKey = 'share-choices';

Future<void> loadShareChoices() async {
  final preferences = await SharedPreferences.getInstance();
  _server = preferences.getInt(_ServerChoiceState._key) ?? anyServer;
  final saved = preferences.getString(_choicesKey);
  if (saved == null) return;
  try {
    final json = jsonDecode(saved) as Map<String, dynamic>;
    _height = json['height'] as int;
    _fps = json['fps'] as int;
    _quality = ShareQuality.values.byName(json['quality'] as String);
    _sound = json['sound'] as bool;
    _screen = json['screen'] as String;
    _camera = json['camera'] as String;
    _microphone = json['microphone'] as String;
    _cameraHeight = json['cameraHeight'] as int;
    _cameraFps = json['cameraFps'] as int;
  } catch (_) {
    // Written by another version. The choices stay as they are at first.
  }
}

Future<void> _saveChoices() async => (await SharedPreferences.getInstance()).setString(
  _choicesKey,
  jsonEncode({
    'height': _height,
    'fps': _fps,
    'quality': _quality.name,
    'sound': _sound,
    'screen': _screen,
    'camera': _camera,
    'microphone': _microphone,
    'cameraHeight': _cameraHeight,
    'cameraFps': _cameraFps,
  }),
);

/// Shares the whole screen, or the camera, of a computer with the last choices and without a question. Returns what went wrong, or an empty text.
Future<String> shareAgain(LiveShare share, Account account, {required bool camera}) async {
  if (camera) {
    try {
      final cameras = await listCameras();
      if (cameras.isEmpty) return 'Nie znaleziono kamery. Podłącz ją i spróbuj ponownie.';
      if (!cameras.containsKey(_camera)) _camera = cameras.keys.first;
      if (_microphone != noMicrophone && !(await listMicrophones()).containsKey(_microphone)) _microphone = defaultMicrophone;
      final media = await openCamera(camera: _camera, microphone: _microphone, height: _cameraHeight, fps: _cameraFps);
      if (share.isActive) {
        await releaseMedia(media);
        return '';
      }
      unawaited(share.start(_cameraSettings(cameras, media), account, camera: media));
      return '';
    } on CameraException catch (failure) {
      return failure.message;
    } catch (_) {
      return 'Nie udało się włączyć kamery. Spróbuj ponownie.';
    }
  }
  final List<DesktopCapturerSource> screens;
  try {
    screens = await desktopCapturer.getSources(types: [SourceType.Screen]);
  } catch (_) {
    return 'Nie udało się odczytać listy ekranów i okien.';
  }
  if (screens.isEmpty) return 'Nie znaleziono ekranu.';
  final source = screens.where((item) => item.id == _screen).firstOrNull ?? screens.first;
  unawaited(share.start(_screenSettings(ShareKind.screen, source.id, screens.length == 1 ? 'Cały ekran' : 'Ekran ${screens.indexOf(source) + 1}', sound: _sound), account));
  return '';
}

ShareSettings _screenSettings(ShareKind kind, String id, String name, {required bool sound}) =>
    ShareSettings(kind: kind, sourceId: id, sourceName: name, height: _height, fps: _fps, quality: _quality, sound: sound, serverId: _server);

ShareSettings _cameraSettings(Map<String, String> cameras, MediaStream media) => ShareSettings(
  kind: ShareKind.camera,
  sourceId: _camera,
  sourceName: isComputer ? cameras[_camera] ?? 'Kamera' : 'Kamera telefonu',
  height: _cameraHeight,
  fps: _cameraFps,
  sound: media.getAudioTracks().isNotEmpty,
  serverId: _server,
);

class _ShareSetup extends StatefulWidget {
  const _ShareSetup({required this.share, required this.account, this.window});
  final LiveShare share;
  final Account account;
  final String? window;

  @override
  State<_ShareSetup> createState() => _ShareSetupState();
}

class _ShareSetupState extends State<_ShareSetup> {
  List<DesktopCapturerSource>? _sources;
  String _error = '';
  bool _canShareSound = isComputer;
  late String? _selected = widget.window;
  StreamSubscription<DesktopCapturerSource>? _thumbnails;

  @override
  void initState() {
    super.initState();
    if (!isComputer) {
      unawaited(
        canShareSound().then((can) {
          if (mounted) setState(() => _canShareSound = can);
        }),
      );
      return;
    }
    if (widget.window != null) _kind = ShareKind.window;
    _thumbnails = desktopCapturer.onThumbnailChanged.stream.listen((_) {
      if (mounted) setState(() {});
    });
    unawaited(_load());
  }

  @override
  void dispose() {
    unawaited(_thumbnails?.cancel());
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final sources = await desktopCapturer.getSources(types: [SourceType.Screen, SourceType.Window], thumbnailSize: ThumbnailSize(320, 180));
      if (!mounted) return;
      setState(() {
        _sources = sources;
        _error = '';
        if (!sources.any((source) => source.id == _selected)) _selected = (_shown().where((source) => source.id == _screen).firstOrNull ?? _shown().firstOrNull)?.id;
      });
    } catch (_) {
      if (mounted) setState(() => _error = 'Nie udało się odczytać listy ekranów i okien.');
    }
  }

  List<DesktopCapturerSource> _shown() => [
    for (final source in _sources ?? const <DesktopCapturerSource>[])
      if ((source.type == SourceType.Window) == (_kind == ShareKind.window) && (_kind != ShareKind.window || source.name.trim().isNotEmpty)) source,
  ];

  String _name(DesktopCapturerSource source) {
    if (source.type == SourceType.Window) return source.name;
    final screens = _sources!.where((item) => item.type == SourceType.Screen).toList();
    return screens.length == 1 ? 'Cały ekran' : 'Ekran ${screens.indexOf(source) + 1}';
  }

  void _start() {
    final source = _sources?.where((item) => item.id == _selected).firstOrNull;
    if (isComputer && source == null) return;
    if (source?.type == SourceType.Screen) _screen = source!.id;
    unawaited(_saveChoices());
    unawaited(widget.share.start(_screenSettings(_kind, source?.id ?? '', source == null ? 'Ekran telefonu' : _name(source), sound: _sound && _canShareSound), widget.account));
    Navigator.of(context).pop();
  }

  Widget _kinds() => SegmentedButton<ShareKind>(
    segments: [
      const ButtonSegment(value: ShareKind.screen, label: Text('Ekran')),
      if (isComputer) const ButtonSegment(value: ShareKind.window, label: Text('Okno')),
      const ButtonSegment(value: ShareKind.camera, label: Text('Kamera')),
    ],
    selected: {_kind},
    onSelectionChanged: (value) => setState(() {
      _kind = value.first;
      _selected = _shown().firstOrNull?.id;
    }),
  );

  @override
  Widget build(BuildContext context) {
    if (_kind == ShareKind.camera) return _CameraSetup(share: widget.share, account: widget.account, kinds: _kinds());
    final shown = _shown();
    final error = _error.isNotEmpty ? _error : widget.share.error;
    return AlertDialog(
      title: const Text('Udostępnij ekran'),
      content: SizedBox(
        width: 640,
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              if (error.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: Text(error, style: TextStyle(color: Theme.of(context).colorScheme.error)),
                ),
              if (!isComputer) Padding(padding: const EdgeInsets.only(bottom: 16), child: _kinds()),
              if (isComputer) ...[
                Row(
                  children: [
                    _kinds(),
                    const Spacer(),
                    IconButton(tooltip: 'Odśwież listę', onPressed: _load, icon: const Icon(Icons.refresh)),
                  ],
                ),
                const SizedBox(height: 12),
                SizedBox(
                  height: 230,
                  child: _sources == null && _error.isEmpty
                      ? const Center(child: CircularProgressIndicator())
                      : shown.isEmpty
                      ? Center(child: Text(_kind == ShareKind.window ? 'Nie ma otwartych okien.' : 'Nie znaleziono ekranu.'))
                      : GridView.builder(
                          gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(maxCrossAxisExtent: 210, mainAxisExtent: 146, crossAxisSpacing: 8, mainAxisSpacing: 8),
                          itemCount: shown.length,
                          itemBuilder: (context, index) => _SourceTile(
                            name: _name(shown[index]),
                            thumbnail: shown[index].thumbnail,
                            selected: shown[index].id == _selected,
                            onTap: () => setState(() => _selected = shown[index].id),
                          ),
                        ),
                ),
                const SizedBox(height: 16),
              ],
              Wrap(
                spacing: 12,
                runSpacing: 12,
                children: [
                  _Choice(
                    label: 'Rozdzielczość',
                    value: _height,
                    options: const {720: '720p', 1080: '1080p', 1440: '1440p', 0: 'Jak na ekranie'},
                    onChanged: (value) => setState(() => _height = value),
                  ),
                  _Choice(label: 'Płynność', value: _fps, options: const {30: '30 kl./s', 60: '60 kl./s'}, onChanged: (value) => setState(() => _fps = value)),
                  _Choice(
                    label: 'Jakość',
                    value: _quality,
                    options: {for (final quality in ShareQuality.values) quality: quality.label},
                    onChanged: (value) => setState(() => _quality = value),
                  ),
                  ServerChoice(load: widget.share.servers),
                ],
              ),
              const SizedBox(height: 8),
              Text('Do ${bitrateFor(_height == 0 ? 2160 : _height, _fps, _quality) ~/ 1000000} Mb/s wysyłania.', style: Theme.of(context).textTheme.bodySmall),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Dźwięk'),
                subtitle: Text(
                  !_canShareSound
                      ? 'Potrzebny jest Android 10 lub nowszy'
                      : !isComputer
                      ? 'Z gier i filmów, bez mikrofonu. Android zapyta o nagrywanie dźwięku.'
                      : _kind == ShareKind.window
                      ? 'Tylko z tego programu'
                      : 'Wszystko, co słychać na komputerze, bez dźwięku z SATR',
                ),
                value: _sound && _canShareSound,
                onChanged: _canShareSound ? (value) => setState(() => _sound = value) : null,
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Anuluj')),
        FilledButton(onPressed: isComputer && _selected == null ? null : _start, child: const Text('Udostępnij')),
      ],
    );
  }
}

class _CameraSetup extends StatefulWidget {
  const _CameraSetup({required this.share, required this.account, required this.kinds});
  final LiveShare share;
  final Account account;
  final Widget kinds;

  @override
  State<_CameraSetup> createState() => _CameraSetupState();
}

class _CameraSetupState extends State<_CameraSetup> with WidgetsBindingObserver {
  Map<String, String> _cameras = const {};
  Map<String, String> _microphones = const {};
  MediaStream? _media;
  bool _hasPicture = false;
  bool _slow = false;
  Timer? _patience;
  String _error = '';

  /// Grows with each opening, so a late camera is closed again.
  int _run = 0;

  /// Cameras close and open one after another. Two at once are too much for many of them.
  Future<void> _queue = Future.value();
  bool _started = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(setFilming(true));
    _open();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    if (!_started) {
      _close();
      unawaited(setFilming(false));
    }
    _patience?.cancel();
    super.dispose();
  }

  /// Android takes the camera away from an app that is not on the screen.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (isComputer || _started) return;
    if (state == AppLifecycleState.paused) _close();
    if (state == AppLifecycleState.resumed && _media == null && _error.isEmpty) _open();
  }

  void _close() {
    _run++;
    _patience?.cancel();
    final media = _media;
    _media = null;
    if (media != null) _queue = _queue.then((_) => releaseMedia(media)).catchError((_) {});
  }

  void _open() {
    _close();
    final run = _run;
    setState(() {
      _hasPicture = false;
      _slow = false;
      _error = '';
    });
    _queue = _queue.then((_) => _start(run));
  }

  Future<void> _start(int run) async {
    if (run != _run) return;
    try {
      final cameras = await listCameras();
      final microphones = await listMicrophones();
      if (run != _run) return;
      // The one from the last time may be unplugged.
      if (!cameras.containsKey(_camera)) _camera = cameras.keys.firstOrNull ?? '';
      if (_microphone != noMicrophone && !microphones.containsKey(_microphone)) _microphone = defaultMicrophone;
      setState(() {
        _cameras = cameras;
        _microphones = microphones;
      });
      if (cameras.isEmpty) throw const CameraException('Nie znaleziono kamery. Podłącz ją i spróbuj ponownie.');
      final media = await openCamera(camera: _camera, microphone: _microphone, height: _cameraHeight, fps: _cameraFps);
      if (run != _run) return await releaseMedia(media);
      _patience = Timer(const Duration(seconds: 8), () => setState(() => _slow = true));
      setState(() => _media = media);
    } on CameraException catch (failure) {
      if (run == _run) setState(() => _error = failure.message);
    } catch (_) {
      if (run == _run) setState(() => _error = 'Nie udało się włączyć kamery. Spróbuj ponownie.');
    }
  }

  void _share() {
    final media = _media;
    if (media == null) return;
    _started = true;
    unawaited(_saveChoices());
    unawaited(widget.share.start(_cameraSettings(_cameras, media), widget.account, camera: media));
  }

  @override
  Widget build(BuildContext context) {
    final silent = _media != null && _microphone != noMicrophone && _media!.getAudioTracks().isEmpty;
    final scheme = Theme.of(context).colorScheme;
    return AlertDialog(
      title: const Text('Nadawaj z kamery'),
      content: SizedBox(
        width: 640,
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              widget.kinds,
              const SizedBox(height: 12),
              CameraPreview(
                media: _media,
                onPicture: () {
                  _patience?.cancel();
                  if (mounted) setState(() => _hasPicture = true);
                },
                message: _hasPicture
                    ? ''
                    : _error.isNotEmpty
                    ? _error
                    : _slow
                    ? 'Kamera nie daje obrazu. Zamknij inne programy, które jej używają, albo wybierz inną.'
                    : 'Włączanie kamery…',
              ),
              const SizedBox(height: 16),
              Wrap(
                spacing: 12,
                runSpacing: 12,
                children: [
                  if (_cameras.isNotEmpty)
                    _Choice(
                      key: ValueKey(_cameras.keys.join()),
                      label: 'Kamera',
                      width: isComputer ? 300 : 196,
                      value: _camera,
                      options: _cameras,
                      onChanged: (value) {
                        _camera = value;
                        _open();
                      },
                    ),
                  if (isComputer)
                    _Choice(
                      key: ValueKey('mic ${_microphones.keys.join()}'),
                      label: 'Mikrofon',
                      width: 300,
                      value: _microphone,
                      options: {noMicrophone: 'Bez dźwięku', defaultMicrophone: 'Domyślny', ..._microphones},
                      onChanged: (value) {
                        _microphone = value;
                        _open();
                      },
                    ),
                  _Choice(
                    label: 'Rozdzielczość',
                    value: _cameraHeight,
                    options: const {720: '720p', 1080: '1080p'},
                    onChanged: (value) {
                      _cameraHeight = value;
                      _open();
                    },
                  ),
                  _Choice(
                    label: 'Płynność',
                    value: _cameraFps,
                    options: const {30: '30 kl./s', 60: '60 kl./s'},
                    onChanged: (value) {
                      _cameraFps = value;
                      _open();
                    },
                  ),
                  ServerChoice(load: widget.share.servers),
                ],
              ),
              if (!isComputer)
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Mikrofon'),
                  value: _microphone != noMicrophone,
                  onChanged: (value) {
                    _microphone = value ? defaultMicrophone : noMicrophone;
                    _open();
                  },
                ),
              if (silent)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text('Nie ma dostępu do mikrofonu, więc stream będzie bez dźwięku.', style: TextStyle(color: scheme.error)),
                ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Anuluj')),
        if (_error.isNotEmpty || _slow && !_hasPicture)
          FilledButton(onPressed: _open, child: const Text('Spróbuj ponownie'))
        else
          FilledButton(onPressed: _hasPicture ? _share : null, child: const Text('Zacznij stream')),
      ],
    );
  }
}

/// What the camera sees, or the [message] in its place.
class CameraPreview extends StatefulWidget {
  const CameraPreview({super.key, required this.media, this.onPicture, this.message = ''});
  final MediaStream? media;
  final VoidCallback? onPicture;
  final String message;

  @override
  State<CameraPreview> createState() => _CameraPreviewState();
}

class _CameraPreviewState extends State<CameraPreview> {
  final _renderer = RTCVideoRenderer();
  bool _ready = false;
  MediaStream? _shown;

  /// The camera whose picture was already announced.
  MediaStream? _seen;

  @override
  void initState() {
    super.initState();
    _renderer.onResize = _onPicture;
    _renderer.onFirstFrameRendered = _onPicture;
    unawaited(
      _renderer
          .initialize()
          .then((_) {
            _ready = true;
            if (mounted) _show();
          })
          .catchError((Object failure) => debugPrint('No preview: $failure')),
    );
  }

  @override
  void didUpdateWidget(CameraPreview old) {
    super.didUpdateWidget(old);
    _show();
  }

  @override
  void dispose() {
    _renderer.onResize = null;
    _renderer.onFirstFrameRendered = null;
    unawaited(_renderer.dispose().catchError((_) {}));
    super.dispose();
  }

  void _show() {
    if (!_ready || identical(_shown, widget.media)) return;
    _shown = widget.media;
    _renderer.srcObject = _shown;
  }

  void _onPicture() {
    if (!mounted || _shown == null || identical(_seen, _shown)) return;
    _seen = _shown;
    widget.onPicture?.call();
  }

  @override
  Widget build(BuildContext context) => ConstrainedBox(
    constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * .4),
    child: AspectRatio(
      aspectRatio: 16 / 9,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(8),
        child: ColoredBox(
          color: Colors.black,
          child: Stack(
            alignment: Alignment.center,
            children: [
              if (widget.media != null) Positioned.fill(child: RTCVideoView(_renderer)),
              if (widget.message.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.all(16),
                  child: Text(
                    widget.message,
                    textAlign: TextAlign.center,
                    style: const TextStyle(color: Colors.white),
                  ),
                ),
            ],
          ),
        ),
      ),
    ),
  );
}

/// Chooses the server a stream goes to, and remembers it. Hidden when there is only one.
class ServerChoice extends StatefulWidget {
  const ServerChoice({super.key, required this.load});
  final Future<List<ShareServer>> Function() load;

  @override
  State<ServerChoice> createState() => _ServerChoiceState();
}

class _ServerChoiceState extends State<ServerChoice> {
  static const _key = 'share-server';
  List<ShareServer> _servers = const [];

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    try {
      final saved = (await SharedPreferences.getInstance()).getInt(_key) ?? anyServer;
      // Counts also when the person starts before the list comes.
      _server = saved;
      final servers = await widget.load();
      if (!mounted) return;
      setState(() {
        _servers = servers;
        // The chosen one may have been removed since.
        _server = servers.any((server) => server.id == saved) ? saved : anyServer;
      });
    } on ApiException {
      // The sharing itself tells what is wrong.
    }
  }

  @override
  Widget build(BuildContext context) => _servers.length < 2
      ? const SizedBox.shrink()
      : _Choice(
          label: 'Serwer',
          value: _server,
          options: {anyServer: 'Automatycznie', for (final server in _servers) server.id: server.name},
          onChanged: (value) {
            _server = value;
            unawaited(SharedPreferences.getInstance().then((preferences) => preferences.setInt(_key, value)));
          },
        );
}

class _Choice<T> extends StatelessWidget {
  const _Choice({super.key, this.width = 196, required this.label, required this.value, required this.options, required this.onChanged});
  final double width;
  final String label;
  final T value;
  final Map<T, String> options;
  final ValueChanged<T> onChanged;

  @override
  Widget build(BuildContext context) => DropdownMenu<T>(
    width: width,
    label: Text(label),
    initialSelection: value,
    requestFocusOnTap: false,
    onSelected: (next) {
      if (next != null) onChanged(next);
    },
    dropdownMenuEntries: [for (final option in options.entries) DropdownMenuEntry(value: option.key, label: option.value)],
  );
}

class _SourceTile extends StatelessWidget {
  const _SourceTile({required this.name, required this.thumbnail, required this.selected, required this.onTap});
  final String name;
  final Uint8List? thumbnail;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final picture = thumbnail;
    return Semantics(
      selected: selected,
      button: true,
      child: Material(
        color: selected ? scheme.primaryContainer : scheme.surfaceContainer,
        shape: RoundedRectangleBorder(
          side: BorderSide(color: selected ? scheme.primary : scheme.outlineVariant, width: selected ? 2 : 1),
          borderRadius: BorderRadius.circular(8),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.all(8),
            child: Column(
              children: [
                Expanded(
                  child: picture == null || picture.isEmpty
                      ? const Center(child: Icon(Icons.desktop_windows_outlined))
                      : Image.memory(picture, fit: BoxFit.contain, gaplessPlayback: true, errorBuilder: (_, _, _) => const Icon(Icons.desktop_windows_outlined)),
                ),
                const SizedBox(height: 6),
                Text(name, maxLines: 1, overflow: TextOverflow.ellipsis),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _ShareStatus extends StatefulWidget {
  const _ShareStatus({required this.share});
  final LiveShare share;

  @override
  State<_ShareStatus> createState() => _ShareStatusState();
}

class _ShareStatusState extends State<_ShareStatus> {
  bool _flipping = false;

  Future<void> _flip() async {
    final media = widget.share.media;
    if (media == null) return;
    setState(() => _flipping = true);
    final flipped = await flipCamera(media);
    if (!mounted) return;
    if (flipped) _camera = _camera == 'user' ? 'environment' : 'user';
    setState(() => _flipping = false);
  }

  @override
  Widget build(BuildContext context) {
    final share = widget.share;
    final camera = share.isCamera;
    final stats = share.stats;
    final hint = switch (stats?.limitedBy) {
      'cpu' => '${isComputer ? 'Komputer' : 'Telefon'} nie nadąża. Wybierz niższą rozdzielczość albo 30 kl./s.',
      'bandwidth' => 'Internet nie nadąża z wysyłaniem. Wybierz niższą jakość.',
      _ => '',
    };
    return AlertDialog(
      title: Text(switch (share.state) {
        ShareState.live => camera ? 'Nadajesz z kamery' : 'Udostępniasz ekran',
        ShareState.reconnecting => 'Łączę ponownie…',
        _ => 'Łączę z serwerem…',
      }),
      scrollable: true,
      content: SizedBox(
        width: 400,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          spacing: 8,
          children: [
            if (camera)
              Stack(
                alignment: Alignment.topRight,
                children: [
                  CameraPreview(media: share.media),
                  if (!isComputer)
                    Padding(
                      padding: const EdgeInsets.all(4),
                      child: IconButton.filledTonal(tooltip: 'Przełącz kamerę', onPressed: _flipping ? null : _flip, icon: const Icon(Icons.cameraswitch_outlined)),
                    ),
                ],
              ),
            Text(share.settings?.sourceName ?? '', maxLines: 2, overflow: TextOverflow.ellipsis),
            if (stats != null && share.state == ShareState.live)
              Text('${stats.width}×${stats.height}, ${stats.fps} kl./s, ${(stats.kbps / 1000).toStringAsFixed(1).replaceAll('.', ',')} Mb/s, ${stats.codec}'),
            if (stats?.hardware case final hardware? when share.state == ShareState.live)
              Text(
                hardware ? (isComputer ? 'Obraz koduje karta graficzna' : 'Obraz koduje układ graficzny telefonu') : 'Obraz koduje procesor',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            if (hint.isNotEmpty) Text(hint, style: TextStyle(color: Theme.of(context).colorScheme.error)),
            Text(
              isComputer
                  ? 'Możesz zamknąć okno SATR. Udostępnianie zakończysz też ikoną przy zegarze.'
                  : 'Możesz przejść do innej aplikacji. Udostępnianie zakończysz też w powiadomieniu.',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Zamknij')),
        FilledButton(
          onPressed: () {
            Navigator.of(context).pop();
            unawaited(share.stop());
          },
          child: const Text('Zakończ udostępnianie'),
        ),
      ],
    );
  }
}
