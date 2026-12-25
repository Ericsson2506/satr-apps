import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';

import 'api.dart';
import 'device.dart';
import 'version.dart';

/// Whether [offered] is a later version than [current]. Names that are not versions are never later.
bool isNewer(String offered, String current) {
  List<int>? read(String version) => RegExp(r'^\d+\.\d+\.\d+$').hasMatch(version) ? version.split('.').map(int.parse).toList() : null;
  final a = read(offered);
  final b = read(current);
  if (a == null || b == null) return false;
  for (var i = 0; i < 3; i++) {
    if (a[i] != b[i]) return a[i] > b[i];
  }
  return false;
}

/// Returns the app the site offers for this device when it is newer than this one.
Future<AppFile?> findUpdate(Api api) async {
  final file = await api.appFile(isComputer ? 'windows' : 'android');
  return file != null && isNewer(file.version, appVersion) ? file : null;
}

/// Asks whether to update, then downloads the file and starts it.
class UpdateDialog extends StatefulWidget {
  const UpdateDialog({super.key, required this.api, required this.file, required this.beforeInstall});
  final Api api;
  final AppFile file;

  /// Ends what the update would break, such as sharing the screen.
  final Future<void> Function() beforeInstall;

  @override
  State<UpdateDialog> createState() => _UpdateDialogState();
}

class _UpdateDialogState extends State<UpdateDialog> {
  bool _working = false;
  double _progress = 0;
  String _error = '';

  Future<void> _update() async {
    setState(() {
      _working = true;
      _progress = 0;
      _error = '';
    });
    try {
      final folder = Directory('${Directory.systemTemp.path}${Platform.pathSeparator}satr-update');
      await folder.create(recursive: true);
      final target = File('${folder.path}${Platform.pathSeparator}${isComputer ? 'satr-setup.exe' : 'satr.apk'}');
      await widget.api.download(widget.file, target, (progress) {
        // Closing the dialog gives up the download.
        if (!mounted) return false;
        setState(() => _progress = progress);
        return true;
      });
      if (!mounted) return;
      await widget.beforeInstall();
      await installUpdate(target.path);
      if (mounted) Navigator.of(context).pop();
    } on ApiException catch (failure) {
      if (mounted) setState(() => _error = failure.message);
    } catch (failure) {
      debugPrint('Update failed: $failure');
      if (mounted) setState(() => _error = 'Nie udało się zainstalować nowej wersji. Spróbuj ponownie albo pobierz ją ze strony.');
    }
    if (mounted) setState(() => _working = false);
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text('Nowa wersja ${widget.file.version}'),
    content: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      spacing: 12,
      children: [
        Text(
          _working
              ? (_progress < 1 ? 'Pobieram: ${(_progress * 100).floor()}%' : 'Instaluję…')
              : 'Masz wersję $appVersion. ${isComputer ? 'SATR zamknie się na chwilę i uruchomi ponownie.' : 'Android zapyta jeszcze o zgodę na instalację.'}',
        ),
        if (_working) LinearProgressIndicator(value: _progress < 1 ? _progress : null),
        if (_error.isNotEmpty) Text(_error, style: TextStyle(color: Theme.of(context).colorScheme.error)),
      ],
    ),
    actions: [
      TextButton(onPressed: () => Navigator.of(context).pop(), child: Text(_working ? 'Anuluj' : 'Później')),
      if (!_working) FilledButton(onPressed: _update, child: const Text('Aktualizuj')),
    ],
  );
}
