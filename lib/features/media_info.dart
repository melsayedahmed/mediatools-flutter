import 'package:material_ui/material_ui.dart';

import '../core/format.dart';
import '../core/i18n.dart';
import '../core/theme.dart';
import '../data/media.dart';
import '../data/tools.dart';
import '../widgets/ui.dart';

/// What is inside a file.
class MediaInfoView extends StatelessWidget {
  const MediaInfoView(this.file, {super.key});
  final Media file;

  @override
  Widget build(BuildContext context) {
    final v = file.video, a = file.audio;
    String? kbps(Object? bits) => bits == null ? null : '${((bits as num) / 1000).round()} kbps';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 14,
      children: [
        _Section('general', {
          'container': Registry.label(file.format),
          'size': Fmt.size(file.size),
          if (file.duration != null) 'duration': Fmt.time(file.duration!, tenths: true),
          if (file.bitrate != null) 'bitrate': kbps(file.bitrate),
        }),
        if (v != null || file.still || file.format == 'gif')
          _Section('video', {
            'resolution': '${file.width}×${file.height}',
            if (v != null) 'codec': '${v['codec']}${v['hdr'] == true ? ' (HDR)' : ''}',
            if (v?['fps'] != null) 'fps': Fmt.number(v!['fps']! as num),
            if (v?['bitrate'] != null) 'bitrate': kbps(v!['bitrate']),
            if (v != null && v['rotation'] != 0) 'rotation': '${v['rotation']}°',
          }),
        if (a != null)
          _Section('audio', {
            'codec': a['codec'],
            'channels': '${a['channels'] ?? t('mediaInfo.unknown')}',
            if (a['sampleRate'] != null) 'sampleRate': '${Fmt.number((a['sampleRate']! as num) / 1000)} kHz',
            if (a['bitrate'] != null) 'bitrate': kbps(a['bitrate']),
          }),
      ],
    );
  }
}

class _Section extends StatelessWidget {
  const _Section(this.name, this.rows);
  final String name;
  final Map<String, Object?> rows;

  @override
  Widget build(BuildContext context) => Panel(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(t('mediaInfo.$name'), style: Txt.heading),
            const SizedBox(height: 6),
            for (final MapEntry(:key, :value) in rows.entries)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 7),
                child: Row(
                  children: [
                    Expanded(child: Text(t('mediaInfo.$key'), style: Txt.body.copyWith(color: context.tones.mutedFg))),
                    Text('$value', textDirection: TextDirection.ltr, style: Txt.label),
                  ],
                ),
              ),
          ],
        ),
      );
}
