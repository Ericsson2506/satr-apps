import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

/// The site the app belongs to. Tests and other sites use --dart-define=SERVER=https://…
const defaultServer = String.fromEnvironment('SERVER', defaultValue: 'https://satr.wnryba.pl');

const _timeout = Duration(seconds: 12);

/// An error with a message ready to show.
class ApiException implements Exception {
  const ApiException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// The key of this phone no longer works: it was signed out on the site, or the account is gone.
class SignedOutException extends ApiException {
  const SignedOutException() : super('To urządzenie zostało wylogowane.');
}

class LiveStream {
  const LiveStream({
    required this.id,
    required this.name,
    required this.url,
    required this.isLive,
    required this.ownerName,
    required this.ownerAvatar,
    required this.ownerColor,
    required this.serverName,
    required this.serverIcon,
  });

  factory LiveStream.fromJson(Map<String, dynamic> json) {
    String text(String key) => json[key]?.toString() ?? '';
    return LiveStream(
      id: (json['id'] as num).toInt(),
      name: text('name'),
      url: text('stream_url'),
      isLive: json['is_active'] == true,
      ownerName: text('owner_display_name'),
      ownerAvatar: text('owner_avatar_url'),
      ownerColor: text('owner_color'),
      serverName: text('server_name'),
      serverIcon: text('server_icon'),
    );
  }

  final int id;
  final String name;
  final String url;
  final bool isLive;
  final String ownerName;
  final String ownerAvatar;
  final String ownerColor;
  final String serverName;
  final String serverIcon;

  /// The name OvenMediaEngine knows the stream by.
  String get key {
    final segments = Uri.parse(url).pathSegments.where((part) => part.isNotEmpty);
    return segments.isEmpty ? '' : segments.last;
  }
}

class Account {
  const Account({required this.name, required this.username, required this.avatar, required this.color});

  factory Account.fromJson(Map<String, dynamic> json) => Account(
    name: json['name']?.toString() ?? '',
    username: json['username']?.toString() ?? '',
    avatar: json['avatarUrl']?.toString() ?? '',
    color: json['color']?.toString() ?? '',
  );

  final String name;
  final String username;
  final String avatar;
  final String color;
}

/// A login waiting for approval in the browser.
class PendingLogin {
  const PendingLogin({required this.deviceCode, required this.userCode, required this.page, required this.interval, required this.expiresAt});

  final String deviceCode;
  final String userCode;
  final Uri page;
  final Duration interval;
  final DateTime expiresAt;
}

class Api {
  Api({String server = defaultServer, this.token, http.Client? client}) : _server = Uri.parse(server), _client = client ?? http.Client();

  final Uri _server;
  final http.Client _client;
  String? token;

  /// Photos have addresses without the site, such as /uploads/avatars/1.webp.
  String resolve(String address) => address.isEmpty ? '' : _server.resolve(address).toString();

  Future<dynamic> _send(String method, String path, [Object? body]) async {
    final request = http.Request(method, _server.resolve(path));
    // A redirect would mean the login page of the site, not an answer.
    request.followRedirects = false;
    if (token != null) request.headers['Authorization'] = 'Bearer $token';
    if (body != null) {
      request.headers['Content-Type'] = 'application/json';
      request.body = jsonEncode(body);
    }

    final http.Response response;
    try {
      response = await http.Response.fromStream(await _client.send(request).timeout(_timeout)).timeout(_timeout);
    } on Exception {
      throw const ApiException('Brak połączenia ze stroną. Sprawdź internet.');
    }
    if (response.statusCode == 401) throw const SignedOutException();
    if (response.statusCode == 403) throw const ApiException('Nie masz dostępu do tego streamu.');
    if (response.statusCode == 429) throw const ApiException('Za dużo prób logowania naraz. Spróbuj za kilka minut.');
    if (response.statusCode != 200) throw ApiException('Strona odpowiedziała błędem ${response.statusCode}. Spróbuj ponownie za chwilę.');
    try {
      return jsonDecode(utf8.decode(response.bodyBytes));
    } on FormatException {
      throw const ApiException('Strona odpowiedziała w nieznany sposób. Może trwać aktualizacja.');
    }
  }

  Future<PendingLogin> startLogin(String deviceName) async {
    final json = await _send('POST', '/api/devices/login', {'name': deviceName}) as Map<String, dynamic>;
    return PendingLogin(
      deviceCode: json['deviceCode'] as String,
      userCode: json['userCode'] as String,
      page: Uri.parse(json['verificationUrlComplete'] as String),
      interval: Duration(seconds: (json['interval'] as num).toInt()),
      expiresAt: DateTime.now().add(Duration(seconds: (json['expiresIn'] as num).toInt())),
    );
  }

  /// Returns the key once the login is approved, null while it waits.
  Future<String?> finishLogin(PendingLogin login) async {
    final json = await _send('POST', '/api/devices/login/token', {'deviceCode': login.deviceCode}) as Map<String, dynamic>;
    return switch (json['status']) {
      'approved' => json['token'] as String,
      'pending' => null,
      _ => throw const ApiException('Kod wygasł. Zacznij logowanie od nowa.'),
    };
  }

  Future<Account> account() async => Account.fromJson(await _send('GET', '/api/devices/me') as Map<String, dynamic>);

  Future<void> signOut() => _send('DELETE', '/api/devices/me');

  Future<List<LiveStream>> streams() async => [for (final json in await _send('GET', '/api/streams') as List) LiveStream.fromJson(json as Map<String, dynamic>)];

  Future<String> playbackToken(String streamKey) async {
    final json = await _send('POST', '/api/ome/token', {'streamName': streamKey, 'mode': 'playback'}) as Map<String, dynamic>;
    return json['token'] as String;
  }
}
