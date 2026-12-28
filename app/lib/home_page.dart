import 'dart:async';
import 'dart:io' show FileSystemException;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

import 'api.dart';
import 'deck_plugin.dart';
import 'device.dart';
import 'games.dart';
import 'log.dart';
import 'notices.dart';
import 'presence.dart';
import 'settings.dart';
import 'settings_page.dart';
import 'share.dart';
import 'share_dialog.dart';
import 'stream_grid.dart';
import 'theme.dart';
import 'tv_scanner_page.dart';
import 'update.dart';
import 'version.dart';
import 'watch_page.dart';
import 'whats_new.dart';
import 'widgets.dart';

const _refreshEvery = Duration(seconds: 5);
const _checkUpdateEvery = Duration(hours: 6);

// What a click on a notice leads to.
const _askAction = 'ask-about-games';
const _shareAction = 'share-game';

// Asked once for each version until the app starts again.
String _askedAbout = '';

class HomePage extends StatefulWidget {
  const HomePage({super.key, required this.api, required this.onSignedOut});
  final Api api;
  final void Function({String notice}) onSignedOut;

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> with WidgetsBindingObserver {
  List<LiveStream>? _streams;
  Account? _account;
  String _error = '';
  Timer? _timer;
  bool _watching = false;

  /// On a computer: the streams shown under the bar, in the order they were chosen.
  final List<LiveStream> _open = [];
  int? _expanded;
  bool _fullScreen = false;
  final _keyboard = FocusNode();

  /// Whether the bar covers the streams. Without streams it is always there.
  bool _bar = false;
  late final _presence = Presence(widget.api, game: _visibleGame)..addListener(_onPresence);

  /// Only on a computer, once they are read.
  AppSettings? _settings;
  GameWatcher? _games;
  final _gameNews = GameNews();
  bool _askingAboutGames = false;
  String _toldAboutGame = '';
  Hotkey? _registered;
  bool _starting = false;
  bool _tookCommand = false;
  Object? _status;
  late final _share = LiveShare(widget.api)..addListener(_onShare);
  bool _sharing = false;
  bool _present = false;

  /// On a phone: the stream on its own page.
  int? _watchedStream;

  /// A closed window of a computer stays in the background, where it plays nothing.
  bool _hidden = false;
  AppFile? _update;
  DateTime? _checkedUpdate;
  String _shareError = '';

  /// Whether the person wants notices about streams. Null until it is known.
  bool? _notices;
  bool _askedAboutNotices = false;
  bool _checkedNews = false;
  final _news = LiveNews();

  @override
  void initState() {
    super.initState();
    listenToDevice(
      onStop: _share.stop,
      onHidden: (hidden) {
        if (!mounted || hidden == _hidden) return;
        setState(() => _hidden = hidden);
        unawaited(WakelockPlus.toggle(enable: _open.isNotEmpty && !hidden));
        _updatePresence();
        if (!hidden) unawaited(_askAboutGames().then((_) => _askToUpdate()));
      },
      onOpen: _openFromNotice,
      onCommand: _runCommand,
      onNotice: (action) {
        if (action == _askAction) unawaited(_askAboutGames());
        if (action == _shareAction) unawaited(_shareGame());
      },
    );
    if (isComputer) unawaited(_startComputer());
    unawaited(_startNotices());
    WidgetsBinding.instance.addObserver(this);
    _resume();
    _updatePresence();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _timer?.cancel();
    _keyboard.dispose();
    _presence.dispose();
    _settings?.removeListener(_onSettings);
    _games?.dispose();
    stopListeningToDevice();
    _share.dispose();
    if (isComputer) {
      unawaited(setStatus(state: ComputerState.cannotShare, tip: 'SATR'));
      unawaited(registerHotkey(key: 0, modifiers: 0));
    }
    if (_open.isNotEmpty) unawaited(WakelockPlus.disable());
    if (_fullScreen) unawaited(setFullScreen(false));
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _resume();
    // "Inactive" also comes when the small window of a stream appears again after the phone was locked.
    if (!isComputer && state != AppLifecycleState.hidden && state != AppLifecycleState.detached) {
      _hidden = state == AppLifecycleState.paused;
      _updatePresence();
    }
    if (state == AppLifecycleState.paused && !isComputer) _timer?.cancel();
  }

  /// Someone is online with the app in front of them, or while they share something from the background. On a computer the icon next to the clock is enough.
  void _updatePresence() {
    final watching = _watchedStream;
    _presence.watch(_hidden ? const [] : [..._open.map((stream) => stream.id), ?watching]);
    if (_hidden && !_share.isActive && !isComputer) {
      _presence.stop();
      _present = false;
    } else if (!_present) {
      _present = true;
      _presence.start();
    }
  }

  Future<void> _startComputer() async {
    if (await isWindowHidden() && mounted) {
      setState(() => _hidden = true);
      _updatePresence();
    }
    await loadShareChoices();
    final settings = await AppSettings.load();
    if (!mounted) return;
    _settings = settings..addListener(_onSettings);
    _games = GameWatcher(widget.api, settings)..addListener(_onGame);
    _onSettings();
  }

  void _onSettings() {
    final settings = _settings!;
    if (settings.hotkey != _registered) {
      _registered = settings.hotkey;
      unawaited(registerHotkey(key: _registered?.key ?? 0, modifiers: _registered?.modifiers ?? 0));
    }
    if (_share.isActive) unawaited(setPriority(settings.priority));
    unawaited(_games!.refresh().catchError((_) {}));
    _updateStatus();
  }

  Future<PlayedGame?> _visibleGame() async {
    try {
      await _games?.look();
    } catch (error) {
      // Without the game the person is still online.
      debugPrint('No games: $error');
    }
    return _settings?.visible(_games?.game);
  }

  void _onGame() {
    final settings = _settings!;
    final game = _games!.game;
    _updateStatus();
    if (game == null || !mounted) return;
    if (settings.showGames == null) {
      if (_games!.supported != true || _toldAboutGame.isNotEmpty) return;
      _toldAboutGame = game.key;
      unawaited(showNotice(title: 'Grasz w ${game.name}', text: 'Pokazać to innym w SATR? Kliknij, żeby wybrać.', quiet: true, action: _askAction));
      unawaited(_askAboutGames());
    } else if (settings.offerGames && !_share.isActive && _account?.sharing == Sharing.allowed) {
      unawaited(showNotice(title: 'Grasz w ${game.name}', text: 'Kliknij, żeby udostępnić tę grę.', quiet: true, action: _shareAction));
    }
  }

  /// Nobody sees the games before the person agrees.
  Future<void> _askAboutGames() async {
    final settings = _settings;
    if (settings == null || settings.showGames != null || _toldAboutGame.isEmpty || _askingAboutGames || _hidden) return;
    if (ModalRoute.of(context)?.isCurrent != true) return;
    _askingAboutGames = true;
    final show = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Pokazywać innym, w co grasz?'),
        content: const SizedBox(
          width: 400,
          child: Text(
            'Osoby zalogowane do SATR zobaczą nazwę gry i od kiedy grasz. O innych programach aplikacja nikomu nie mówi, a strona nie zapisuje historii. Zmienisz to w ustawieniach aplikacji.',
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.of(context).pop(false), child: const Text('Nie pokazuj')),
          FilledButton(onPressed: () => Navigator.of(context).pop(true), child: const Text('Pokazuj')),
        ],
      ),
    );
    _askingAboutGames = false;
    // A click next to the dialog is no answer, so the question comes back after the next start.
    if (show != null) settings.showGames = show;
  }

  Future<void> _shareGame() async {
    if (_share.isActive || !mounted) return;
    Navigator.of(context).popUntil((route) => route.isFirst);
    await _openShare(window: _games?.game?.window);
  }

  /// From a hotkey, the icon next to the clock, a shortcut or a button of OpenDeck or HubDeck.
  Future<void> _runCommand(DeviceCommand command) async {
    if (_starting) return;
    if (_share.isActive) return _share.stop();
    _starting = true;
    var message = '';
    try {
      final account = await widget.api.account();
      if (!mounted) return;
      setState(() => _account = account);
      message = account.sharing == Sharing.allowed
          ? await shareAgain(_share, account, camera: command == DeviceCommand.shareCamera)
          : 'To konto nie może teraz nadawać z tej aplikacji.';
    } on SignedOutException catch (error) {
      return widget.onSignedOut(notice: error.message);
    } on ApiException catch (error) {
      message = error.message;
    } finally {
      _starting = false;
    }
    if (message.isEmpty || !mounted) return;
    await showWindow();
    if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message), duration: const Duration(seconds: 10)));
  }

  void _onPresence() {
    if (!mounted) return;
    setState(() {});
    _updateStatus();
    final (people, account) = (_presence.people, _account);
    if (!isComputer || people == null || account == null) return;
    final news = _gameNews.update(people, except: account.id);
    if (news != null && _settings?.tellGames == true) unawaited(showNotice(title: news.title, text: news.text, quiet: true));
  }

  /// Tells the icon next to the clock and the plugin for OpenDeck and HubDeck how things are.
  void _updateStatus() {
    if (!isComputer || !mounted) return;
    final state = switch (_share.state) {
      ShareState.idle => _account?.sharing == Sharing.allowed ? ComputerState.idle : ComputerState.cannotShare,
      ShareState.live => _share.isCamera ? ComputerState.liveCamera : ComputerState.liveScreen,
      _ => ComputerState.connecting,
    };
    final online = _presence.people?.length ?? 0;
    final live = _streams?.length ?? 0;
    final game = _settings?.visible(_games?.game)?.name;
    final tip = [
      switch (state) {
        ComputerState.liveScreen || ComputerState.liveCamera => 'SATR: nadajesz na żywo',
        ComputerState.connecting => 'SATR: łączę…',
        _ => online == 0 ? 'SATR' : 'SATR: online $online',
      },
      if (game != null) 'Grasz w $game',
    ].join('\n');
    final status = (state, online, live, tip);
    if (status == _status) return;
    _status = status;
    unawaited(setStatus(state: state, tip: tip, online: online, live: live));
  }

  void _resume() {
    _timer?.cancel();
    if (_watching) return;
    _timer = Timer.periodic(_refreshEvery, (_) => unawaited(_load()));
    unawaited(_load());
  }

  Future<void> _startNotices() async {
    final saved = await readNotices();
    if (!mounted) return;
    setState(() => _notices = saved ?? (isComputer ? true : null));
    if (isComputer) return;
    if (saved == true) await startNotices(widget.api.server);
    final stream = await takeOpenedStream();
    if (stream != null) await _openFromNotice(stream);
  }

  /// After an update: tells once what is new, when that disturbs nothing.
  Future<void> _showNews() async {
    if (_checkedNews || _hidden || _open.isNotEmpty) return;
    _checkedNews = true;
    final news = await unreadNews();
    if (news.isEmpty || !mounted) return;
    if (ModalRoute.of(context)?.isCurrent != true) {
      _checkedNews = false;
      return;
    }
    await showNews(context, news);
    await saveNewsRead();
  }

  /// A phone asks once, because the notices need permissions there.
  Future<void> _askAboutNotices() async {
    if (isComputer || _askedAboutNotices || _notices != null) return;
    _askedAboutNotices = true;
    try {
      if (await readNotices() != null || !await widget.api.hasNews()) return;
    } on ApiException {
      _askedAboutNotices = false;
      return;
    }
    if (!mounted) return;
    if (ModalRoute.of(context)?.isCurrent != true) {
      _askedAboutNotices = false;
      return;
    }
    final on = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Powiadomienia o streamach'),
        content: const Text('Telefon da znać, gdy ktoś zacznie nadawać, także przy zamkniętej aplikacji. Android zapyta o zgodę na powiadomienia i na działanie w tle.'),
        actions: [
          TextButton(onPressed: () => Navigator.of(context).pop(false), child: const Text('Nie teraz')),
          FilledButton(onPressed: () => Navigator.of(context).pop(true), child: const Text('Włącz powiadomienia')),
        ],
      ),
    );
    // A tap next to the dialog is no answer, so the question comes back after the next start.
    if (on != null && mounted) await _setNotices(on);
  }

  Future<void> _setNotices(bool on) async {
    var message = on ? 'Powiadomienia o streamach są włączone.' : 'Powiadomienia o streamach są wyłączone.';
    var enabled = on;
    if (!isComputer) {
      try {
        if (!on) {
          await stopNotices();
        } else if (!await widget.api.hasNews()) {
          enabled = false;
          message = 'Powiadomienia wymagają strony w wersji 1.9.0 lub nowszej.';
        } else if (!await askForNotices()) {
          enabled = false;
          message = 'Zezwól SATR na powiadomienia w ustawieniach telefonu i włącz je ponownie.';
        } else {
          await startNotices(widget.api.server);
        }
      } on SignedOutException catch (error) {
        return widget.onSignedOut(notice: error.message);
      } on ApiException catch (error) {
        enabled = false;
        message = error.message;
      }
    }
    await saveNotices(enabled);
    if (!mounted) return;
    setState(() => _notices = enabled);
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
  }

  /// On a phone: shows the stream chosen in a notification.
  Future<void> _openFromNotice(int id) async {
    if (!mounted || _watchedStream == id) return;
    Navigator.of(context).popUntil((route) => route.isFirst);
    try {
      final stream = (await widget.api.streams()).where((stream) => stream.id == id && stream.isLive).firstOrNull;
      if (!mounted) return;
      if (stream != null) return await _watch(stream);
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Ten stream już się skończył.')));
    } on ApiException {
      // The list behind shows what is wrong.
    }
  }

  void _tellNews(List<LiveStream> live, Account account) {
    if (!isComputer) return;
    final (:started, :ended) = _news.update(live);
    List<LiveStream> ofOthers(List<LiveStream> streams) => streams.where((stream) => stream.ownerId != account.id).toList();
    final notice = describeNews(ofOthers(started), ofOthers(ended));
    if (notice != null && _notices == true) unawaited(showNotice(title: notice.title, text: notice.text, quiet: notice.quiet));
  }

  Future<void> _load() async {
    unawaited(_checkUpdate());
    try {
      final streams = await widget.api.streams();
      final account = _account ?? await widget.api.account();
      if (!mounted) return;
      setState(() {
        _streams = streams.where((stream) => stream.isLive).toList();
        _account = account;
        _error = '';
      });
      _tellNews(_streams!, account);
      _updateStatus();
      if (isComputer && !_tookCommand) {
        _tookCommand = true;
        if (await takeCommand() case final command?) unawaited(_runCommand(command));
      }
      unawaited(_showNews().then((_) => _askAboutNotices()));
    } on SignedOutException catch (error) {
      if (mounted) widget.onSignedOut(notice: error.message);
    } on ApiException catch (error) {
      if (mounted) setState(() => _error = error.message);
    }
  }

  Future<void> _watch(LiveStream stream) async {
    _watching = true;
    _watchedStream = stream.id;
    _updatePresence();
    _timer?.cancel();
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => WatchPage(api: widget.api, stream: stream, onSignedOut: widget.onSignedOut),
      ),
    );
    _watching = false;
    _watchedStream = null;
    if (!mounted) return;
    _updatePresence();
    _resume();
  }

  void _onShare() {
    if (!mounted) return;
    if (_share.isActive != _sharing) {
      _sharing = _share.isActive;
      _updatePresence();
      if (_share.isCamera) unawaited(setFilming(_sharing));
      if (isComputer) unawaited(setPriority(_sharing ? _settings?.priority ?? 0 : 0));
      if (isComputer && _share.error.isNotEmpty) unawaited(showWindow());
    }
    _updateStatus();
    if (_share.error != _shareError) {
      _shareError = _share.error;
      if (_shareError.isNotEmpty) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(_shareError), duration: const Duration(seconds: 10)));
    }
    setState(() {});
  }

  Future<void> _checkUpdate() async {
    final last = _checkedUpdate;
    if (last != null && DateTime.now().difference(last) < _checkUpdateEvery) return _askToUpdate();
    _checkedUpdate = DateTime.now();
    try {
      final update = await findUpdate(widget.api);
      if (!mounted) return;
      setState(() => _update = update);
      await _askToUpdate();
    } catch (_) {
      // Sites before 1.5.0 offer no apps, and without a network there is nothing to download.
    }
  }

  /// Asks by itself only when that disturbs nothing.
  Future<void> _askToUpdate() async {
    final update = _update;
    if (update == null || update.version == _askedAbout || _hidden || _share.isActive || _open.isNotEmpty) return;
    if (ModalRoute.of(context)?.isCurrent != true) return;
    _askedAbout = update.version;
    await _showUpdate(update);
  }

  Future<void> _showUpdate(AppFile update) => showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (_) => UpdateDialog(api: widget.api, file: update, beforeInstall: _share.stop),
  );

  Future<void> _openShare({String? window}) async {
    // The role may have changed since the start.
    final Account account;
    try {
      account = await widget.api.account();
    } on SignedOutException catch (error) {
      return widget.onSignedOut(notice: error.message);
    } on ApiException catch (error) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(error.message)));
      return;
    }
    if (!mounted) return;
    setState(() => _account = account);
    await showDialog<void>(
      context: context,
      builder: (_) => ShareDialog(share: _share, account: account, onSignInAgain: _signOut, window: window),
    );
    if (mounted) _keyboard.requestFocus();
  }

  void _popOut(LiveStream stream, {required bool muted}) {
    unawaited(openStreamWindow(id: stream.id, name: stream.name, muted: muted));
    _toggle(stream);
  }

  void _toggle(LiveStream stream) {
    setState(() {
      final shown = _open.any((item) => item.id == stream.id);
      shown ? _open.removeWhere((item) => item.id == stream.id) : _open.add(stream);
    });
    _updatePresence();
    if (_open.isEmpty || _expanded == stream.id) _setFullScreen(false);
    unawaited(WakelockPlus.toggle(enable: _open.isNotEmpty));
    _keyboard.requestFocus();
  }

  /// Fills the screen with one stream, or with all of them when [only] is null.
  void _setFullScreen(bool on, {int? only}) {
    setState(() {
      _fullScreen = on;
      _expanded = on ? only : null;
    });
    unawaited(setFullScreen(on));
    _keyboard.requestFocus();
  }

  void _showAccount() {
    final account = _account;
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (context) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (account != null)
              ListTile(
                leading: Avatar(name: account.name, photo: widget.api.resolve(account.avatar), color: account.color),
                title: Text(account.name),
                subtitle: Text(account.username),
              ),
            ListTile(
              leading: const Icon(Icons.system_update_alt),
              title: Text(_update == null ? 'Wersja $appVersion' : 'Zaktualizuj do ${_update!.version}'),
              subtitle: Text(_update == null ? 'Dotknij, żeby sprawdzić, czy jest nowsza' : 'Masz wersję $appVersion'),
              trailing: IconButton(
                tooltip: 'Co nowego',
                icon: const Icon(Icons.info_outline),
                onPressed: () async {
                  Navigator.of(context).pop();
                  final news = await allNews();
                  if (mounted) await showNews(this.context, news);
                },
              ),
              onTap: () {
                Navigator.of(context).pop();
                unawaited(_checkUpdateNow());
              },
            ),
            if (isComputer)
              ListTile(
                leading: const Icon(Icons.settings_outlined),
                title: const Text('Ustawienia aplikacji'),
                subtitle: const Text('Gry, powiadomienia, skrót klawiszowy'),
                onTap: () {
                  Navigator.of(context).pop();
                  _openSettings();
                },
              )
            else
              SwitchListTile(
                secondary: const Icon(Icons.notifications_outlined),
                title: const Text('Powiadomienia o streamach'),
                subtitle: const Text('Także przy zamkniętej aplikacji'),
                value: _notices ?? false,
                onChanged: (on) {
                  Navigator.of(context).pop();
                  unawaited(_setNotices(on));
                },
              ),
            if (!isComputer)
              ListTile(
                leading: const Icon(Icons.qr_code_scanner),
                title: const Text('Zaloguj telewizor'),
                subtitle: const Text('Zeskanuj kod QR z ekranu telewizora'),
                onTap: () {
                  Navigator.of(context).pop();
                  unawaited(_scanTv());
                },
              ),
            ListTile(
              leading: const Icon(Icons.description_outlined),
              title: const Text('Pobierz logi'),
              subtitle: const Text('Plik pomaga znaleźć przyczynę problemów'),
              onTap: () {
                Navigator.of(context).pop();
                unawaited(_saveLog());
              },
            ),
            ListTile(
              leading: const Icon(Icons.logout),
              title: Text(isComputer ? 'Wyloguj ten komputer' : 'Wyloguj ten telefon'),
              onTap: () {
                Navigator.of(context).pop();
                unawaited(_signOut());
              },
            ),
          ],
        ),
      ),
    );
  }

  void _openSettings() {
    final (settings, games) = (_settings, _games);
    if (settings == null || games == null) return;
    unawaited(
      Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => SettingsPage(
            settings: settings,
            games: games,
            sharing: () => _share.isActive,
            decks: DeckPlugin.ofApp(),
            streamNotices: _notices ?? true,
            onStreamNotices: (on) {
              _notices = on;
              unawaited(saveNotices(on));
            },
          ),
        ),
      ),
    );
  }

  Future<void> _saveLog() async {
    String message;
    try {
      message = 'Zapisano w pobranych plikach: ${await saveLog()}';
    } on FileSystemException catch (error) {
      writeLog('The log was not saved: $error');
      message = 'Nie udało się zapisać logów. ${error.message}'.trim();
    }
    if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _checkUpdateNow() async {
    var message = 'Masz najnowszą wersję.';
    try {
      final update = await findUpdate(widget.api);
      if (!mounted) return;
      setState(() => _update = update);
      if (update != null) return await _showUpdate(update);
    } on ApiException catch (error) {
      message = error.message;
    }
    if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _scanTv() => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => TvScannerPage(api: widget.api)));

  Future<void> _signOut() async {
    await _share.stop();
    try {
      await widget.api.signOut();
    } on SignedOutException {
      // Already done on the site.
    } on ApiException catch (error) {
      // Otherwise the site would keep a key that nobody can see here any more.
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Nie wylogowano. ${error.message}')));
      return;
    }
    if (mounted) widget.onSignedOut();
  }

  @override
  Widget build(BuildContext context) {
    final streams = _streams;
    final account = _account;
    if (isComputer) return _buildComputer(streams, account);
    return PopScope(
      // Before Android 12 the back button would end the app, and the sharing with it.
      canPop: !_share.isActive,
      onPopInvokedWithResult: (popped, _) {
        if (!popped) unawaited(moveToBack());
      },
      child: Scaffold(
        appBar: AppBar(title: const Logo(height: 22), actions: [..._onlineButton(), ..._shareButton(account), ..._accountButton(account)]),
        body: RefreshIndicator(
          onRefresh: _load,
          child: streams == null || streams.isEmpty
              ? LayoutBuilder(
                  // Scrolls, so the list can be pulled down to refresh it.
                  builder: (context, size) => SingleChildScrollView(
                    physics: const AlwaysScrollableScrollPhysics(),
                    child: SizedBox(
                      height: size.maxHeight,
                      child: Center(child: _placeholder(streams)),
                    ),
                  ),
                )
              : ListView.separated(
                  physics: const AlwaysScrollableScrollPhysics(),
                  padding: const EdgeInsets.all(16),
                  itemCount: streams.length + 1,
                  separatorBuilder: (_, _) => const SizedBox(height: 10),
                  itemBuilder: (context, index) => index == 0
                      ? Text('Na żywo', style: Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700))
                      : _StreamTile(stream: streams[index - 1], api: widget.api, onTap: () => _watch(streams[index - 1])),
                ),
        ),
      ),
    );
  }

  List<Widget> _onlineButton() {
    final people = _presence.people;
    if (people == null) return const [];
    return [
      Tooltip(
        message: 'Użytkownicy online',
        child: TextButton.icon(
          onPressed: _showOnline,
          style: TextButton.styleFrom(foregroundColor: Theme.of(context).colorScheme.onSurface),
          icon: const Icon(Icons.group_outlined),
          label: Text(isComputer ? 'Online: ${people.length}' : '${people.length}'),
        ),
      ),
    ];
  }

  void _showOnline() => showDialog<void>(
    context: context,
    builder: (context) => ListenableBuilder(
      listenable: _presence,
      builder: (context, _) {
        final people = _presence.people ?? const [];
        return AlertDialog(
          title: Text('Użytkownicy online (${people.length})'),
          content: SizedBox(
            width: 320,
            child: PeopleList(people: people, api: widget.api, empty: 'Brak aktywnych użytkowników'),
          ),
          actions: [TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Zamknij'))],
        );
      },
    ),
  );

  List<Widget> _shareButton(Account? account) {
    final scheme = Theme.of(context).colorScheme;
    return [
      // Sites before 1.6.0 cannot take the screen from the app.
      if (account != null && account.sharing != Sharing.unsupported)
        IconButton(
          tooltip: !_share.isActive
              ? 'Udostępnij ekran lub kamerę'
              : _share.isCamera
              ? 'Nadajesz z kamery'
              : 'Udostępniasz ekran',
          onPressed: _openShare,
          style: _share.isActive ? IconButton.styleFrom(backgroundColor: scheme.errorContainer, foregroundColor: scheme.onErrorContainer) : null,
          icon: Icon(_share.isActive && _share.isCamera ? Icons.videocam_outlined : Icons.screen_share_outlined),
        ),
    ];
  }

  List<Widget> _accountButton(Account? account) => [
    IconButton(
      tooltip: 'Konto',
      onPressed: _showAccount,
      icon: account == null ? const Icon(Icons.account_circle_outlined) : Avatar(name: account.name, photo: widget.api.resolve(account.avatar), color: account.color, size: 32),
    ),
    const SizedBox(width: 4),
  ];

  /// Like the site: the streams on the bar, and the chosen ones under it.
  Widget _buildComputer(List<LiveStream>? streams, Account? account) {
    // A stream that ended stays on the bar while it is open, so it can be closed there too.
    final choices = [...?streams, ..._open.where((item) => !(streams ?? const []).any((stream) => stream.id == item.id))];
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.escape): () => _setFullScreen(false),
        const SingleActivator(LogicalKeyboardKey.keyF): () => _setFullScreen(!_fullScreen && _open.isNotEmpty),
      },
      child: Focus(
        focusNode: _keyboard,
        autofocus: true,
        child: Scaffold(
          body: Stack(
            children: [
              Positioned.fill(
                top: _open.isEmpty ? kToolbarHeight : 0,
                child: _open.isEmpty
                    ? Center(
                        child: streams == null || streams.isEmpty || _error.isNotEmpty
                            ? _placeholder(streams)
                            : const Notice(icon: Icons.live_tv_outlined, title: 'Wybierz stream', text: 'Kliknij jeden lub kilka na górze, a pokażą się obok siebie.'),
                      )
                    : _hidden
                    ? const SizedBox()
                    : StreamGrid(
                        api: widget.api,
                        streams: _open,
                        expanded: _expanded,
                        onExpand: (id) => _setFullScreen(_expanded != id, only: id),
                        onClose: (id) => _toggle(_open.firstWhere((stream) => stream.id == id)),
                        onPopOut: _popOut,
                        onSignedOut: widget.onSignedOut,
                      ),
              ),
              if (_open.isNotEmpty && _expanded == null)
                // The bar comes back when the mouse touches the top edge, like on the site.
                Positioned(
                  top: 0,
                  left: 0,
                  right: 0,
                  height: 8,
                  child: MouseRegion(
                    onEnter: (_) => setState(() => _bar = true),
                    onHover: (_) {
                      if (!_bar) setState(() => _bar = true);
                    },
                    child: GestureDetector(behavior: HitTestBehavior.opaque, onTap: () => setState(() => _bar = true)),
                  ),
                ),
              if (_expanded == null)
                Positioned(
                  top: 0,
                  left: 0,
                  right: 0,
                  height: kToolbarHeight,
                  child: IgnorePointer(
                    ignoring: _open.isNotEmpty && !_bar,
                    child: AnimatedSlide(
                      offset: _open.isEmpty || _bar ? Offset.zero : const Offset(0, -1.05),
                      duration: const Duration(milliseconds: 150),
                      child: MouseRegion(
                        // Picking the first stream leaves the bar in place until the mouse goes away.
                        onEnter: (_) => setState(() => _bar = true),
                        onExit: (_) => setState(() => _bar = false),
                        child: _computerBar(choices, account),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _computerBar(List<LiveStream> choices, Account? account) {
    return AppBar(
      title: Row(
        children: [
          const Logo(height: 22),
          const SizedBox(width: 24),
          Expanded(
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  for (final stream in choices)
                    Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: _StreamChip(stream: stream, api: widget.api, selected: _open.any((item) => item.id == stream.id), onTap: () => _toggle(stream)),
                    ),
                ],
              ),
            ),
          ),
        ],
      ),
      actions: [
        ..._onlineButton(),
        ..._shareButton(account),
        if (_open.length > 1)
          IconButton(tooltip: 'Wszystkie na cały ekran (F)', onPressed: () => _setFullScreen(!_fullScreen), icon: Icon(_fullScreen ? Icons.fullscreen_exit : Icons.fullscreen)),
        ..._accountButton(account),
      ],
    );
  }

  Widget _placeholder(List<LiveStream>? streams) {
    if (_error.isNotEmpty) return Notice(icon: Icons.wifi_off, title: 'Nie widać streamów', text: _error, action: 'Spróbuj ponownie', onAction: _load);
    if (streams == null) return const CircularProgressIndicator();
    return const Notice(icon: Icons.live_tv_outlined, title: 'Nikt teraz nie nadaje', text: 'Streamy pojawią się tutaj same.');
  }
}

class _StreamChip extends StatelessWidget {
  const _StreamChip({required this.stream, required this.api, required this.selected, required this.onTap});
  final LiveStream stream;
  final Api api;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Semantics(
      selected: selected,
      button: true,
      child: Tooltip(
        message: stream.ownerName,
        child: Material(
          color: selected ? scheme.primaryContainer : scheme.surfaceContainer,
          shape: RoundedRectangleBorder(
            side: BorderSide(color: selected ? scheme.primary : scheme.outlineVariant),
            borderRadius: BorderRadius.circular(8),
          ),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                spacing: 8,
                children: [
                  Avatar(name: stream.ownerName.isEmpty ? stream.name : stream.ownerName, photo: api.resolve(stream.ownerAvatar), color: stream.ownerColor, size: 26),
                  if (stream.serverName.isNotEmpty) ServerIcon(stream: stream, api: api, size: 20),
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 180),
                    child: Text(
                      stream.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodyMedium?.copyWith(color: selected ? scheme.onPrimaryContainer : scheme.onSurface),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _StreamTile extends StatelessWidget {
  const _StreamTile({required this.stream, required this.api, required this.onTap});
  final LiveStream stream;
  final Api api;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Material(
      color: scheme.surfaceContainer,
      shape: RoundedRectangleBorder(
        side: BorderSide(color: scheme.outlineVariant),
        borderRadius: BorderRadius.circular(8),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Row(
            children: [
              Avatar(name: stream.ownerName.isEmpty ? stream.name : stream.ownerName, photo: api.resolve(stream.ownerAvatar), color: stream.ownerColor),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      stream.name,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w600),
                    ),
                    if (stream.ownerName.isNotEmpty)
                      Text(
                        stream.ownerName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodyMedium?.copyWith(color: scheme.onSurfaceVariant),
                      ),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              if (stream.serverName.isNotEmpty) ServerIcon(stream: stream, api: api, size: 28),
              const SizedBox(width: 12),
              const DecoratedBox(
                decoration: BoxDecoration(color: liveColor, shape: BoxShape.circle),
                child: SizedBox.square(dimension: 8),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
