import 'package:material_ui/material_ui.dart' hide Thumb;

import '../core/format.dart';
import '../core/i18n.dart';
import '../core/icons.dart';
import '../core/theme.dart';
import '../data/jobs.dart';
import '../data/media.dart';
import '../features/sticker_result.dart';
import 'ui.dart';

/// A task from its start to its files.
class JobView extends StatelessWidget {
  const JobView(this.job, {super.key, this.original, this.onRetry, this.onEdit, this.onAgain});

  final Job job;

  /// Size of the file that went in, to say how much smaller the result is.
  final int? original;
  final VoidCallback? onRetry, onEdit, onAgain;

  static String words(Job job) {
    if (job.stopping) return t('tool.stopping');
    final percent = {'percent': (job.progress * 100).floor()};
    return switch (job.phase) {
      Phase.uploading => t('tool.uploading', percent),
      Phase.queued => t('tool.queued'),
      Phase.saving => t('tool.saving', percent),
      _ => t('tool.working', percent),
    };
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: job,
        builder: (context, _) {
          final playlist = job.playlist == null ? null : _PlaylistState(job.playlist!);
          if (job.running) return Column(crossAxisAlignment: CrossAxisAlignment.stretch, spacing: 14, children: [_running(context), ?playlist]);
          if (job.phase != Phase.done) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: 14,
              children: [
                if (job.error != null)
                  ErrorBox(job.error!, actions: [
                    if (onRetry != null) FilledButton(onPressed: onRetry, child: Text(t('app.retry'))),
                    if (onEdit != null) OutlinedButton(onPressed: onEdit, child: Text(t('tool.edit'))),
                  ]),
                // Videos that arrived before it stopped are already on the phone.
                if (job.files.isNotEmpty) SavedList(job.files),
                ?playlist,
              ],
            );
          }
          if (job.draft != null) return StickerResult(job.draft!, onAgain: onAgain, onEdit: onEdit);
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 14,
            children: [
              _finished(context),
              ?playlist,
              if (onEdit != null || onAgain != null)
                Row(
                  spacing: 10,
                  children: [
                    if (onEdit != null) Expanded(child: OutlinedButton(onPressed: onEdit, child: Text(t('tool.edit'), textAlign: TextAlign.center))),
                    if (onAgain != null) Expanded(child: OutlinedButton(onPressed: onAgain, child: Text(t('tool.again'), textAlign: TextAlign.center))),
                  ],
                ),
            ],
          );
        },
      );

  Widget _running(BuildContext context) => Panel(
        padding: const EdgeInsets.fromLTRB(20, 20, 20, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Semantics(liveRegion: job.progress == 0, child: Text(words(job), style: Txt.heading.copyWith(fontFeatures: const [FontFeature.tabularFigures()]))),
            const SizedBox(height: 14),
            LinearProgressIndicator(value: job.stopping || job.phase == Phase.queued || job.progress <= 0 ? null : job.progress),
            const SizedBox(height: 10),
            Row(
              children: [
                TextButton(onPressed: job.stopping ? null : job.cancel, style: TextButton.styleFrom(foregroundColor: context.tones.danger), child: Text(t('tool.stop'))),
                const Spacer(),
                TextButton(
                  // Already an answer to the question a page asks when it is left.
                  onPressed: () {
                    job.seen = false;
                    Navigator.pop(context);
                  },
                  child: Text(t('tool.keepGoing')),
                ),
              ],
            ),
          ],
        ),
      );

  Widget _finished(BuildContext context) {
    final c = context.tones;
    final one = job.files.length == 1 ? job.files.first : null;
    final less = one == null || original == null || original == 0 ? 0 : ((1 - one.size / original!) * 100).round();
    return Panel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 14,
        children: [
          Semantics(
            liveRegion: true,
            child: Row(
              children: [
                IconTile(I.check, color: c.success, background: c.successSoft),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(t('tool.done'), style: Txt.heading),
                      Text(less > 0 ? '${t('tool.doneHint')} ${t('tool.smaller', {'percent': less})}' : t('tool.doneHint'), style: Txt.small.copyWith(color: c.mutedFg)),
                    ],
                  ),
                ),
              ],
            ),
          ),
          SavedList(job.files),
          Row(
            spacing: 10,
            children: [
              if (one != null) Expanded(child: FilledButton.icon(onPressed: () => attempt(context, one.open), icon: const Icon(I.play), label: Text(t('tool.open')))),
              if (one != null)
                Expanded(child: OutlinedButton.icon(onPressed: () => attempt(context, () => Saved.share(job.files)), icon: const Icon(I.share2), label: Text(t('tool.share'))))
              else
                Expanded(child: FilledButton.icon(onPressed: () => attempt(context, () => Saved.share(job.files)), icon: const Icon(I.share2), label: Text(t('tool.share')))),
            ],
          ),
        ],
      ),
    );
  }
}

class SavedList extends StatelessWidget {
  const SavedList(this.files, {super.key});
  final List<Saved> files;

  @override
  Widget build(BuildContext context) => Column(
        children: [
          for (final f in files)
            InkWell(
              onTap: () => attempt(context, f.open),
              borderRadius: BorderRadius.circular(12),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: Row(
                  children: [
                    Thumb(uri: f.uri, kind: f.kind),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(f.name, maxLines: 2, overflow: TextOverflow.ellipsis, textDirection: TextDirection.ltr, textAlign: Directionality.of(context) == TextDirection.rtl ? TextAlign.right : TextAlign.left, style: Txt.label),
                          Text(Fmt.size(f.size), textDirection: TextDirection.ltr, style: Txt.small.copyWith(color: context.tones.mutedFg)),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
        ],
      );
}

class _PlaylistState extends StatelessWidget {
  const _PlaylistState(this.state);
  final Map<String, Object?> state;

  @override
  Widget build(BuildContext context) {
    final c = context.tones;
    final items = (state['items']! as List).cast<Map<String, Object?>>();
    final done = items.where((i) => i['status'] == 'done').length;
    return Panel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(t('playlist.progress', {'done': done, 'total': items.length}), style: Txt.label),
          const SizedBox(height: 6),
          for (final i in items)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: Row(
                children: [
                  switch (i['status']) {
                    'done' => Icon(I.circleCheck, size: 18, color: c.success),
                    'failed' => Icon(I.circleAlert, size: 18, color: c.danger),
                    'active' => const SizedBox.square(dimension: 18, child: CircularProgressIndicator(strokeWidth: 2)),
                    _ => Icon(I.ellipsisVertical, size: 18, color: c.mutedFg),
                  },
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('${i['index']}. ${i['title'] ?? t('playlist.untitled')}', maxLines: 1, overflow: TextOverflow.ellipsis, style: Txt.small),
                        if (i['error'] != null) Text(t('errors.${i18n.find('errors.${i['error']}.title') == null ? 'PROCESSING_FAILED' : i['error']}.title'), style: Txt.small.copyWith(color: c.danger)),
                      ],
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}
