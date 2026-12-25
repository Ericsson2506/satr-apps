import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

import 'api.dart';
import 'device.dart';
import 'presence.dart';
import 'stream_view.dart';
import 'theme.dart';

typedef StreamWindowRequest = ({int id, String name, bool muted});

/// Reads what [openStreamWindow] passes. Returns null for the main window.
StreamWindowRequest? parseStreamWindow(List<String> arguments) {
  String? value(String name) => arguments.where((argument) => argument.startsWith('--$name=')).firstOrNull?.substring(name.length + 3);
  final id = int.tryParse(value('stream') ?? '');
  return id == null ? null : (id: id, name: value('name') ?? '', muted: arguments.contains('--muted'));
}

/// One stream in a window of its own.
class StreamWindow extends StatefulWidget {
  const StreamWindow({super.key, required this.api, required this.request});
  final Api api;
  final StreamWindowRequest request;

  @override
  State<StreamWindow> createState() => _StreamWindowState();
}

class _StreamWindowState extends State<StreamWindow> {
  bool _fullScreen = false;
  late final _presence = Presence(widget.api)..watch([widget.request.id]);

  @override
  void initState() {
    super.initState();
    unawaited(setWindowTitle(widget.request.name.isEmpty ? 'SATR' : '${widget.request.name} – SATR'));
    unawaited(WakelockPlus.enable());
    _presence.start();
  }

  @override
  void dispose() {
    _presence.dispose();
    super.dispose();
  }

  void _setFullScreen(bool on) {
    setState(() => _fullScreen = on);
    unawaited(setFullScreen(on));
  }

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'SATR',
    debugShowCheckedModeBanner: false,
    theme: appTheme(Brightness.light),
    darkTheme: appTheme(Brightness.dark),
    home: CallbackShortcuts(
      bindings: {const SingleActivator(LogicalKeyboardKey.escape): () => _setFullScreen(false), const SingleActivator(LogicalKeyboardKey.keyF): () => _setFullScreen(!_fullScreen)},
      child: Focus(
        autofocus: true,
        child: StreamView(
          api: widget.api,
          stream: LiveStream.placeholder(id: widget.request.id, name: widget.request.name),
          muted: widget.request.muted,
          fullScreen: _fullScreen,
          onFullScreen: () => _setFullScreen(!_fullScreen),
          // The main window asks to sign in again.
          onSignedOut: ({String notice = ''}) => unawaited(SystemNavigator.pop()),
        ),
      ),
    ),
  );
}
