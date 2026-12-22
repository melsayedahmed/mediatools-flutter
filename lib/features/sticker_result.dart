import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../core/format.dart';
import '../core/i18n.dart';
import '../core/icons.dart';
import '../core/native.dart';
import '../core/theme.dart';
import '../data/jobs.dart';
import '../data/stickers.dart';
import '../widgets/ui.dart';

/// A finished sticker: look at it, hear it, and send it to WhatsApp.
class StickerResult extends StatefulWidget {
  const StickerResult(this.draft, {super.key, this.onAgain, this.onEdit});

  final Draft draft;
  final VoidCallback? onAgain, onEdit;

  @override
  State<StickerResult> createState() => _StickerResultState();
}

class _StickerResultState extends State<StickerResult> {
  static const _new = '';

  List<Pack> _packs = const [];
  String _pack = _new, _emoji = stickerEmoji.first;
  late String _name = t(widget.draft.moving ? 'pack.defaultMoving' : 'pack.defaultName');
  bool _busy = false, _added = false, _sent = false;
  AppError? _error;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    final packs = [for (final p in await Pack.all()) if (p.moving == widget.draft.moving) p];
    if (!mounted) return;
    setState(() {
      _packs = packs;
      if (!_added) _pack = packs.where((p) => p.items.length < Pack.most).firstOrNull?.id ?? _new;
    });
  }

  Pack? get _chosen => _packs.where((p) => p.id == _pack).firstOrNull;

  Future<void> _go({required bool send}) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      if (!_added) {
        final d = widget.draft;
        _pack = await Pack.add(pack: _pack == _new ? null : _pack, name: _name, sticker: d.path, sound: d.sound, moving: d.moving, emoji: _emoji);
        _added = true;
        await _load();
      }
      if (send) _sent = await Pack.send(_pack);
    } catch (e) {
      _error = AppError.of(e);
    }
    if (mounted) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) {
    final c = context.tones;
    final d = widget.draft;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 14,
      children: [
        Panel(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 16,
            children: [
              StickerStage(path: d.path, sound: d.sound),
              Column(
                spacing: 2,
                children: [
                  Text(t('pack.ready'), style: Txt.heading),
                  Text('${t(d.sound != null ? 'pack.withSound' : d.moving ? 'pack.moving' : 'pack.still')} · ${Fmt.ltr(Fmt.size(d.size))}', style: Txt.small.copyWith(color: c.mutedFg)),
                ],
              ),
              if (!_added) ...[
                Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  spacing: 8,
                  children: [
                    Text(t('pack.addTo'), style: Txt.label),
                    Dropdown(
                      title: t('pack.addTo'),
                      value: _pack,
                      options: [
                        for (final p in _packs) if (p.items.length < Pack.most) (value: p.id, label: '${p.name} · ${t('pack.count', {'count': p.items.length})}'),
                        (value: _new, label: t('pack.newPack')),
                      ],
                      onChanged: (v) => setState(() => _pack = v),
                    ),
                    if (_pack == _new)
                      TextFormField(
                        initialValue: _name,
                        maxLength: 60,
                        decoration: InputDecoration(hintText: t('pack.packName'), counterText: ''),
                        onChanged: (v) => _name = v.trim().isEmpty ? t(d.moving ? 'pack.defaultMoving' : 'pack.defaultName') : v.trim(),
                      ),
                  ],
                ),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  spacing: 8,
                  children: [
                    Text(t('pack.emoji'), style: Txt.label),
                    SizedBox(
                      height: 48,
                      child: ListView(
                        scrollDirection: Axis.horizontal,
                        children: [
                          for (final e in stickerEmoji)
                            Semantics(
                              container: true,
                              selected: e == _emoji,
                              button: true,
                              child: InkWell(
                                onTap: () => setState(() => _emoji = e),
                                borderRadius: BorderRadius.circular(12),
                                child: Container(
                                  width: 48,
                                  alignment: Alignment.center,
                                  decoration: BoxDecoration(color: e == _emoji ? c.primarySoft : null, borderRadius: BorderRadius.circular(12), border: e == _emoji ? Border.all(color: c.primary) : null),
                                  child: Text(e, style: const TextStyle(fontSize: 24, height: 1.2)),
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ],
                ),
              ] else
                Semantics(
                  liveRegion: true,
                  child: Row(
                    children: [
                      Icon(I.circleCheck, size: 20, color: c.success),
                      const SizedBox(width: 10),
                      Expanded(child: Text(_sent ? t('pack.sentNow') : '${t('pack.added')}: ${_chosen?.name ?? _name}', style: Txt.label)),
                    ],
                  ),
                ),
              if (_error != null) ErrorBox(_error!),
              if (!_sent)
                FilledButton.icon(
                  onPressed: _busy ? null : () => _go(send: true),
                  icon: _busy ? const SizedBox.square(dimension: 18, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(I.messageCircle),
                  label: Text(t('pack.send')),
                ),
              Row(
                spacing: 10,
                children: [
                  if (!_added) Expanded(child: OutlinedButton(onPressed: _busy ? null : () => _go(send: false), child: Text(t('pack.addTo'), textAlign: TextAlign.center))),
                  Expanded(child: OutlinedButton(onPressed: () => saveSticker(context, d.path, d.name), child: Text(t('pack.saveImage'), textAlign: TextAlign.center))),
                ],
              ),
              if ((_chosen?.items.length ?? 0) + (_added ? 0 : 1) < Pack.least) Note(t('pack.fill')),
              if (d.sound != null) Note(t('pack.soundNote'), icon: I.volume2),
            ],
          ),
        ),
        if (widget.onAgain != null || widget.onEdit != null)
          Row(
            spacing: 10,
            children: [
              if (widget.onEdit != null) Expanded(child: OutlinedButton(onPressed: widget.onEdit, child: Text(t('tool.edit'), textAlign: TextAlign.center))),
              if (widget.onAgain != null) Expanded(child: OutlinedButton(onPressed: widget.onAgain, child: Text(t('pack.make'), textAlign: TextAlign.center))),
            ],
          ),
      ],
    );
  }
}

Future<void> saveSticker(BuildContext context, String path, String name) => attempt(context, () async {
      await Native.call<void>('stickerSave', {'path': path, 'name': name});
      Jobs.saved.value++;
      if (context.mounted) say(context, t('pack.savedImage'));
    });

/// The sticker as WhatsApp shows it; a tap plays its sound.
class StickerStage extends StatefulWidget {
  const StickerStage({super.key, required this.path, this.sound, this.size = 200});

  final String path;
  final String? sound;
  final double size;

  @override
  State<StickerStage> createState() => _StickerStageState();
}

class _StickerStageState extends State<StickerStage> {
  int? _player;
  bool _opening = false;

  Future<void> _play() async {
    if (_opening) return;
    _opening = true;
    try {
      await _stop();
      final id = await Native.call<int>('playerOpen', {'uri': widget.sound, 'play': true});
      if (mounted) {
        _player = id;
      } else {
        await Native.call<void>('playerClose', {'id': id});
      }
    } finally {
      _opening = false;
    }
  }

  Future<void> _stop() async {
    final id = _player;
    _player = null;
    if (id != null) await Native.call<void>('playerClose', {'id': id});
  }

  @override
  void dispose() {
    unawaited(_stop());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.tones;
    final picture = Image.file(File(widget.path), width: widget.size, height: widget.size, cacheWidth: (widget.size * MediaQuery.devicePixelRatioOf(context)).round().clamp(1, 512), gaplessPlayback: true, excludeFromSemantics: true);
    return Center(
      child: Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(color: c.muted, borderRadius: BorderRadius.circular(20)),
        child: widget.sound == null
            ? picture
            : Semantics(
                container: true,
                button: true,
                label: t('pack.sound'),
                child: GestureDetector(
                  onTap: () => attempt(context, _play),
                  child: Stack(
                    alignment: AlignmentDirectional.bottomEnd,
                    children: [
                      picture,
                      Container(padding: const EdgeInsets.all(8), decoration: BoxDecoration(color: c.surface, shape: BoxShape.circle, border: Border.all(color: c.border)), child: Icon(I.volume2, size: 18, color: c.primary)),
                    ],
                  ),
                ),
              ),
      ),
    );
  }
}
