import 'package:material_ui/material_ui.dart';

import '../core/i18n.dart';
import '../core/icons.dart';
import '../core/settings.dart';
import '../core/theme.dart';
import '../widgets/ui.dart';
import 'home_page.dart';
import 'server_needed.dart';

class SettingsPage extends StatelessWidget {
  const SettingsPage({super.key});

  @override
  Widget build(BuildContext context) {
    final c = context.tones;
    return ListenableBuilder(
      listenable: Listenable.merge([settings, i18n]),
      builder: (context, _) => Scaffold(
        appBar: AppBar(title: Text(t('app.settings'))),
        body: PageBody(
          children: [
            _Block(t('settings.language'), I.languages, Choices(value: i18n.language, options: const [(value: 'ar', label: 'العربية'), (value: 'en', label: 'English')], onChanged: settings.setLanguage)),
            _Block(
              t('settings.theme'),
              I.moon,
              Choices(
                value: settings.theme ?? 'system',
                options: [for (final k in const ['system', 'light', 'dark']) (value: k, label: t('settings.$k'))],
                onChanged: (v) => settings.theme = v == 'system' ? null : v,
              ),
            ),
            _Block(
              t('server.title'),
              I.server,
              Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: 14,
                children: [
                  Text(t('server.neededText'), style: Txt.small.copyWith(color: c.mutedFg)),
                  const ServerForm(),
                  if (settings.server != null)
                    TextButton(style: TextButton.styleFrom(foregroundColor: c.danger), onPressed: () => settings.server = null, child: Text(t('server.remove'))),
                ],
              ),
            ),
            _Block(t('settings.privacy'), I.lock, Text(t('settings.privacyText'), style: Txt.small.copyWith(color: c.mutedFg))),
            _Block(
              t('settings.about'),
              I.info,
              Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: 10,
                children: [
                  Text('MediaTools · ${t('settings.version', {'version': settings.version})}', style: Txt.small.copyWith(color: c.mutedFg)),
                  OutlinedButton(
                    onPressed: () => showLicensePage(context: context, applicationName: 'MediaTools', applicationVersion: settings.version, applicationIcon: const Padding(padding: EdgeInsets.all(12), child: Logo(size: 48))),
                    child: Text(t('settings.licenses')),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Block extends StatelessWidget {
  const _Block(this.title, this.icon, this.child);

  final String title;
  final IconData icon;
  final Widget child;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: 14),
        child: Panel(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 12,
            children: [
              Row(children: [Icon(icon, size: 20, color: context.tones.primary), const SizedBox(width: 10), Expanded(child: Text(title, style: Txt.label.copyWith(fontSize: 15)))]),
              child,
            ],
          ),
        ),
      );
}
