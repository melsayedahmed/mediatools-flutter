import 'dart:async';
import 'dart:math';

import 'package:material_ui/material_ui.dart' hide Thumb;

import '../core/format.dart';
import '../core/i18n.dart';
import '../core/icons.dart';
import '../core/native.dart';
import '../core/theme.dart';
import '../data/media.dart';
import 'ui.dart';

/// Plays the chosen files one after another, as one timeline.
class PreviewController extends ChangeNotifier {
  PreviewController(this.clips) {
    _events = Native.of('player').listen(_heard);
  }

  final List<Media> clips;
  late final StreamSubscription<Object?> _events;

  int _at = 0;
  int? _texture;
  int turn = 0;
  double aspect = 16 / 9;
  bool playing = false, failed = false, _sized = false, _closed = false;
  double _within = 0;
  Timer? _seeking;
  double? _target;
  Future<void> _line = Future.value();

  int? get texture => _sized ? _texture : null;
  Media get clip => clips[_at];
  bool get plays => clips.any((c) => c.video != null || c.audio != null);
  double get length => clips.fold(0, (sum, c) => sum + (c.duration ?? 0));
  double _start(int index) => clips.take(index).fold(0, (sum, c) => sum + (c.duration ?? 0));

  /// Seconds from the start of the first file.
  double get position => _target ?? _start(_at) + _within;

  Future<void> open([int index = 0, bool play = false]) => _line = _line.then((_) async {
        if (_closed || !plays) return;
        _at = index;
        _sized = failed = false;
        _within = 0;
        try {
          _texture = await Native.call<int>('playerOpen', {'uri': clip.uri, 'play': play});
        } on AppError {
          failed = true;
        }
        if (_closed) return _close();
        notifyListeners();
      });

  Future<void> _close() async {
    final id = _texture;
    _texture = null;
    if (id != null) await Native.call<void>('playerClose', {'id': id});
  }

  void _heard(Map<Object?, Object?> e) {
    if (e['id'] != _texture) return;
    if (e['error'] != null) {
      failed = true;
    } else if (e['width'] case final double width) {
      turn = e['turn']! as int;
      aspect = width / (e['height']! as double);
      _sized = true;
    } else {
      playing = e['playing'] == true;
      _within = e['position']! as double;
      if (e['ended'] == true && _at + 1 < clips.length && _target == null) {
        unawaited(open(_at + 1, true));
        return;
      }
    }
    notifyListeners();
  }

  void toggle() {
    if (_texture == null) return;
    if (!playing && clips.length > 1 && position >= length - 0.05) {
      unawaited(open(0, true));
    } else {
      Native.call<void>('playerPlay', {'id': _texture, 'on': !playing});
    }
  }

  void pause() {
    if (playing) Native.call<void>('playerPlay', {'id': _texture, 'on': false});
  }

  /// Fingers move faster than video can seek, so only the latest place counts.
  void seek(double to) {
    _target = to.clamp(0, length);
    notifyListeners();
    _seeking ??= Timer(const Duration(milliseconds: 70), () async {
      _seeking = null;
      final goal = _target;
      if (goal == null || _closed) return;
      var index = 0;
      while (index + 1 < clips.length && goal >= _start(index + 1)) {
        index++;
      }
      if (index != _at) await open(index, playing);
      if (_closed || _texture == null) return;
      await Native.call<void>('playerSeek', {'id': _texture, 'to': goal - _start(_at)});
      if (_target == goal) {
        _within = goal - _start(_at);
        _target = null;
      } else if (!_closed) {
        seek(_target!);
      }
    });
  }

  @override
  void dispose() {
    _closed = true;
    _seeking?.cancel();
    _events.cancel();
    unawaited(_close());
    super.dispose();
  }
}

/// The picture and its controls.
class PreviewBox extends StatelessWidget {
  const PreviewBox(this.controller, {super.key, this.frame});

  final PreviewController controller;

  /// The part of the picture that will be kept, as fractions of it.
  final Rect? frame;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: controller,
        builder: (context, _) {
          final c = context.tones;
          final clip = controller.clip;
          final texture = controller.texture;
          final aspect = texture != null ? controller.aspect : (clip.width > 0 && clip.height > 0 ? clip.width / clip.height : 16 / 9);
          final tall = MediaQuery.sizeOf(context).height * 0.42;
          return Column(
            children: [
              if (clip.hasPicture)
                LayoutBuilder(
                  builder: (context, box) => Container(
                    height: min(tall, box.maxWidth / aspect),
                    alignment: Alignment.center,
                    decoration: BoxDecoration(color: Colors.black, borderRadius: BorderRadius.circular(16)),
                    clipBehavior: Clip.antiAlias,
                    child: AspectRatio(
                      aspectRatio: aspect,
                      child: Stack(
                        fit: StackFit.expand,
                        children: [
                          if (texture != null)
                            RotatedBox(quarterTurns: controller.turn ~/ 90, child: Texture(textureId: texture))
                          else
                            LayoutBuilder(builder: (context, box) => Thumb(uri: clip.uri, kind: clip.kind, size: box.maxHeight, width: box.maxWidth, fit: BoxFit.contain)),
                          if (frame != null) CustomPaint(painter: _FramePainter(frame!)),
                        ],
                      ),
                    ),
                  ),
                ),
              if (controller.plays && !controller.failed)
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Row(
                    children: [
                      IconButton(tooltip: t(controller.playing ? 'app.pause' : 'app.play'), onPressed: controller.toggle, icon: Icon(controller.playing ? I.pause : I.play)),
                      // Time runs left to right in both languages, like the players people know.
                      Expanded(
                        child: Directionality(
                          textDirection: TextDirection.ltr,
                          child: Slider(
                            value: controller.length > 0 ? (controller.position / controller.length).clamp(0, 1) : 0,
                            semanticFormatterCallback: (v) => Fmt.time(v * controller.length),
                            onChanged: controller.length > 0 ? (v) => controller.seek(v * controller.length) : null,
                          ),
                        ),
                      ),
                      Text('${Fmt.time(controller.position)} / ${Fmt.time(controller.length)}', textDirection: TextDirection.ltr, style: Txt.small.copyWith(color: c.mutedFg, fontFeatures: const [FontFeature.tabularFigures()])),
                      const SizedBox(width: 6),
                    ],
                  ),
                ),
            ],
          );
        },
      );
}



/// Darkens what will be cut away.
class _FramePainter extends CustomPainter {
  const _FramePainter(this.frame);
  final Rect frame;

  @override
  void paint(Canvas canvas, Size size) {
    final all = Offset.zero & size;
    final kept = Rect.fromLTRB(frame.left * size.width, frame.top * size.height, frame.right * size.width, frame.bottom * size.height);
    canvas
      ..drawPath(Path.combine(PathOperation.difference, Path()..addRect(all), Path()..addRect(kept)), Paint()..color = const Color(0xB3000000))
      ..drawRect(
          kept.deflate(1),
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 2
            ..color = Colors.white);
  }

  @override
  bool shouldRepaint(_FramePainter old) => old.frame != frame;
}
