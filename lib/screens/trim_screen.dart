import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:video_player/video_player.dart';

import '../providers/download_provider.dart';
import '../utils/format.dart';
import '../widgets/common.dart';

/// Cut a part of a sound or video: a ringtone, a notification sound, an
/// alarm or just a clip. Saves an MP3 next to the original.
class TrimScreen extends StatefulWidget {
  const TrimScreen({super.key, required this.file, this.ringtone = false});
  final LibraryFile file;
  final bool ringtone;

  @override
  State<TrimScreen> createState() => _TrimScreenState();
}

class _TrimScreenState extends State<TrimScreen> {
  Waveform? _wave;
  String? _error;
  late String _purpose = widget.ringtone ? 'ringtone' : 'clip';
  RangeValues _range = const RangeValues(0, 1);
  bool _fadeIn = true;
  bool _fadeOut = true;
  bool _saving = false;

  VideoPlayerController? _player;
  bool _playing = false;
  double _position = 0;
  Timer? _ticker;

  static const _purposes = [
    ('ringtone', 'نغمة رنين', 40.0),
    ('notification', 'نغمة إشعار', 10.0),
    ('alarm', 'منبّه', 60.0),
    ('clip', 'مقطع', 0.0),
  ];

  double get _duration => _wave?.duration ?? widget.file.duration ?? 0;
  double get _length => _range.end - _range.start;
  double get _maxLength => _purposes.firstWhere((p) => p.$1 == _purpose).$3;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final w = await context.read<DownloadProvider>().waveform(widget.file, points: 140);
      if (!mounted) return;
      setState(() {
        _wave = w;
        _range = _defaultRange(w.duration);
      });
    } catch (e) {
      if (mounted) setState(() => _error = e is ApiException ? e.message : 'تعذر قراءة الملف');
    }
  }

  RangeValues _defaultRange(double duration) {
    final max = _maxLength == 0 ? duration : math.min(_maxLength, duration);
    final want = _purpose == 'clip' ? duration : math.min(max, _purpose == 'notification' ? 5.0 : 30.0);
    // Start a little in, where songs usually get going.
    final start = duration > want + 20 ? math.min(15.0, duration - want) : 0.0;
    return RangeValues(start, math.min(duration, start + want));
  }

  void _setRange(RangeValues r) {
    var start = r.start;
    var end = r.end;
    final max = _maxLength;
    if (max > 0 && end - start > max) {
      // Keep the handle the user moved, pull the other one along.
      if (start != _range.start) {
        end = start + max;
      } else {
        start = end - max;
      }
    }
    if (end - start < 1) end = math.min(_duration, start + 1);
    setState(() => _range = RangeValues(start, end));
  }

  Future<void> _togglePlay() async {
    if (_playing) {
      await _player?.pause();
      _ticker?.cancel();
      setState(() => _playing = false);
      return;
    }
    try {
      if (_player == null) {
        final c = VideoPlayerController.networkUrl(Uri.parse(context.read<DownloadProvider>().fileUrl(widget.file)));
        _player = c;
        await c.initialize();
      }
      await _player!.seekTo(Duration(milliseconds: (_range.start * 1000).round()));
      await _player!.play();
      setState(() => _playing = true);
      _ticker?.cancel();
      _ticker = Timer.periodic(const Duration(milliseconds: 100), (_) async {
        final pos = (_player?.value.position.inMilliseconds ?? 0) / 1000;
        if (!mounted) return;
        if (pos >= _range.end) {
          await _player?.pause();
          _ticker?.cancel();
          setState(() {
            _playing = false;
            _position = 0;
          });
        } else {
          setState(() => _position = pos);
        }
      });
    } catch (_) {
      if (mounted) showMessage(context, 'تعذر تشغيل المقطع', error: true);
    }
  }

  Future<void> _save() async {
    setState(() => _saving = true);
    final job = await guard(
      context,
      () => context.read<DownloadProvider>().trim(
            widget.file,
            start: double.parse(_range.start.toStringAsFixed(2)),
            end: double.parse(_range.end.toStringAsFixed(2)),
            fadeIn: _fadeIn,
            fadeOut: _fadeOut,
            purpose: _purpose,
          ),
    );
    if (!mounted) return;
    setState(() => _saving = false);
    if (job != null) {
      Navigator.pop(context);
      showMessage(context, 'جارٍ الحفظ، ستجده في «ملفاتي» باسم «${widget.file.title} - ${_label()}»');
    }
  }

  String _label() => _purposes.firstWhere((p) => p.$1 == _purpose).$2;

  @override
  void dispose() {
    _ticker?.cancel();
    _player?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    final wave = _wave;

    return Scaffold(
      appBar: AppBar(title: Text(widget.ringtone ? 'نغمة رنين' : 'قص الصوت')),
      body: _error != null
          ? Center(child: Padding(padding: const EdgeInsets.all(24), child: Text(_error!, textAlign: TextAlign.center)))
          : wave == null
              ? const Center(child: CircularProgressIndicator())
              : ListView(
                  padding: const EdgeInsets.all(16),
                  children: [
                    Text(widget.file.title, style: text.titleMedium, maxLines: 2, overflow: TextOverflow.ellipsis),
                    const SizedBox(height: 4),
                    Text(
                      _maxLength > 0 ? 'اختر جزءًا حتى ${_maxLength.round()} ثانية' : 'اختر الجزء الذي تريد إبقاءه',
                      style: text.bodyMedium?.copyWith(color: scheme.onSurfaceVariant),
                    ),
                    const SizedBox(height: 20),
                    Directionality(
                      // Time runs left to right on a waveform, as in every audio editor.
                      textDirection: TextDirection.ltr,
                      child: Column(
                        children: [
                          SizedBox(
                            height: 120,
                            child: CustomPaint(
                              size: Size.infinite,
                              painter: _WavePainter(
                                peaks: wave.peaks,
                                start: _duration == 0 ? 0 : _range.start / _duration,
                                end: _duration == 0 ? 1 : _range.end / _duration,
                                playhead: _playing && _duration > 0 ? _position / _duration : null,
                                active: scheme.primary,
                                inactive: scheme.outlineVariant,
                                selection: scheme.primary.withValues(alpha: .10),
                              ),
                            ),
                          ),
                          RangeSlider(
                            values: _range,
                            max: math.max(_duration, 1),
                            onChanged: _setRange,
                          ),
                        ],
                      ),
                    ),
                    Row(
                      children: [
                        _Stat(label: 'البداية', value: formatClockFine(_range.start)),
                        _Stat(label: 'النهاية', value: formatClockFine(_range.end)),
                        _Stat(label: 'المدة', value: '${_length.toStringAsFixed(1)} ث'),
                      ],
                    ),
                    const SizedBox(height: 20),
                    Text('حفظ كـ', style: text.titleSmall),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      children: [
                        for (final p in _purposes)
                          ChoiceChip(
                            label: Text(p.$2),
                            selected: _purpose == p.$1,
                            onSelected: (_) => setState(() {
                              _purpose = p.$1;
                              _setRange(_range);
                            }),
                          ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text('ظهور تدريجي في البداية'),
                      value: _fadeIn,
                      onChanged: (v) => setState(() => _fadeIn = v),
                    ),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text('تلاشي تدريجي في النهاية'),
                      value: _fadeOut,
                      onChanged: (v) => setState(() => _fadeOut = v),
                    ),
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        Expanded(
                          child: OutlinedButton.icon(
                            onPressed: _togglePlay,
                            icon: Icon(_playing ? Icons.stop : Icons.play_arrow),
                            label: Text(_playing ? 'إيقاف' : 'استماع للجزء'),
                            style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(52)),
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: FilledButton.icon(
                            onPressed: _saving ? null : _save,
                            icon: const Icon(Icons.check),
                            label: Text('حفظ ${_label()}'),
                            style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52)),
                          ),
                        ),
                      ],
                    ),
                    if (_purpose != 'clip') ...[
                      const SizedBox(height: 16),
                      Text(
                        'بعد الحفظ: افتح الملف من «ملفاتي» وشاركه أو اختره من إعدادات الصوت في هاتفك.',
                        style: text.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
                      ),
                    ],
                  ],
                ),
    );
  }
}

class _Stat extends StatelessWidget {
  const _Stat({required this.label, required this.value});
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Expanded(
      child: Column(
        children: [
          Text(label, style: text.labelMedium?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant)),
          const SizedBox(height: 2),
          Text(value, style: text.titleMedium, textDirection: TextDirection.ltr),
        ],
      ),
    );
  }
}

class _WavePainter extends CustomPainter {
  _WavePainter({
    required this.peaks,
    required this.start,
    required this.end,
    required this.active,
    required this.inactive,
    required this.selection,
    this.playhead,
  });

  final List<double> peaks;
  final double start;
  final double end;
  final double? playhead;
  final Color active;
  final Color inactive;
  final Color selection;

  @override
  void paint(Canvas canvas, Size size) {
    if (peaks.isEmpty) return;
    final sel = Rect.fromLTRB(size.width * start, 0, size.width * end, size.height);
    canvas.drawRRect(RRect.fromRectAndRadius(sel, const Radius.circular(8)), Paint()..color = selection);
    final step = size.width / peaks.length;
    final bar = math.max(1.5, step * .6);
    final mid = size.height / 2;
    for (var i = 0; i < peaks.length; i++) {
      final x = i * step + step / 2;
      final pos = x / size.width;
      final h = math.max(3.0, peaks[i].clamp(0.0, 1.0) * (size.height - 12));
      final paint = Paint()
        ..color = pos >= start && pos <= end ? active : inactive
        ..strokeWidth = bar
        ..strokeCap = StrokeCap.round;
      canvas.drawLine(Offset(x, mid - h / 2), Offset(x, mid + h / 2), paint);
    }
    if (playhead != null) {
      final x = size.width * playhead!;
      canvas.drawLine(Offset(x, 0), Offset(x, size.height), Paint()
        ..color = active
        ..strokeWidth = 2);
    }
  }

  @override
  bool shouldRepaint(_WavePainter old) =>
      old.start != start || old.end != end || old.playhead != playhead || old.peaks != peaks || old.active != active;
}
