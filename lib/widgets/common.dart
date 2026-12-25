import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../providers/download_provider.dart';
import '../theme.dart';
import '../utils/format.dart';

/// Shows a short message at the bottom of the screen.
void showMessage(BuildContext context, String text, {bool error = false}) {
  final scheme = Theme.of(context).colorScheme;
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(
      content: Text(text),
      backgroundColor: error ? scheme.error : null,
    ));
}

/// Runs an action and shows its error, if any, as a message.
Future<T?> guard<T>(BuildContext context, Future<T> Function() action, {String? done}) async {
  try {
    final result = await action();
    if (done != null && context.mounted) showMessage(context, done);
    return result;
  } catch (e) {
    if (context.mounted) showMessage(context, e is ApiException ? e.message : 'حدث خطأ: $e', error: true);
    return null;
  }
}

IconData iconForKind(String kind) => switch (kind) {
      'video' => Icons.movie_outlined,
      'audio' => Icons.music_note_outlined,
      'image' => Icons.image_outlined,
      'pdf' => Icons.picture_as_pdf_outlined,
      _ => Icons.insert_drive_file_outlined,
    };

Color colorForKind(String kind) => switch (kind) {
      'video' => const Color(0xFF2B3A55),
      'audio' => const Color(0xFF6A3B8F),
      'image' => const Color(0xFF00838F),
      'pdf' => const Color(0xFFB3261E),
      _ => const Color(0xFF546E7A),
    };

/// A square picture for a file: its thumbnail when the server has one,
/// otherwise a coloured tile with the file's icon.
class FileThumb extends StatelessWidget {
  const FileThumb({super.key, required this.file, this.size = 56});
  final LibraryFile file;
  final double size;

  @override
  Widget build(BuildContext context) {
    final provider = context.read<DownloadProvider>();
    final fallback = _IconTile(kind: file.kind, size: size);
    final hasPicture = file.isVideo || file.isImage;
    return ClipRRect(
      borderRadius: BorderRadius.circular(12),
      child: SizedBox.square(
        dimension: size,
        child: hasPicture
            ? Image.network(
                provider.thumbnailUrl(file),
                fit: BoxFit.cover,
                errorBuilder: (_, __, ___) => fallback,
                frameBuilder: (_, child, frame, sync) => frame == null && !sync ? fallback : child,
              )
            : fallback,
      ),
    );
  }
}

class _IconTile extends StatelessWidget {
  const _IconTile({required this.kind, required this.size});
  final String kind;
  final double size;

  @override
  Widget build(BuildContext context) {
    final c = colorForKind(kind);
    return Container(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topRight,
          end: Alignment.bottomLeft,
          colors: [c, Color.lerp(c, Colors.black, .35)!],
        ),
      ),
      child: Icon(iconForKind(kind), color: Colors.white.withValues(alpha: .9), size: size * .42),
    );
  }
}

/// Thumbnail for a download in the list: the site's picture, or an icon.
class JobThumb extends StatelessWidget {
  const JobThumb({super.key, required this.job, this.size = 56});
  final Job job;
  final double size;

  @override
  Widget build(BuildContext context) {
    final kind = job.isTool ? 'audio' : (job.kind == 'file' ? 'document' : job.kind);
    final fallback = _IconTile(kind: kind, size: size);
    return ClipRRect(
      borderRadius: BorderRadius.circular(12),
      child: SizedBox.square(
        dimension: size,
        child: job.thumbnail != null
            ? Image.network(job.thumbnail!, fit: BoxFit.cover, errorBuilder: (_, __, ___) => fallback)
            : job.isTool
                ? Container(
                    color: Theme.of(context).colorScheme.tertiaryContainer,
                    child: Icon(toolIcon(job.tool), color: Theme.of(context).colorScheme.onTertiaryContainer),
                  )
                : fallback,
      ),
    );
  }
}

IconData toolIcon(String? tool) => switch (tool) {
      'trim' => Icons.content_cut,
      'compress' => Icons.compress,
      'separate' => Icons.graphic_eq,
      'removeBg' => Icons.auto_fix_high,
      'sticker' => Icons.emoji_emotions_outlined,
      _ => Icons.build_outlined,
    };

/// One row of the download list, with pause, resume and cancel.
class JobTile extends StatelessWidget {
  const JobTile({super.key, required this.job, this.onOpen});
  final Job job;
  final VoidCallback? onOpen;

  String _statusLine() {
    final sizes = job.totalBytes > 0
        ? '${formatBytes(job.downloadedBytes)} من ${formatBytes(job.totalBytes)}'
        : job.downloadedBytes > 0
            ? formatBytes(job.downloadedBytes)
            : '';
    switch (job.status) {
      case 'queued':
        return 'في الانتظار';
      case 'paused':
        return sizes.isEmpty ? 'متوقف مؤقتًا' : 'متوقف مؤقتًا‏ · ‏$sizes';
      case 'processing':
        return job.isTool ? 'جارٍ العمل‏ · ‏${(job.progress * 100).round()}%' : 'جارٍ التجهيز';
      case 'downloading':
        final parts = [
          if (sizes.isNotEmpty) sizes else '${(job.progress * 100).round()}%',
          if (job.speed > 0) '${formatBytes(job.speed)}/ث',
          if (job.eta != null && job.eta! > 0) formatEta(job.eta!),
        ];
        return parts.join('‏ · ‏');
      case 'done':
        final ext = job.file != null && job.file!.contains('.') ? job.file!.split('.').last.toUpperCase() : null;
        return [
          'اكتمل',
          if (ext != null) ext,
          if (job.size > 0) formatBytes(job.size),
          if (job.note != null) job.note!,
        ].join('‏ · ‏');
      case 'error':
        return job.error ?? 'فشل';
      case 'cancelled':
        return 'أُلغي';
    }
    return job.status;
  }

  @override
  Widget build(BuildContext context) {
    final provider = context.read<DownloadProvider>();
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    final failed = job.isFailed;

    Widget action;
    if (job.isActive && job.pausable) {
      action = IconButton(
        tooltip: 'إيقاف مؤقت',
        icon: const Icon(Icons.pause),
        onPressed: () => guard(context, () => provider.pause(job)),
      );
    } else if (job.isPaused || (failed && job.pausable)) {
      action = IconButton.filledTonal(
        tooltip: failed ? 'إعادة المحاولة' : 'استئناف',
        icon: Icon(failed ? Icons.refresh : Icons.play_arrow),
        onPressed: () => guard(context, () => provider.resume(job)),
      );
    } else if (job.isDone && onOpen != null) {
      action = IconButton(tooltip: 'فتح', icon: const Icon(Icons.open_in_new), onPressed: onOpen);
    } else {
      action = const SizedBox(width: 48);
    }

    return InkWell(
      onTap: job.isDone ? onOpen : null,
      child: Padding(
        padding: const EdgeInsetsDirectional.fromSTEB(16, 10, 4, 10),
        child: Row(
          children: [
            JobThumb(job: job, size: 52),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(job.displayTitle, maxLines: 1, overflow: TextOverflow.ellipsis, style: text.titleSmall),
                  const SizedBox(height: 4),
                  Text(
                    _statusLine(),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: text.bodySmall?.copyWith(color: failed ? scheme.error : scheme.onSurfaceVariant),
                  ),
                  if (job.isActive || job.isPaused) ...[
                    const SizedBox(height: 8),
                    ClipRRect(
                      borderRadius: BorderRadius.circular(4),
                      child: LinearProgressIndicator(
                        value: job.isQueued || (job.progress <= 0 && job.isRunning) ? null : job.progress,
                        minHeight: 5,
                        color: job.isPaused ? scheme.outline : null,
                      ),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(width: 4),
            action,
            PopupMenuButton<String>(
              tooltip: 'خيارات',
              onSelected: (v) {
                if (v == 'remove') guard(context, () => provider.remove(job));
              },
              itemBuilder: (_) => [
                PopupMenuItem(
                  value: 'remove',
                  child: Text(job.isFinished ? 'إزالة من القائمة' : 'إلغاء التحميل'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// A folder card: coloured folder icon, name and how many files.
class FolderCard extends StatelessWidget {
  const FolderCard({super.key, required this.name, required this.count, this.onTap, this.onLongPress, this.color});
  final String name;
  final int count;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final scheme = Theme.of(context).colorScheme;
    return Card(
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        onLongPress: onLongPress,
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(Icons.folder, size: 34, color: color ?? ToolColors.forFolder(name)),
              const SizedBox(height: 6),
              Text(name, maxLines: 1, overflow: TextOverflow.ellipsis, style: text.titleSmall),
              Text(countFiles(count), style: text.bodySmall?.copyWith(color: scheme.onSurfaceVariant)),
            ],
          ),
        ),
      ),
    );
  }
}

/// A round coloured tool button with a label under it.
class ToolTile extends StatelessWidget {
  const ToolTile({super.key, required this.icon, required this.label, required this.color, required this.onTap});
  final IconData icon;
  final String label;
  final Color color;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final text = theme.textTheme;
    final dark = theme.brightness == Brightness.dark;
    // Tonal tile: a soft wash of the tool's colour with the icon in full colour.
    final ink = dark ? Color.lerp(color, Colors.white, 0.35)! : color;
    final wash = Color.alphaBlend(color.withValues(alpha: dark ? 0.24 : 0.13), theme.colorScheme.surface);
    return SizedBox(
      width: 76,
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: Column(
            children: [
              Container(
                width: 54,
                height: 54,
                decoration: BoxDecoration(color: wash, borderRadius: BorderRadius.circular(18)),
                child: Icon(icon, color: ink, size: 26),
              ),
              const SizedBox(height: 6),
              Text(label, maxLines: 2, textAlign: TextAlign.center, style: text.labelMedium, overflow: TextOverflow.ellipsis),
            ],
          ),
        ),
      ),
    );
  }
}

/// A section heading with an optional button at the end.
class SectionHeader extends StatelessWidget {
  const SectionHeader({super.key, required this.title, this.action, this.onAction});
  final String title;
  final String? action;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsetsDirectional.fromSTEB(16, 16, 8, 4),
      child: Row(
        children: [
          Expanded(child: Text(title, style: Theme.of(context).textTheme.titleMedium)),
          if (action != null) TextButton(onPressed: onAction, child: Text(action!)),
        ],
      ),
    );
  }
}

/// Asks for a line of text: a new name, a folder name.
Future<String?> askText(
  BuildContext context, {
  required String title,
  String initial = '',
  String hint = '',
  String confirm = 'حفظ',
}) {
  final controller = TextEditingController(text: initial);
  controller.selection = TextSelection(baseOffset: 0, extentOffset: initial.length);
  return showDialog<String>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(title),
      content: TextField(
        controller: controller,
        autofocus: true,
        decoration: InputDecoration(hintText: hint),
        onSubmitted: (v) => Navigator.pop(ctx, v.trim()),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('إلغاء')),
        FilledButton(onPressed: () => Navigator.pop(ctx, controller.text.trim()), child: Text(confirm)),
      ],
    ),
  ).then((v) => (v == null || v.isEmpty) ? null : v);
}

Future<bool> confirmAction(BuildContext context, {required String title, required String body, String confirm = 'حذف'}) async {
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(title),
      content: Text(body),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('إلغاء')),
        FilledButton(
          style: FilledButton.styleFrom(backgroundColor: Theme.of(ctx).colorScheme.error),
          onPressed: () => Navigator.pop(ctx, true),
          child: Text(confirm),
        ),
      ],
    ),
  );
  return ok == true;
}
