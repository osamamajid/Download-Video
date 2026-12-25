import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../providers/download_provider.dart';
import '../utils/format.dart';
import '../widgets/common.dart';
import '../widgets/file_actions.dart';

enum SortBy { date, name, size, type }

extension on SortBy {
  String get label => switch (this) {
        SortBy.date => 'التاريخ',
        SortBy.name => 'الاسم',
        SortBy.size => 'الحجم',
        SortBy.type => 'النوع',
      };
}

/// «ملفاتي»: search, sort, filter, folders and every file on the server.
class FilesScreen extends StatefulWidget {
  const FilesScreen({super.key});

  @override
  State<FilesScreen> createState() => FilesScreenState();
}

class FilesScreenState extends State<FilesScreen> {
  final _search = TextEditingController();
  String _query = '';
  String _filter = 'all';
  SortBy _sort = SortBy.date;
  String? _folder;
  bool _uploading = false;

  static const _filters = [
    ('all', 'الكل'),
    ('video', 'فيديو'),
    ('audio', 'صوت'),
    ('image', 'صور'),
    ('document', 'مستندات'),
  ];

  void openFolder(String name) => setState(() {
        _folder = name;
        _search.clear();
        _query = '';
      });

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  List<LibraryFile> _visible(List<LibraryFile> all) {
    final q = _query.trim().toLowerCase();
    final list = all.where((f) {
      if (q.isEmpty && _folder != null && f.folder != _folder) return false;
      if (q.isNotEmpty && !f.title.toLowerCase().contains(q) && !f.name.toLowerCase().contains(q)) return false;
      return switch (_filter) {
        'all' => true,
        'document' => f.kind == 'pdf' || f.kind == 'document',
        _ => f.kind == _filter,
      };
    }).toList();
    int byField(LibraryFile a, LibraryFile b) => switch (_sort) {
          SortBy.date => b.date.compareTo(a.date),
          SortBy.name => a.title.compareTo(b.title),
          SortBy.size => b.size.compareTo(a.size),
          SortBy.type => a.kind == b.kind ? b.date.compareTo(a.date) : a.kind.compareTo(b.kind),
        };
    list.sort((a, b) => a.pinned == b.pinned ? byField(a, b) : (a.pinned ? -1 : 1));
    return list;
  }

  Future<void> _chooseSort() async {
    final picked = await showModalBottomSheet<SortBy>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 0, 24, 8),
              child: Text('ترتيب حسب', style: Theme.of(ctx).textTheme.titleLarge),
            ),
            for (final o in const [
              (SortBy.date, 'التاريخ، الأحدث أولًا', Icons.schedule),
              (SortBy.name, 'الاسم', Icons.sort_by_alpha),
              (SortBy.size, 'الحجم، الأكبر أولًا', Icons.straighten),
              (SortBy.type, 'النوع', Icons.category_outlined),
            ])
              ListTile(
                leading: Icon(o.$3),
                title: Text(o.$2),
                trailing: _sort == o.$1 ? Icon(Icons.check, color: Theme.of(ctx).colorScheme.primary) : null,
                selected: _sort == o.$1,
                onTap: () => Navigator.pop(ctx, o.$1),
              ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
    if (picked != null) setState(() => _sort = picked);
  }

  Future<void> _upload() async {
    final result = await FilePicker.platform.pickFiles(withData: true, allowMultiple: true);
    if (result == null || !mounted) return;
    setState(() => _uploading = true);
    final provider = context.read<DownloadProvider>();
    var count = 0;
    for (final file in result.files) {
      final bytes = file.bytes;
      if (bytes == null) continue;
      final ok = await guard(context, () => provider.upload(file.name, bytes, folder: _folder));
      if (ok != null) count++;
    }
    if (!mounted) return;
    setState(() => _uploading = false);
    if (count > 0) showMessage(context, count == 1 ? 'رُفع الملف' : 'رُفع $count ملفات');
  }

  Future<void> _newFolder() async {
    final name = await askText(context, title: 'مجلد جديد', hint: 'اسم المجلد', confirm: 'إنشاء');
    if (name == null || !mounted) return;
    await guard(context, () => context.read<DownloadProvider>().createFolder(name), done: 'أُنشئ المجلد «$name»');
  }

  Future<void> _folderMenu(String name) async {
    final provider = context.read<DownloadProvider>();
    final choice = await showModalBottomSheet<String>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(leading: const Icon(Icons.edit_outlined), title: const Text('إعادة تسمية المجلد'), onTap: () => Navigator.pop(ctx, 'rename')),
            ListTile(
              leading: Icon(Icons.delete_outline, color: Theme.of(ctx).colorScheme.error),
              title: const Text('حذف المجلد'),
              subtitle: const Text('تبقى الملفات، وتخرج من المجلد فقط'),
              onTap: () => Navigator.pop(ctx, 'delete'),
            ),
          ],
        ),
      ),
    );
    if (!mounted) return;
    if (choice == 'rename') {
      final to = await askText(context, title: 'إعادة تسمية المجلد', initial: name);
      if (to == null || to == name || !mounted) return;
      await guard(context, () => provider.renameFolder(name, to), done: 'تغيّر اسم المجلد');
      if (_folder == name) setState(() => _folder = to);
    } else if (choice == 'delete') {
      final ok = await confirmAction(context, title: 'حذف المجلد؟', body: 'سيُحذف المجلد «$name» وتبقى ملفاته في «ملفاتي».');
      if (!ok || !mounted) return;
      await guard(context, () => provider.deleteFolder(name), done: 'حُذف المجلد');
      if (_folder == name) setState(() => _folder = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final provider = context.watch<DownloadProvider>();
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    final files = _visible(provider.files);
    final searching = _query.trim().isNotEmpty;
    final showFolders = _folder == null && !searching && _filter == 'all';
    final loose = provider.files.where((f) => f.folder == null).length;

    return PopScope(
      canPop: _folder == null,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) setState(() => _folder = null);
      },
      child: Scaffold(
        appBar: AppBar(
          leading: _folder != null
              ? IconButton(tooltip: 'رجوع', icon: const Icon(Icons.arrow_back), onPressed: () => setState(() => _folder = null))
              : null,
          title: Text(_folder ?? 'ملفاتي'),
          actions: [
            if (_folder != null)
              IconButton(tooltip: 'خيارات المجلد', icon: const Icon(Icons.more_vert), onPressed: () => _folderMenu(_folder!)),
            IconButton(
              tooltip: 'رفع من الجهاز',
              icon: _uploading
                  ? const SizedBox.square(dimension: 20, child: CircularProgressIndicator(strokeWidth: 2))
                  : const Icon(Icons.upload_file),
              onPressed: _uploading ? null : _upload,
            ),
            if (_folder == null)
              IconButton(tooltip: 'مجلد جديد', icon: const Icon(Icons.create_new_folder_outlined), onPressed: _newFolder),
          ],
        ),
        body: RefreshIndicator(
          onRefresh: provider.refreshFiles,
          child: CustomScrollView(
            slivers: [
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
                  child: TextField(
                    controller: _search,
                    onChanged: (v) => setState(() => _query = v),
                    decoration: InputDecoration(
                      hintText: 'ابحث في ملفاتك',
                      prefixIcon: const Icon(Icons.search),
                      suffixIcon: _query.isEmpty
                          ? null
                          : IconButton(
                              icon: const Icon(Icons.close),
                              onPressed: () => setState(() {
                                _search.clear();
                                _query = '';
                              }),
                            ),
                    ),
                  ),
                ),
              ),
              SliverToBoxAdapter(
                child: SizedBox(
                  height: 44,
                  child: ListView(
                    scrollDirection: Axis.horizontal,
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    children: [
                      ActionChip(
                        avatar: const Icon(Icons.swap_vert, size: 18),
                        label: Text(_sort.label),
                        onPressed: _chooseSort,
                      ),
                      const SizedBox(width: 8),
                      for (final f in _filters) ...[
                        FilterChip(
                          label: Text(f.$2),
                          selected: _filter == f.$1,
                          showCheckmark: false,
                          onSelected: (_) => setState(() => _filter = f.$1),
                        ),
                        const SizedBox(width: 6),
                      ],
                    ],
                  ),
                ),
              ),
              if (showFolders && (provider.folders.isNotEmpty || loose > 0))
                SliverPadding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
                  sliver: SliverGrid.count(
                    crossAxisCount: 3,
                    mainAxisSpacing: 8,
                    crossAxisSpacing: 8,
                    childAspectRatio: 1.05,
                    children: [
                      for (final f in provider.folders)
                        FolderCard(
                          name: f.name,
                          count: f.count,
                          onTap: () => openFolder(f.name),
                          onLongPress: () => _folderMenu(f.name),
                        ),
                    ],
                  ),
                ),
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
                  child: Text(
                    searching ? 'نتائج البحث‏ · ‏${files.length}' : (_folder != null ? countFiles(files.length) : 'كل الملفات‏ · ‏${files.length}'),
                    style: text.titleSmall?.copyWith(color: scheme.onSurfaceVariant),
                  ),
                ),
              ),
              if (!provider.filesLoaded && provider.loadingFiles)
                const SliverFillRemaining(hasScrollBody: false, child: Center(child: CircularProgressIndicator()))
              else if (files.isEmpty)
                SliverFillRemaining(
                  hasScrollBody: false,
                  child: Center(
                    child: Padding(
                      padding: const EdgeInsets.all(32),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(Icons.folder_open, size: 56, color: scheme.outline),
                          const SizedBox(height: 12),
                          Text(
                            searching ? 'لا شيء يطابق «$_query»' : 'لا توجد ملفات هنا بعد',
                            style: text.titleMedium,
                            textAlign: TextAlign.center,
                          ),
                        ],
                      ),
                    ),
                  ),
                )
              else
                SliverList.builder(
                  itemCount: files.length,
                  itemBuilder: (context, i) => _FileRow(file: files[i]),
                ),
              const SliverToBoxAdapter(child: SizedBox(height: 24)),
            ],
          ),
        ),
      ),
    );
  }
}

class _FileRow extends StatelessWidget {
  const _FileRow({required this.file});
  final LibraryFile file;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final f = file;
    final meta = [
      f.ext.toUpperCase(),
      if (f.duration != null && f.duration! > 0) formatClock(f.duration!),
      formatBytes(f.size),
      formatDate(f.date),
    ].join('‏ · ‏');
    return ListTile(
      leading: FileThumb(file: f, size: 52),
      minVerticalPadding: 10,
      title: Row(
        children: [
          if (f.pinned) ...[Icon(Icons.push_pin, size: 16, color: scheme.primary), const SizedBox(width: 4)],
          Expanded(child: Text(f.title, maxLines: 1, overflow: TextOverflow.ellipsis)),
        ],
      ),
      subtitle: Text(meta, maxLines: 1, overflow: TextOverflow.ellipsis),
      trailing: IconButton(tooltip: 'خيارات', icon: const Icon(Icons.more_vert), onPressed: () => showFileActions(context, f)),
      onTap: () => openFile(context, f),
      onLongPress: () => showFileActions(context, f),
    );
  }
}
