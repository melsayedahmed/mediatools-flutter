import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../core/i18n.dart';
import '../core/icons.dart';
import '../core/theme.dart';
import '../data/stickers.dart';
import '../data/tools.dart';
import '../widgets/ui.dart';
import 'sticker_result.dart';
import 'tool_page.dart';

/// The user's sticker packs.
class StickersPage extends StatefulWidget {
  const StickersPage({super.key});

  @override
  State<StickersPage> createState() => _StickersPageState();
}

class _StickersPageState extends State<StickersPage> {
  List<Pack>? _packs;
  String? _sending;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Shown again after being on another screen: a sticker may have been added.
    if (TickerMode.valuesOf(context).enabled && _packs != null) unawaited(_load());
  }

  Future<void> _load() async {
    final packs = await Pack.all();
    if (mounted) setState(() => _packs = packs);
  }

  Future<void> _make() async {
    await ToolPage.open(context, Registry.tool('sticker-maker'));
    await _load();
  }

  Future<void> _send(Pack p) async {
    setState(() => _sending = p.id);
    await attempt(context, () async {
      if (await Pack.send(p.id) && mounted) say(context, t('pack.sentNow'));
    });
    _sending = null;
    await _load();
  }

  Future<void> _rename(Pack p) async {
    final name = await askText(context, title: t('pack.packName'), initial: p.name);
    if (name == null || name.isEmpty || !mounted) return;
    await attempt(context, () => p.rename(name));
    await _load();
  }

  Future<void> _delete(Pack p) async {
    if (!await confirm(context, title: t('pack.deletePack'), text: t('pack.deletePackText'), yes: t('app.delete'), danger: true) || !mounted) return;
    await attempt(context, p.delete);
    await _load();
  }

  Future<void> _look(Pack p, Sticker s) => sheet<void>(
        context,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 4),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 16,
            children: [
              StickerStage(path: s.path, sound: s.sound),
              Row(
                spacing: 10,
                children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: () {
                        Navigator.pop(context);
                        saveSticker(context, s.path, p.name);
                      },
                      icon: const Icon(I.download),
                      label: Text(t('pack.saveImage')),
                    ),
                  ),
                  Expanded(
                    child: OutlinedButton.icon(
                      style: OutlinedButton.styleFrom(foregroundColor: context.tones.danger),
                      onPressed: () async {
                        Navigator.pop(context);
                        await attempt(context, () => p.remove(s));
                        await _load();
                      },
                      icon: const Icon(I.trash2),
                      label: Text(t('pack.removeSticker')),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final packs = _packs;
    return Scaffold(
      appBar: AppBar(
        title: Text(t('app.stickers')),
        actions: [
          if (packs != null && packs.isNotEmpty) Padding(padding: const EdgeInsetsDirectional.only(end: 8), child: TextButton.icon(onPressed: _make, icon: const Icon(I.plus), label: Text(t('pack.make')))),
        ],
      ),
      body: packs == null
          ? const SizedBox.shrink()
          : packs.isEmpty
              ? Empty(icon: I.sticker, title: t('pack.empty'), text: t('pack.emptyText'), action: FilledButton.icon(onPressed: _make, icon: const Icon(I.plus), label: Text(t('pack.make'))))
              : PageBody(
                  children: [
                    for (final p in packs) Padding(key: ValueKey(p.id), padding: const EdgeInsets.only(bottom: 14), child: _pack(p)),
                  ],
                ),
    );
  }

  Widget _pack(Pack p) {
    final c = context.tones;
    return Panel(
      padding: const EdgeInsetsDirectional.fromSTEB(16, 8, 8, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(p.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: Txt.heading),
                    Text([t('pack.count', {'count': p.items.length}), if (p.moving) t('pack.moving'), if (p.added) t('pack.sent')].join(' · '), style: Txt.small.copyWith(color: c.mutedFg)),
                  ],
                ),
              ),
              PopupMenuButton<void>(
                tooltip: t('app.more'),
                icon: const Icon(I.ellipsisVertical),
                itemBuilder: (_) => [
                  PopupMenuItem(onTap: () => _rename(p), child: Text(t('app.rename'))),
                  PopupMenuItem(onTap: () => _delete(p), child: Text(t('pack.deletePack'), style: TextStyle(color: c.danger))),
                ],
              ),
            ],
          ),
          const SizedBox(height: 10),
          Padding(
            padding: const EdgeInsetsDirectional.only(end: 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: 12,
              children: [
                // Stickers stand still here: thirty moving at once would only drain the battery.
                TickerMode(
                  enabled: false,
                  child: Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final s in p.items)
                        Semantics(
                          container: true,
                          button: true,
                          label: s.emoji,
                          child: InkWell(
                            onTap: () => _look(p, s),
                            borderRadius: BorderRadius.circular(12),
                            child: Container(
                              width: 72,
                              height: 72,
                              padding: const EdgeInsets.all(6),
                              decoration: BoxDecoration(color: c.muted, borderRadius: BorderRadius.circular(12)),
                              child: Image.file(File(s.path), cacheWidth: 180, excludeFromSemantics: true),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
                if (p.items.length < Pack.least) Note(t('pack.fill')),
                FilledButton.icon(
                  onPressed: _sending != null ? null : () => _send(p),
                  icon: const Icon(I.messageCircle),
                  label: Text(t(p.added ? 'pack.update' : 'pack.send')),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
