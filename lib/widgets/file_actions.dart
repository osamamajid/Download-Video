import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../providers/download_provider.dart';
import '../screens/image_viewer_screen.dart';
import '../screens/media_player_screen.dart';
import '../screens/trim_screen.dart';
import '../theme.dart';
import '../utils/format.dart';
import 'common.dart';
import 'download_sheet.dart';

/// Opens a file the best way the app can: its own player for sound and
/// video, a viewer for pictures, another app for the rest.
Future<void> openFile(BuildContext context, LibraryFile f) async {
  if (f.hasSound) {
    await Navigator.push(context, MaterialPageRoute(builder: (_) => MediaPlayerScreen(file: f)));
  } else if (f.isImage) {
    await Navigator.push(context, MaterialPageRoute(builder: (_) => ImageViewerScreen(file: f)));
  } else {
    await guard(context, () => context.read<DownloadProvider>().openExternally(f));
  }
}

/// Which tool a file is picked for, so the list shows only files it accepts.
enum ToolKind { trim, ringtone, compress, separate, removeBg, sticker }

bool toolAccepts(ToolKind tool, LibraryFile f) => switch (tool) {
      ToolKind.trim || ToolKind.ringtone || ToolKind.separate => f.hasSound,
      ToolKind.compress => f.isVideo,
      ToolKind.removeBg || ToolKind.sticker => f.isImage,
    };

String toolTitle(ToolKind tool) => switch (tool) {
      ToolKind.trim => 'قص الصوت',
      ToolKind.ringtone => 'نغمة رنين',
      ToolKind.compress => 'ضغط فيديو',
      ToolKind.separate => 'إزالة الصوت أو الموسيقى',
      ToolKind.removeBg => 'إزالة الخلفية',
      ToolKind.sticker => 'ملصق واتساب',
    };

/// Starts a tool on a file, asking first for anything the tool needs.
Future<void> runTool(BuildContext context, ToolKind tool, LibraryFile f) async {
  final provider = context.read<DownloadProvider>();
  switch (tool) {
    case ToolKind.trim:
    case ToolKind.ringtone:
      await Navigator.push(
        context,
        MaterialPageRoute(builder: (_) => TrimScreen(file: f, ringtone: tool == ToolKind.ringtone)),
      );
    case ToolKind.compress:
      final level = await _choose(context, 'ضغط الفيديو', [
        ('small', 'أصغر حجم', '480p، للمشاركة السريعة', Icons.compress),
        ('medium', 'متوازن', '720p، الخيار المناسب غالبًا', Icons.balance),
        ('high', 'جودة عالية', '1080p، توفير أقل', Icons.high_quality_outlined),
      ]);
      if (level == null || !context.mounted) return;
      await guard(context, () => provider.compress(f, level: level), done: 'بدأ الضغط، تابعه في قائمة التحميل');
    case ToolKind.separate:
      final ai = provider.status?.aiSeparation == true;
      final remove = await _choose(context, 'إزالة من المقطع', [
        ('vocals', 'إزالة الصوت البشري', ai ? 'تبقى الموسيقى فقط' : 'تقريبي: يعمل جيدًا مع الأغاني المسجلة استريو', Icons.mic_off_outlined),
        ('music', 'إزالة الموسيقى', ai ? 'يبقى الكلام فقط' : 'يحتاج أداة الذكاء الاصطناعي على الخادم', Icons.music_off_outlined),
      ]);
      if (remove == null || !context.mounted) return;
      await guard(context, () => provider.separate(f, remove: remove), done: 'بدأ العمل، تابعه في قائمة التحميل');
    case ToolKind.removeBg:
      await guard(context, () => provider.removeBackground(f), done: 'بدأت إزالة الخلفية');
    case ToolKind.sticker:
      final canCut = provider.status?.removeBg == true;
      var cut = false;
      if (canCut) {
        final choice = await _choose(context, 'ملصق واتساب', [
          ('plain', 'الصورة كما هي', 'مربع 512 × 512', Icons.crop_square),
          ('cut', 'بدون خلفية', 'يقص الشخص أو الشيء من الصورة', Icons.auto_fix_high),
        ]);
        if (choice == null) return;
        cut = choice == 'cut';
      }
      if (!context.mounted) return;
      await guard(context, () => provider.sticker(f, removeBg: cut), done: 'بدأ صنع الملصق');
  }
}

Future<String?> _choose(BuildContext context, String title, List<(String, String, String, IconData)> options) {
  return showModalBottomSheet<String>(
    context: context,
    builder: (ctx) => SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(24, 0, 24, 8),
            child: Text(title, style: Theme.of(ctx).textTheme.titleLarge),
          ),
          for (final o in options)
            ListTile(
              leading: Icon(o.$4),
              title: Text(o.$2),
              subtitle: Text(o.$3),
              onTap: () => Navigator.pop(ctx, o.$1),
            ),
          const SizedBox(height: 8),
        ],
      ),
    ),
  );
}

/// Lets the user pick a file for a tool from the home screen.
Future<LibraryFile?> pickFileForTool(BuildContext context, ToolKind tool) async {
  final provider = context.read<DownloadProvider>();
  if (!provider.filesLoaded) await provider.refreshFiles();
  if (!context.mounted) return null;
  final options = provider.files.where((f) => toolAccepts(tool, f)).toList();
  return showModalBottomSheet<LibraryFile>(
    context: context,
    isScrollControlled: true,
    builder: (ctx) => SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: MediaQuery.of(ctx).size.height * .75),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 0, 24, 4),
              child: Text(toolTitle(tool), style: Theme.of(ctx).textTheme.titleLarge),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 0, 24, 8),
              child: Text(
                switch (tool) {
                  ToolKind.compress => 'اختر فيديو',
                  ToolKind.removeBg || ToolKind.sticker => 'اختر صورة',
                  _ => 'اختر ملف صوت أو فيديو',
                },
                style: Theme.of(ctx).textTheme.bodyMedium,
              ),
            ),
            if (options.isEmpty)
              Padding(
                padding: const EdgeInsets.all(24),
                child: Text(
                  tool == ToolKind.removeBg || tool == ToolKind.sticker
                      ? 'لا توجد صور بعد. حمّل صورة من رابط أو ارفعها من «ملفاتي».'
                      : 'لا توجد ملفات مناسبة بعد. حمّل مقطعًا أولًا.',
                  textAlign: TextAlign.center,
                ),
              )
            else
              Flexible(
                child: ListView(
                  shrinkWrap: true,
                  children: [
                    for (final f in options)
                      ListTile(
                        leading: FileThumb(file: f, size: 44),
                        title: Text(f.title, maxLines: 1, overflow: TextOverflow.ellipsis),
                        subtitle: Text('${f.ext.toUpperCase()}‏ · ‏${formatBytes(f.size)}'),
                        onTap: () => Navigator.pop(ctx, f),
                      ),
                  ],
                ),
              ),
          ],
        ),
      ),
    ),
  );
}

/// Everything that can be done with one file.
Future<void> showFileActions(BuildContext context, LibraryFile f) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    builder: (_) => _FileActionsSheet(file: f),
  );
}

class _FileActionsSheet extends StatelessWidget {
  const _FileActionsSheet({required this.file});
  final LibraryFile file;

  @override
  Widget build(BuildContext context) {
    final provider = context.read<DownloadProvider>();
    final text = Theme.of(context).textTheme;
    final scheme = Theme.of(context).colorScheme;
    final f = file;
    final nav = Navigator.of(context);
    // Actions run with the page under the sheet, which outlives it.
    final outer = nav.context;

    void then(Future<void> Function(BuildContext ctx) action) {
      nav.pop();
      action(outer);
    }

    final big = [
      (Icons.drive_file_move_outline, 'نقل', ToolColors.ringtone, () => then((ctx) async {
            final folder = await pickFolder(ctx, current: f.folder, title: 'نقل إلى');
            if (folder == null || !ctx.mounted) return;
            await guard(ctx, () => provider.move(f, folder.isEmpty ? null : folder),
                done: folder.isEmpty ? 'أُخرج من المجلد' : 'نُقل إلى $folder');
          })),
      (Icons.share_outlined, 'مشاركة', ToolColors.folder, () => then((ctx) => guard(ctx, () => provider.share(f)))),
      (Icons.edit_outlined, 'إعادة تسمية', ToolColors.compress, () => then((ctx) async {
            final name = await askText(ctx, title: 'إعادة تسمية', initial: f.title);
            if (name == null || name == f.title || !ctx.mounted) return;
            await guard(ctx, () => provider.rename(f, name), done: 'تغيّر الاسم');
          })),
      (Icons.delete_outline, 'حذف', ToolColors.danger, () => then((ctx) async {
            final ok = await confirmAction(ctx, title: 'حذف الملف؟', body: '«${f.title}» سيُحذف من الخادم نهائيًا.');
            if (!ok || !ctx.mounted) return;
            await guard(ctx, () => provider.delete(f), done: 'حُذف الملف');
          })),
    ];

    final rows = <(IconData, String, VoidCallback, bool)>[
      (Icons.open_in_new, 'فتح بتطبيق آخر', () => then((ctx) => guard(ctx, () => provider.openExternally(f))), false),
      (f.pinned ? Icons.push_pin : Icons.push_pin_outlined, f.pinned ? 'إلغاء التثبيت' : 'تثبيت في الأعلى',
          () => then((ctx) => guard(ctx, () => provider.setPinned(f, !f.pinned), done: f.pinned ? 'أُلغي التثبيت' : 'ثُبّت في الأعلى')), false),
      (Icons.info_outline, 'معلومات الملف', () => then((ctx) => showFileInfo(ctx, f)), false),
      (Icons.content_copy, 'إنشاء نسخة', () => then((ctx) => guard(ctx, () => provider.copy(f), done: 'أُنشئت نسخة')), false),
      if (f.hasSound) ...[
        (Icons.notifications_active_outlined, 'تحويل إلى نغمة رنين', () => then((ctx) => runTool(ctx, ToolKind.ringtone, f)), true),
        (Icons.content_cut, 'قص الصوت', () => then((ctx) => runTool(ctx, ToolKind.trim, f)), false),
        (Icons.graphic_eq, 'إزالة الصوت البشري أو الموسيقى', () => then((ctx) => runTool(ctx, ToolKind.separate, f)), false),
      ],
      if (f.isVideo) (Icons.compress, 'ضغط الفيديو', () => then((ctx) => runTool(ctx, ToolKind.compress, f)), false),
      if (f.isImage) ...[
        (Icons.auto_fix_high, 'إزالة الخلفية', () => then((ctx) => runTool(ctx, ToolKind.removeBg, f)), false),
        (Icons.emoji_emotions_outlined, 'صنع ملصق واتساب', () => then((ctx) => runTool(ctx, ToolKind.sticker, f)), false),
      ],
    ];

    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: MediaQuery.of(context).size.height * .85),
        child: ListView(
          shrinkWrap: true,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
              child: Row(
                children: [
                  FileThumb(file: f, size: 52),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(f.title, maxLines: 2, overflow: TextOverflow.ellipsis, style: text.titleMedium),
                        Text('${f.ext.toUpperCase()}‏ · ‏${formatBytes(f.size)}‏ · ‏${formatDate(f.date)}',
                            style: text.bodySmall?.copyWith(color: scheme.onSurfaceVariant)),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8),
              child: Row(
                children: [
                  for (final b in big)
                    Expanded(
                      child: InkWell(
                        borderRadius: BorderRadius.circular(16),
                        onTap: b.$4,
                        child: Padding(
                          padding: const EdgeInsets.symmetric(vertical: 8),
                          child: Column(
                            children: [
                              CircleAvatar(
                                radius: 24,
                                backgroundColor: b.$3.withValues(alpha: .14),
                                child: Icon(b.$1, color: b.$3),
                              ),
                              const SizedBox(height: 6),
                              Text(b.$2, style: text.labelMedium),
                            ],
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
            const Divider(height: 24),
            for (final r in rows)
              ListTile(
                leading: Icon(r.$1, color: r.$4 ? scheme.primary : null),
                title: Text(r.$2, style: r.$4 ? TextStyle(color: scheme.primary, fontWeight: FontWeight.w600) : null),
                onTap: r.$3,
              ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
  }
}

Future<void> showFileInfo(BuildContext context, LibraryFile f) {
  final rows = [
    ('الاسم', f.title),
    ('اسم الملف', f.name),
    ('النوع', f.ext.toUpperCase()),
    ('الحجم', formatBytes(f.size)),
    if (f.duration != null && f.duration! > 0) ('المدة', formatClock(f.duration!)),
    ('التاريخ', formatDate(f.date)),
    ('المجلد', f.folder ?? 'بدون مجلد'),
    if (f.source != null) ('المصدر', f.source!),
  ];
  return showDialog(
    context: context,
    builder: (ctx) => AlertDialog(
      title: const Text('معلومات الملف'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (final r in rows)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(r.$1, style: Theme.of(ctx).textTheme.labelMedium?.copyWith(color: Theme.of(ctx).colorScheme.onSurfaceVariant)),
                    SelectableText(r.$2),
                  ],
                ),
              ),
          ],
        ),
      ),
      actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('إغلاق'))],
    ),
  );
}
