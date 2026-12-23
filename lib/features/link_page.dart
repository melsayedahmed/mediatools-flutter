import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../core/format.dart';
import '../core/i18n.dart';
import '../core/icons.dart';
import '../core/native.dart';
import '../core/settings.dart';
import '../core/theme.dart';
import '../data/jobs.dart';
import '../data/server.dart';
import '../data/tools.dart';
import '../data/youtube.dart';
import '../widgets/job_view.dart';
import '../widgets/ui.dart';
import 'server_needed.dart';

const _audio = ['mp3', 'm4a', 'wav', 'ogg', 'flac'];

/// The playlist a YouTube link names; mixes YouTube makes up on the spot can't be listed.
String? playlistOf(String url) {
  final u = Uri.parse(url);
  if (Registry.platformOf(url)?.platform.id != 'youtube') return null;
  final id = u.queryParameters['list'];
  return id == null || !RegExp(r'^[A-Za-z0-9_-]{10,80}$').hasMatch(id) || id.startsWith('RD') ? null : id;
}

/// What a link holds, in which qualities, and its download.
class LinkPage extends StatefulWidget {
  const LinkPage(this.url, {super.key});
  final String url;

  static Future<void> open(BuildContext context, String url) => Navigator.push(context, MaterialPageRoute<void>(builder: (_) => LinkPage(url)));

  @override
  State<LinkPage> createState() => _LinkPageState();
}

class _LinkPageState extends State<LinkPage> {
  Json? _link, _list;
  AppError? _error;
  Job? _job;
  int _item = 0;
  bool _sound = false;
  String? _format;
  String _audioFormat = 'mp3', _height = '';
  late bool _playlist = playlistOf(widget.url) != null && Uri.parse(widget.url).path == '/playlist';
  Set<String> _chosen = {};

  /// The phone asks YouTube itself; the server asks the others.
  late final bool _direct = _platform.id == 'youtube';

  /// Whether the link has been looked up. Not at first when that takes a server and there is none yet.
  late bool _asked = _direct || settings.server != null;

  Platform get _platform => Registry.platformOf(widget.url)!.platform;
  int get _most => _direct ? YouTube.mostAtOnce : Server.instance.config.value?['maxPlaylistItems'] as int? ?? 50;

  @override
  void initState() {
    super.initState();
    if (_asked) unawaited(_resolve());
  }

  Future<void> _resolve() async {
    setState(() {
      _error = null;
      _link = _list = null;
    });
    try {
      final found = _direct
          ? await (_playlist ? YouTube.playlist(playlistOf(widget.url)!) : YouTube.video(widget.url))
          : await Server.instance.post(_playlist ? '/links/playlist' : '/links/resolve', {'url': widget.url});
      if (!mounted) return;
      setState(() {
        if (_playlist) {
          _list = found;
          _chosen = {for (final e in _entries.where((e) => e['available'] == true).take(_most)) e['id']! as String};
        } else {
          _link = found;
          _sound = !_formats(false).any((f) => f['kind'] == 'video' || f['kind'] == 'image');
        }
      });
    } catch (e) {
      if (mounted) setState(() => _error = AppError.of(e));
    }
  }

  List<Json> get _items => (_link!['items']! as List).cast();
  List<Json> get _entries => (_list!['entries']! as List).cast();
  List<Json> get _all => (_items[_item]['formats']! as List).cast();
  bool get _hasSound => _all.any((f) => f['hasAudio'] != false && f['kind'] != 'image');

  List<Json> _formats(bool sound) {
    // The server lists the better of two equals first (no watermark, with sound); that order is kept.
    final ranked = [for (final (i, f) in _all.indexed) if (f['kind'] != 'audio') (i, f)]
      ..sort((a, b) {
        final byHeight = ((b.$2['height'] as num?) ?? 0).compareTo((a.$2['height'] as num?) ?? 0);
        return byHeight != 0 ? byHeight : a.$1.compareTo(b.$1);
      });
    final pictures = [for (final (_, f) in ranked) f];
    if (!sound || !_hasSound) return pictures;
    final audio = [for (final f in _all) if (f['kind'] == 'audio') f];
    return audio.isNotEmpty ? audio : [for (final f in pictures) if (f['hasAudio'] != false) f];
  }

  /// The one tapped, or the best a phone's screen can show that can be fetched.
  Json? _chosenOf(List<Json> list) {
    final most = _direct ? double.infinity : Server.instance.config.value?['maxLinkDownloadBytes'] as num? ?? double.infinity;
    bool fits(Json f) => (f['filesize'] as num? ?? 0) <= most;
    return list.where((f) => f['id'] == _format).firstOrNull ?? list.where((f) => fits(f) && (f['height'] as num? ?? 0) <= 1080).firstOrNull ?? list.where(fits).firstOrNull ?? list.firstOrNull;
  }

  void _run(Job job) {
    job.seen = true;
    job.addListener(() {
      if (job.phase == Phase.cancelled && job.files.isEmpty && mounted && _job == job) setState(() => _job = null);
    });
    setState(() => _job = job);
  }

  void _download() {
    final list = _formats(_sound);
    final chosen = _chosenOf(list)!;
    if (_direct) return _run(Jobs.youtube(_link!, chosen, sound: _sound && _hasSound ? _audioFormat : null));
    _run(Jobs.link(_link!['title'] as String? ?? _platform.name, {
      'url': widget.url,
      'itemIndex': _item,
      'formatId': chosen['id'],
      if (_sound && _hasSound) 'audioFormat': _audioFormat,
    }));
  }

  void _downloadList() {
    final title = _list!['title'] as String? ?? t('playlist.untitledList');
    final height = _sound || _height.isEmpty ? null : int.parse(_height);
    final sound = _sound ? _audioFormat : null;
    _run(_direct
        ? Jobs.youtubeList(title, [for (final e in _entries) if (_chosen.contains(e['id'])) e], height: height, sound: sound)
        : Jobs.playlist(title, {'url': widget.url, 'videoIds': _chosen.toList(), 'maxHeight': ?height, 'audioFormat': ?sound}));
  }

  @override
  Widget build(BuildContext context) {
    final job = _job;
    return ListenableBuilder(
      listenable: Listenable.merge([settings, job, Server.instance.config]),
      builder: (context, _) => PopScope(
        // Leaving doesn't stop a download: it goes on in the bar below the main screens.
        onPopInvokedWithResult: (popped, _) {
          if (popped && job != null && job.running) job.seen = false;
        },
        child: Scaffold(
          appBar: AppBar(title: Text(_platform.name)),
          body: PageBody(children: _body(job)),
        ),
      ),
    );
  }

  List<Widget> _body(Job? job) {
    if (!_direct) {
      if (settings.server == null) return const [ServerNeeded()];
      if (!Server.instance.isOn(_platform.id)) return [ErrorBox(const AppError('PLATFORM_DISABLED'))];
    }
    if (job != null) return [JobView(job, onRetry: () => setState(() => _job = null), onEdit: job.phase == Phase.done ? () => setState(() => _job = null) : null)];
    if (_error != null) {
      return [
        ErrorBox(_error!, actions: [FilledButton(onPressed: _resolve, child: Text(t('app.retry')))]),
      ];
    }
    if (_link == null && _list == null) {
      // The server was just added in the box above.
      if (!_asked) {
        _asked = true;
        WidgetsBinding.instance.addPostFrameCallback((_) => _resolve());
      }
      return [
        const SizedBox(height: 60),
        const Center(child: CircularProgressIndicator()),
        const SizedBox(height: 16),
        Text(t('downloader.fetching'), textAlign: TextAlign.center, style: Txt.body.copyWith(color: context.tones.mutedFg)),
      ];
    }
    return _playlist ? _listBody() : _linkBody();
  }

  Widget _head(Json of, List<String> badges) {
    final picture = of['thumbnail'] as String?;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (picture != null)
          Padding(
            padding: const EdgeInsets.only(bottom: 14),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(16),
              child: AspectRatio(
                aspectRatio: 16 / 9,
                child: ColoredBox(
                  color: Colors.black,
                  child: Image.network(_direct ? picture : Server.instance.fileUrl(picture), fit: BoxFit.contain, cacheWidth: 1080, excludeFromSemantics: true, errorBuilder: (_, _, _) => const SizedBox.shrink()),
                ),
              ),
            ),
          ),
        Wrap(spacing: 6, runSpacing: 6, children: [for (final b in badges) Badge2(b)]),
        if (of['title'] != null) Padding(padding: const EdgeInsets.only(top: 8), child: Text(of['title']! as String, maxLines: 3, overflow: TextOverflow.ellipsis, style: Txt.heading)),
        if (of['author'] != null) Text(t('downloader.by', {'author': of['author']!}), style: Txt.small.copyWith(color: context.tones.mutedFg)),
      ],
    );
  }

  Widget _kind() => Choices(
        value: _sound ? 'audio' : 'video',
        options: [(value: 'video', label: t('downloader.video')), (value: 'audio', label: t('downloader.audio'))],
        onChanged: (v) => setState(() {
          _sound = v == 'audio';
          _format = null;
        }),
      );

  Widget _audioFormats() => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 8,
        children: [
          Text(t('downloader.audioFormat'), style: Txt.label),
          Choices(value: _audioFormat, options: [for (final f in _audio) (value: f, label: f.toUpperCase())], onChanged: (v) => setState(() => _audioFormat = v)),
        ],
      );

  List<Widget> _linkBody() {
    final c = context.tones;
    final link = _link!;
    final list = _formats(_sound);
    final pictures = _all.every((f) => f['kind'] == 'image');
    final selected = _chosenOf(list);
    return [
      _head(link, [
        t('contentTypes.${link['contentType']}'),
        if (link['duration'] != null) Fmt.time((link['duration']! as num).toDouble()),
        if (_items.length > 1) t('downloader.items', {'count': _items.length}),
      ]),
      if (playlistOf(widget.url) != null)
        Padding(
          padding: const EdgeInsets.only(top: 14),
          child: Panel(
            padding: const EdgeInsetsDirectional.fromSTEB(14, 6, 6, 6),
            child: Row(
              children: [
                Icon(I.listVideo, size: 20, color: c.primary),
                const SizedBox(width: 10),
                Expanded(child: Text(t('playlist.offer'), style: Txt.small)),
                TextButton(
                  onPressed: () {
                    _playlist = true;
                    unawaited(_resolve());
                  },
                  child: Text(t('playlist.offerAction')),
                ),
              ],
            ),
          ),
        ),
      if (_items.length > 1)
        Padding(
          padding: const EdgeInsets.only(top: 16),
          child: SizedBox(
            height: 76,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              itemCount: _items.length,
              separatorBuilder: (_, _) => const SizedBox(width: 8),
              itemBuilder: (context, i) => Semantics(
                container: true,
                selected: i == _item,
                button: true,
                label: t('downloader.item', {'index': i + 1}),
                child: InkWell(
                  onTap: () => setState(() {
                    _item = i;
                    _format = null;
                    if (!_hasSound) _sound = false;
                  }),
                  child: Container(
                    width: 76,
                    clipBehavior: Clip.antiAlias,
                    decoration: BoxDecoration(color: c.muted, borderRadius: BorderRadius.circular(12)),
                    foregroundDecoration: BoxDecoration(borderRadius: BorderRadius.circular(12), border: Border.all(width: 2.5, color: i == _item ? c.primary : Colors.transparent)),
                    child: _items[i]['thumbnail'] == null
                        ? Center(child: Text('${i + 1}', style: Txt.label))
                        : Image.network(Server.instance.fileUrl(_items[i]['thumbnail']! as String), fit: BoxFit.cover, cacheWidth: 228, excludeFromSemantics: true, errorBuilder: (_, _, _) => Center(child: Text('${i + 1}', style: Txt.label))),
                  ),
                ),
              ),
            ),
          ),
        ),
      const SizedBox(height: 18),
      if (!pictures && _hasSound) ...[_kind(), const SizedBox(height: 18)],
      if (_sound && _hasSound) ...[_audioFormats(), const SizedBox(height: 18)],
      Text(t('downloader.chooseQuality'), style: Txt.label),
      const SizedBox(height: 8),
      for (final f in list)
        Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: Semantics(
            container: true,
            selected: f == selected,
            inMutuallyExclusiveGroup: true,
            child: Panel(
              color: f == selected ? c.primarySoft : null,
              line: f == selected ? c.primary : c.borderStrong,
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
              onTap: () => setState(() => _format = f['id']! as String),
              child: Row(
                children: [
                  Expanded(child: Text(f['label']! as String, style: Txt.label.copyWith(fontSize: 15))),
                  Text(
                    [
                      (f['ext']! as String).toUpperCase(),
                      if (f['filesize'] != null) Fmt.size(f['filesize']! as num),
                      if (f['kind'] == 'video' && f['hasAudio'] == false) t('downloader.noAudio'),
                      if (f['watermarked'] == true) t('downloader.watermarked'),
                    ].join(' · '),
                    style: Txt.small.copyWith(color: c.mutedFg),
                  ),
                ],
              ),
            ),
          ),
        ),
      const SizedBox(height: 10),
      FilledButton.icon(onPressed: selected == null ? null : _download, icon: const Icon(I.download), label: Text(t('downloader.download'))),
      const SizedBox(height: 14),
      Note(t('downloader.respect')),
    ];
  }

  List<Widget> _listBody() {
    final c = context.tones;
    final list = _list!;
    final total = list['total']! as int;
    final free = [for (final e in _entries) if (e['available'] == true) e['id']! as String];
    return [
      _head(list, [t('contentTypes.playlist'), t('playlist.videos', {'count': total})]),
      const SizedBox(height: 18),
      _kind(),
      const SizedBox(height: 18),
      if (_sound)
        _audioFormats()
      else ...[
        Text(t('playlist.quality'), style: Txt.label),
        const SizedBox(height: 8),
        Dropdown(title: t('playlist.quality'), value: _height, options: [(value: '', label: t('playlist.best')), for (final h in Registry.heights) (value: '$h', label: '${h}p')], onChanged: (v) => setState(() => _height = v)),
        const SizedBox(height: 6),
        Text(t('playlist.qualityHint'), style: Txt.small.copyWith(color: c.mutedFg)),
      ],
      const SizedBox(height: 18),
      FilledButton.icon(onPressed: _chosen.isEmpty ? null : _downloadList, icon: const Icon(I.download), label: Text(_chosen.isEmpty ? t('playlist.selected', {'count': 0}) : t('playlist.download', {'count': _chosen.length}))),
      const SizedBox(height: 10),
      Row(
        children: [
          Expanded(child: Text(t('playlist.selected', {'count': _chosen.length}), style: Txt.small.copyWith(color: c.mutedFg))),
          TextButton(onPressed: () => setState(() => _chosen = _chosen.isEmpty ? free.take(_most).toSet() : {}), child: Text(t(_chosen.isEmpty ? 'playlist.selectAll' : 'playlist.selectNone'))),
        ],
      ),
      if (free.length > _most) Note(t('playlist.limit', {'max': _most})),
      if (total > _entries.length) Note(t('playlist.listedOnly', {'count': _entries.length})),
      for (final e in _entries)
        MergeSemantics(
          child: ListTile(
            contentPadding: EdgeInsets.zero,
            enabled: e['available'] == true,
            onTap: e['available'] == true ? () => _toggle(e['id']! as String) : null,
            leading: Checkbox(value: _chosen.contains(e['id']), onChanged: e['available'] == true ? (_) => _toggle(e['id']! as String) : null),
            title: Text('${e['index']}. ${e['title'] ?? t('playlist.untitled')}', maxLines: 2, overflow: TextOverflow.ellipsis, style: Txt.small),
            trailing: Text(e['available'] != true ? t('playlist.unavailable') : (e['duration'] == null ? '' : Fmt.time((e['duration']! as num).toDouble())), style: Txt.small.copyWith(color: c.mutedFg)),
          ),
        ),
    ];
  }

  void _toggle(String id) => setState(() {
        if (!_chosen.remove(id)) {
          if (_chosen.length < _most) {
            _chosen.add(id);
          } else {
            say(context, t('playlist.limit', {'max': _most}));
          }
        }
      });
}
