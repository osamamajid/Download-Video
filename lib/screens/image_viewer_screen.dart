import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../providers/download_provider.dart';
import '../widgets/common.dart';
import '../widgets/file_actions.dart';

class ImageViewerScreen extends StatelessWidget {
  const ImageViewerScreen({super.key, required this.file});
  final LibraryFile file;

  @override
  Widget build(BuildContext context) {
    final provider = context.read<DownloadProvider>();
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
        title: Text(file.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white, fontSize: 18)),
        actions: [
          IconButton(
            tooltip: 'مشاركة',
            icon: const Icon(Icons.share_outlined),
            onPressed: () => guard(context, () => provider.share(file)),
          ),
          IconButton(
            tooltip: 'ملصق واتساب',
            icon: const Icon(Icons.emoji_emotions_outlined),
            onPressed: () => runTool(context, ToolKind.sticker, file),
          ),
        ],
      ),
      body: InteractiveViewer(
        maxScale: 5,
        child: Center(
          child: Image.network(
            provider.fileUrl(file),
            errorBuilder: (_, __, ___) => const Text('تعذر عرض الصورة', style: TextStyle(color: Colors.white)),
          ),
        ),
      ),
    );
  }
}
