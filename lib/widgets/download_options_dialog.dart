import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../providers/download_provider.dart';
import '../providers/settings_provider.dart';

class DownloadOptionsDialog extends StatefulWidget {
  final VideoInfo videoInfo;
  final String videoUrl;

  /// Open the dialog with "audio only" already selected.
  final bool audioOnly;

  const DownloadOptionsDialog({
    super.key,
    required this.videoInfo,
    required this.videoUrl,
    this.audioOnly = false,
  });

  @override
  State<DownloadOptionsDialog> createState() => _DownloadOptionsDialogState();
}

class _DownloadOptionsDialogState extends State<DownloadOptionsDialog> {
  VideoFormat? _selectedFormat;
  bool _downloadAsAudio = false;

  @override
  void initState() {
    super.initState();
    _downloadAsAudio = widget.audioOnly || !widget.videoInfo.hasVideo;
    final formats = widget.videoInfo.formats
        .where((f) => f.hasVideo && f.hasAudio)
        .toList();
    if (formats.isNotEmpty) {
      // Start on the default quality from the settings (best, 1080p, 720p,
      // 480p), or the closest lower one the video has.
      final wanted = context.read<SettingsProvider>().defaultQuality;
      final wantedHeight = int.tryParse(wanted.replaceAll('p', ''));
      _selectedFormat = formats.first;
      if (wantedHeight != null) {
        for (final f in formats) {
          final height = int.tryParse(f.quality.replaceAll('p', ''));
          if (height != null && height <= wantedHeight) {
            _selectedFormat = f;
            break;
          }
        }
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final formats = widget.videoInfo.formats
        .where((f) => f.hasVideo && f.hasAudio)
        .toList();

    return Dialog(
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
      ),
      child: Container(
        constraints: const BoxConstraints(maxWidth: 400, maxHeight: 600),
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Header
            Row(
              children: [
                Icon(
                  Icons.download_rounded,
                  color: theme.colorScheme.primary,
                  size: 28,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    'خيارات التحميل',
                    style: theme.textTheme.titleLarge?.copyWith(
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
                IconButton(
                  icon: const Icon(Icons.close_rounded),
                  onPressed: () => Navigator.of(context).pop(),
                ),
              ],
            ),
            const SizedBox(height: 20),

            // Video Title
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: theme.colorScheme.primary.withOpacity(0.1),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Text(
                widget.videoInfo.title,
                style: theme.textTheme.bodyMedium?.copyWith(
                  fontWeight: FontWeight.w500,
                ),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            const SizedBox(height: 20),

            // Download type: video or audio only
            if (widget.videoInfo.hasVideo)
              SegmentedButton<bool>(
                segments: const [
                  ButtonSegment(
                    value: false,
                    icon: Icon(Icons.videocam_rounded),
                    label: Text('فيديو'),
                  ),
                  ButtonSegment(
                    value: true,
                    icon: Icon(Icons.music_note_rounded),
                    label: Text('صوت فقط'),
                  ),
                ],
                selected: {_downloadAsAudio},
                onSelectionChanged: (value) {
                  setState(() {
                    _downloadAsAudio = value.first;
                  });
                },
              ),
            const SizedBox(height: 8),
            Text(
              _downloadAsAudio
                  ? 'MP3 - الصوت فقط بأعلى جودة متاحة'
                  : 'MP4 - فيديو مع الصوت',
              textAlign: TextAlign.center,
              style: theme.textTheme.bodySmall?.copyWith(
                color: Colors.grey.shade600,
              ),
            ),
            const SizedBox(height: 20),

            // Quality Selector (only for video)
            if (!_downloadAsAudio && formats.isNotEmpty) ...[
              Text(
                'اختر الجودة:',
                style: theme.textTheme.titleSmall?.copyWith(
                  fontWeight: FontWeight.bold,
                ),
              ),
              const SizedBox(height: 12),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: Colors.grey.shade300),
                ),
                child: DropdownButtonFormField<VideoFormat>(
                  value: _selectedFormat,
                  decoration: const InputDecoration(
                    border: InputBorder.none,
                    contentPadding: EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                  ),
                  items: formats.map((f) {
                    String qualityLabel = f.quality;
                    if (qualityLabel == 'best') {
                      qualityLabel = 'أفضل جودة';
                    }
                    if (f.filesize > 0) {
                      qualityLabel = '$qualityLabel  (~${_formatSize(f.filesize)})';
                    }

                    return DropdownMenuItem(
                      value: f,
                      child: Row(
                        children: [
                          Icon(
                            _getQualityIcon(f.quality),
                            size: 18,
                            color: theme.colorScheme.primary,
                          ),
                          const SizedBox(width: 8),
                          Text(qualityLabel),
                        ],
                      ),
                    );
                  }).toList(),
                  onChanged: (val) {
                    setState(() {
                      _selectedFormat = val;
                    });
                  },
                ),
              ),
              const SizedBox(height: 20),
            ],

            // Download Button
            SizedBox(
              width: double.infinity,
              child: ElevatedButton.icon(
                onPressed: () {
                  final provider = Provider.of<DownloadProvider>(context, listen: false);
                  Navigator.of(context).pop();
                  
                  if (_downloadAsAudio) {
                    provider.downloadAudio(url: widget.videoUrl);
                  } else {
                    provider.downloadVideo(
                      url: widget.videoUrl,
                      qualityOrItag: _selectedFormat?.itag ?? 'best',
                    );
                  }
                },
                icon: Icon(
                  _downloadAsAudio
                      ? Icons.music_note_rounded
                      : Icons.download_rounded,
                ),
                label: Text(
                  _downloadAsAudio ? 'تحميل الصوت' : 'تحميل الفيديو',
                  style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                style: ElevatedButton.styleFrom(
                  padding: const EdgeInsets.symmetric(vertical: 16),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  String _formatSize(int bytes) {
    if (bytes >= 1024 * 1024 * 1024) {
      return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(1)} GB';
    }
    if (bytes >= 1024 * 1024) {
      return '${(bytes / (1024 * 1024)).toStringAsFixed(0)} MB';
    }
    return '${(bytes / 1024).toStringAsFixed(0)} KB';
  }

  IconData _getQualityIcon(String quality) {
    if (quality.contains('4K') || quality.contains('2160')) {
      return Icons.high_quality_rounded;
    } else if (quality.contains('1080')) {
      return Icons.hd_rounded;
    } else if (quality.contains('720')) {
      return Icons.video_settings_rounded;
    } else {
      return Icons.video_library_rounded;
    }
  }
}

