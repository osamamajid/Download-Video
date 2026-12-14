import 'package:flutter_test/flutter_test.dart';
import 'package:video_downloader/models/models.dart';
import 'package:video_downloader/utils/format.dart';

void main() {
  test('sizes read in Arabic units', () {
    expect(formatBytes(0), '0 ب');
    String b(num n) => formatBytes(n).replaceAll('\u200F', '');
    expect(b(512), '512 ب');
    expect(b(1536), '1.5 ك.ب');
    expect(b(42 * 1024 * 1024), '42 م.ب');
    expect(b(3 * 1024 * 1024 * 1024), '3 ج.ب');
  });

  test('clock and counts', () {
    expect(formatClock(75), '1:15');
    expect(formatClock(3700), '1:01:40');
    expect(formatClockFine(724.5), '12:04.5');
    expect(countFiles(1), 'ملف واحد');
    expect(countFiles(2), 'ملفان');
    expect(countFiles(6), '6 ملفات');
    expect(countFiles(24), '24 ملفًا');
  });

  test('finds every link in pasted text, once each', () {
    const text = 'شوف هذا https://youtu.be/abc123، وهذا\nhttps://www.tiktok.com/@a/video/1 و https://youtu.be/abc123';
    expect(extractLinks(text), ['https://youtu.be/abc123', 'https://www.tiktok.com/@a/video/1']);
    expect(extractLinks('لا يوجد رابط'), isEmpty);
  });

  test('dates say today and yesterday', () {
    final now = DateTime(2026, 12, 14, 9);
    expect(formatDate(DateTime(2026, 12, 14, 8, 5), now: now), 'اليوم 08:05');
    expect(formatDate(DateTime(2026, 12, 13, 22), now: now), 'أمس');
    expect(formatDate(DateTime(2026, 11, 2), now: now), '2/11/2026');
  });

  test('parses server answers', () {
    final job = Job.fromJson({
      'id': 'j1',
      'kind': 'video',
      'status': 'paused',
      'progress': 0.4,
      'downloadedBytes': 40,
      'totalBytes': 100,
      'title': 'مقطع',
    });
    expect(job.isPaused, isTrue);
    expect(job.isActive, isFalse);
    expect(job.progress, 0.4);

    final f = LibraryFile.fromJson({
      'name': 'song-1a2b3c4d.mp3',
      'title': 'أغنية',
      'type': 'audio',
      'kind': 'audio',
      'ext': 'mp3',
      'size': 1000,
      'date': '2026-12-14T08:00:00.000Z',
      'path': '/downloads/audios/song-1a2b3c4d.mp3',
      'folder': 'صوتيات',
      'pinned': true,
      'duration': 61.5,
    });
    expect(f.hasSound, isTrue);
    expect(f.pinned, isTrue);
    expect(f.key, 'audio/song-1a2b3c4d.mp3');

    final info = MediaInfo.fromJson({
      'kind': 'file',
      'title': 'كتاب',
      'file': {'ext': 'pdf', 'size': 2048},
      'formats': [],
    }, 'https://x.test/book.pdf');
    expect(info.isFile, isTrue);
    expect(info.fileExt, 'pdf');
    expect(info.url, 'https://x.test/book.pdf');
  });
}
