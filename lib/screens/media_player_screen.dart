import 'package:flutter/material.dart';
import 'package:video_player/video_player.dart';
import 'package:chewie/chewie.dart';
import 'package:provider/provider.dart';
import '../providers/download_provider.dart';

class MediaPlayerScreen extends StatefulWidget {
  final DownloadedFile file;

  const MediaPlayerScreen({super.key, required this.file});

  @override
  State<MediaPlayerScreen> createState() => _MediaPlayerScreenState();
}

class _MediaPlayerScreenState extends State<MediaPlayerScreen> {
  VideoPlayerController? _videoController;
  ChewieController? _chewieController;
  bool _isInitialized = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _initializePlayer();
  }

  Future<void> _initializePlayer() async {
    try {
      final provider = context.read<DownloadProvider>();
      final fileUrl = '${provider.baseUrl}${widget.file.urlPath}';

      // video_player plays audio-only files too (mp3, m4a), so the same
      // controller drives both; audio just gets its own controls below.
      _videoController = VideoPlayerController.networkUrl(Uri.parse(fileUrl));
      await _videoController!.initialize();
      if (!mounted) return;

      if (widget.file.type == 'video') {
        _chewieController = ChewieController(
          videoPlayerController: _videoController!,
          autoPlay: false,
          looping: false,
          aspectRatio: _videoController!.value.aspectRatio,
          allowFullScreen: true,
          allowMuting: true,
          showControls: true,
          materialProgressColors: ChewieProgressColors(
            playedColor: Theme.of(context).colorScheme.primary,
            handleColor: Theme.of(context).colorScheme.primary,
            backgroundColor: Colors.grey,
            bufferedColor: Colors.grey.shade300,
          ),
        );
      }

      setState(() {
        _isInitialized = true;
      });
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = 'فشل في تحميل الملف: $e';
        });
      }
    }
  }

  @override
  void dispose() {
    _videoController?.dispose();
    _chewieController?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Scaffold(
      body: Container(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [
              theme.colorScheme.primary.withOpacity(0.1),
              Colors.black.withOpacity(0.9),
            ],
          ),
        ),
        child: SafeArea(
          child: Column(
            children: [
              // App Bar
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                child: Row(
                  children: [
                    IconButton(
                      icon: const Icon(Icons.arrow_back_rounded,
                          color: Colors.white),
                      onPressed: () => Navigator.of(context).pop(),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        widget.file.name,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 16,
                          fontWeight: FontWeight.bold,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    IconButton(
                      icon:
                          const Icon(Icons.share_rounded, color: Colors.white),
                      onPressed: () {
                        Provider.of<DownloadProvider>(context, listen: false)
                            .shareFile(widget.file);
                      },
                    ),
                  ],
                ),
              ),

              // Player
              Expanded(
                child: Center(
                  child: _error != null
                      ? Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            const Icon(
                              Icons.error_outline_rounded,
                              size: 64,
                              color: Colors.white,
                            ),
                            const SizedBox(height: 16),
                            Text(
                              _error!,
                              style: const TextStyle(color: Colors.white),
                              textAlign: TextAlign.center,
                            ),
                            const SizedBox(height: 24),
                            ElevatedButton(
                              onPressed: () => Navigator.of(context).pop(),
                              child: const Text('رجوع'),
                            ),
                          ],
                        )
                      : !_isInitialized
                          ? const Column(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                CircularProgressIndicator(
                                  valueColor: AlwaysStoppedAnimation<Color>(
                                      Colors.white),
                                ),
                                SizedBox(height: 16),
                                Text(
                                  'جاري التحميل...',
                                  style: TextStyle(color: Colors.white),
                                ),
                              ],
                            )
                          : widget.file.type == 'video'
                              ? Chewie(controller: _chewieController!)
                              : _buildAudioPlayer(theme),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildAudioPlayer(ThemeData theme) {
    return Container(
      padding: const EdgeInsets.all(24),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Container(
            width: 200,
            height: 200,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              gradient: LinearGradient(
                colors: [
                  theme.colorScheme.primary,
                  theme.colorScheme.secondary,
                ],
              ),
              boxShadow: [
                BoxShadow(
                  color: theme.colorScheme.primary.withOpacity(0.5),
                  blurRadius: 30,
                  spreadRadius: 10,
                ),
              ],
            ),
            child: const Icon(
              Icons.music_note_rounded,
              size: 100,
              color: Colors.white,
            ),
          ),
          const SizedBox(height: 32),
          Text(
            widget.file.name,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 20,
              fontWeight: FontWeight.bold,
            ),
            textAlign: TextAlign.center,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
          const SizedBox(height: 24),
          _buildAudioControls(theme),
        ],
      ),
    );
  }

  Widget _buildAudioControls(ThemeData theme) {
    final controller = _videoController!;

    return ValueListenableBuilder<VideoPlayerValue>(
      valueListenable: controller,
      builder: (context, value, _) {
        final duration = value.duration;
        final position =
            value.position > duration ? duration : value.position;
        final maxMs = duration.inMilliseconds.toDouble();
        final finished =
            duration > Duration.zero && position >= duration && !value.isPlaying;

        return Column(
          children: [
            // Time labels stay left-to-right even in the Arabic layout
            Directionality(
              textDirection: TextDirection.ltr,
              child: Column(
                children: [
                  SliderTheme(
                    data: SliderTheme.of(context).copyWith(
                      activeTrackColor: theme.colorScheme.primary,
                      inactiveTrackColor: Colors.white24,
                      thumbColor: Colors.white,
                      overlayColor:
                          theme.colorScheme.primary.withOpacity(0.2),
                    ),
                    child: Slider(
                      min: 0,
                      max: maxMs > 0 ? maxMs : 1,
                      value: maxMs > 0
                          ? position.inMilliseconds.toDouble().clamp(0, maxMs)
                          : 0,
                      onChanged: maxMs > 0
                          ? (v) => controller
                              .seekTo(Duration(milliseconds: v.round()))
                          : null,
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 24),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(
                          _formatDuration(position),
                          style: const TextStyle(color: Colors.white70),
                        ),
                        Text(
                          _formatDuration(duration),
                          style: const TextStyle(color: Colors.white70),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 16),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      IconButton(
                        iconSize: 36,
                        color: Colors.white,
                        tooltip: 'رجوع 10 ثوانٍ',
                        icon: const Icon(Icons.replay_10_rounded),
                        onPressed: () => controller.seekTo(
                          position - const Duration(seconds: 10),
                        ),
                      ),
                      const SizedBox(width: 16),
                      Container(
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: theme.colorScheme.primary,
                        ),
                        child: IconButton(
                          iconSize: 48,
                          color: Colors.white,
                          tooltip: value.isPlaying ? 'إيقاف مؤقت' : 'تشغيل',
                          icon: Icon(
                            value.isPlaying
                                ? Icons.pause_rounded
                                : Icons.play_arrow_rounded,
                          ),
                          onPressed: () async {
                            if (value.isPlaying) {
                              await controller.pause();
                            } else {
                              if (finished) {
                                await controller.seekTo(Duration.zero);
                              }
                              await controller.play();
                            }
                          },
                        ),
                      ),
                      const SizedBox(width: 16),
                      IconButton(
                        iconSize: 36,
                        color: Colors.white,
                        tooltip: 'تقديم 10 ثوانٍ',
                        icon: const Icon(Icons.forward_10_rounded),
                        onPressed: () => controller.seekTo(
                          position + const Duration(seconds: 10),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        );
      },
    );
  }

  String _formatDuration(Duration d) {
    final hours = d.inHours;
    final minutes = d.inMinutes.remainder(60).toString().padLeft(2, '0');
    final seconds = d.inSeconds.remainder(60).toString().padLeft(2, '0');
    return hours > 0 ? '$hours:$minutes:$seconds' : '$minutes:$seconds';
  }
}
