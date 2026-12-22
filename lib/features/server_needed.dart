import 'package:material_ui/material_ui.dart';

import '../core/i18n.dart';
import '../core/icons.dart';
import '../core/native.dart';
import '../core/settings.dart';
import '../core/theme.dart';
import '../data/server.dart';
import '../widgets/ui.dart';

/// Said where a server is missing, with the way to add one.
class ServerNeeded extends StatelessWidget {
  const ServerNeeded({super.key});

  @override
  Widget build(BuildContext context) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const SizedBox(height: 8),
          const Center(child: IconTile(I.server, size: 56)),
          const SizedBox(height: 14),
          Text(t('server.needed'), textAlign: TextAlign.center, style: Txt.heading),
          const SizedBox(height: 6),
          Text(t('server.neededText'), textAlign: TextAlign.center, style: Txt.body.copyWith(color: context.tones.mutedFg)),
          const SizedBox(height: 20),
          const ServerForm(),
        ],
      );
}

/// The server's address, kept only once it answers.
class ServerForm extends StatefulWidget {
  const ServerForm({super.key});

  @override
  State<ServerForm> createState() => _ServerFormState();
}

class _ServerFormState extends State<ServerForm> {
  late final _text = TextEditingController(text: settings.server?.replaceFirst(RegExp(r'(/api)?/v1$'), '') ?? '');
  bool _busy = false;
  String? _issue;

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_text.text.trim().isEmpty) return;
    FocusScope.of(context).unfocus();
    setState(() {
      _busy = true;
      _issue = null;
    });
    String? issue;
    try {
      await Server.instance.connect(_text.text);
    } on AppError catch (e) {
      issue = t(e.code == 'INVALID_URL' ? 'server.insecure' : 'server.bad');
    }
    if (!mounted) return;
    setState(() {
      _busy = false;
      _issue = issue;
    });
    if (issue == null) {
      say(context, t('server.ok'));
      // In a sheet, what was asked for can go on now.
      if (ModalRoute.of(context) is ModalBottomSheetRoute) Navigator.pop(context);
    }
  }

  @override
  Widget build(BuildContext context) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 10,
        children: [
          Semantics(
            container: true,
            child: TextField(
              controller: _text,
              textDirection: TextDirection.ltr,
              keyboardType: TextInputType.url,
              autocorrect: false,
              onSubmitted: (_) => _save(),
              decoration: InputDecoration(hintText: t('server.hint'), hintTextDirection: TextDirection.ltr, labelText: t('server.address'), errorText: _issue),
            ),
          ),
          FilledButton(onPressed: _busy ? null : _save, child: Text(t(_busy ? 'server.testing' : 'server.test'))),
        ],
      );
}
