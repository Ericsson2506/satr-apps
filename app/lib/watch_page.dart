import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

import 'api.dart';
import 'device.dart';
import 'stream_view.dart';

/// One stream on the whole screen of a phone.
class WatchPage extends StatefulWidget {
  const WatchPage({super.key, required this.api, required this.stream, required this.onSignedOut});
  final Api api;
  final LiveStream stream;
  final void Function({String notice}) onSignedOut;

  @override
  State<WatchPage> createState() => _WatchPageState();
}

class _WatchPageState extends State<WatchPage> {
  bool _fullScreen = false;

  @override
  void initState() {
    super.initState();
    unawaited(WakelockPlus.enable());
    unawaited(SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky));
  }

  @override
  void dispose() {
    unawaited(WakelockPlus.disable());
    unawaited(SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge));
    unawaited(SystemChrome.setPreferredOrientations(const []));
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: Colors.black,
    body: StreamView(
      api: widget.api,
      stream: widget.stream,
      fullScreen: _fullScreen,
      onFullScreen: () {
        setState(() => _fullScreen = !_fullScreen);
        unawaited(setFullScreen(_fullScreen));
      },
      onSignedOut: ({String notice = ''}) {
        Navigator.of(context).pop();
        widget.onSignedOut(notice: notice);
      },
      onBack: () => Navigator.of(context).pop(),
    ),
  );
}
