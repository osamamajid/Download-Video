import 'package:chewie/chewie.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:video_player/video_player.dart';

import '../providers/download_provider.dart';
import '../utils/format.dart';
import '../widgets/common.dart';

/// Plays a video or a sound file straight from the server.
class MediaPlayerScreen extends StatefulWidget {
  const MediaPlayerScreen({super.key, required this.file});
  final LibraryFile file;

  @override
  State<MediaPlayerScreen> createState() => _MediaPlayerScreenState();
}

class _MediaPlayerScreenState extends State<MediaPlayerScreen> {
  VideoPlayerController? _video;
  ChewieController? _chewie;
  String? _error;

  @override
  void initState() {
    super.initState();
    _init();
  }

  Future<void> _init() async {
    final url = context.read<DownloadProvider>().fileUrl(widget.file);
    try {
      // video_player plays sound files too, so one controller drives both.
      final c = VideoPlayerController.networkUrl(Uri.parse(url));
      _video = c;
      await c.initialize();
      if (!mounted) return;
      if (widget.file.isVideo) {
        final scheme = Theme.of(context).colorScheme;
        _chewie = ChewieController(
          videoPlayerController: c,
          aspectRatio: c.value.aspectRatio == 0 ? 16 / 9 : c.value.aspectRatio,
          allowFullScreen: true,
          materialProgressColors: ChewieProgressColors(
            playedColor: scheme.primary,
            handleColor: scheme.primary,
            bufferedColor: Colors.white38,
            backgroundColor: Colors.white24,
          ),
        );
      }
      setState(() {});
    } catch (e) {
      if (mounted) setState(() => _error = 'تعذر تشغيل الملف');
    }
  }

  @override
  void dispose() {
    _chewie?.dispose();
    _video?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final f = widget.file;
    final provider = context.read<DownloadProvider>();
    final dark = f.isVideo;
    final scheme = Theme.of(context).colorScheme;

    return Scaffold(
      backgroundColor: dark ? Colors.black : null,
      appBar: AppBar(
        backgroundColor: dark ? Colors.black : null,
        foregroundColor: dark ? Colors.white : null,
        title: Text(f.title, maxLines: 1, overflow: TextOverflow.ellipsis,
            style: dark ? const TextStyle(color: Colors.white, fontSize: 18) : null),
        actions: [
          IconButton(
            tooltip: 'مشاركة',
            icon: const Icon(Icons.share_outlined),
            onPressed: () => guard(context, () => provider.share(f)),
          ),
        ],
      ),
      body: _error != null
          ? Center(child: Text(_error!, style: TextStyle(color: dark ? Colors.white : scheme.error)))
          : _video == null || !_video!.value.isInitialized
              ? const Center(child: CircularProgressIndicator())
              : f.isVideo
                  ? Center(child: Chewie(controller: _chewie!))
                  : _AudioPlayer(controller: _video!, file: f),
    );
  }
}

class _AudioPlayer extends StatelessWidget {
  const _AudioPlayer({required this.controller, required this.file});
  final VideoPlayerController controller;
  final LibraryFile file;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          children: [
            const Spacer(),
            Container(
              width: 220,
              height: 220,
              decoration: BoxDecoration(
                color: scheme.primaryContainer,
                borderRadius: BorderRadius.circular(32),
              ),
              child: Icon(Icons.music_note_rounded, size: 110, color: scheme.onPrimaryContainer),
            ),
            const SizedBox(height: 28),
            Text(file.title, textAlign: TextAlign.center, maxLines: 2, style: text.titleLarge),
            const SizedBox(height: 4),
            Text('${file.ext.toUpperCase()}‏ · ‏${formatBytes(file.size)}',
                style: text.bodyMedium?.copyWith(color: scheme.onSurfaceVariant)),
            const Spacer(),
            ValueListenableBuilder<VideoPlayerValue>(
              valueListenable: controller,
              builder: (context, v, _) {
                final total = v.duration.inMilliseconds.toDouble();
                final pos = v.position.inMilliseconds.clamp(0, total.toInt()).toDouble();
                return Column(
                  children: [
                    Slider(
                      value: total == 0 ? 0 : pos,
                      max: total == 0 ? 1 : total,
                      onChanged: (x) => controller.seekTo(Duration(milliseconds: x.round())),
                    ),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 24),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Text(formatClock(pos / 1000), style: text.bodySmall),
                          Text(formatClock(total / 1000), style: text.bodySmall),
                        ],
                      ),
                    ),
                    const SizedBox(height: 12),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        IconButton(
                          tooltip: 'رجوع 10 ثوانٍ',
                          iconSize: 32,
                          icon: const Icon(Icons.replay_10),
                          onPressed: () => controller.seekTo(v.position - const Duration(seconds: 10)),
                        ),
                        const SizedBox(width: 16),
                        IconButton.filled(
                          tooltip: v.isPlaying ? 'إيقاف مؤقت' : 'تشغيل',
                          iconSize: 44,
                          icon: Icon(v.isPlaying ? Icons.pause : Icons.play_arrow),
                          onPressed: () => v.isPlaying ? controller.pause() : controller.play(),
                        ),
                        const SizedBox(width: 16),
                        IconButton(
                          tooltip: 'تقديم 10 ثوانٍ',
                          iconSize: 32,
                          icon: const Icon(Icons.forward_10),
                          onPressed: () => controller.seekTo(v.position + const Duration(seconds: 10)),
                        ),
                      ],
                    ),
                  ],
                );
              },
            ),
            const SizedBox(height: 24),
          ],
        ),
      ),
    );
  }
}
