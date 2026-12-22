import 'dart:async';

import 'package:material_ui/material_ui.dart' hide Thumb;

import '../core/format.dart';
import '../core/i18n.dart';
import '../core/icons.dart';
import '../core/theme.dart';
import '../data/jobs.dart';
import '../data/media.dart';
import '../widgets/ui.dart';

/// Everything the app has saved on this phone.
class FilesPage extends StatefulWidget {
  const FilesPage({super.key});

  @override
  State<FilesPage> createState() => _FilesPageState();
}

class _FilesPageState extends State<FilesPage> {
  List<Saved>? _files;
  String _kind = 'all';
  late final AppLifecycleListener _back;

  @override
  void initState() {
    super.initState();
    // Files can also be deleted from the gallery while the app is away.
    _back = AppLifecycleListener(onResume: _load);
    Jobs.saved.addListener(_load);
    unawaited(_load());
  }

  @override
  void dispose() {
    _back.dispose();
    Jobs.saved.removeListener(_load);
    super.dispose();
  }

  Future<void> _load() async {
    final files = await Saved.all();
    if (mounted) setState(() => _files = files);
  }

  Future<void> _delete(Saved f) async {
    if (!await confirm(context, title: t('files.deleteTitle'), text: t('files.deleteText', {'name': f.name}), yes: t('app.delete'), danger: true) || !mounted) return;
    await attempt(context, f.delete);
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    final files = _files;
    final kinds = {for (final f in files ?? const <Saved>[]) f.kind};
    if (_kind != 'all' && !kinds.contains(_kind)) _kind = 'all';
    final shown = [for (final f in files ?? const <Saved>[]) if (_kind == 'all' || f.kind == _kind) f];
    final side = ((MediaQuery.sizeOf(context).width - 640) / 2).clamp(16.0, double.infinity);
    return Scaffold(
      appBar: AppBar(title: Text(t('app.files'))),
      body: files == null
          ? const SizedBox.shrink()
          : files.isEmpty
              ? Empty(icon: I.folder, title: t('files.empty'), text: t('files.emptyText'))
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (kinds.length > 1)
                      SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        padding: EdgeInsets.fromLTRB(side, 4, side, 8),
                        child: Choices(
                          value: _kind,
                          options: [for (final k in const ['all', 'video', 'audio', 'image', 'text']) if (k == 'all' || kinds.contains(k)) (value: k, label: t('files.$k'))],
                          onChanged: (v) => setState(() => _kind = v),
                        ),
                      ),
                    Expanded(
                      child: RefreshIndicator(
                        onRefresh: _load,
                        child: ListView.builder(
                          padding: EdgeInsets.fromLTRB(side - 8, 0, side - 8, 20),
                          itemExtent: 60 + 24 * MediaQuery.textScalerOf(context).scale(1),
                          itemCount: shown.length,
                          itemBuilder: (context, i) => _row(shown[i]),
                        ),
                      ),
                    ),
                  ],
                ),
    );
  }

  Widget _row(Saved f) {
    final c = context.tones;
    return InkWell(
      key: ValueKey(f.uri),
      onTap: () => attempt(context, f.open),
      borderRadius: BorderRadius.circular(12),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8),
        child: Row(
          children: [
            Thumb(uri: f.uri, kind: f.kind),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(f.name, maxLines: 1, overflow: TextOverflow.ellipsis, textDirection: TextDirection.ltr, style: Txt.label),
                  Text(
                    [Fmt.size(f.size), if (f.duration != null && f.duration! > 0) Fmt.time(f.duration!), if (f.added != null) Fmt.date(f.added!)].join(' · '),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    textDirection: TextDirection.ltr,
                    style: Txt.small.copyWith(color: c.mutedFg),
                  ),
                ],
              ),
            ),
            IconButton(tooltip: t('tool.share'), onPressed: () => attempt(context, () => Saved.share([f])), icon: const Icon(I.share2, size: 20)),
            IconButton(tooltip: t('app.delete'), onPressed: () => _delete(f), icon: Icon(I.trash2, size: 20, color: c.mutedFg)),
          ],
        ),
      ),
    );
  }
}
