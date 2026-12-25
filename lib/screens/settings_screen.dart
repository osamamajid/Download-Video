import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../providers/download_provider.dart';
import '../providers/settings_provider.dart';
import '../theme.dart';
import '../widgets/common.dart';

class SettingsScreen extends StatelessWidget {
  const SettingsScreen({super.key});

  static const qualities = [('best', 'أفضل جودة'), ('h1080', '1080p'), ('h720', '720p'), ('h480', '480p'), ('h360', '360p')];

  Future<void> _editServer(BuildContext context) async {
    final settings = context.read<SettingsProvider>();
    final url = await askText(
      context,
      title: 'عنوان الخادم',
      initial: settings.serverUrl,
      hint: 'http://192.168.1.10:3000',
    );
    if (url == null || !context.mounted) return;
    await settings.setServerUrl(url);
    if (!context.mounted) return;
    final status = await context.read<DownloadProvider>().checkServer();
    if (context.mounted) {
      showMessage(context, status?.ok == true ? 'متصل بالخادم' : 'تعذر الاتصال بهذا العنوان', error: status?.ok != true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = context.watch<SettingsProvider>();
    final p = context.watch<DownloadProvider>();
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    final status = p.status;

    Widget cap(String label, bool ok, String hint) => ListTile(
          dense: true,
          leading: Icon(ok ? Icons.check_circle : Icons.remove_circle_outline, color: ok ? Colors.green.shade600 : scheme.outline),
          title: Text(label),
          subtitle: ok ? null : Text(hint),
        );

    return Scaffold(
      appBar: AppBar(title: const Text('الإعدادات')),
      body: ListView(
        children: [
          const _Header('الخادم'),
          ListTile(
            leading: const Icon(Icons.dns_outlined),
            title: const Text('عنوان الخادم'),
            subtitle: Text(s.serverUrl, textDirection: TextDirection.ltr, textAlign: TextAlign.end),
            trailing: const Icon(Icons.edit_outlined),
            onTap: () => _editServer(context),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Card(
              child: Column(
                children: [
                  ListTile(
                    leading: Icon(status?.ok == true ? Icons.cloud_done : Icons.cloud_off,
                        color: status?.ok == true ? Colors.green.shade600 : scheme.error),
                    title: Text(status?.ok == true ? 'متصل' : 'غير متصل'),
                    subtitle: Text(status?.ok == true ? 'yt-dlp ${status!.ytDlp}' : (p.statusError ?? 'جارٍ الفحص…')),
                    trailing: IconButton(tooltip: 'فحص', icon: const Icon(Icons.refresh), onPressed: p.checkServer),
                  ),
                  if (status != null) ...[
                    const Divider(height: 1),
                    cap('القص والضغط والنغمات', status.ffmpeg, 'ثبّت ffmpeg على الخادم'),
                    cap('إزالة الخلفية بالذكاء الاصطناعي', status.removeBg, 'اختياري: pip install "rembg[cli]"'),
                    cap('فصل الصوت والموسيقى بالذكاء الاصطناعي', status.aiSeparation, 'اختياري: pip install demucs'),
                  ],
                ],
              ),
            ),
          ),
          const _Header('التحميل'),
          ListTile(
            leading: const Icon(Icons.high_quality_outlined),
            title: const Text('الجودة المفضلة'),
            trailing: DropdownButton<String>(
              value: qualities.any((q) => q.$1 == s.defaultQuality) ? s.defaultQuality : 'best',
              underline: const SizedBox(),
              items: [for (final q in qualities) DropdownMenuItem(value: q.$1, child: Text(q.$2))],
              onChanged: (v) => v == null ? null : s.setDefaultQuality(v),
            ),
          ),
          ListTile(
            leading: const Icon(Icons.music_note_outlined),
            title: const Text('صيغة الصوت'),
            trailing: SegmentedButton<String>(
              showSelectedIcon: false,
              segments: const [ButtonSegment(value: 'mp3', label: Text('MP3')), ButtonSegment(value: 'm4a', label: Text('M4A'))],
              selected: {s.audioFormat},
              onSelectionChanged: (v) => s.setAudioFormat(v.first),
            ),
          ),
          SwitchListTile(
            secondary: const Icon(Icons.content_paste_search),
            title: const Text('اكتشاف الروابط المنسوخة'),
            subtitle: const Text('يقترح تحميل رابط نسخته في تطبيق آخر'),
            value: s.autoDetectLinks,
            onChanged: s.setAutoDetectLinks,
          ),
          SwitchListTile(
            secondary: const Icon(Icons.notifications_outlined),
            title: const Text('إشعار التقدم'),
            subtitle: const Text('يعرض التحميل في الإشعارات وأنت خارج التطبيق'),
            value: s.notifications,
            onChanged: s.setNotifications,
          ),
          const _Header('المظهر'),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            child: SegmentedButton<ThemeMode>(
              segments: const [
                ButtonSegment(value: ThemeMode.light, label: Text('فاتح'), icon: Icon(Icons.light_mode_outlined)),
                ButtonSegment(value: ThemeMode.system, label: Text('تلقائي'), icon: Icon(Icons.brightness_auto_outlined)),
                ButtonSegment(value: ThemeMode.dark, label: Text('داكن'), icon: Icon(Icons.dark_mode_outlined)),
              ],
              selected: {s.themeMode},
              onSelectionChanged: (v) => s.setThemeMode(v.first),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
            child: Text('لون التطبيق', style: text.titleSmall),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 4, 12, 8),
            child: Wrap(
              spacing: 4,
              runSpacing: 8,
              children: [for (final p in AppTheme.palettes) _PaletteSwatch(palette: p, selected: s.palette == p.id, onTap: () => s.setPalette(p.id))],
            ),
          ),
          const _Header('حول التطبيق'),
          ListTile(
            leading: const Icon(Icons.info_outline),
            title: const Text('تحميل الفيديوهات'),
            subtitle: Text('الإصدار 2.0‏ · ‏حمّل فقط ما تملك حق حفظه', style: text.bodySmall),
          ),
          const SizedBox(height: 24),
        ],
      ),
    );
  }
}

class _Header extends StatelessWidget {
  const _Header(this.title);
  final String title;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(16, 20, 16, 6),
        child: Text(title,
            style: Theme.of(context).textTheme.titleSmall?.copyWith(color: Theme.of(context).colorScheme.primary)),
      );
}

/// A round colour swatch with its name; the chosen one carries a check mark.
class _PaletteSwatch extends StatelessWidget {
  const _PaletteSwatch({required this.palette, required this.selected, required this.onTap});
  final AppPalette palette;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = ColorScheme.fromSeed(
      seedColor: palette.seed,
      brightness: theme.brightness,
      dynamicSchemeVariant: DynamicSchemeVariant.fidelity,
    );
    return Semantics(
      button: true,
      selected: selected,
      label: 'لون ${palette.name}',
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: onTap,
        child: SizedBox(
          width: 64,
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: Column(
              children: [
                AnimatedContainer(
                  duration: const Duration(milliseconds: 200),
                  width: 44,
                  height: 44,
                  decoration: BoxDecoration(
                    color: scheme.primary,
                    shape: BoxShape.circle,
                    border: Border.all(color: selected ? theme.colorScheme.onSurface : Colors.transparent, width: 2.5),
                  ),
                  child: selected ? Icon(Icons.check, color: scheme.onPrimary, size: 22) : null,
                ),
                const SizedBox(height: 4),
                ExcludeSemantics(child: Text(palette.name, style: theme.textTheme.labelMedium)),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
