import 'dart:async';
import 'dart:math';

import 'package:material_ui/material_ui.dart' hide Thumb;

import '../core/format.dart';
import '../core/i18n.dart';
import '../core/icons.dart';
import '../core/native.dart';
import '../core/settings.dart';
import '../core/theme.dart';
import '../data/jobs.dart';
import '../data/media.dart';
import '../data/server.dart';
import '../data/tools.dart';
import '../widgets/form.dart';
import '../widgets/job_view.dart';
import '../widgets/player.dart';
import '../widgets/ui.dart';
import 'media_info.dart';
import 'server_needed.dart';

/// One tool, from choosing a file to its result.
class ToolPage extends StatefulWidget {
  const ToolPage(this.tool, {super.key, this.files = const []});

  final Tool tool;

  /// What another app shared.
  final List<Media> files;

  static Future<void> open(BuildContext context, Tool tool, [List<Media> files = const []]) => Navigator.push(context, MaterialPageRoute<void>(builder: (_) => ToolPage(tool, files: files)));

  @override
  State<ToolPage> createState() => _ToolPageState();
}

class _ToolPageState extends State<ToolPage> {
  final _scroll = ScrollController();
  final _name = TextEditingController();
  late Values _values = tool.defaults;
  List<Media> _files = const [];
  PreviewController? _preview;
  ({String field, String issue})? _problem;
  AppError? _error;
  Job? _job;
  bool _reading = false;

  Tool get tool => widget.tool;
  bool get _text => tool.kinds.contains('text');
  bool get _gallery => tool.kinds.contains('video') || tool.kinds.contains('image');
  double get _length => _files.fold(0, (sum, f) => sum + (f.duration ?? 0));

  @override
  void initState() {
    super.initState();
    if (widget.files.isNotEmpty) unawaited(_take(widget.files));
  }

  @override
  void dispose() {
    _preview?.dispose();
    _scroll.dispose();
    _name.dispose();
    super.dispose();
  }

  // ── Files ─────────────────────────────────────────────────────────────

  Future<void> _pick({required bool gallery}) => attempt(context, () async {
        final found = await Media.pick(tool.kinds, many: tool.maxFiles > 1, gallery: gallery);
        if (found.isNotEmpty && mounted) await _take([..._files, ...found]);
      });

  Future<void> _take(List<Media> files) async {
    setState(() {
      _reading = true;
      _error = null;
    });
    AppError? error;
    final good = <Media>[];
    for (final f in files) {
      try {
        if (f.format.isEmpty) await f.inspect();
        if (!tool.formats.contains(f.format)) throw const AppError('UNSUPPORTED_FORMAT');
        good.add(f);
      } catch (e) {
        error = AppError.of(e);
      }
    }
    if (good.length > tool.maxFiles) {
      error = const AppError('TOO_MANY_FILES');
      good.removeRange(tool.maxFiles, good.length);
    }
    if (!mounted) return;
    _error = error;
    _reading = false;
    _arrange(good);
  }

  /// Show these files in this order, with times that fit them.
  void _arrange(List<Media> files) {
    final before = _length;
    final old = _preview;
    _files = files;
    _preview = files.isEmpty || _text ? null : PreviewController(files);
    unawaited(_preview?.open());
    final length = (_length * 100).floor() / 100;
    if (length > 0) {
      for (final f in tool.fields) {
        final v = switch (_values[f.key]) { final num n => n.toDouble(), _ => 0.0 };
        if (f.type == 'time') {
          // An end that was at the end stays there when files are added.
          final untouched = f.role == 'end' && (before == 0 || (v - before).abs() < 0.02);
          _values[f.key] = untouched ? length : min(v, length);
        } else if (f.key == 'duration') {
          _values[f.key] = max(f.min, min(v, (length * 10).floor() / 10));
        }
      }
    }
    _problem = null;
    setState(() {});
    // The page still draws with the old one until this frame is done.
    WidgetsBinding.instance.addPostFrameCallback((_) => old?.dispose());
  }

  void _move(int from, int to) => _arrange([..._files]..insert(to, _files[from])..removeAt(from < to ? from : from + 1));

  // ── Running ───────────────────────────────────────────────────────────

  void _start() {
    FocusScope.of(context).unfocus();
    final name = _name.text.trim();
    final problem = RegExp(r'[\\/:*?"<>|\x00-\x1f]').hasMatch(name) ? (field: 'name', issue: 'invalidFilename') : tool.check(tool.clean(_values), _files.length);
    if (problem != null) {
      setState(() => _problem = problem);
      if (problem.field == '_') say(context, t('validation.${problem.issue}'));
      return;
    }
    if (tool.needsServer(_values) && settings.server == null) {
      unawaited(sheet<void>(context, child: const Padding(padding: EdgeInsets.fromLTRB(16, 0, 16, 8), child: ServerNeeded())));
      return;
    }
    _preview?.pause();
    final job = Jobs.tool(tool, _files, {..._values}, name.isEmpty ? null : name)..seen = true;
    job.addListener(() {
      // Stopped on purpose: back to the form.
      if (job.phase == Phase.cancelled && mounted && _job == job) setState(() => _job = null);
    });
    setState(() => _job = job);
    if (_scroll.hasClients) _scroll.jumpTo(0);
  }

  void _reset() {
    setState(() {
      _job = null;
      _values = tool.defaults;
      _name.clear();
      _error = null;
    });
    _arrange(const []);
  }

  Future<void> _leave() async {
    final job = _job!;
    final nav = Navigator.of(context);
    final go = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(t('tool.leaveTitle')),
        content: Text(t('tool.leaveText')),
        actions: [
          TextButton(style: TextButton.styleFrom(foregroundColor: context.tones.danger), onPressed: () => Navigator.pop(context, false), child: Text(t('tool.stop'))),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: Text(t('tool.keepGoing'))),
        ],
      ),
    );
    // It can end while the question is open; then the result is what they want to see.
    if (go == null || !job.running) return;
    if (go) {
      job.seen = false;
    } else {
      job.cancel();
    }
    nav.pop();
  }

  // ── The page ──────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final job = _job;
    return ListenableBuilder(
      listenable: Listenable.merge([job, settings, Server.instance.config]),
      builder: (context, _) => PopScope(
        canPop: job == null || !job.running,
        onPopInvokedWithResult: (popped, _) {
          if (!popped) unawaited(_leave());
        },
        child: Scaffold(
          appBar: AppBar(title: Text(t('tools.${tool.id}.title'))),
          body: PageBody(controller: _scroll, children: job != null ? [_running(job)] : _files.isEmpty ? _choose() : _form()),
          bottomNavigationBar: job == null && _files.isNotEmpty && !tool.instant ? _startBar() : null,
        ),
      ),
    );
  }

  Widget _running(Job job) => JobView(
        job,
        original: tool.id == 'video-compressor' ? _files.first.size : null,
        onRetry: _start,
        onEdit: () => setState(() => _job = null),
        onAgain: _reset,
      );

  Widget _startBar() {
    final server = tool.needsServer(_values);
    return Material(
      color: context.tones.surface,
      shape: Border(top: BorderSide(color: context.tones.border)),
      child: SafeArea(
        child: Padding(
          padding: EdgeInsets.fromLTRB(max(16, (MediaQuery.sizeOf(context).width - 640) / 2), 10, max(16, (MediaQuery.sizeOf(context).width - 640) / 2), 10),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 8,
            children: [
              FilledButton(onPressed: _start, child: Text(t('tool.start'))),
              Text(t(server ? 'tool.viaServer' : 'tool.onPhone'), textAlign: TextAlign.center, style: Txt.small.copyWith(fontSize: 12, color: context.tones.mutedFg)),
            ],
          ),
        ),
      ),
    );
  }

  List<Widget> _choose() {
    final c = context.tones;
    if (tool.ai != null) {
      if (settings.server == null) return const [ServerNeeded()];
      if (!Server.instance.hasAi(tool.ai!)) return [Panel(child: Note(t('server.aiOff')))];
    }
    final only = tool.kinds.length == 1 ? tool.kinds.first : null;
    final title = switch (only) {
      'video' => 'tool.pickVideo',
      'audio' => 'tool.pickAudio',
      'text' => 'tool.pickText',
      _ => tool.kinds.contains('image') ? 'tool.pickImage' : 'tool.pickAny',
    };
    return [
      Panel(
        padding: const EdgeInsets.fromLTRB(20, 28, 20, 20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Center(child: IconTile(I.byName[tool.icon]!, size: 60)),
            const SizedBox(height: 16),
            Text(t(title), textAlign: TextAlign.center, style: Txt.title),
            const SizedBox(height: 6),
            Text(t('tools.${tool.id}.short'), textAlign: TextAlign.center, style: Txt.body.copyWith(color: c.mutedFg)),
            const SizedBox(height: 22),
            if (_reading)
              const Center(child: Padding(padding: EdgeInsets.all(12), child: CircularProgressIndicator()))
            else ...[
              if (_gallery) FilledButton.icon(onPressed: () => _pick(gallery: true), icon: const Icon(I.images), label: Text(t('tool.gallery'))),
              if (_gallery) const SizedBox(height: 10),
              if (_gallery)
                OutlinedButton.icon(onPressed: () => _pick(gallery: false), icon: const Icon(I.folderOpen), label: Text(t('tool.browse')))
              else
                FilledButton.icon(onPressed: () => _pick(gallery: false), icon: const Icon(I.folderOpen), label: Text(t('tool.browse'))),
            ],
            const SizedBox(height: 16),
            Text(t('tool.supported', {'list': tool.formats.map(Registry.label).join(i18n.isArabic ? '\u200f، ' : ', ')}), textAlign: TextAlign.center, style: Txt.small.copyWith(color: c.mutedFg)),
          ],
        ),
      ),
      if (_error != null) Padding(padding: const EdgeInsets.only(top: 14), child: ErrorBox(_error!)),
      const SizedBox(height: 14),
      Note(t(tool.ai != null ? 'tool.viaServer' : 'tool.onPhone'), icon: tool.ai != null ? I.cloud : I.smartphone),
    ];
  }

  List<Widget> _form() {
    final c = context.tones;
    final first = _files.first;
    final frame = _values['crop'] == true && tool.id == 'video-editor' && first.width > 0 ? cropFrame(_values, first.width, first.height) : null;
    return [
      if (_preview != null) PreviewBox(_preview!, frame: frame),
      const SizedBox(height: 10),
      for (final (i, f) in _files.indexed)
        Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: Panel(
            padding: const EdgeInsetsDirectional.fromSTEB(14, 8, 4, 8),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(f.name, maxLines: 1, overflow: TextOverflow.ellipsis, textDirection: TextDirection.ltr, style: Txt.label),
                      Text([Fmt.size(f.size), if (f.duration != null) Fmt.time(f.duration!), if (f.width > 0) '${f.width}×${f.height}'].join(' · '), textDirection: TextDirection.ltr, style: Txt.small.copyWith(color: c.mutedFg)),
                    ],
                  ),
                ),
                if (_files.length > 1 && i > 0) IconButton(tooltip: t('app.moveUp'), onPressed: () => _move(i, i - 1), icon: const Icon(I.arrowUp)),
                if (_files.length > 1 && i < _files.length - 1) IconButton(tooltip: t('app.moveDown'), onPressed: () => _move(i, i + 2), icon: const Icon(I.arrowDown)),
                IconButton(tooltip: t('app.remove'), onPressed: () => _arrange([..._files]..removeAt(i)), icon: const Icon(I.x)),
              ],
            ),
          ),
        ),
      if (_error != null) Padding(padding: const EdgeInsets.only(bottom: 8), child: ErrorBox(_error!)),
      if (tool.maxFiles > 1) ...[
        Text(_files.length > 1 ? t('tool.joined', {'count': _files.length, 'duration': Fmt.time(_length)}) : t('tool.joinHint'), style: Txt.small.copyWith(color: c.mutedFg)),
        const SizedBox(height: 8),
        if (_files.length < tool.maxFiles) OutlinedButton.icon(onPressed: _reading ? null : () => _pick(gallery: true), icon: const Icon(I.plus), label: Text(t('tool.addMore'))),
      ],
      const SizedBox(height: 18),
      if (tool.instant)
        MediaInfoView(first)
      else ...[
        OptionsForm(
          tool: tool,
          values: _values,
          problem: _problem,
          preview: _length > 0 ? _preview : null,
          moving: !first.still,
          video: first.video != null && first.audio != null,
          onChanged: (key, value) => setState(() {
            _values[key] = value;
            _problem = null;
          }),
        ),
        if (_values['format'] == 'ogg') Padding(padding: const EdgeInsets.only(top: 12), child: Note(t('tool.opus'))),
        if (tool.id != 'sticker-maker') ...[
          SizedBox(height: tool.fields.isEmpty ? 0 : 20),
          Text(t('tool.outputName'), style: Txt.label),
          const SizedBox(height: 8),
          Semantics(
            container: true,
            child: TextField(
              controller: _name,
              maxLength: 100,
              onChanged: (_) {
                if (_problem != null) setState(() => _problem = null);
              },
              decoration: InputDecoration(hintText: t('tool.outputNameHint'), counterText: '', errorText: _problem?.field == 'name' ? t('validation.${_problem!.issue}') : null),
            ),
          ),
        ],
      ],
    ];
  }
}

/// The part of the picture the crop keeps, as fractions (Video.kt does the cutting).
Rect cropFrame(Values v, int width, int height) {
  final w = width.toDouble(), h = height.toDouble();
  if (v['aspect'] == 'custom') {
    double n(String key) => (v[key]! as num).toDouble();
    final x = min(n('cropX'), w), y = min(n('cropY'), h);
    return Rect.fromLTRB(x / w, y / h, min(x + n('cropWidth'), w) / w, min(y + n('cropHeight'), h) / h);
  }
  final [a, b] = [for (final p in '${v['aspect']}'.split(':')) double.parse(p)];
  final ratio = a / b;
  final cw = min(w, h * ratio), ch = min(h, w / ratio);
  final at = switch (v['anchor']) { 'start' => 0.0, 'end' => 1.0, _ => 0.5 };
  return Rect.fromLTWH((w - cw) * at / w, (h - ch) * at / h, cw / w, ch / h);
}
