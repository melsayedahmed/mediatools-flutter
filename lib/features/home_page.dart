import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../core/i18n.dart';
import '../core/icons.dart';
import '../core/theme.dart';
import '../data/tools.dart';
import '../widgets/ui.dart';
import 'link_page.dart';
import 'tool_page.dart';

class HomePage extends StatelessWidget {
  const HomePage({super.key});

  @override
  Widget build(BuildContext context) {
    final width = MediaQuery.sizeOf(context).width;
    final side = ((width - 640) / 2).clamp(16.0, double.infinity);
    final columns = width > 560 ? 3 : 2;
    final scale = MediaQuery.textScalerOf(context).scale(1);
    // Each tool once, under the first of these it belongs to.
    final left = {...Registry.tools};
    final groups = <(String, List<Tool>)>[];
    for (final kind in const ['video', 'audio', 'ai']) {
      final tools = [for (final x in left) if (x.categories.contains(kind)) x];
      left.removeAll(tools);
      groups.add((kind, tools));
    }
    return SafeArea(
      bottom: false,
      child: CustomScrollView(
        slivers: [
          SliverPadding(
            padding: EdgeInsets.fromLTRB(side, 14, side, 0),
            sliver: SliverList.list(children: const [_Head(), SizedBox(height: 18), LinkBox()]),
          ),
          for (final (kind, tools) in groups) ...[
            SliverPadding(
              padding: EdgeInsets.fromLTRB(side, 26, side, 12),
              sliver: SliverToBoxAdapter(child: Semantics(header: true, child: Text(t('categories.$kind.title'), style: Txt.heading))),
            ),
            SliverPadding(
              padding: EdgeInsets.symmetric(horizontal: side),
              sliver: SliverGrid.builder(
                gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(crossAxisCount: columns, mainAxisSpacing: 10, crossAxisSpacing: 10, mainAxisExtent: 28 + 44 * scale.clamp(1, 3)),
                itemCount: tools.length,
                itemBuilder: (context, i) => _ToolCard(tools[i]),
              ),
            ),
          ],
          const SliverToBoxAdapter(child: SizedBox(height: 28)),
        ],
      ),
    );
  }
}

class _Head extends StatelessWidget {
  const _Head();

  @override
  Widget build(BuildContext context) => const Row(
        textDirection: TextDirection.ltr,
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Logo(size: 30),
          SizedBox(width: 10),
          Text('MediaTools', style: TextStyle(fontSize: 19, height: 1.3, fontWeight: FontWeight.w600)),
        ],
      );
}

class Logo extends StatelessWidget {
  const Logo({super.key, required this.size});
  final double size;

  @override
  Widget build(BuildContext context) => CustomPaint(size: Size.square(size), painter: const _LogoPainter());
}

class _LogoPainter extends CustomPainter {
  const _LogoPainter();

  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(size.width / 32);
    const all = Rect.fromLTWH(0, 0, 32, 32);
    canvas
      ..drawRRect(RRect.fromRectAndRadius(all, const Radius.circular(9)), Paint()..shader = const LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [Color(0xFF7C6CFF), Color(0xFF38BDF8)]).createShader(all))
      ..drawPath(
          Path()
            ..moveTo(10, 9.5)
            ..lineTo(10, 22.5)
            ..lineTo(19, 16)
            ..close(),
          Paint()..color = Colors.white)
      ..drawRRect(RRect.fromRectAndRadius(const Rect.fromLTWH(20.5, 12, 2.2, 8), const Radius.circular(1.1)), Paint()..color = const Color(0xE6FFFFFF))
      ..drawRRect(RRect.fromRectAndRadius(const Rect.fromLTWH(24, 14, 2.2, 4), const Radius.circular(1.1)), Paint()..color = const Color(0xBFFFFFFF));
  }

  @override
  bool shouldRepaint(_LogoPainter old) => false;
}

/// Paste a link and see what it holds.
class LinkBox extends StatefulWidget {
  const LinkBox({super.key});

  @override
  State<LinkBox> createState() => _LinkBoxState();
}

class _LinkBoxState extends State<LinkBox> {
  final _text = TextEditingController();
  String? _issue;

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  Future<void> _paste() async {
    final text = (await Clipboard.getData(Clipboard.kTextPlain))?.text?.trim() ?? '';
    if (!mounted) return;
    if (text.isEmpty) return say(context, t('home.emptyPaste'));
    _text.text = text;
    _go();
  }

  void _go() {
    final text = _text.text.trim();
    if (text.isEmpty) return;
    final link = Registry.platformOf(text);
    setState(() => _issue = link == null ? t('downloader.notSupported') : null);
    if (link == null) return;
    FocusScope.of(context).unfocus();
    LinkPage.open(context, link.url);
  }

  @override
  Widget build(BuildContext context) => Panel(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 12,
          children: [
            Text(t('home.linkTitle'), style: Txt.heading),
            ValueListenableBuilder(
              valueListenable: _text,
              builder: (context, value, _) => Semantics(
                container: true,
                child: TextField(
                  controller: _text,
                  keyboardType: TextInputType.url,
                  textInputAction: TextInputAction.go,
                  autocorrect: false,
                  // The hint reads in the app's direction, a link always left to right.
                  textDirection: value.text.isEmpty ? null : TextDirection.ltr,
                  onSubmitted: (_) => _go(),
                  onChanged: (_) {
                    if (_issue != null) setState(() => _issue = null);
                  },
                  decoration: InputDecoration(
                    hintText: t('home.linkHint'),
                    hintMaxLines: 1,
                    errorText: _issue,
                    suffixIcon: value.text.isEmpty
                        ? null
                        : IconButton(
                            tooltip: t('home.clear'),
                            onPressed: () => setState(() {
                              _text.clear();
                              _issue = null;
                            }),
                            icon: const Icon(I.x, size: 18),
                          ),
                  ),
                ),
              ),
            ),
            Row(
              spacing: 10,
              children: [
                Expanded(child: FilledButton(onPressed: _go, child: Text(t('home.go')))),
                OutlinedButton.icon(onPressed: _paste, icon: const Icon(I.clipboardPaste), label: Text(t('home.paste'))),
              ],
            ),
          ],
        ),
      );
}

class _ToolCard extends StatelessWidget {
  const _ToolCard(this.tool);
  final Tool tool;

  @override
  Widget build(BuildContext context) => Panel(
        padding: const EdgeInsetsDirectional.fromSTEB(12, 8, 8, 8),
        onTap: () => ToolPage.open(context, tool),
        child: Row(
          children: [
            IconTile(I.byName[tool.icon]!, size: 40),
            const SizedBox(width: 10),
            Expanded(child: Text(t('tools.${tool.id}.title'), maxLines: 2, overflow: TextOverflow.ellipsis, style: Txt.label.copyWith(height: 1.35))),
          ],
        ),
      );
}
