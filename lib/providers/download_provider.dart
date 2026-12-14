import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

class VideoInfo {
  final String title;
  final String? thumbnail;
  final int? durationSeconds;
  final List<VideoFormat> formats;

  /// Site name from the server, e.g. youtube, instagram, tiktok, other.
  final String platform;

  /// False for audio-only sources (SoundCloud, podcasts...): only the audio
  /// download is offered then.
  final bool hasVideo;

  VideoInfo({
    required this.title,
    required this.thumbnail,
    required this.durationSeconds,
    required this.formats,
    this.platform = 'other',
    this.hasVideo = true,
  });
}

class VideoFormat {
  final String quality;
  final String container;
  final bool hasVideo;
  final bool hasAudio;
  final String itag;

  /// Estimated size in bytes, 0 when the site does not say.
  final int filesize;

  VideoFormat({
    required this.quality,
    required this.container,
    required this.hasVideo,
    required this.hasAudio,
    required this.itag,
    this.filesize = 0,
  });
}

class DownloadedFile {
  final String name;
  final String type; // video | audio
  final int size;
  final DateTime date;
  final String urlPath;

  DownloadedFile({
    required this.name,
    required this.type,
    required this.size,
    required this.date,
    required this.urlPath,
  });
}

class DownloadProvider extends ChangeNotifier {
  // اكتشاف المنصة تلقائياً واستخدام الـ URL المناسب
  String get baseUrl {
    if (kIsWeb) {
      return 'http://localhost:3000'; // للويب
    } else if (Platform.isAndroid) {
      return 'http://10.0.2.2:3000'; // لـ Android emulator
    } else if (Platform.isIOS) {
      return 'http://localhost:3000'; // لـ iOS simulator
    } else {
      return 'http://localhost:3000'; // للـ desktop
    }
    // على جهاز موبايل حقيقي غيّرها إلى IP جهاز الكمبيوتر على نفس الشبكة
    // مثال: 'http://192.168.1.10:3000'
  }

  bool loadingInfo = false;
  bool downloading = false;
  double progress = 0;

  /// 'starting' | 'downloading' | 'processing' while a download runs.
  String? downloadStage;
  String? error;

  VideoInfo? currentVideo;
  List<DownloadedFile> files = [];

  Future<void> fetchVideoInfo(String url) async {
    error = null;
    loadingInfo = true;
    notifyListeners();
    try {
      final response = await http.post(
        Uri.parse('$baseUrl/api/video/info'),
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({'url': url}),
      );

      if (response.statusCode != 200) {
        throw Exception(
          _serverError(response.body) ?? 'فشل في جلب معلومات الفيديو',
        );
      }

      final data = jsonDecode(response.body) as Map<String, dynamic>;
      final formatsJson = (data['formats'] as List?) ?? [];

      currentVideo = VideoInfo(
        title: data['title'] ?? 'بدون عنوان',
        thumbnail: data['thumbnail'] as String?,
        durationSeconds: int.tryParse('${data['duration']}'),
        platform: '${data['platform'] ?? 'other'}',
        hasVideo: data['hasVideo'] != false,
        formats: formatsJson
            .map(
              (f) => VideoFormat(
                quality: '${f['quality']}',
                container: '${f['container'] ?? 'mp4'}',
                hasVideo: f['hasVideo'] == true,
                hasAudio: f['hasAudio'] == true,
                itag: '${f['itag']}',
                filesize: (f['filesize'] as num?)?.toInt() ?? 0,
              ),
            )
            .toList(),
      );
    } on SocketException {
      error = 'تعذر الاتصال بالخادم. تأكد أن الخادم يعمل وأن العنوان صحيح.';
      currentVideo = null;
    } catch (e) {
      error = _message(e);
      currentVideo = null;
    } finally {
      loadingInfo = false;
      notifyListeners();
    }
  }

  Future<void> refreshFiles() async {
    try {
      final response = await http.get(Uri.parse('$baseUrl/api/files'));
      if (response.statusCode != 200) return;

      final data = jsonDecode(response.body) as Map<String, dynamic>;
      final videos = (data['videos'] as List? ?? [])
          .map(
            (f) => DownloadedFile(
              name: f['name'],
              type: 'video',
              size: f['size'],
              date: DateTime.parse(f['date']),
              urlPath: f['path'],
            ),
          )
          .toList();

      final audios = (data['audios'] as List? ?? [])
          .map(
            (f) => DownloadedFile(
              name: f['name'],
              type: 'audio',
              size: f['size'],
              date: DateTime.parse(f['date']),
              urlPath: f['path'],
            ),
          )
          .toList();

      files = [...videos, ...audios]
        ..sort((a, b) => b.date.compareTo(a.date));
      notifyListeners();
    } catch (_) {}
  }

  Future<void> downloadVideo({
    required String url,
    required String qualityOrItag,
  }) {
    return _runDownload(
      endpoint: '/api/video/download',
      body: {'url': url, 'quality': qualityOrItag},
      failureMessage: 'فشل تحميل الفيديو',
    );
  }

  /// Downloads only the sound of the video, as MP3 (or 'm4a').
  Future<void> downloadAudio({required String url, String format = 'mp3'}) {
    return _runDownload(
      endpoint: '/api/audio/download',
      body: {'url': url, 'format': format},
      failureMessage: 'فشل تحميل الصوت',
    );
  }

  /// Starts a download job on the server, then polls it for progress
  /// until it is done or fails.
  Future<void> _runDownload({
    required String endpoint,
    required Map<String, dynamic> body,
    required String failureMessage,
  }) async {
    if (downloading) return;
    downloading = true;
    progress = 0;
    downloadStage = 'starting';
    error = null;
    notifyListeners();

    try {
      final response = await http.post(
        Uri.parse('$baseUrl$endpoint'),
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode(body),
      );

      if (response.statusCode != 200 && response.statusCode != 202) {
        throw Exception(_serverError(response.body) ?? failureMessage);
      }

      final jobId =
          (jsonDecode(response.body) as Map<String, dynamic>)['jobId'];
      if (jobId is! String) {
        throw Exception(failureMessage);
      }

      await _pollJob(jobId, failureMessage);
      await refreshFiles();
    } on SocketException {
      error = 'تعذر الاتصال بالخادم. تأكد أن الخادم يعمل وأن العنوان صحيح.';
    } catch (e) {
      error = _message(e);
    } finally {
      downloading = false;
      progress = 0;
      downloadStage = null;
      notifyListeners();
    }
  }

  Future<void> _pollJob(String jobId, String failureMessage) async {
    const interval = Duration(milliseconds: 800);
    const maxConsecutiveFailures = 10;
    var failures = 0;

    while (true) {
      await Future.delayed(interval);

      http.Response response;
      try {
        response = await http
            .get(Uri.parse('$baseUrl/api/jobs/$jobId'))
            .timeout(const Duration(seconds: 10));
      } catch (_) {
        // Network hiccup: keep polling, give up after several in a row.
        if (++failures >= maxConsecutiveFailures) rethrow;
        continue;
      }

      if (response.statusCode == 404) {
        // The server restarted or forgot the job.
        throw Exception(failureMessage);
      }
      if (response.statusCode != 200) {
        if (++failures >= maxConsecutiveFailures) {
          throw Exception(failureMessage);
        }
        continue;
      }
      failures = 0;

      final job = jsonDecode(response.body) as Map<String, dynamic>;
      final status = job['status'] as String? ?? 'downloading';
      final value = (job['progress'] as num?)?.toDouble() ?? 0;

      if (status == 'done') {
        progress = 1;
        notifyListeners();
        return;
      }
      if (status == 'error') {
        throw Exception(job['error'] ?? failureMessage);
      }

      progress = value.clamp(0.0, 1.0);
      downloadStage = status;
      notifyListeners();
    }
  }

  /// The text of an error without Dart's "Exception: " prefix.
  String _message(Object e) {
    final text = e.toString();
    return text.startsWith('Exception: ') ? text.substring(11) : text;
  }

  String? _serverError(String body) {
    try {
      final data = jsonDecode(body);
      if (data is Map && data['error'] is String) return data['error'];
    } catch (_) {}
    return null;
  }

  Future<void> deleteFile(DownloadedFile file) async {
    try {
      final response = await http.delete(
        Uri.parse('$baseUrl/api/files/${file.type}/${file.name}'),
      );
      if (response.statusCode == 200) {
        files.removeWhere((f) => f.name == file.name && f.type == file.type);
        notifyListeners();
      }
    } catch (_) {}
  }

  Future<void> shareFile(DownloadedFile file) async {
    try {
      // نحمل الملف إلى مجلد مؤقت ثم نشاركه
      final dir = await getTemporaryDirectory();
      final localPath = '${dir.path}/${file.name}';

      final response =
          await http.get(Uri.parse('$baseUrl${file.urlPath}'));
      final localFile = File(localPath);
      await localFile.writeAsBytes(response.bodyBytes);

      await Share.shareXFiles([XFile(localFile.path)], text: file.name);
    } catch (_) {}
  }
}


