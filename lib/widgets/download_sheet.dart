import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../providers/download_provider.dart';
import '../providers/settings_provider.dart';
import '../utils/format.dart';
import 'common.dart';

/// Chooses a folder: none, an existing one, or a new one. Returns '' for
/// "no folder" and null when the user closes the sheet.
Future<String?> pickFolder(BuildContext context, {String? current, String title = 'اختر مجلدًا'}) {
  final provider = context.read<DownloadProvider>();
  return showModalBottomSheet<String>(
    context: context,
    isScrollControlled: true,
    builder: (ctx) => SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: MediaQuery.of(ctx).size.height * .7),
        child: ListView(
          shrinkWrap: true,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 0, 24, 8),
              child: Text(title, style: Theme.of(ctx).textTheme.titleLarge),
            ),
            ListTile(
              leading: const Icon(Icons.folder_off_outlined),
              title: const Text('بدون مجلد'),
              trailing: current == null ? const Icon(Icons.check) : null,
              onTap: () => Navigator.pop(ctx, ''),
            ),
            for (final f in provider.folders)
              ListTile(
                leading: const Icon(Icons.folder_outlined),
                title: Text(f.name),
                subtitle: Text(countFiles(f.count)),
                trailing: current == f.name ? const Icon(Icons.check) : null,
                onTap: () => Navigator.pop(ctx, f.name),
              ),
            ListTile(
              leading: const Icon(Icons.create_new_folder_outlined),
              title: const Text('مجلد جديد…'),
              onTap: () async {
                final name = await askText(ctx, title: 'مجلد جديد', hint: 'اسم المجلد', confirm: 'إنشاء');
                if (name != null && ctx.mounted) Navigator.pop(ctx, name);
              },
            ),
          ],
        ),
      ),
    ),
  );
}

/// The sheet that opens after a link is checked: video or sound, quality,
/// folder, then download.
Future<void> showDownloadSheet(BuildContext context, MediaInfo info) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    builder: (_) => _DownloadSheet(info: info),
  );
}

class _DownloadSheet extends StatefulWidget {
  const _DownloadSheet({required this.info});
  final MediaInfo info;

  @override
  State<_DownloadSheet> createState() => _DownloadSheetState();
}

class _DownloadSheetState extends State<_DownloadSheet> {
  late String mode = widget.info.isFile ? 'file' : (widget.info.hasVideo ? 'video' : 'audio');
  late String quality;
  late String audioFormat;
  String? folder;
  bool busy = false;

  @override
  void initState() {
    super.initState();
    final s = context.read<SettingsProvider>();
    final ids = widget.info.formats.map((f) => f.id).toList();
    quality = ids.contains(s.defaultQuality) ? s.defaultQuality : (ids.isNotEmpty ? ids.first : 'best');
    audioFormat = s.audioFormat;
  }

  Future<void> _start() async {
    setState(() => busy = true);
    final provider = context.read<DownloadProvider>();
    final info = widget.info;
    final job = await guard(
      context,
      () => provider.startDownload(
        url: info.url,
        mode: mode,
        quality: mode == 'video' ? quality : null,
        format: mode == 'audio' ? audioFormat : null,
        title: info.title,
        thumbnail: info.thumbnail,
        folder: folder,
      ),
    );
    if (!mounted) return;
    setState(() => busy = false);
    if (job != null) {
      Navigator.pop(context);
      showMessage(context, 'أُضيف إلى قائمة التحميل');
    }
  }

  @override
  Widget build(BuildContext context) {
    final info = widget.info;
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;

    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: MediaQuery.of(context).size.height * .85),
        child: ListView(
          shrinkWrap: true,
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(12),
                  child: SizedBox(
                    width: 112,
                    height: 70,
                    child: info.thumbnail != null
                        ? Image.network(info.thumbnail!, fit: BoxFit.cover,
                            errorBuilder: (_, __, ___) => Container(color: scheme.surfaceContainerHighest))
                        : Container(
                            color: scheme.surfaceContainerHighest,
                            child: Icon(info.isFile ? Icons.insert_drive_file_outlined : Icons.movie_outlined),
                          ),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(info.title, maxLines: 2, overflow: TextOverflow.ellipsis, style: text.titleMedium),
                      const SizedBox(height: 4),
                      Text(
                        [
                          if (info.uploader != null) info.uploader!,
                          if (info.duration > 0) formatClock(info.duration),
                          if (info.isFile && info.fileExt != null) info.fileExt!.toUpperCase(),
                          if (info.isFile && info.fileSize > 0) formatBytes(info.fileSize),
                        ].join('‏ · ‏'),
                        style: text.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),
            if (!info.isFile) ...[
              SegmentedButton<String>(
                segments: [
                  if (info.hasVideo) const ButtonSegment(value: 'video', label: Text('فيديو'), icon: Icon(Icons.movie_outlined)),
                  const ButtonSegment(value: 'audio', label: Text('صوت فقط'), icon: Icon(Icons.music_note_outlined)),
                ],
                selected: {mode},
                onSelectionChanged: (v) => setState(() => mode = v.first),
              ),
              const SizedBox(height: 12),
            ],
            if (mode == 'video') ...[
              Text('الجودة', style: text.titleSmall),
              const SizedBox(height: 4),
              RadioGroup<String>(
                groupValue: quality,
                onChanged: (v) => setState(() => quality = v ?? quality),
                child: Column(
                  children: [
                    for (final f in info.formats)
                      RadioListTile<String>(
                        value: f.id,
                        contentPadding: EdgeInsets.zero,
                        title: Text(f.label),
                        secondary: f.size > 0 ? Text('≈ ${formatBytes(f.size)}', style: text.bodySmall) : null,
                      ),
                  ],
                ),
              ),
            ],
            if (mode == 'audio') ...[
              Text('صيغة الصوت', style: text.titleSmall),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                children: [
                  for (final f in const [('mp3', 'MP3 يعمل في كل مكان'), ('m4a', 'M4A أصغر حجمًا')])
                    ChoiceChip(
                      label: Text(f.$2),
                      selected: audioFormat == f.$1,
                      onSelected: (_) => setState(() => audioFormat = f.$1),
                    ),
                ],
              ),
            ],
            if (info.isFile)
              const ListTile(
                contentPadding: EdgeInsets.zero,
                leading: Icon(Icons.download_outlined),
                title: Text('سيُحمّل الملف كما هو'),
                subtitle: Text('صورة أو مستند أو أي ملف من رابط مباشر'),
              ),
            const SizedBox(height: 8),
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.folder_outlined),
              title: const Text('حفظ في'),
              subtitle: Text(folder ?? 'بدون مجلد'),
              trailing: const Icon(Icons.chevron_left),
              onTap: () async {
                final picked = await pickFolder(context, current: folder);
                if (picked != null) setState(() => folder = picked.isEmpty ? null : picked);
              },
            ),
            const SizedBox(height: 8),
            FilledButton.icon(
              onPressed: busy ? null : _start,
              icon: busy
                  ? const SizedBox.square(dimension: 18, child: CircularProgressIndicator(strokeWidth: 2))
                  : const Icon(Icons.download),
              label: const Text('تحميل'),
              style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52)),
            ),
          ],
        ),
      ),
    );
  }
}

/// Several links at once: one choice of video or sound for all of them.
Future<void> showManyLinksSheet(BuildContext context, List<String> links) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    builder: (_) => _ManyLinksSheet(links: links),
  );
}

class _ManyLinksSheet extends StatefulWidget {
  const _ManyLinksSheet({required this.links});
  final List<String> links;

  @override
  State<_ManyLinksSheet> createState() => _ManyLinksSheetState();
}

class _ManyLinksSheetState extends State<_ManyLinksSheet> {
  String mode = 'video';
  late String quality = context.read<SettingsProvider>().defaultQuality;
  String? folder;
  bool busy = false;

  static const qualities = [('best', 'أفضل جودة'), ('h1080', '1080p'), ('h720', '720p'), ('h480', '480p'), ('h360', '360p')];

  Future<void> _start() async {
    setState(() => busy = true);
    final provider = context.read<DownloadProvider>();
    final added = await guard(
      context,
      () => provider.startMany(
        widget.links,
        mode: mode,
        quality: mode == 'video' ? quality : null,
        format: mode == 'audio' ? context.read<SettingsProvider>().audioFormat : null,
        folder: folder,
      ),
    );
    if (!mounted) return;
    setState(() => busy = false);
    if (added != null) {
      Navigator.pop(context);
      showMessage(context, 'أُضيف ${added.length} إلى قائمة التحميل');
    }
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final scheme = Theme.of(context).colorScheme;
    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: MediaQuery.of(context).size.height * .85),
        child: ListView(
          shrinkWrap: true,
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          children: [
            Text('${widget.links.length} روابط', style: text.titleLarge),
            const SizedBox(height: 8),
            for (final l in widget.links.take(6))
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 2),
                child: Text(l,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    textDirection: TextDirection.ltr,
                    style: text.bodySmall?.copyWith(color: scheme.onSurfaceVariant)),
              ),
            if (widget.links.length > 6) Text('و${widget.links.length - 6} غيرها', style: text.bodySmall),
            const SizedBox(height: 16),
            SegmentedButton<String>(
              segments: const [
                ButtonSegment(value: 'video', label: Text('فيديو'), icon: Icon(Icons.movie_outlined)),
                ButtonSegment(value: 'audio', label: Text('صوت فقط'), icon: Icon(Icons.music_note_outlined)),
                ButtonSegment(value: 'file', label: Text('ملفات'), icon: Icon(Icons.insert_drive_file_outlined)),
              ],
              selected: {mode},
              onSelectionChanged: (v) => setState(() => mode = v.first),
            ),
            if (mode == 'video') ...[
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                children: [
                  for (final q in qualities)
                    ChoiceChip(label: Text(q.$2), selected: quality == q.$1, onSelected: (_) => setState(() => quality = q.$1)),
                ],
              ),
            ],
            const SizedBox(height: 8),
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.folder_outlined),
              title: const Text('حفظ في'),
              subtitle: Text(folder ?? 'بدون مجلد'),
              trailing: const Icon(Icons.chevron_left),
              onTap: () async {
                final picked = await pickFolder(context, current: folder);
                if (picked != null) setState(() => folder = picked.isEmpty ? null : picked);
              },
            ),
            const SizedBox(height: 8),
            FilledButton.icon(
              onPressed: busy ? null : _start,
              icon: const Icon(Icons.download),
              label: Text('تحميل الكل (${widget.links.length})'),
              style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52)),
            ),
          ],
        ),
      ),
    );
  }
}
