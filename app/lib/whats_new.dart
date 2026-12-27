import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

import 'device.dart';
import 'update.dart';
import 'version.dart';

const _key = 'seenVersion';

/// Apps before 0.9.0 told no news and did not save their version.
const _lastSilentVersion = '0.8.0';

typedef VersionNews = ({String version, List<String> news});

/// Call at the start. A signed-in app without a saved version has just been updated from an old one, and a new app has nothing to tell.
Future<void> prepareNews(SharedPreferences preferences, {required bool signedIn}) async {
  if (preferences.getString(_key) == null) await preferences.setString(_key, signedIn ? _lastSilentVersion : appVersion);
}

/// The person has read the news of this version.
Future<void> saveNewsRead() async => (await SharedPreferences.getInstance()).setString(_key, appVersion);

/// The news since the last read version, the newest first.
Future<List<VersionNews>> unreadNews() async {
  final seen = (await SharedPreferences.getInstance()).getString(_key);
  if (seen == null || seen == appVersion) return const [];
  return newsSince(await allNews(), seen);
}

List<VersionNews> newsSince(List<VersionNews> all, String seen) => all.where((item) => isNewer(item.version, seen) && !isNewer(item.version, appVersion)).toList();

/// Everything new on this platform. The same file is in the app for TVs.
Future<List<VersionNews>> allNews() async => readNews(await rootBundle.loadString('assets/whats_new.json'), isComputer ? 'windows' : 'android');

List<VersionNews> readNews(String json, String platform) => [
  for (final item in jsonDecode(json) as List)
    (
      version: item['version'] as String,
      news: [
        for (final news in item['news'] as List)
          if ((news['on'] as List).contains(platform)) news['text'] as String,
      ],
    ),
].where((item) => item.news.isNotEmpty).toList();

Future<void> showNews(BuildContext context, List<VersionNews> versions) => showDialog<void>(
  context: context,
  builder: (_) => _NewsDialog(versions: versions),
);

class _NewsDialog extends StatelessWidget {
  const _NewsDialog({required this.versions});
  final List<VersionNews> versions;

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Co nowego'),
    content: SizedBox(
      width: 400,
      child: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final (index, item) in versions.indexed) ...[
              if (index > 0) const SizedBox(height: 16),
              Text('Wersja ${item.version}', style: Theme.of(context).textTheme.titleSmall),
              for (final text in item.news)
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const ExcludeSemantics(child: Text('•  ')),
                      Expanded(child: Text(text)),
                    ],
                  ),
                ),
            ],
          ],
        ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => launchUrl(Uri.parse('https://github.com/Ericsson2506/satr-apps/releases/tag/v$appVersion'), mode: LaunchMode.externalApplication).catchError((_) => false),
        child: const Text('Zobacz na GitHubie'),
      ),
      FilledButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Gotowe')),
    ],
  );
}
