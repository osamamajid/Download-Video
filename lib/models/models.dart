/// Data the server sends back, in the shapes the app uses.
library;

int _int(dynamic v) => v is num ? v.toInt() : int.tryParse('$v') ?? 0;
double _double(dynamic v) => v is num ? v.toDouble() : double.tryParse('$v') ?? 0;
String? _str(dynamic v) => v == null ? null : '$v';

/// What a link points to: a video or sound the site serves (kind media) or a
/// plain file such as a picture or PDF (kind file).
class MediaInfo {
  final String kind;
  final String url;
  final String title;
  final String? thumbnail;
  final int duration;
  final String? uploader;
  final String platform;
  final bool hasVideo;
  final List<QualityOption> formats;
  final String? fileExt;
  final int fileSize;

  const MediaInfo({
    required this.kind,
    required this.url,
    required this.title,
    this.thumbnail,
    this.duration = 0,
    this.uploader,
    this.platform = 'other',
    this.hasVideo = true,
    this.formats = const [],
    this.fileExt,
    this.fileSize = 0,
  });

  bool get isFile => kind == 'file';

  factory MediaInfo.fromJson(Map<String, dynamic> j, String url) {
    final file = j['file'] is Map ? j['file'] as Map : const {};
    return MediaInfo(
      kind: '${j['kind'] ?? 'media'}',
      url: _str(j['url']) ?? url,
      title: _str(j['title']) ?? 'بدون عنوان',
      thumbnail: _str(j['thumbnail']),
      duration: _int(j['duration']),
      uploader: _str(j['uploader']),
      platform: _str(j['platform']) ?? 'other',
      hasVideo: j['hasVideo'] != false,
      formats: ((j['formats'] as List?) ?? [])
          .whereType<Map>()
          .map((f) => QualityOption.fromJson(f.cast<String, dynamic>()))
          .toList(),
      fileExt: _str(file['ext']),
      fileSize: _int(file['size']),
    );
  }
}

class QualityOption {
  /// What the server expects back: best, h1080, h720...
  final String id;
  final String label;
  final int size;

  const QualityOption({required this.id, required this.label, this.size = 0});

  factory QualityOption.fromJson(Map<String, dynamic> j) => QualityOption(
        id: '${j['itag']}',
        label: '${j['quality']}',
        size: _int(j['filesize']),
      );
}

/// One entry of the download list: a download or a tool at work.
class Job {
  final String id;
  final String kind; // video | audio | file | tool
  final String? tool;
  final String? url;
  final String? title;
  final String? thumbnail;
  final String? folder;
  final String status; // queued | downloading | processing | paused | done | error | cancelled
  final double progress;
  final int downloadedBytes;
  final int totalBytes;
  final double speed;
  final int? eta;
  final bool pausable;
  final String? note;
  final String? type;
  final String? file;
  final int size;
  final String? error;

  const Job({
    required this.id,
    required this.kind,
    required this.status,
    this.tool,
    this.url,
    this.title,
    this.thumbnail,
    this.folder,
    this.progress = 0,
    this.downloadedBytes = 0,
    this.totalBytes = 0,
    this.speed = 0,
    this.eta,
    this.pausable = true,
    this.note,
    this.type,
    this.file,
    this.size = 0,
    this.error,
  });

  factory Job.fromJson(Map<String, dynamic> j) => Job(
        id: '${j['id']}',
        kind: '${j['kind'] ?? 'video'}',
        tool: _str(j['tool']),
        url: _str(j['url']),
        title: _str(j['title']),
        thumbnail: _str(j['thumbnail']),
        folder: _str(j['folder']),
        status: '${j['status'] ?? 'queued'}',
        progress: _double(j['progress']).clamp(0.0, 1.0),
        downloadedBytes: _int(j['downloadedBytes']),
        totalBytes: _int(j['totalBytes']),
        speed: _double(j['speed']),
        eta: j['eta'] == null ? null : _int(j['eta']),
        pausable: j['pausable'] != false,
        note: _str(j['note']),
        type: _str(j['type']),
        file: _str(j['file']),
        size: _int(j['size']),
        error: _str(j['error']),
      );

  bool get isRunning => status == 'downloading' || status == 'processing';
  bool get isQueued => status == 'queued';
  bool get isPaused => status == 'paused';
  bool get isActive => isRunning || isQueued;
  bool get isDone => status == 'done';
  bool get isFailed => status == 'error';
  bool get isFinished => isDone || isFailed || status == 'cancelled';
  bool get isTool => kind == 'tool';

  String get displayTitle {
    if (title != null && title!.isNotEmpty) return title!;
    if (file != null) return file!;
    return url ?? 'تحميل';
  }
}

/// A file kept on the server.
class LibraryFile {
  final String name;
  final String title;
  final String type; // video | audio | file
  final String kind; // video | audio | image | pdf | document
  final String ext;
  final int size;
  final DateTime date;
  final String path;
  final String? folder;
  final bool pinned;
  final double? duration;
  final String? source;

  const LibraryFile({
    required this.name,
    required this.title,
    required this.type,
    required this.kind,
    required this.ext,
    required this.size,
    required this.date,
    required this.path,
    this.folder,
    this.pinned = false,
    this.duration,
    this.source,
  });

  factory LibraryFile.fromJson(Map<String, dynamic> j) => LibraryFile(
        name: '${j['name']}',
        title: _str(j['title']) ?? '${j['name']}',
        type: '${j['type'] ?? 'file'}',
        kind: '${j['kind'] ?? j['type'] ?? 'document'}',
        ext: '${j['ext'] ?? ''}',
        size: _int(j['size']),
        date: DateTime.tryParse('${j['date']}')?.toLocal() ?? DateTime.now(),
        path: '${j['path']}',
        folder: _str(j['folder']),
        pinned: j['pinned'] == true,
        duration: j['duration'] == null ? null : _double(j['duration']),
        source: _str(j['source']),
      );

  bool get isVideo => kind == 'video';
  bool get isAudio => kind == 'audio';
  bool get isImage => kind == 'image';
  bool get hasSound => isVideo || isAudio;

  String get key => '$type/$name';
}

class FolderInfo {
  final String name;
  final int count;
  const FolderInfo(this.name, this.count);

  factory FolderInfo.fromJson(Map<String, dynamic> j) =>
      FolderInfo('${j['name']}', _int(j['count']));
}

/// What the server can do, from GET /api/health.
class ServerStatus {
  final bool ok;
  final String? ytDlp;
  final bool ffmpeg;
  final bool removeBg;
  final bool aiSeparation;

  const ServerStatus({
    this.ok = false,
    this.ytDlp,
    this.ffmpeg = false,
    this.removeBg = false,
    this.aiSeparation = false,
  });

  factory ServerStatus.fromJson(Map<String, dynamic> j) => ServerStatus(
        ok: j['ok'] == true,
        ytDlp: _str(j['ytDlp']),
        ffmpeg: j['ffmpeg'] == true,
        removeBg: j['removeBg'] == true,
        aiSeparation: j['aiSeparation'] == true,
      );
}

class Waveform {
  final List<double> peaks;
  final double duration;
  const Waveform(this.peaks, this.duration);
}
