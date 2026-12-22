import 'dart:async';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart' hide Thumb;

import '../core/i18n.dart';
import '../core/icons.dart';
import '../core/native.dart';
import '../core/theme.dart';
import '../data/media.dart';

/// A framed block of the page.
class Panel extends StatelessWidget {
  const Panel({super.key, required this.child, this.padding = const EdgeInsets.all(16), this.color, this.line, this.onTap});

  final Widget child;
  final EdgeInsetsGeometry padding;
  final Color? color, line;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.tones;
    return Material(
      color: color ?? c.surface,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16), side: BorderSide(color: line ?? c.border)),
      clipBehavior: onTap == null ? Clip.none : Clip.antiAlias,
      child: onTap == null ? Padding(padding: padding, child: child) : InkWell(onTap: onTap, child: Padding(padding: padding, child: child)),
    );
  }
}

/// An icon on a soft square.
class IconTile extends StatelessWidget {
  const IconTile(this.icon, {super.key, this.size = 44, this.color, this.background});

  final IconData icon;
  final double size;
  final Color? color, background;

  @override
  Widget build(BuildContext context) => Container(
        width: size,
        height: size,
        decoration: BoxDecoration(color: background ?? context.tones.primarySoft, borderRadius: BorderRadius.circular(size * 0.28)),
        child: Icon(icon, size: size * 0.5, color: color ?? context.tones.primarySoftFg),
      );
}

/// One choice out of a few, all in view.
class Choices extends StatelessWidget {
  const Choices({super.key, required this.value, required this.options, required this.onChanged});

  final String value;
  final List<({String value, String label})> options;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) {
    final c = context.tones;
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        for (final o in options)
          Semantics(
            container: true,
            selected: o.value == value,
            inMutuallyExclusiveGroup: true,
            button: true,
            child: Material(
              color: o.value == value ? c.primarySoft : c.surface,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12), side: BorderSide(color: o.value == value ? c.primary : c.borderStrong, width: o.value == value ? 1.4 : 1)),
              clipBehavior: Clip.antiAlias,
              child: InkWell(
                onTap: () => onChanged(o.value),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(minHeight: 44, minWidth: 52),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                    child: Center(widthFactor: 1, heightFactor: 1, child: Text(o.label, textAlign: TextAlign.center, style: Txt.label.copyWith(color: o.value == value ? c.primarySoftFg : c.fg))),
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }
}

/// One choice out of many, in a sheet.
class Dropdown extends StatelessWidget {
  const Dropdown({super.key, required this.title, required this.value, required this.options, required this.onChanged});

  final String title, value;
  final List<({String value, String label})> options;
  final ValueChanged<String> onChanged;

  Future<void> _open(BuildContext context) async {
    FocusScope.of(context).unfocus();
    final chosen = await sheet<String>(
      context,
      title: title,
      child: Column(
        children: [
          for (final o in options)
            Semantics(
              selected: o.value == value,
              child: ListTile(
                title: Text(o.label, style: o.value == value ? Txt.label.copyWith(fontSize: 15) : Txt.body),
                trailing: o.value == value ? Icon(I.check, size: 20, color: context.tones.primary) : null,
                onTap: () => Navigator.pop(context, o.value),
              ),
            ),
        ],
      ),
    );
    if (chosen != null) onChanged(chosen);
  }

  @override
  Widget build(BuildContext context) {
    final c = context.tones;
    final label = options.where((o) => o.value == value).firstOrNull?.label ?? value;
    return Semantics(
      button: true,
      label: title,
      value: label,
      excludeSemantics: true,
      onTap: () => _open(context),
      child: Material(
        color: c.surface,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12), side: BorderSide(color: c.borderStrong)),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () => _open(context),
          child: Container(
            constraints: const BoxConstraints(minHeight: 48),
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
            child: Row(
              children: [
                Expanded(child: Text(label, maxLines: 2, overflow: TextOverflow.ellipsis, style: Txt.body)),
                const SizedBox(width: 6),
                Icon(I.chevronDown, size: 18, color: c.mutedFg),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// What went wrong, in words, with what to do about it.
class ErrorBox extends StatelessWidget {
  const ErrorBox(this.error, {super.key, this.actions = const []});

  final AppError error;
  final List<Widget> actions;

  static ({String title, String text}) words(AppError e) {
    final code = i18n.find('errors.${e.code}.title') == null ? 'INTERNAL_ERROR' : e.code;
    return (title: t('errors.$code.title'), text: t('errors.$code.description', {'detail': e.detail ?? ''}));
  }

  @override
  Widget build(BuildContext context) {
    final c = context.tones;
    final w = words(error);
    return Semantics(
      liveRegion: true,
      child: Panel(
        color: c.dangerSoft,
        line: c.danger.withValues(alpha: 0.35),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(padding: const EdgeInsets.only(top: 1), child: Icon(I.circleAlert, size: 20, color: c.danger)),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(w.title, style: Txt.label.copyWith(fontSize: 15)),
                  const SizedBox(height: 2),
                  Text(w.text, style: Txt.small),
                  if (actions.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 12), child: Wrap(spacing: 8, runSpacing: 8, children: actions)),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// A quiet remark.
class Note extends StatelessWidget {
  const Note(this.text, {super.key, this.icon = I.info});

  final String text;
  final IconData icon;

  @override
  Widget build(BuildContext context) => Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(padding: const EdgeInsets.only(top: 2), child: Icon(icon, size: 16, color: context.tones.mutedFg)),
          const SizedBox(width: 8),
          Expanded(child: Text(text, style: Txt.small.copyWith(color: context.tones.mutedFg))),
        ],
      );
}

class Badge2 extends StatelessWidget {
  const Badge2(this.text, {super.key, this.strong = false});

  final String text;
  final bool strong;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
        decoration: BoxDecoration(color: strong ? context.tones.primarySoft : context.tones.muted, borderRadius: BorderRadius.circular(8)),
        child: Text(text, style: TextStyle(letterSpacing: 0, fontSize: 12, height: 1.45, fontWeight: FontWeight.w600, color: strong ? context.tones.primarySoftFg : context.tones.mutedFg)),
      );
}

/// Nothing here yet, and how to change that.
class Empty extends StatelessWidget {
  const Empty({super.key, required this.icon, required this.title, required this.text, this.action});

  final IconData icon;
  final String title, text;
  final Widget? action;

  @override
  Widget build(BuildContext context) => Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(32),
          child: Column(
            children: [
              IconTile(icon, size: 64),
              const SizedBox(height: 18),
              Text(title, style: Txt.heading, textAlign: TextAlign.center),
              const SizedBox(height: 6),
              ConstrainedBox(constraints: const BoxConstraints(maxWidth: 320), child: Text(text, style: Txt.body.copyWith(color: context.tones.mutedFg), textAlign: TextAlign.center)),
              if (action != null) Padding(padding: const EdgeInsets.only(top: 20), child: action),
            ],
          ),
        ),
      );
}

/// A picture of a file, or its icon until there is one.
class Thumb extends StatefulWidget {
  const Thumb({super.key, required this.uri, required this.kind, this.size = 56, this.width, this.fit = BoxFit.cover});

  final String uri, kind;
  final double size;
  final double? width;
  final BoxFit fit;

  static IconData iconOf(String kind) => switch (kind) {
        'video' => I.film,
        'audio' => I.music,
        'image' => I.image,
        _ => I.fileText,
      };

  @override
  State<Thumb> createState() => _ThumbState();
}

class _ThumbState extends State<Thumb> {
  Uint8List? _bytes;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    unawaited(_load());
  }

  @override
  void didUpdateWidget(Thumb old) {
    super.didUpdateWidget(old);
    if (old.uri == widget.uri) return;
    _bytes = null;
    unawaited(_load());
  }

  Future<void> _load() async {
    if (_bytes != null || widget.kind == 'text') return;
    final uri = widget.uri;
    final pixels = ((widget.width ?? widget.size) * MediaQuery.devicePixelRatioOf(context)).round();
    final bytes = await Thumbs.of(uri, pixels);
    if (mounted && bytes != null && uri == widget.uri) setState(() => _bytes = bytes);
  }

  @override
  Widget build(BuildContext context) {
    final c = context.tones;
    final bytes = _bytes;
    return ClipRRect(
      borderRadius: BorderRadius.circular(12),
      child: SizedBox(
        width: widget.width ?? widget.size,
        height: widget.size,
        child: bytes == null
            ? ColoredBox(color: c.muted, child: Icon(Thumb.iconOf(widget.kind), size: 22, color: c.mutedFg))
            : Image.memory(bytes, fit: widget.fit, gaplessPlayback: true, excludeFromSemantics: true),
      ),
    );
  }
}

/// A sheet from the bottom with a title.
Future<T?> sheet<T>(BuildContext context, {String? title, required Widget child}) => showModalBottomSheet<T>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (context) => SafeArea(
        child: Padding(
          padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (title != null) Padding(padding: const EdgeInsets.fromLTRB(20, 0, 20, 10), child: Text(title, style: Txt.heading)),
                child,
                const SizedBox(height: 12),
              ],
            ),
          ),
        ),
      ),
    );

Future<bool> confirm(BuildContext context, {required String title, required String text, required String yes, bool danger = false}) async =>
    await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(title),
        content: Text(text),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: Text(t('app.cancel'))),
          FilledButton(style: danger ? FilledButton.styleFrom(backgroundColor: context.tones.danger) : null, onPressed: () => Navigator.pop(context, true), child: Text(yes)),
        ],
      ),
    ) ??
    false;

Future<String?> askText(BuildContext context, {required String title, required String initial, int max = 60}) {
  final text = TextEditingController(text: initial)..selection = TextSelection(baseOffset: 0, extentOffset: initial.length);
  return showDialog<String>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(title),
      content: TextField(controller: text, autofocus: true, maxLength: max, onSubmitted: (v) => Navigator.pop(context, v.trim())),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: Text(t('app.cancel'))),
        FilledButton(onPressed: () => Navigator.pop(context, text.text.trim()), child: Text(t('app.save'))),
      ],
    ),
  );
}

void say(BuildContext context, String text) => ScaffoldMessenger.of(context)
  ..hideCurrentSnackBar()
  ..showSnackBar(SnackBar(content: Text(text)));

/// Do something, and say so if it didn't work. True when it did.
Future<bool> attempt(BuildContext context, Future<void> Function() work) async {
  try {
    await work();
    return true;
  } catch (e) {
    if (context.mounted) {
      final w = ErrorBox.words(AppError.of(e));
      say(context, '${w.title}. ${w.text}');
    }
    return false;
  }
}

/// Keeps lines readable on tablets and unfolded phones.
class PageBody extends StatelessWidget {
  const PageBody({super.key, required this.children, this.controller, this.bottom = 24});

  final List<Widget> children;
  final ScrollController? controller;
  final double bottom;

  @override
  Widget build(BuildContext context) {
    final side = ((MediaQuery.sizeOf(context).width - 640) / 2).clamp(16.0, double.infinity);
    final buttons = MediaQuery.paddingOf(context).bottom;
    final list = ListView(controller: controller, padding: EdgeInsets.fromLTRB(side, 8, side, bottom + buttons), children: children);
    // Behind Android's three buttons the page fades, so they stay readable; the gesture line needs nothing.
    if (buttons < 40) return list;
    return Stack(
      children: [
        list,
        Positioned(left: 0, right: 0, bottom: 0, height: buttons, child: IgnorePointer(child: ColoredBox(color: Theme.of(context).scaffoldBackgroundColor.withValues(alpha: 0.85)))),
      ],
    );
  }
}
