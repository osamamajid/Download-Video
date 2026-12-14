import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../providers/download_provider.dart';
import '../providers/settings_provider.dart';
import '../theme.dart';
import '../utils/format.dart';
import '../widgets/common.dart';
import '../widgets/download_sheet.dart';
import '../widgets/file_actions.dart';

/// The first page: paste links, quick tools, the download list, folders.
class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key, required this.onOpenFiles, this.onOpenSettings});

  /// Switches to «ملفاتي», opened at a folder when one is given.
  final void Function(String? folder) onOpenFiles;

  /// Switches to the settings page, to set the server address.
  final VoidCallback? onOpenSettings;

  @override
  State<HomeScreen> createState() => HomeScreenState();
}

class HomeScreenState extends State<HomeScreen> with WidgetsBindingObserver {
  final _link = TextEditingController();
  bool _checking = false;
  String? _clipboardLink;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _link.addListener(() => setState(() {}));
    WidgetsBinding.instance.addPostFrameCallback((_) => _checkClipboard());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _link.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _checkClipboard();
      context.read<DownloadProvider>().refreshJobs();
    }
  }

  /// Offers a link the user copied in another app. Browsers ask before
  /// reading the clipboard, so on the web only the paste button reads it.
  Future<void> _checkClipboard() async {
    if (kIsWeb || !mounted || !context.read<SettingsProvider>().autoDetectLinks) return;
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final links = extractLinks(data?.text ?? '');
    if (!mounted) return;
    final link = links.isEmpty ? null : links.first;
    setState(() => _clipboardLink = (link != null && !_link.text.contains(link)) ? link : null);
  }

  Future<void> _paste() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final text = data?.text?.trim() ?? '';
    if (text.isEmpty) {
      if (mounted) showMessage(context, 'الحافظة فارغة');
      return;
    }
    _link.text = text;
    setState(() => _clipboardLink = null);
  }

  /// A link shared from another app: check it right away.
  void handleSharedText(String text) {
    _link.text = text.trim();
    _submit();
  }

  Future<void> _submit() async {
    final links = extractLinks(_link.text);
    if (links.isEmpty) {
      showMessage(context, 'الصق رابطًا صحيحًا يبدأ بـ http أو https', error: true);
      return;
    }
    FocusScope.of(context).unfocus();
    if (links.length > 1) {
      await showManyLinksSheet(context, links);
      return;
    }
    setState(() => _checking = true);
    final info = await guard(context, () => context.read<DownloadProvider>().fetchInfo(links.first));
    if (!mounted) return;
    setState(() => _checking = false);
    if (info != null) {
      await showDownloadSheet(context, info);
      if (mounted) _link.clear();
    }
  }

  Future<void> _tool(ToolKind tool) async {
    final f = await pickFileForTool(context, tool);
    if (f != null && mounted) await runTool(context, tool, f);
  }

  Future<void> _newFolder() async {
    final name = await askText(context, title: 'مجلد جديد', hint: 'اسم المجلد', confirm: 'إنشاء');
    if (name == null || !mounted) return;
    await guard(context, () => context.read<DownloadProvider>().createFolder(name), done: 'أُنشئ المجلد «$name»');
  }

  Future<void> _manyLinks() async {
    final text = await showDialog<String>(
      context: context,
      builder: (ctx) {
        final c = TextEditingController();
        return AlertDialog(
          title: const Text('عدة روابط'),
          content: TextField(
            controller: c,
            autofocus: true,
            minLines: 4,
            maxLines: 8,
            textDirection: TextDirection.ltr,
            decoration: const InputDecoration(hintText: 'رابط في كل سطر'),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('إلغاء')),
            FilledButton(onPressed: () => Navigator.pop(ctx, c.text), child: const Text('متابعة')),
          ],
        );
      },
    );
    if (text == null || !mounted) return;
    final links = extractLinks(text);
    if (links.isEmpty) {
      showMessage(context, 'لم أجد روابط في النص', error: true);
    } else if (links.length == 1) {
      _link.text = links.first;
      await _submit();
    } else {
      await showManyLinksSheet(context, links);
    }
  }

  void _openJob(Job job) {
    final provider = context.read<DownloadProvider>();
    final f = job.type != null && job.file != null ? provider.findFile(job.type!, job.file!) : null;
    if (f != null) {
      openFile(context, f);
    } else {
      widget.onOpenFiles(null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final provider = context.watch<DownloadProvider>();
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    final active = provider.activeJobs;
    final finished = provider.finishedJobs.take(6).toList();
    final anyRunning = active.any((j) => j.isActive);
    final anyPaused = active.any((j) => j.isPaused);

    final tools = [
      (Icons.content_cut, 'قص الصوت', ToolColors.trim, () => _tool(ToolKind.trim)),
      (Icons.notifications_active_outlined, 'نغمة رنين', ToolColors.ringtone, () => _tool(ToolKind.ringtone)),
      (Icons.compress, 'ضغط فيديو', ToolColors.compress, () => _tool(ToolKind.compress)),
      (Icons.graphic_eq, 'إزالة الصوت', ToolColors.voice, () => _tool(ToolKind.separate)),
      (Icons.auto_fix_high, 'إزالة الخلفية', ToolColors.background, () => _tool(ToolKind.removeBg)),
      (Icons.emoji_emotions_outlined, 'ملصق واتساب', ToolColors.sticker, () => _tool(ToolKind.sticker)),
      (Icons.playlist_add, 'عدة روابط', ToolColors.links, _manyLinks),
      (Icons.create_new_folder_outlined, 'مجلد جديد', ToolColors.folder, _newFolder),
    ];

    return Scaffold(
      appBar: AppBar(
        title: const Text('تحميل الفيديوهات'),
        actions: [
          if (provider.statusError != null)
            IconButton(
              tooltip: 'الخادم غير متصل',
              icon: Icon(Icons.cloud_off, color: scheme.error),
              onPressed: () => showMessage(context, provider.statusError!, error: true),
            ),
          IconButton(tooltip: 'تحديث', icon: const Icon(Icons.refresh), onPressed: provider.refreshAll),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: provider.refreshAll,
        child: ListView(
          padding: const EdgeInsets.only(bottom: 24),
          children: [
            if (provider.statusError != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
                child: Card(
                  color: scheme.errorContainer,
                  child: ListTile(
                    leading: Icon(Icons.cloud_off, color: scheme.onErrorContainer),
                    title: Text('الخادم غير متصل', style: TextStyle(color: scheme.onErrorContainer)),
                    subtitle: Text('شغّل الخادم على الكمبيوتر وضع عنوانه في الإعدادات',
                        style: TextStyle(color: scheme.onErrorContainer)),
                    trailing: TextButton(onPressed: widget.onOpenSettings, child: const Text('ضبط')),
                  ),
                ),
              ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
              child: TextField(
                controller: _link,
                minLines: 1,
                maxLines: 4,
                keyboardType: TextInputType.url,
                textInputAction: TextInputAction.go,
                onSubmitted: (_) => _submit(),
                decoration: InputDecoration(
                  hintText: 'الصق رابطًا أو أكثر',
                  prefixIcon: const Icon(Icons.link),
                  suffixIcon: _link.text.isEmpty
                      ? TextButton.icon(onPressed: _paste, icon: const Icon(Icons.content_paste, size: 18), label: const Text('لصق'))
                      : IconButton(tooltip: 'مسح', icon: const Icon(Icons.close), onPressed: _link.clear),
                ),
              ),
            ),
            if (_clipboardLink != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                child: Card(
                  color: scheme.secondaryContainer,
                  child: ListTile(
                    leading: const Icon(Icons.content_paste_go),
                    title: const Text('رابط في الحافظة'),
                    subtitle: Text(_clipboardLink!, maxLines: 1, overflow: TextOverflow.ellipsis, textDirection: TextDirection.ltr),
                    trailing: TextButton(
                      onPressed: () {
                        _link.text = _clipboardLink!;
                        setState(() => _clipboardLink = null);
                        _submit();
                      },
                      child: const Text('تحميل'),
                    ),
                  ),
                ),
              ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
              child: FilledButton.icon(
                onPressed: _checking ? null : _submit,
                style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52)),
                icon: _checking
                    ? const SizedBox.square(dimension: 18, child: CircularProgressIndicator(strokeWidth: 2))
                    : const Icon(Icons.download),
                label: Text(_checking ? 'جارٍ فحص الرابط…' : 'تحميل'),
              ),
            ),
            const SizedBox(height: 12),
            SizedBox(
              height: 104,
              child: ListView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 10),
                children: [
                  for (final t in tools) ToolTile(icon: t.$1, label: t.$2, color: t.$3, onTap: t.$4),
                ],
              ),
            ),
            if (active.isNotEmpty) ...[
              SectionHeader(
                title: 'قيد التحميل‏ · ‏${active.length}',
                action: anyRunning ? 'إيقاف الكل' : (anyPaused ? 'استئناف الكل' : null),
                onAction: () => guard(context, anyRunning ? provider.pauseAll : provider.resumeAll),
              ),
              for (final j in active) JobTile(key: ValueKey(j.id), job: j),
            ],
            if (finished.isNotEmpty) ...[
              SectionHeader(
                title: 'انتهى مؤخرًا',
                action: 'مسح القائمة',
                onAction: () => guard(context, provider.clearFinished),
              ),
              for (final j in finished) JobTile(key: ValueKey(j.id), job: j, onOpen: () => _openJob(j)),
            ],
            if (active.isEmpty && finished.isEmpty)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
                child: Card(
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Row(
                      children: [
                        Icon(Icons.ios_share, color: scheme.primary),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Text(
                            'لا تحميلات الآن. الصق رابطًا من يوتيوب أو إنستغرام أو تيك توك أو أي موقع، '
                            'أو اضغط «مشاركة» في التطبيق نفسه واختر «تحميل الفيديوهات».',
                            style: text.bodyMedium,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            SectionHeader(title: 'المجلدات', action: 'عرض الكل', onAction: () => widget.onOpenFiles(null)),
            if (provider.folders.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Text('لا توجد مجلدات بعد. أنشئ مجلدًا لترتيب ملفاتك.',
                    style: text.bodyMedium?.copyWith(color: scheme.onSurfaceVariant)),
              )
            else
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: GridView.count(
                  crossAxisCount: 3,
                  shrinkWrap: true,
                  physics: const NeverScrollableScrollPhysics(),
                  mainAxisSpacing: 8,
                  crossAxisSpacing: 8,
                  childAspectRatio: 1.05,
                  children: [
                    for (final f in provider.folders.take(6))
                      FolderCard(name: f.name, count: f.count, onTap: () => widget.onOpenFiles(f.name)),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}
