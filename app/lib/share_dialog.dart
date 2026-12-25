import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:material_ui/material_ui.dart';

import 'api.dart';
import 'device.dart';
import 'share.dart';

/// Chooses what to share and how, or shows how the sharing goes.
class ShareDialog extends StatefulWidget {
  const ShareDialog({super.key, required this.share, required this.account, required this.onSignInAgain});
  final ScreenShare share;
  final Account account;
  final VoidCallback onSignInAgain;

  @override
  State<ShareDialog> createState() => _ShareDialogState();
}

class _ShareDialogState extends State<ShareDialog> {
  @override
  Widget build(BuildContext context) => switch (widget.account.sharing) {
    Sharing.allowed => ListenableBuilder(
      listenable: widget.share,
      builder: (context, _) => widget.share.isActive ? _ShareStatus(share: widget.share) : _ShareSetup(share: widget.share, account: widget.account),
    ),
    Sharing.login => AlertDialog(
      title: const Text('Zaloguj się ponownie'),
      content: const Text('Ta aplikacja może na razie tylko oglądać. Po ponownym zalogowaniu udostępni też ekran.'),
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

// Kept until the app closes, so the next sharing starts with the same choice.
int _height = 1080;
// A phone often sends through a mobile network.
int _fps = isComputer ? 60 : 30;
ShareQuality _quality = ShareQuality.normal;
bool _sound = true;

class _ShareSetup extends StatefulWidget {
  const _ShareSetup({required this.share, required this.account});
  final ScreenShare share;
  final Account account;

  @override
  State<_ShareSetup> createState() => _ShareSetupState();
}

class _ShareSetupState extends State<_ShareSetup> {
  List<DesktopCapturerSource>? _sources;
  String _error = '';
  bool _windows = false;
  bool _canShareSound = isComputer;
  String? _selected;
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
        if (!sources.any((source) => source.id == _selected)) _selected = sources.where((source) => source.type == SourceType.Screen).firstOrNull?.id;
      });
    } catch (_) {
      if (mounted) setState(() => _error = 'Nie udało się odczytać listy ekranów i okien.');
    }
  }

  List<DesktopCapturerSource> _shown() => [
    for (final source in _sources ?? const <DesktopCapturerSource>[])
      if ((source.type == SourceType.Window) == _windows && (!_windows || source.name.trim().isNotEmpty)) source,
  ];

  String _name(DesktopCapturerSource source) {
    if (source.type == SourceType.Window) return source.name;
    final screens = _sources!.where((item) => item.type == SourceType.Screen).toList();
    return screens.length == 1 ? 'Cały ekran' : 'Ekran ${screens.indexOf(source) + 1}';
  }

  void _start() {
    final source = _sources?.where((item) => item.id == _selected).firstOrNull;
    if (isComputer && source == null) return;
    unawaited(
      widget.share.start(
        ShareSettings(
          sourceId: source?.id ?? '',
          sourceName: source == null ? 'Ekran telefonu' : _name(source),
          isWindow: source?.type == SourceType.Window,
          height: _height,
          fps: _fps,
          quality: _quality,
          sound: _sound && _canShareSound,
        ),
        widget.account,
      ),
    );
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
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
              if (isComputer) ...[
                Row(
                  children: [
                    SegmentedButton<bool>(
                      segments: const [
                        ButtonSegment(value: false, label: Text('Ekran')),
                        ButtonSegment(value: true, label: Text('Okno')),
                      ],
                      selected: {_windows},
                      onSelectionChanged: (value) => setState(() {
                        _windows = value.first;
                        _selected = _shown().firstOrNull?.id;
                      }),
                    ),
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
                      ? Center(child: Text(_windows ? 'Nie ma otwartych okien.' : 'Nie znaleziono ekranu.'))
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
                      : _windows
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

class _Choice<T> extends StatelessWidget {
  const _Choice({required this.label, required this.value, required this.options, required this.onChanged});
  final String label;
  final T value;
  final Map<T, String> options;
  final ValueChanged<T> onChanged;

  @override
  Widget build(BuildContext context) => DropdownMenu<T>(
    width: 196,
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

class _ShareStatus extends StatelessWidget {
  const _ShareStatus({required this.share});
  final ScreenShare share;

  @override
  Widget build(BuildContext context) {
    final stats = share.stats;
    final hint = switch (stats?.limitedBy) {
      'cpu' => '${isComputer ? 'Komputer' : 'Telefon'} nie nadąża. Wybierz niższą rozdzielczość albo 30 kl./s.',
      'bandwidth' => 'Internet nie nadąża z wysyłaniem. Wybierz niższą jakość.',
      _ => '',
    };
    return AlertDialog(
      title: Text(switch (share.state) {
        ShareState.live => 'Udostępniasz ekran',
        ShareState.reconnecting => 'Łączę ponownie…',
        _ => 'Łączę z serwerem…',
      }),
      content: SizedBox(
        width: 400,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          spacing: 8,
          children: [
            Text(share.settings?.sourceName ?? '', maxLines: 2, overflow: TextOverflow.ellipsis),
            if (stats != null && share.state == ShareState.live)
              Text('${stats.width}×${stats.height}, ${stats.fps} kl./s, ${(stats.kbps / 1000).toStringAsFixed(1).replaceAll('.', ',')} Mb/s, ${stats.codec}'),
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
