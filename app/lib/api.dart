import 'dart:async';
import 'dart:convert';
import 'dart:io' show File;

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

/// Also what sites say to questions from apps newer than they are.
/// The site does not let this account or this app do it.
class ForbiddenException extends ApiException {
  const ForbiddenException() : super('Nie masz do tego dostępu.');
}

class NotFoundException extends ApiException {
  const NotFoundException() : super('Strona nie ma tego, czego szuka aplikacja. Może być starsza od niej.');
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
    this.serverLook,
    this.ownerId = 0,
  });

  /// Enough to start playing. The rest comes from the site.
  const LiveStream.placeholder({required this.id, required this.name})
    : url = '',
      isLive = true,
      ownerId = 0,
      ownerName = '',
      ownerAvatar = '',
      ownerColor = '',
      serverName = '',
      serverIcon = '',
      serverLook = null;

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
      serverLook: json['server_look'] is Map<String, dynamic> ? ServerLook.fromJson(json['server_look'] as Map<String, dynamic>) : null,
      ownerId: (json['created_by'] as num?)?.toInt() ?? 0,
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

  /// Sites before 1.9.0 give only the name of the icon.
  final ServerLook? serverLook;
  final int ownerId;

  /// The name OvenMediaEngine knows the stream by.
  String get key {
    final segments = Uri.parse(url).pathSegments.where((part) => part.isNotEmpty);
    return segments.isEmpty ? '' : segments.last;
  }
}

/// The icon of a server: a picture, a symbol or a text, the first one it has.
class ServerLook {
  const ServerLook({this.image = '', this.symbol = '', this.text = '', this.color = ''});

  factory ServerLook.fromJson(Map<String, dynamic> json) => ServerLook(
    image: json['image_url']?.toString() ?? '',
    symbol: json['symbol']?.toString() ?? '',
    text: json['text']?.toString() ?? '',
    color: json['color']?.toString() ?? '',
  );

  final String image;
  final String symbol;
  final String text;
  final String color;
}

/// Whether this computer may share its screen. [login] means that it only has to sign in again.
enum Sharing { unsupported, allowed, role, login }

class Account {
  const Account({this.id = 0, this.sharing = Sharing.unsupported, required this.name, required this.username, required this.avatar, required this.color});

  factory Account.fromJson(Map<String, dynamic> json) => Account(
    id: (json['id'] as num?)?.toInt() ?? 0,
    // Sites before 1.6.0 do not say it.
    sharing: Sharing.values.asNameMap()[json['sharing']] ?? Sharing.unsupported,
    name: json['name']?.toString() ?? '',
    username: json['username']?.toString() ?? '',
    avatar: json['avatarUrl']?.toString() ?? '',
    color: json['color']?.toString() ?? '',
  );

  final int id;
  final Sharing sharing;
  final String name;
  final String username;
  final String avatar;
  final String color;
}

/// A game that runs on this computer. The [key] is the number in a shop or the name of the program, and the [window] stays here.
typedef PlayedGame = ({String key, String name, String window, int seconds});

/// A game on the list of the site. An [edited] one was named by an administrator.
typedef KnownGame = ({String key, String name, bool hidden, bool edited});

/// Someone who has the site or an app open.
class Person {
  const Person({required this.id, required this.name, required this.avatar, required this.color, this.devices = const [], this.streaming = false, this.game});

  factory Person.fromJson(Map<String, dynamic> json) => Person(
    id: (json['userId'] as num).toInt(),
    name: json['displayName']?.toString() ?? '',
    avatar: json['avatarUrl']?.toString() ?? '',
    color: json['color']?.toString() ?? '',
    devices: [
      for (final item in json['devices'] as List? ?? const [])
        if (OnlineDevice.values.asNameMap()[item['device']] case final device?) (device: device, count: (item['count'] as num).toInt()),
    ],
    streaming: json['streaming'] == true,
    game: switch (json['game']) {
      {'name': final String name, 'since': final num since} => (name: name, since: DateTime.fromMillisecondsSinceEpoch(since.round())),
      _ => null,
    },
  );

  final int id;
  final String name;
  final String avatar;
  final String color;

  /// Empty on sites before 1.15.0.
  final List<({OnlineDevice device, int count})> devices;

  /// Whether they are live. Always false on sites before 1.17.0, which know no games either.
  final bool streaming;
  final ({String name, DateTime since})? game;
}

/// What a person has the site open on, named as the site names it.
enum OnlineDevice { web, android, windows, tv }

/// An app the site offers for download.
class AppFile {
  const AppFile({required this.platform, required this.version, required this.size});
  final String platform;
  final String version;
  final int size;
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

  /// The address of the site, without a slash at the end.
  String get server => _server.origin;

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
    if (response.statusCode == 404) throw const NotFoundException();
    if (response.statusCode == 403) throw const ForbiddenException();
    if (response.statusCode == 429) throw const ApiException('Za dużo prób logowania naraz. Spróbuj za kilka minut.');
    if (response.statusCode != 200) throw ApiException('Strona odpowiedziała błędem ${response.statusCode}. Spróbuj ponownie za chwilę.');
    try {
      return jsonDecode(utf8.decode(response.bodyBytes));
    } on FormatException {
      throw const ApiException('Strona odpowiedziała w nieznany sposób. Może trwać aktualizacja.');
    }
  }

  Future<PendingLogin> startLogin(String deviceName, {bool share = false}) async {
    final json = await _send('POST', '/api/devices/login', {'name': deviceName, if (share) 'share': true}) as Map<String, dynamic>;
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

  /// Whether a phone can wait for news about streams. Sites before 1.9.0 have no place for that.
  Future<bool> hasNews() async {
    try {
      await _send('GET', '/api/live');
      return true;
    } on NotFoundException {
      return false;
    }
  }

  Future<String> playbackToken(String streamKey) async {
    final json = await _send('POST', '/api/ome/token', {'streamName': streamKey, 'mode': 'playback'}) as Map<String, dynamic>;
    return json['token'] as String;
  }

  /// The servers a stream can be sent to.
  Future<List<ShareServer>> servers() async => [
    for (final json in await _send('GET', '/api/ome/servers') as List) ShareServer.fromJson(json as Map<String, dynamic>, secureSite: _server.scheme == 'https'),
  ];

  Future<String> publishToken(String streamKey) async {
    final json = await _send('POST', '/api/ome/token', {'streamName': streamKey, 'mode': 'publish'}) as Map<String, dynamic>;
    return json['token'] as String;
  }

  /// Adds a stream, or changes the one with the [id]. Returns its id.
  Future<int> saveStream({int? id, required String name, required String url}) async {
    final json = await _send(id == null ? 'POST' : 'PUT', id == null ? '/api/streams' : '/api/streams/$id', {'name': name, 'stream_url': url}) as Map<String, dynamic>;
    return (json['id'] as num).toInt();
  }

  /// Says that this app is open and what it plays. Returns everyone who is online.
  Future<List<Person>> presence({required String clientId, required List<int> watched, PlayedGame? game}) async {
    final body = {
      'clientId': clientId,
      'viewedStreamIds': watched,
      if (game != null) 'game': {'key': game.key, 'name': game.name, 'playedSeconds': game.seconds},
    };
    final json = await _send('POST', '/api/presence', body) as Map<String, dynamic>;
    return [for (final person in json['users'] as List) Person.fromJson(person as Map<String, dynamic>)];
  }

  /// The games the site knows, or null when it is older than 1.17.0.
  Future<List<KnownGame>?> games() async {
    try {
      return [
        for (final json in await _send('GET', '/api/games') as List)
          (key: '${json['key']}', name: '${json['name']}', hidden: json['hidden'] == true, edited: json['edited'] == true),
      ];
    } on NotFoundException {
      return null;
    }
  }

  Future<List<Person>> viewers(int streamId) async {
    final json = await _send('GET', '/api/streams/$streamId/viewers') as Map<String, dynamic>;
    return [for (final person in json['viewers'] as List) Person.fromJson(person as Map<String, dynamic>)];
  }

  /// The app for the [platform], or null when the site has none.
  Future<AppFile?> appFile(String platform) async {
    for (final json in await _send('GET', '/api/apps') as List) {
      if (json['platform'] == platform) return AppFile(platform: platform, version: '${json['version']}', size: (json['size'] as num).toInt());
    }
    return null;
  }

  /// Saves the app in [target]. Stops when [onProgress] returns false.
  Future<void> download(AppFile file, File target, bool Function(double progress) onProgress) async {
    const failed = ApiException('Pobieranie się przerwało. Spróbuj ponownie.');
    final output = target.openWrite();
    var received = 0;
    try {
      final response = await _client.send(http.Request('GET', _server.resolve('/download/${file.platform}'))).timeout(_timeout);
      if (response.statusCode != 200) throw failed;
      await for (final part in response.stream.timeout(const Duration(seconds: 30))) {
        output.add(part);
        received += part.length;
        if (!onProgress(received / file.size)) return;
        // Keeps a fast network from filling the memory.
        await output.flush();
      }
    } on ApiException {
      rethrow;
    } on Exception {
      throw failed;
    } finally {
      await output.close();
    }
    if (received != file.size) throw failed;
  }

  Future<void> removeStream(int id) => _send('DELETE', '/api/streams/$id');
}

class ShareServer {
  const ShareServer({required this.id, required this.name, required this.address});

  ShareServer.fromJson(Map<String, dynamic> json, {required bool secureSite})
    : this(
        id: (json['id'] as num).toInt(),
        name: json['name'] as String? ?? '',
        address: serverAddress(json, secureSite: secureSite),
      );

  final int id;
  final String name;

  /// Such as wss://example.com:3334.
  final String address;
}

/// Stands for the first server that works.
const anyServer = 0;

/// The servers to try. With one server left there is nothing to choose, so an old choice does not count.
List<ShareServer> serversToTry(List<ShareServer> servers, int chosen) => chosen == anyServer || servers.length < 2 ? servers : [...servers.where((server) => server.id == chosen)];

String serverAddress(Map<String, dynamic> json, {required bool secureSite}) {
  final securePort = (json['port_wss'] as num?)?.toInt() ?? 0;
  final secure = securePort > 0 || secureSite;
  return '${secure ? 'wss' : 'ws'}://${json['ip']}:${secure && securePort > 0 ? securePort : json['port_ws']}';
}
