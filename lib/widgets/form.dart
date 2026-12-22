import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../core/format.dart';
import '../core/i18n.dart';
import '../core/icons.dart';
import '../core/theme.dart';
import '../data/tools.dart';
import 'player.dart';
import 'ui.dart';

/// A tool's options, laid out from its declaration.
class OptionsForm extends StatelessWidget {
  const OptionsForm({super.key, required this.tool, required this.values, required this.onChanged, this.problem, this.preview, this.moving = true, this.video = true});

  final Tool tool;
  final Values values;
  final void Function(String key, Object value) onChanged;
  final ({String field, String issue})? problem;
  final PreviewController? preview;
  final bool moving, video;

  @override
  Widget build(BuildContext context) {
    final fields = [for (final f in tool.fields) if (tool.visible(f, values, moving: moving, video: video)) f];
    // Neighbours of one group share a card.
    final blocks = <List<Field>>[];
    for (final f in fields) {
      if (f.group != null && blocks.isNotEmpty && blocks.last.first.group == f.group) {
        blocks.last.add(f);
      } else {
        blocks.add([f]);
      }
    }
    final c = context.tones;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final (i, block) in _rows(blocks).indexed)
          Padding(
            key: ValueKey(block.first.key),
            padding: EdgeInsets.only(top: i == 0 ? 0 : (block.first.group != null ? 10 : 20)),
            child: block.first.group != null
                ? Panel(
                    padding: const EdgeInsets.fromLTRB(16, 6, 10, 6),
                    line: block.length > 1 ? c.primary.withValues(alpha: 0.5) : null,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        _control(block.first),
                        if (block.length > 1)
                          Padding(
                            padding: const EdgeInsets.only(top: 6, bottom: 10, right: 6),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              spacing: 16,
                              children: [for (final row in _rows([for (final f in block.skip(1)) [f]])) _row(row)],
                            ),
                          ),
                      ],
                    ),
                  )
                : _row(block),
          ),
      ],
    );
  }

  /// Two half-width fields in a row go side by side; times need the whole width for their slider.
  static List<List<Field>> _rows(List<List<Field>> blocks) {
    final rows = <List<Field>>[];
    for (final b in blocks) {
      bool half(Field f) => f.half && f.type != 'time';
      if (b.length == 1 && half(b[0]) && rows.isNotEmpty && rows.last.length == 1 && half(rows.last[0]) && rows.last[0].group == b[0].group) {
        rows.last.add(b[0]);
      } else {
        rows.add([...b]);
      }
    }
    return rows;
  }

  Widget _row(List<Field> row) => row.length == 1
      ? _control(row[0])
      : Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 12,
          children: [for (final f in row) Expanded(child: _control(f))],
        );

  Widget _control(Field f) => _Control(field: f, value: values[f.key] ?? f.initial, onChanged: (v) => onChanged(f.key, v), issue: problem?.field == f.key ? t('validation.${problem!.issue}') : null, preview: preview);
}

class _Control extends StatelessWidget {
  const _Control({required this.field, required this.value, required this.onChanged, this.issue, this.preview});

  final Field field;
  final Object value;
  final ValueChanged<Object> onChanged;
  final String? issue;
  final PreviewController? preview;

  @override
  Widget build(BuildContext context) {
    final c = context.tones;
    final label = t('fields.${field.key}.label');
    final hint = i18n.find('fields.${field.key}.hint');
    if (field.type == 'boolean') {
      final on = value == true;
      return MergeSemantics(
        child: InkWell(
          onTap: () => onChanged(!on),
          borderRadius: BorderRadius.circular(12),
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 52),
            child: Row(
              children: [
                if (field.icon != null) Padding(padding: const EdgeInsetsDirectional.only(end: 12), child: Icon(I.byName[field.icon], size: 20, color: on ? c.primary : c.mutedFg)),
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 4),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Text(label, style: Txt.label),
                        if (hint != null) Text(hint, style: Txt.small.copyWith(color: c.mutedFg)),
                      ],
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Switch(value: on, onChanged: onChanged),
              ],
            ),
          ),
        ),
      );
    }
    final Widget input;
    if (field.type == 'select') {
      final options = [for (final o in field.options) (value: o.value, label: o.label ?? t('fields.${field.key}.options.${o.value}'))];
      input = field.segmented ? Choices(value: '$value', options: options, onChanged: onChanged) : Dropdown(title: label, value: '$value', options: options, onChanged: onChanged);
    } else if (field.type == 'time') {
      return _TimeInput(label: label, value: (value as num).toDouble(), onChanged: onChanged, issue: issue, preview: preview);
    } else {
      final unit = field.unit == null ? '' : t('units.${field.unit}');
      input = field.slider ? _slider(context, unit) : _NumberInput(field: field, value: value as num, unit: unit, onChanged: onChanged, label: label);
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(label, style: Txt.label),
        const SizedBox(height: 8),
        input,
        if (issue != null) Padding(padding: const EdgeInsets.only(top: 6), child: Text(issue!, style: Txt.small.copyWith(color: c.danger))),
        if (hint != null) Padding(padding: const EdgeInsets.only(top: 6), child: Text(hint, style: Txt.small.copyWith(color: c.mutedFg))),
      ],
    );
  }

  Widget _slider(BuildContext context, String unit) {
    final v = (value as num).toDouble();
    return Row(
      children: [
        Expanded(
          child: Slider(
            value: v.clamp(field.min, field.max),
            min: field.min,
            max: field.max,
            divisions: ((field.max - field.min) / field.step).round(),
            semanticFormatterCallback: (x) => '${Fmt.number(x)} $unit',
            onChanged: (x) => onChanged(((x / field.step).round() * field.step * 1000).round() / 1000),
          ),
        ),
        SizedBox(width: 74, child: Text(unit == '×' ? '${Fmt.number(v)}×' : '${Fmt.number(v)} $unit', textAlign: TextAlign.center, style: Txt.label)),
      ],
    );
  }
}

/// Keeps what is typed as it is until it makes sense.
class _NumberInput extends StatefulWidget {
  const _NumberInput({required this.field, required this.value, required this.unit, required this.onChanged, required this.label});

  final Field field;
  final num value;
  final String unit, label;
  final ValueChanged<Object> onChanged;

  @override
  State<_NumberInput> createState() => _NumberInputState();
}

class _NumberInputState extends State<_NumberInput> {
  late final _text = TextEditingController(text: Fmt.number(widget.value));
  final _focus = FocusNode();
  String? _issue;

  @override
  void initState() {
    super.initState();
    _focus.addListener(() {
      if (!_focus.hasFocus) _show();
    });
  }

  void _show() {
    _text.text = Fmt.number(widget.value);
    if (_issue != null) setState(() => _issue = null);
  }

  @override
  void didUpdateWidget(_NumberInput old) {
    super.didUpdateWidget(old);
    if (!_focus.hasFocus && old.value != widget.value) _text.text = Fmt.number(widget.value);
  }

  void _typed(String text) {
    final v = double.tryParse(Fmt.latinDigits(text).trim());
    final f = widget.field;
    final good = v != null && v >= f.min && v <= f.max;
    setState(() => _issue = good ? null : t('validation.range', {'min': Fmt.number(f.min), 'max': Fmt.number(f.max)}));
    if (good) widget.onChanged(v == v.roundToDouble() ? v.toInt() : v);
  }

  @override
  void dispose() {
    _text.dispose();
    _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Semantics(
        label: widget.label,
        // The unit follows the number, in both languages.
        textDirection: Directionality.of(context),
        child: Directionality(
          textDirection: TextDirection.ltr,
          child: TextField(
          controller: _text,
          focusNode: _focus,
          onChanged: _typed,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          inputFormatters: [LengthLimitingTextInputFormatter(8)],
          style: Txt.body,
          decoration: InputDecoration(errorText: _issue, suffixText: widget.unit.isEmpty ? null : widget.unit, suffixStyle: Txt.small.copyWith(color: context.tones.mutedFg)),
          ),
        ),
      );
}

/// A moment in the file: slide to it and see it, type it, or take the one on screen.
class _TimeInput extends StatefulWidget {
  const _TimeInput({required this.label, required this.value, required this.onChanged, this.issue, this.preview});

  final String label;
  final double value;
  final ValueChanged<Object> onChanged;
  final String? issue;
  final PreviewController? preview;

  @override
  State<_TimeInput> createState() => _TimeInputState();
}

class _TimeInputState extends State<_TimeInput> {
  late final _text = TextEditingController(text: Fmt.time(widget.value, tenths: true));
  final _focus = FocusNode();
  bool _bad = false;

  @override
  void initState() {
    super.initState();
    _focus.addListener(() {
      if (!_focus.hasFocus) _commit();
    });
  }

  @override
  void didUpdateWidget(_TimeInput old) {
    super.didUpdateWidget(old);
    if (!_focus.hasFocus && old.value != widget.value) {
      _text.text = Fmt.time(widget.value, tenths: true);
      _bad = false;
    }
  }

  void _commit() {
    final v = Fmt.parseTime(_text.text);
    setState(() => _bad = v == null);
    if (v == null) return;
    // What is shown is rounded; leaving it alone must not change the value.
    if (_text.text != Fmt.time(widget.value, tenths: true)) {
      widget.onChanged((v * 100).round() / 100);
      widget.preview?.seek(v);
    }
  }

  @override
  void dispose() {
    _text.dispose();
    _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.tones;
    final length = widget.preview?.length ?? 0;
    final late = length > 0 && widget.value > length + 0.05;
    final issue = _bad ? t('validation.invalidTime') : (late ? t('validation.beyondDuration', {'duration': Fmt.time(length)}) : widget.issue);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(child: Text(widget.label, style: Txt.label)),
            if (length > 0)
              TextButton(
                onPressed: () => widget.onChanged((widget.preview!.position.clamp(0, length) * 10).round() / 10),
                child: Text(t('tool.useCurrent'), style: Txt.small.copyWith(fontWeight: FontWeight.w600)),
              ),
            const SizedBox(width: 4),
            SizedBox(
              width: 92,
              child: Semantics(
                label: widget.label,
                child: TextField(
                  controller: _text,
                  focusNode: _focus,
                  textAlign: TextAlign.center,
                  textDirection: TextDirection.ltr,
                  keyboardType: TextInputType.datetime,
                  inputFormatters: [LengthLimitingTextInputFormatter(12)],
                  onSubmitted: (_) => _commit(),
                  style: Txt.label,
                  decoration: InputDecoration(contentPadding: const EdgeInsets.symmetric(horizontal: 8, vertical: 12), error: issue == null ? null : const SizedBox.shrink()),
                ),
              ),
            ),
          ],
        ),
        if (length > 0)
          Directionality(
            textDirection: TextDirection.ltr,
            child: Slider(
              value: (widget.value / length).clamp(0, 1),
              semanticFormatterCallback: (v) => Fmt.time(v * length, tenths: true),
              onChanged: (v) {
                final at = v >= 1 ? (length * 100).floor() / 100 : (v * length * 10).round() / 10;
                widget.onChanged(at);
                widget.preview!
                  ..pause()
                  ..seek(at);
              },
            ),
          ),
        if (issue != null) Padding(padding: const EdgeInsets.only(top: 4), child: Text(issue, style: Txt.small.copyWith(color: c.danger))),
      ],
    );
  }
}
