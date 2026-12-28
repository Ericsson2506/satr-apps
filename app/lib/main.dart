import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'api.dart';
import 'deck_plugin.dart';
import 'device.dart';
import 'home_page.dart';
import 'log.dart';
import 'login_page.dart';
import 'stream_window.dart';
import 'theme.dart';
import 'whats_new.dart';

const _tokenKey = 'token';

Future<void> main(List<String> arguments) async {
  WidgetsFlutterBinding.ensureInitialized();
  startLog();
  if (defaultTargetPlatform == TargetPlatform.android) {
    // Streams play like films: at the media volume and with no phone call processing.
    await WebRTC.initialize(options: {'androidAudioConfiguration': AndroidAudioConfiguration.media.toMap(), 'bypassVoiceProcessing': true});
    await Helper.setAndroidAudioConfiguration(AndroidAudioConfiguration.media);
  }
  final preferences = await SharedPreferences.getInstance();
  final token = preferences.getString(_tokenKey);
  final request = parseStreamWindow(arguments);
  if (request != null && token != null) {
    return runApp(
      StreamWindow(
        api: Api(token: token),
        request: request,
      ),
    );
  }
  if (isComputer) {
    for (final deck in DeckPlugin.ofApp()) {
      unawaited(deck.update());
    }
  }
  await prepareNews(preferences, signedIn: token != null);
  runApp(
    SatrApp(
      preferences: preferences,
      api: Api(token: token),
    ),
  );
}

class SatrApp extends StatefulWidget {
  const SatrApp({super.key, required this.preferences, required this.api});
  final SharedPreferences preferences;
  final Api api;

  @override
  State<SatrApp> createState() => _SatrAppState();
}

class _SatrAppState extends State<SatrApp> {
  String _notice = '';

  Future<void> _signIn(String token) async {
    await widget.preferences.setString(_tokenKey, token);
    setState(() => widget.api.token = token);
  }

  void _signOut({String notice = ''}) {
    if (!isComputer) unawaited(stopNotices());
    widget.preferences.remove(_tokenKey);
    setState(() {
      widget.api.token = null;
      _notice = notice;
    });
  }

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'SATR',
    debugShowCheckedModeBanner: false,
    theme: appTheme(Brightness.light),
    darkTheme: appTheme(Brightness.dark),
    home: widget.api.token == null ? LoginPage(api: widget.api, onSignedIn: _signIn, notice: _notice) : HomePage(api: widget.api, onSignedOut: _signOut),
  );
}
