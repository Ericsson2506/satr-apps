import 'package:material_ui/material_ui.dart';

import 'api.dart';
import 'theme.dart';

/// Reads "#rrggbb". Returns null for anything else.
Color? parseColor(String value) {
  if (!RegExp(r'^#[0-9a-fA-F]{6}$').hasMatch(value)) return null;
  return Color(0xff000000 | int.parse(value.substring(1), radix: 16));
}

/// Black or white, whichever is easier to read on the color.
Color textOn(Color color) {
  final luminance = color.computeLuminance();
  return 1.05 / (luminance + 0.05) >= (luminance + 0.05) / 0.05 ? Colors.white : Colors.black;
}

class Logo extends StatelessWidget {
  const Logo({super.key, this.height = 20, this.color});
  final double height;
  final Color? color;

  @override
  Widget build(BuildContext context) => Semantics(
    label: 'SATR',
    image: true,
    child: CustomPaint(size: Size(height * 83 / 50.4, height), painter: _LogoPainter(color ?? Theme.of(context).colorScheme.onSurface)),
  );
}

class _LogoPainter extends CustomPainter {
  const _LogoPainter(this.color);
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final path = Path()
      ..addPolygon(const [Offset(14.73, 0), Offset(.04, 0), Offset(12.86, 39.67), Offset(20.06, 17.06)], true)
      ..addPolygon(const [Offset(69.38, 0), Offset(58.79, 32.47), Offset(52.89, 50.4), Offset(66.64, 50.4), Offset(82.99, 0)], true)
      ..addPolygon(const [
        Offset(48.64, 0),
        Offset(35.54, 0),
        Offset(24.88, 32.18),
        Offset(19.27, 50.4),
        Offset(31.65, 50.4),
        Offset(41.73, 19.73),
        Offset(47.06, 36.72),
        Offset(53.83, 16.7),
      ], true);
    canvas.scale(size.height / 50.4);
    canvas.drawPath(path, Paint()..color = color);
  }

  @override
  bool shouldRepaint(_LogoPainter old) => old.color != color;
}

/// A photo framed in the color of the person, which also fills its transparent parts, or their letter on it.
class Avatar extends StatelessWidget {
  const Avatar({super.key, required this.name, required this.photo, required this.color, this.size = 44});
  final String name;
  final String photo;
  final String color;
  final double size;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final own = parseColor(color);
    final background = own ?? scheme.primaryContainer;
    final letter = Container(
      color: background,
      alignment: Alignment.center,
      child: Text(
        name.trim().isEmpty ? '?' : name.trim().characters.first.toUpperCase(),
        style: TextStyle(color: own == null ? scheme.onPrimaryContainer : textOn(own), fontWeight: FontWeight.w700, fontSize: size * .42),
      ),
    );
    return ExcludeSemantics(
      child: Container(
        width: size,
        height: size,
        padding: EdgeInsets.all(photo.isNotEmpty && own != null ? 2 : 0),
        decoration: BoxDecoration(shape: BoxShape.circle, color: background),
        child: ClipOval(
          child: photo.isEmpty
              ? letter
              : Image.network(
                  photo,
                  fit: BoxFit.cover,
                  gaplessPlayback: true,
                  cacheWidth: (size * MediaQuery.devicePixelRatioOf(context)).round(),
                  errorBuilder: (_, _, _) => letter,
                ),
        ),
      ),
    );
  }
}

/// Names with photos, one under another.
class PeopleList extends StatelessWidget {
  const PeopleList({super.key, required this.people, required this.api, required this.empty, this.color, this.size = 32});
  final List<Person> people;
  final Api api;

  /// Shown instead of an empty list.
  final String empty;
  final Color? color;
  final double size;

  @override
  Widget build(BuildContext context) {
    final style = TextStyle(color: color);
    if (people.isEmpty) return Text(empty, style: style);
    return ListView.separated(
      shrinkWrap: true,
      padding: EdgeInsets.zero,
      itemCount: people.length,
      separatorBuilder: (_, _) => SizedBox(height: size / 4),
      itemBuilder: (_, index) => Row(
        spacing: 10,
        children: [
          _LiveDot(
            live: people[index].streaming,
            child: Avatar(name: people[index].name, photo: api.resolve(people[index].avatar), color: people[index].color, size: size),
          ),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(people[index].name, maxLines: 1, overflow: TextOverflow.ellipsis, style: style),
                if (people[index].game case final game?) _Game(name: game.name, since: game.since, onDark: color != null),
              ],
            ),
          ),
          if (people[index].devices.isNotEmpty) _Devices(people[index].devices, color: color?.withValues(alpha: 0.7) ?? Theme.of(context).colorScheme.onSurfaceVariant),
        ],
      ),
    );
  }
}

/// Marks the photo of someone who is live.
class _LiveDot extends StatelessWidget {
  const _LiveDot({required this.live, required this.child});
  final bool live;
  final Widget child;

  @override
  Widget build(BuildContext context) => !live
      ? child
      : Semantics(
          label: 'Nadaje na żywo',
          child: Stack(
            clipBehavior: Clip.none,
            children: [
              child,
              Positioned(
                right: -2,
                bottom: -2,
                child: Container(
                  width: 12,
                  height: 12,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: const Color(0xfffa5252),
                    border: Border.all(color: Theme.of(context).colorScheme.surface, width: 2),
                  ),
                ),
              ),
            ],
          ),
        );
}

/// Such as "2 godz. 5 min".
String playedFor(Duration time) {
  final (hours, minutes) = (time.inHours, time.inMinutes % 60);
  if (time.inMinutes < 1) return 'od chwili';
  return [if (hours > 0) '$hours godz.', if (minutes > 0) '$minutes min'].join(' ');
}

class _Game extends StatelessWidget {
  const _Game({required this.name, required this.since, required this.onDark});
  final String name;
  final DateTime since;
  final bool onDark;

  @override
  Widget build(BuildContext context) {
    final color = onDark || Theme.of(context).brightness == Brightness.dark ? const Color(0xff8ce99a) : const Color(0xff2b8a3e);
    return Tooltip(
      message: 'Gra w $name, ${playedFor(DateTime.now().difference(since))}',
      child: Row(
        spacing: 5,
        children: [
          Icon(Icons.sports_esports_outlined, size: 15, color: color, semanticLabel: 'Gra w'),
          Flexible(
            child: Text(
              name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 12, color: color),
            ),
          ),
        ],
      ),
    );
  }
}

/// What a person has the site open on, as icons.
class _Devices extends StatelessWidget {
  const _Devices(this.devices, {required this.color});
  final List<({OnlineDevice device, int count})> devices;
  final Color color;

  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    spacing: 8,
    children: [
      for (final (:device, :count) in devices)
        Builder(
          builder: (_) {
            final (icon, name) = switch (device) {
              OnlineDevice.web => (Icons.language, 'Strona'),
              OnlineDevice.android => (Icons.android, 'Android'),
              OnlineDevice.windows => (Icons.window, 'Windows'),
              OnlineDevice.tv => (Icons.tv, 'Telewizor'),
            };
            return Tooltip(
              message: count > 1 ? '$name ×$count' : name,
              child: Icon(icon, size: 16, color: color),
            );
          },
        ),
    ],
  );
}

const _wihe = '/logo-wihe.svg';

/// The icons of sites before 1.9.0, by their names.
const _firstLooks = {
  'oracle': ServerLook(symbol: 'oracle', color: '#c74634'),
  'e': ServerLook(text: 'E', color: '#1971c2'),
  'p': ServerLook(text: 'P', color: '#6741d9'),
  'b': ServerLook(text: 'B', color: '#267a36'),
  'a': ServerLook(text: 'A', color: '#c2410c'),
  's': ServerLook(text: 'S', color: '#0b7285'),
  'wihe': ServerLook(image: _wihe),
};

/// The icon of the server a stream goes through, the same as on the site.
class ServerIcon extends StatelessWidget {
  ServerIcon({super.key, required LiveStream stream, required Api api, this.size = 24})
    : name = stream.serverName,
      look = stream.serverLook ?? _firstLooks[stream.serverIcon] ?? const ServerLook(),
      image = api.resolve(stream.serverLook?.image ?? '');
  final String name;
  final ServerLook look;
  final String image;
  final double size;

  @override
  Widget build(BuildContext context) {
    final hasImage = look.image.isNotEmpty;
    final background = hasImage ? null : parseColor(look.color) ?? const Color(0xff495057);
    final front = background == null ? null : textOn(background);
    final Widget child = switch (look) {
      // The app cannot draw SVG, so this one is inside it.
      _ when look.image == _wihe => Image.asset('assets/wihe.png', width: size, height: size),
      _ when hasImage => Image.network(
        image,
        width: size,
        height: size,
        fit: BoxFit.contain,
        errorBuilder: (_, _, _) => Icon(Icons.dns_outlined, size: size * .66),
      ),
      _ when look.symbol == 'oracle' => Container(
        width: size * .68,
        height: size * .46,
        decoration: BoxDecoration(
          border: Border.all(color: front!, width: size * .09),
          borderRadius: BorderRadius.circular(size),
        ),
      ),
      _ when look.symbol.isEmpty && look.text.isNotEmpty => Text(
        look.text,
        maxLines: 1,
        // The icon has a fixed size, also with large text in the settings of the phone.
        textScaler: TextScaler.noScaling,
        style: TextStyle(color: front, fontSize: size * (look.text.length > 1 ? .5 : .62), fontWeight: FontWeight.w700, height: 1),
      ),
      _ => Icon(Icons.dns_outlined, color: front, size: size * .66),
    };
    return Semantics(
      label: 'Serwer: $name',
      excludeSemantics: true,
      child: Container(
        width: size,
        height: size,
        alignment: Alignment.center,
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(color: background, borderRadius: BorderRadius.circular(size * .22)),
        child: child,
      ),
    );
  }
}

class PrimaryButton extends StatelessWidget {
  const PrimaryButton({super.key, required this.label, required this.onPressed});
  final String label;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) => Opacity(
    opacity: onPressed == null ? .6 : 1,
    child: DecoratedBox(
      decoration: BoxDecoration(gradient: brandGradient, borderRadius: BorderRadius.circular(8)),
      child: TextButton(
        onPressed: onPressed,
        style: TextButton.styleFrom(
          foregroundColor: Colors.white,
          disabledForegroundColor: Colors.white,
          minimumSize: const Size.fromHeight(48),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
        ),
        child: Text(label, style: const TextStyle(fontWeight: FontWeight.w600)),
      ),
    ),
  );
}

/// An icon with a sentence and, when there is something to do, a button.
class Notice extends StatelessWidget {
  const Notice({super.key, required this.icon, required this.title, required this.text, this.action, this.onAction});
  final IconData icon;
  final String title;
  final String text;
  final String? action;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.all(32),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 48, color: theme.colorScheme.onSurfaceVariant),
          const SizedBox(height: 16),
          Text(title, style: theme.textTheme.titleMedium, textAlign: TextAlign.center),
          const SizedBox(height: 4),
          Text(
            text,
            style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant),
            textAlign: TextAlign.center,
          ),
          if (action != null) ...[const SizedBox(height: 16), OutlinedButton(onPressed: onAction, child: Text(action!))],
        ],
      ),
    );
  }
}
