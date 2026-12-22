import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../core/i18n.dart';
import '../core/icons.dart';
import '../core/native.dart';
import '../core/settings.dart';
import '../core/theme.dart';
import '../data/jobs.dart';
import '../data/media.dart';
import '../data/tools.dart';
import '../widgets/job_view.dart';
import '../widgets/ui.dart';
import 'files_page.dart';
import 'home_page.dart';
import 'job_page.dart';
import 'link_page.dart';
import 'settings_page.dart';
import 'stickers_page.dart';
import 'tool_page.dart';

/// The four main screens and the bar of what is running.
class Shell extends StatefulWidget {
  const Shell({super.key});

  @override
  State<Shell> createState() => _ShellState();
}

class _ShellState extends State<Shell> {
  /// Remembered across a change of language, which builds everything anew.
  static int _last = 0;
  int _at = _last;

  /// Screens are built when first opened, then kept.
  late final _opened = {0, _at};
  late final StreamSubscription<Object?> _shares;

  @override
  void initState() {
    super.initState();
    _shares = Native.of('shared').listen(_shared);
    if (settings.shared case final s?) {
      settings.shared = null;
      WidgetsBinding.instance.addPostFrameCallback((_) => _shared(s));
    }
  }

  @override
  void dispose() {
    _shares.cancel();
    super.dispose();
  }

  Future<void> _shared(Map<Object?, Object?> what) async {
    if (!mounted) return;
    if (what['text'] case final String text) {
      final link = Registry.platformOf(text);
      if (link == null) return say(context, t('downloader.notSupported'));
      return LinkPage.open(context, link.url);
    }
    final files = [for (final f in what['files']! as List) Media.of(f as Map)];
    if (!await attempt(context, () => Future.wait([for (final f in files) f.inspect()])) || !mounted) return;
    final able = [for (final tool in Registry.tools) if (files.length <= tool.maxFiles && files.every((f) => tool.formats.contains(f.format))) tool];
    if (able.isEmpty) return say(context, t('home.noTool'));
    final chosen = await sheet<Tool>(
      context,
      title: t('home.sharedTitle'),
      child: Column(
        children: [
          for (final tool in able)
            ListTile(
              contentPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 2),
              leading: IconTile(I.byName[tool.icon]!, size: 40),
              title: Text(t('tools.${tool.id}.title'), style: Txt.label.copyWith(fontSize: 15)),
              onTap: () => Navigator.pop(context, tool),
            ),
        ],
      ),
    );
    if (chosen != null && mounted) await ToolPage.open(context, chosen, files);
  }

  @override
  Widget build(BuildContext context) => PopScope(
        canPop: _at == 0,
        onPopInvokedWithResult: (popped, _) {
          if (!popped) setState(() => _at = _last = 0);
        },
        child: Scaffold(
          body: IndexedStack(
            index: _at,
            children: [
              for (final (i, page) in const [HomePage(), StickersPage(), FilesPage(), SettingsPage()].indexed)
                _opened.contains(i) ? TickerMode(enabled: i == _at, child: page) : const SizedBox.shrink(),
            ],
          ),
          bottomNavigationBar: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const _RunningBar(),
              DecoratedBox(
                decoration: BoxDecoration(border: Border(top: BorderSide(color: context.tones.border))),
                child: NavigationBar(
                  selectedIndex: _at,
                  onDestinationSelected: (i) => setState(() {
                    _opened.add(i);
                    _at = _last = i;
                  }),
                  destinations: [
                    for (final (icon, key) in const [(I.house, 'home'), (I.sticker, 'stickers'), (I.folder, 'files'), (I.settings, 'settings')]) NavigationDestination(icon: Icon(icon), label: t('app.$key')),
                  ],
                ),
              ),
            ],
          ),
        ),
      );
}

class _RunningBar extends StatelessWidget {
  const _RunningBar();

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: Listenable.merge([Jobs.running, Jobs.shown]),
        builder: (context, _) {
          final job = Jobs.running.value.where((j) => !j.seen).firstOrNull ?? Jobs.ended.firstOrNull;
          if (job == null) return const SizedBox.shrink();
          final c = context.tones;
          return ListenableBuilder(
            listenable: job,
            builder: (context, _) => Material(
              color: c.primarySoft,
              child: InkWell(
                onTap: () => Navigator.push(context, MaterialPageRoute<void>(builder: (_) => JobPage(job))),
                child: Column(
                  children: [
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
                      child: Row(
                        children: [
                          Icon(job.running ? I.download : (job.phase == Phase.done ? I.circleCheck : I.circleAlert), size: 20, color: job.running ? c.primarySoftFg : (job.phase == Phase.done ? c.success : c.danger)),
                          const SizedBox(width: 12),
                          Expanded(child: Text(job.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: Txt.label)),
                          const SizedBox(width: 12),
                          Text(job.running ? JobView.words(job) : t(job.phase == Phase.done ? 'tool.done' : 'tool.workFailed'), style: Txt.small),
                        ],
                      ),
                    ),
                    if (job.running) LinearProgressIndicator(value: job.progress <= 0 ? null : job.progress, minHeight: 3, backgroundColor: Colors.transparent),
                  ],
                ),
              ),
            ),
          );
        },
      );
}
