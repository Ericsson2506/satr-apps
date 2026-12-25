import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import 'api.dart';
import 'device.dart';
import 'widgets.dart';

/// The person signs in on the site, where their browser may remember the password, and allows this phone there.
class LoginPage extends StatefulWidget {
  const LoginPage({super.key, required this.api, required this.onSignedIn, this.notice = ''});
  final Api api;
  final Future<void> Function(String token) onSignedIn;
  final String notice;

  @override
  State<LoginPage> createState() => _LoginPageState();
}

class _LoginPageState extends State<LoginPage> with WidgetsBindingObserver {
  PendingLogin? _login;
  Timer? _timer;
  bool _busy = false;
  bool _asking = false;
  late String _error = widget.notice;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _timer?.cancel();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Back from the browser: the answer is probably there.
    if (state == AppLifecycleState.resumed) unawaited(_check());
  }

  Future<void> _start() async {
    setState(() {
      _busy = true;
      _error = '';
    });
    try {
      final login = await widget.api.startLogin(deviceName, share: isComputer);
      if (!mounted) return;
      setState(() => _login = login);
      _timer?.cancel();
      _timer = Timer.periodic(login.interval, (_) => unawaited(_check()));
      await _openPage();
    } on ApiException catch (error) {
      if (mounted) setState(() => _error = error.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _openPage() async {
    final page = _login?.page;
    if (page == null) return;
    final opened = await launchUrl(page, mode: LaunchMode.externalApplication).catchError((_) => false);
    if (!opened && mounted) setState(() => _error = 'Nie udało się otworzyć przeglądarki. Wejdź na ${page.replace(query: '')} i wpisz kod.');
  }

  Future<void> _check() async {
    final login = _login;
    // Each approved login gives its key once, so two questions must not run together.
    if (login == null || _asking) return;
    _asking = true;
    try {
      final token = await widget.api.finishLogin(login);
      if (token != null) {
        _timer?.cancel();
        _login = null;
        await widget.onSignedIn(token);
      }
    } on ApiException catch (error) {
      // A short break in the network is no reason to start over.
      if (mounted && DateTime.now().isAfter(login.expiresAt)) {
        _cancel();
        setState(() => _error = error.message);
      }
    } finally {
      _asking = false;
    }
  }

  void _cancel() {
    _timer?.cancel();
    setState(() {
      _login = null;
      _error = '';
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant);
    final login = _login;
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 400),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Center(child: Logo(height: 48)),
                  const SizedBox(height: 40),
                  if (login == null) ...[
                    Text('Zaloguj się', style: theme.textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w700)),
                    const SizedBox(height: 8),
                    Text('Otworzy się strona SATR. Zaloguj się tam jak zwykle i potwierdź ${isComputer ? 'ten komputer' : 'ten telefon'}.', style: muted),
                    const SizedBox(height: 24),
                    PrimaryButton(label: 'Otwórz stronę logowania', onPressed: _busy ? null : _start),
                  ] else ...[
                    Text('Potwierdź na stronie', style: theme.textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w700)),
                    const SizedBox(height: 8),
                    Text('Sprawdź, czy strona pokazuje ten sam kod, i naciśnij Zaloguj. Potem wróć tutaj.', style: muted),
                    const SizedBox(height: 24),
                    Text(
                      login.userCode,
                      textAlign: TextAlign.center,
                      style: theme.textTheme.displaySmall?.copyWith(fontWeight: FontWeight.w700, letterSpacing: 2),
                    ),
                    const SizedBox(height: 24),
                    PrimaryButton(label: 'Otwórz stronę ponownie', onPressed: _openPage),
                    const SizedBox(height: 8),
                    TextButton(onPressed: _cancel, child: const Text('Anuluj')),
                  ],
                  if (_error.isNotEmpty) ...[
                    const SizedBox(height: 16),
                    Semantics(
                      liveRegion: true,
                      child: Text(_error, style: TextStyle(color: theme.colorScheme.error)),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
