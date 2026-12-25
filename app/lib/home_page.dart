import 'dart:async';

import 'package:material_ui/material_ui.dart';

import 'api.dart';
import 'device.dart';
import 'theme.dart';
import 'tv_scanner_page.dart';
import 'watch_page.dart';
import 'widgets.dart';

const _refreshEvery = Duration(seconds: 5);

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

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _resume();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _timer?.cancel();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _resume();
    if (state == AppLifecycleState.paused) _timer?.cancel();
  }

  void _resume() {
    _timer?.cancel();
    if (_watching) return;
    _timer = Timer.periodic(_refreshEvery, (_) => unawaited(_load()));
    unawaited(_load());
  }

  Future<void> _load() async {
    try {
      final streams = await widget.api.streams();
      final account = _account ?? await widget.api.account();
      if (!mounted) return;
      setState(() {
        _streams = streams.where((stream) => stream.isLive).toList();
        _account = account;
        _error = '';
      });
    } on SignedOutException catch (error) {
      if (mounted) widget.onSignedOut(notice: error.message);
    } on ApiException catch (error) {
      if (mounted) setState(() => _error = error.message);
    }
  }

  Future<void> _watch(LiveStream stream) async {
    _watching = true;
    _timer?.cancel();
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => WatchPage(api: widget.api, stream: stream, onSignedOut: widget.onSignedOut),
      ),
    );
    _watching = false;
    if (mounted) _resume();
  }

  void _showAccount() {
    final account = _account;
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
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

  Future<void> _scanTv() => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => TvScannerPage(api: widget.api)));

  Future<void> _signOut() async {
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
    return Scaffold(
      appBar: AppBar(
        title: const Logo(height: 22),
        actions: [
          IconButton(
            tooltip: 'Konto',
            onPressed: _showAccount,
            icon: account == null
                ? const Icon(Icons.account_circle_outlined)
                : Avatar(name: account.name, photo: widget.api.resolve(account.avatar), color: account.color, size: 32),
          ),
          const SizedBox(width: 4),
        ],
      ),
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
                    : _StreamTile(stream: streams[index - 1], photo: widget.api.resolve(streams[index - 1].ownerAvatar), onTap: () => _watch(streams[index - 1])),
              ),
      ),
    );
  }

  Widget _placeholder(List<LiveStream>? streams) {
    if (_error.isNotEmpty) return Notice(icon: Icons.wifi_off, title: 'Nie widać streamów', text: _error, action: 'Spróbuj ponownie', onAction: _load);
    if (streams == null) return const CircularProgressIndicator();
    return const Notice(icon: Icons.live_tv_outlined, title: 'Nikt teraz nie nadaje', text: 'Streamy pojawią się tutaj same.');
  }
}

class _StreamTile extends StatelessWidget {
  const _StreamTile({required this.stream, required this.photo, required this.onTap});
  final LiveStream stream;
  final String photo;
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
              Avatar(name: stream.ownerName.isEmpty ? stream.name : stream.ownerName, photo: photo, color: stream.ownerColor),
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
              if (stream.serverName.isNotEmpty) ServerIcon(icon: stream.serverIcon, name: stream.serverName, size: 28),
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
