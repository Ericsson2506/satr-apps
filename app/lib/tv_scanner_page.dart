import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:url_launcher/url_launcher.dart';

import 'api.dart';
import 'widgets.dart';

/// The page that lets a TV in, when the QR code comes from a TV signing in to this site. Null for any other code.
Uri? tvLoginPage(String? text, Uri site) {
  final page = Uri.tryParse(text ?? '');
  if (page == null || !page.hasAuthority || page.origin != site.origin || page.path != site.path) return null;
  return (page.queryParameters['code'] ?? '').isEmpty ? null : page;
}

/// Reads the QR code from a TV. The person then allows the TV on the site, where they are signed in.
class TvScannerPage extends StatefulWidget {
  const TvScannerPage({super.key, required this.api});
  final Api api;

  @override
  State<TvScannerPage> createState() => _TvScannerPageState();
}

class _TvScannerPageState extends State<TvScannerPage> with WidgetsBindingObserver {
  final _camera = MobileScannerController(formats: const [BarcodeFormat.qrCode]);
  late final _site = Uri.parse(widget.api.resolve('/tv'));
  bool _opening = false;
  String _hint = '';

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    unawaited(_camera.dispose());
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // The question about the camera also pauses the app, and then there is nothing to stop yet.
    if (!_camera.value.hasCameraPermission) return;
    if (state == AppLifecycleState.resumed) unawaited(_camera.start());
    if (state == AppLifecycleState.inactive) unawaited(_camera.stop());
  }

  Future<void> _onDetect(BarcodeCapture capture) async {
    if (_opening || capture.barcodes.isEmpty) return;
    final page = capture.barcodes.map((code) => tvLoginPage(code.rawValue, _site)).nonNulls.firstOrNull;
    if (page == null) {
      setState(() => _hint = 'To nie jest kod z telewizora SATR.');
      return;
    }
    await _open(page);
  }

  Future<void> _open(Uri page) async {
    _opening = true;
    final opened = await launchUrl(page, mode: LaunchMode.externalApplication).catchError((_) => false);
    if (!mounted) return;
    if (opened) return Navigator.of(context).pop();
    _opening = false;
    setState(() => _hint = 'Nie udało się otworzyć przeglądarki. Wejdź na $_site i wpisz kod z telewizora.');
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(title: const Text('Zaloguj telewizor')),
      body: Column(
        children: [
          Expanded(
            child: MobileScanner(
              controller: _camera,
              onDetect: _onDetect,
              errorBuilder: (context, error) => Center(
                child: error.errorCode == MobileScannerErrorCode.permissionDenied
                    ? const Notice(
                        icon: Icons.no_photography_outlined,
                        title: 'Brak dostępu do aparatu',
                        text: 'Zezwól na aparat w ustawieniach telefonu albo wpisz kod na stronie.',
                      )
                    : const Notice(icon: Icons.no_photography_outlined, title: 'Aparat nie działa', text: 'Zamknij inne aplikacje, które go używają, albo wpisz kod na stronie.'),
              ),
            ),
          ),
          SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(24, 20, 24, 12),
              child: Column(
                children: [
                  Semantics(
                    liveRegion: true,
                    child: Text(
                      _hint.isEmpty ? 'Skieruj aparat na kod QR na telewizorze. Otworzy się strona, na której go potwierdzisz.' : _hint,
                      textAlign: TextAlign.center,
                      style: theme.textTheme.bodyLarge,
                    ),
                  ),
                  const SizedBox(height: 8),
                  TextButton(onPressed: () => _open(_site), child: const Text('Wpisz kod ręcznie')),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
