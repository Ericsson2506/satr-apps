import 'dart:async';
import 'dart:io' show FileSystemException;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'device.dart';
import 'deck_plugin.dart';
import 'games.dart';
import 'settings.dart';

/// The settings of the app on a computer. Each change counts at once.
class SettingsPage extends StatefulWidget {
  const SettingsPage({
    super.key,
    required this.settings,
    required this.games,
    required this.sharing,
    required this.decks,
    required this.streamNotices,
    required this.onStreamNotices,
  });
  final AppSettings settings;
  final GameWatcher games;

  /// Whether something is shared now.
  final bool Function() sharing;
  final List<DeckPlugin> decks;
  final bool streamNotices;
  final ValueChanged<bool> onStreamNotices;

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  late bool _streamNotices = widget.streamNotices;
  bool? _starts;
  bool _graphicsRefused = false;

  /// The programs on this computer that can have the buttons, and whether they have them.
  Map<DeckPlugin, bool> _decks = {};
  bool _deckBusy = false;

  AppSettings get _settings => widget.settings;

  @override
  void initState() {
    super.initState();
    unawaited(
      startsWithWindows().then((starts) {
        if (mounted) setState(() => _starts = starts);
      }),
    );
    unawaited(_lookAtDecks());
  }

  Future<void> _setStarts(bool on) async {
    await setStartsWithWindows(on);
    final starts = await startsWithWindows();
    if (mounted) setState(() => _starts = starts);
  }

  Future<void> _lookAtDecks() async {
    final installed = {
      for (final deck in widget.decks)
        if (await deck.isPossible()) deck: await deck.isInstalled(),
    };
    if (mounted) setState(() => _decks = installed);
  }

  Future<void> _changeDeck(DeckPlugin deck, {required bool install}) async {
    setState(() => _deckBusy = true);
    var message = 'Uruchom ${deck.program} ponownie, żeby ${install ? 'zobaczyć przyciski SATR' : 'zniknęły przyciski SATR'}.';
    try {
      await (install ? deck.install() : deck.remove());
    } on FileSystemException {
      message = 'Nie udało się. Zamknij ${deck.program} i spróbuj ponownie.';
    }
    await _lookAtDecks();
    if (!mounted) return;
    setState(() => _deckBusy = false);
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _setPriority(int level) async {
    _settings.priority = level;
    final agreed = await setPriority(level);
    // Without sharing it was only a try.
    if (!widget.sharing()) await setPriority(0);
    if (mounted) setState(() => _graphicsRefused = !agreed);
  }

  Future<void> _chooseHotkey() async {
    final before = _settings.hotkey;
    // Otherwise pressing the same keys would start sharing.
    await registerHotkey(key: 0, modifiers: 0);
    if (!mounted) return;
    final chosen = await showDialog<Hotkey>(context: context, builder: (_) => const _HotkeyDialog());
    final hotkey = chosen ?? before;
    final free = hotkey == null || await registerHotkey(key: hotkey.key, modifiers: hotkey.modifiers);
    if (chosen == null) return;
    if (free) {
      _settings.hotkey = chosen;
      return;
    }
    if (before != null) await registerHotkey(key: before.key, modifiers: before.modifiers);
    if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Skrót ${chosen.label} zajmuje już inny program. Wybierz inny.')));
  }

  Future<void> _addGame() async {
    final added = await showDialog<({String program, String name})>(context: context, builder: (_) => const _AddGameDialog());
    if (added != null) _settings.addGame(added.program, added.name);
  }

  Widget _section(String title, List<Widget> children) => Padding(
    padding: const EdgeInsets.only(bottom: 24),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 4),
          child: Semantics(
            header: true,
            child: Text(title, style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
          ),
        ),
        ...children,
      ],
    ),
  );

  Widget _switch(String title, String text, bool value, ValueChanged<bool>? onChanged) =>
      SwitchListTile(title: Text(title), subtitle: Text(text), value: value, onChanged: onChanged);

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Ustawienia aplikacji')),
    body: ListenableBuilder(
      listenable: Listenable.merge([_settings, widget.games]),
      builder: (context, _) => SingleChildScrollView(
        padding: const EdgeInsets.symmetric(vertical: 24),
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 720),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _section('Aplikacja', [
                  _switch('Uruchamiaj z Windows', 'Aplikacja czeka przy zegarze, bez otwierania okna.', _starts ?? false, _starts == null ? null : _setStarts),
                ]),
                _section('Gry', _games()),
                _section('Powiadomienia', [
                  _switch('Streamy', 'Gdy ktoś zaczyna albo kończy nadawać, także przy zamkniętym oknie.', _streamNotices, (on) {
                    setState(() => _streamNotices = on);
                    widget.onStreamNotices(on);
                  }),
                  _switch('Gry innych', 'Gdy ktoś zaczyna w coś grać.', _settings.tellGames, (on) => _settings.tellGames = on),
                  _switch('Udostępnianie gry', 'Gdy uruchamiasz grę, aplikacja pyta, czy ją udostępnić.', _settings.offerGames, (on) => _settings.offerGames = on),
                  const _Hint('Windows może nie pokazywać powiadomień podczas gry na pełnym ekranie.'),
                ]),
                _section('Udostępnianie', _sharing()),
                if (_decks.isNotEmpty)
                  _section('Przyciski SATR', [
                    for (final MapEntry(key: deck, value: installed) in _decks.entries)
                      ListTile(
                        title: Text(deck.program),
                        subtitle: Text(
                          installed
                              ? 'Zainstalowane. Gdy nie widać przycisków, uruchom ${deck.program} ponownie.'
                              : 'Włączają ekran i kamerę, a na czerwono pokazują, że nadajesz.',
                        ),
                        trailing: OutlinedButton(
                          onPressed: _deckBusy ? null : () => _changeDeck(deck, install: !installed),
                          child: Text(installed ? 'Usuń' : 'Zainstaluj'),
                        ),
                      ),
                  ]),
              ],
            ),
          ),
        ),
      ),
    ),
  );

  List<Widget> _games() {
    final game = widget.games.game;
    final hidden = game != null && _settings.hiddenGames.containsKey(game.key);
    return [
      if (widget.games.supported == false) const _Hint('Pokazywanie gier wymaga strony w wersji 1.17.0 lub nowszej.'),
      _switch('Pokazuj innym, w co gram', 'Tylko nazwę gry i od kiedy grasz, bez historii.', _settings.showGames ?? false, (on) => _settings.showGames = on),
      if (game != null)
        ListTile(
          leading: const Icon(Icons.sports_esports_outlined),
          title: Text(game.name),
          subtitle: Text(_settings.visible(game) != null ? 'Teraz, widzą to inni' : 'Teraz, tylko u Ciebie'),
          trailing: hidden ? null : TextButton(onPressed: () => _settings.hideGame(game), child: const Text('Ukrywaj tę grę')),
        ),
      for (final MapEntry(:key, :value) in _settings.hiddenGames.entries)
        ListTile(
          leading: const Icon(Icons.visibility_off_outlined),
          title: Text(value),
          subtitle: const Text('Ukryta przed innymi'),
          trailing: TextButton(onPressed: () => _settings.unhideGame(key), child: const Text('Pokazuj')),
        ),
      for (final MapEntry(:key, :value) in _settings.ownGames.entries)
        ListTile(
          leading: const Icon(Icons.videogame_asset_outlined),
          title: Text(value),
          subtitle: Text('Dodana przez Ciebie, $key'),
          trailing: IconButton(tooltip: 'Usuń: $value', onPressed: () => _settings.removeGame(key), icon: const Icon(Icons.delete_outline)),
        ),
      ListTile(
        title: const Text('Brakuje gry?'),
        subtitle: const Text('Gry ze Steam, Epic Games i GOG aplikacja rozpoznaje sama. Inną uruchom i dodaj tutaj.'),
        trailing: OutlinedButton(onPressed: _addGame, child: const Text('Dodaj grę')),
      ),
    ];
  }

  List<Widget> _sharing() {
    final hotkey = _settings.hotkey;
    return [
      ListTile(
        title: const Text('Skrót klawiszowy'),
        subtitle: Text(hotkey == null ? 'Zaczyna i kończy udostępnianie ekranu, także podczas gry.' : '${hotkey.label} zaczyna i kończy udostępnianie ekranu.'),
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (hotkey != null) IconButton(tooltip: 'Usuń skrót', onPressed: () => _settings.hotkey = null, icon: const Icon(Icons.close)),
            OutlinedButton(onPressed: _chooseHotkey, child: Text(hotkey == null ? 'Ustaw' : 'Zmień')),
          ],
        ),
      ),
      ListTile(
        title: const Text('Priorytet podczas nadawania'),
        subtitle: const Text('Wyższy pomaga, gdy stream zacina się przy wymagającej grze. Wysoki może zabrać grze trochę płynności.'),
        trailing: SegmentedButton<int>(
          showSelectedIcon: false,
          segments: const [
            ButtonSegment(value: 0, label: Text('Zwykły')),
            ButtonSegment(value: 1, label: Text('Wyższy')),
            ButtonSegment(value: 2, label: Text('Wysoki')),
          ],
          selected: {_settings.priority},
          onSelectionChanged: (value) => _setPriority(value.first),
        ),
      ),
      if (_graphicsRefused) const _Hint('Windows podniósł priorytet tylko na procesorze. Pełny priorytet na karcie graficznej wymaga uruchomienia SATR jako administrator.'),
    ];
  }
}

class _Hint extends StatelessWidget {
  const _Hint(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
    child: Text(text, style: Theme.of(context).textTheme.bodySmall?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant)),
  );
}

/// Waits for the keys and gives them back.
class _HotkeyDialog extends StatefulWidget {
  const _HotkeyDialog();

  @override
  State<_HotkeyDialog> createState() => _HotkeyDialogState();
}

class _HotkeyDialogState extends State<_HotkeyDialog> {
  Hotkey? _hotkey;

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    final keyboard = HardwareKeyboard.instance;
    final modified = keyboard.isControlPressed || keyboard.isAltPressed || keyboard.isMetaPressed;
    // These still work as in any other dialog.
    if (!modified && {LogicalKeyboardKey.escape, LogicalKeyboardKey.enter, LogicalKeyboardKey.tab, LogicalKeyboardKey.space}.contains(event.logicalKey)) {
      return KeyEventResult.ignored;
    }
    if (event is! KeyDownEvent) return KeyEventResult.handled;
    final hotkey = hotkeyFor(event.logicalKey, control: keyboard.isControlPressed, alt: keyboard.isAltPressed, shift: keyboard.isShiftPressed, windows: keyboard.isMetaPressed);
    if (hotkey != null) setState(() => _hotkey = hotkey);
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) => Focus(
    autofocus: true,
    onKeyEvent: _onKey,
    child: AlertDialog(
      title: const Text('Naciśnij skrót'),
      content: SizedBox(
        width: 360,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          spacing: 16,
          children: [
            Text(_hotkey?.label ?? '…', style: Theme.of(context).textTheme.headlineSmall),
            const Text('Na przykład Ctrl + Alt + S albo sam klawisz od F1 do F24.', textAlign: TextAlign.center),
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Anuluj')),
        FilledButton(onPressed: _hotkey == null ? null : () => Navigator.of(context).pop(_hotkey), child: const Text('Ustaw skrót')),
      ],
    ),
  );
}

/// Chooses one of the programs that run now, and names it.
class _AddGameDialog extends StatefulWidget {
  const _AddGameDialog();

  @override
  State<_AddGameDialog> createState() => _AddGameDialogState();
}

class _AddGameDialogState extends State<_AddGameDialog> {
  final _name = TextEditingController();
  Map<String, String>? _programs;
  String? _chosen;

  @override
  void initState() {
    super.initState();
    _name.addListener(() => setState(() {}));
    unawaited(_load());
  }

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final programs = await runningPrograms();
    if (!mounted) return;
    setState(
      () => _programs = {
        for (final program in programs)
          // Windows itself runs its folders and settings in these.
          if (!const {'explorer.exe', 'applicationframehost.exe', 'systemsettings.exe', 'textinputhost.exe'}.contains(programOf(program.path)))
            programOf(program.path): program.title,
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final programs = _programs;
    final name = _name.text.trim();
    return AlertDialog(
      title: const Text('Dodaj grę'),
      content: SizedBox(
        width: 440,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 16,
          children: [
            const Text('Uruchom grę i wybierz ją z listy otwartych programów.'),
            SizedBox(
              height: 240,
              child: programs == null
                  ? const Center(child: CircularProgressIndicator())
                  : programs.isEmpty
                  ? const Center(child: Text('Nie ma otwartych programów.'))
                  // The color of a chosen row needs a surface of its own.
                  : Material(
                      type: MaterialType.transparency,
                      child: ListView(
                        children: [
                          for (final MapEntry(key: program, value: title) in programs.entries)
                            ListTile(
                              dense: true,
                              selected: program == _chosen,
                              title: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis),
                              subtitle: Text(program),
                              trailing: program == _chosen ? const Icon(Icons.check) : null,
                              onTap: () {
                                _chosen = program;
                                _name.text = title;
                              },
                            ),
                        ],
                      ),
                    ),
            ),
            TextField(
              controller: _name,
              maxLength: 80,
              decoration: const InputDecoration(labelText: 'Nazwa, którą zobaczą inni', border: OutlineInputBorder(), counterText: ''),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: _load, child: const Text('Odśwież listę')),
        TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Anuluj')),
        FilledButton(onPressed: _chosen == null || name.isEmpty ? null : () => Navigator.of(context).pop((program: _chosen!, name: name)), child: const Text('Dodaj')),
      ],
    );
  }
}
