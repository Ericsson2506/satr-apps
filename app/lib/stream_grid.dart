import 'dart:math';

import 'package:material_ui/material_ui.dart';

import 'api.dart';
import 'stream_view.dart';

const _gap = 2.0;

/// The number of columns that gives the largest pictures of 16:9.
int bestColumns(int count, Size size) {
  double scale(int columns) => min(size.width / columns / 16, size.height / (count / columns).ceil() / 9);
  return [for (var columns = 1; columns <= count; columns++) columns].fold(1, (best, columns) => scale(columns) >= scale(best) ? columns : best);
}

/// Places the streams in rows. The last row is stretched when it has fewer of them.
List<Rect> gridCells(int count, Size size) {
  if (count == 0) return const [];
  final columns = bestColumns(count, size);
  final rows = (count / columns).ceil();
  final height = (size.height - _gap * (rows - 1)) / rows;
  return [
    for (var index = 0; index < count; index++)
      () {
        final row = index ~/ columns;
        final inRow = min(columns, count - row * columns);
        final width = (size.width - _gap * (inRow - 1)) / inRow;
        return Rect.fromLTWH((index % columns) * (width + _gap), row * (height + _gap), width, height);
      }(),
  ];
}

/// Many streams next to each other, like on the site.
class StreamGrid extends StatelessWidget {
  const StreamGrid({
    super.key,
    required this.api,
    required this.streams,
    required this.expanded,
    required this.onExpand,
    required this.onClose,
    required this.onPopOut,
    required this.onSignedOut,
  });
  final Api api;
  final List<LiveStream> streams;

  /// The stream that covers the others, if any.
  final int? expanded;
  final void Function(int id) onExpand;
  final void Function(int id) onClose;
  final void Function(LiveStream stream, {required bool muted}) onPopOut;
  final void Function({String notice}) onSignedOut;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final cells = gridCells(streams.length, constraints.biggest);
      return ColoredBox(
        color: Colors.black,
        child: Stack(
          children: [
            for (final (index, stream) in streams.indexed)
              Positioned.fromRect(
                // The key keeps the connection when the others move.
                key: ValueKey(stream.id),
                rect: expanded == stream.id ? Offset.zero & constraints.biggest : cells[index],
                child: Offstage(
                  offstage: expanded != null && expanded != stream.id,
                  child: StreamView(
                    api: api,
                    stream: stream,
                    // Two sounds at once are noise, so only the first stream starts with one.
                    muted: index > 0,
                    fullScreen: expanded == stream.id,
                    onFullScreen: () => onExpand(stream.id),
                    onClose: () => onClose(stream.id),
                    onPopOut: onPopOut,
                    onSignedOut: onSignedOut,
                  ),
                ),
              ),
          ],
        ),
      );
    },
  );
}
