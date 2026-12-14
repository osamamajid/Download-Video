import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

import '../models/models.dart';

/// An error to show the user as is, in Arabic.
class ApiException implements Exception {
  final String message;
  final int? status;
  const ApiException(this.message, [this.status]);

  @override
  String toString() => message;
}

const _offline = 'تعذر الاتصال بالخادم. تأكد أنه يعمل وأن عنوانه في الإعدادات صحيح.';

/// Talks to the download server.
class Api {
  Api(String baseUrl, {http.Client? client})
      : baseUrl = baseUrl.replaceAll(RegExp(r'/+$'), ''),
        _client = client ?? http.Client();

  final String baseUrl;
  final http.Client _client;

  Uri _u(String path, [Map<String, String>? query]) =>
      Uri.parse('$baseUrl$path').replace(queryParameters: query);

  String fileUrl(LibraryFile f) => '$baseUrl${f.path}';
  String thumbnailUrl(LibraryFile f) =>
      '$baseUrl/api/files/${f.type}/${Uri.encodeComponent(f.name)}/thumbnail';

  String _filePath(LibraryFile f) => '/api/files/${f.type}/${Uri.encodeComponent(f.name)}';

  Future<dynamic> _send(
    String method,
    String path, {
    Object? body,
    Map<String, String>? query,
    Duration timeout = const Duration(seconds: 30),
  }) async {
    final request = http.Request(method, _u(path, query));
    if (body != null) {
      request.headers['Content-Type'] = 'application/json';
      request.body = jsonEncode(body);
    }
    http.Response response;
    try {
      response = await http.Response.fromStream(await _client.send(request).timeout(timeout));
    } on TimeoutException {
      throw const ApiException('الخادم لم يرد في الوقت المناسب. حاول مرة أخرى.');
    } on http.ClientException {
      throw const ApiException(_offline);
    } catch (e) {
      // SocketException and friends on mobile.
      if (e is ApiException) rethrow;
      throw const ApiException(_offline);
    }
    return _decode(response);
  }

  dynamic _decode(http.Response response) {
    dynamic data;
    try {
      data = response.body.isEmpty ? null : jsonDecode(utf8.decode(response.bodyBytes));
    } catch (_) {
      data = null;
    }
    if (response.statusCode >= 400) {
      final msg = data is Map && data['error'] is String
          ? data['error'] as String
          : 'حدث خطأ في الخادم (${response.statusCode})';
      throw ApiException(msg, response.statusCode);
    }
    return data;
  }

  Map<String, dynamic> _map(dynamic d) => (d as Map).cast<String, dynamic>();

  // Server ------------------------------------------------------------------

  Future<ServerStatus> health() async =>
      ServerStatus.fromJson(_map(await _send('GET', '/api/health', timeout: const Duration(seconds: 15))));

  // Links and downloads -----------------------------------------------------

  Future<MediaInfo> info(String url) async {
    final data = await _send('POST', '/api/video/info',
        body: {'url': url}, timeout: const Duration(minutes: 3));
    return MediaInfo.fromJson(_map(data), url);
  }

  Future<Job> download({
    required String url,
    required String mode,
    String? quality,
    String? format,
    String? title,
    String? thumbnail,
    String? folder,
  }) async {
    final data = await _send('POST', '/api/downloads', body: {
      'url': url,
      'mode': mode,
      if (quality != null) 'quality': quality,
      if (format != null) 'format': format,
      if (title != null) 'title': title,
      if (thumbnail != null) 'thumbnail': thumbnail,
      if (folder != null && folder.isNotEmpty) 'folder': folder,
    });
    return Job.fromJson(_map(_map(data)['job']));
  }

  Future<List<Job>> downloadMany({
    required List<String> urls,
    required String mode,
    String? quality,
    String? format,
    String? folder,
  }) async {
    final data = await _send('POST', '/api/downloads', body: {
      'urls': urls,
      'mode': mode,
      if (quality != null) 'quality': quality,
      if (format != null) 'format': format,
      if (folder != null && folder.isNotEmpty) 'folder': folder,
    });
    return ((_map(data)['jobs'] as List?) ?? []).map((j) => Job.fromJson(_map(j))).toList();
  }

  Future<List<Job>> jobs() async {
    final data = await _send('GET', '/api/jobs', timeout: const Duration(seconds: 10));
    return ((_map(data)['jobs'] as List?) ?? []).map((j) => Job.fromJson(_map(j))).toList();
  }

  Future<void> pauseJob(String id) => _send('POST', '/api/jobs/$id/pause');
  Future<void> resumeJob(String id) => _send('POST', '/api/jobs/$id/resume');
  Future<void> removeJob(String id) => _send('DELETE', '/api/jobs/$id');
  Future<void> pauseAll() => _send('POST', '/api/jobs/pause-all');
  Future<void> resumeAll() => _send('POST', '/api/jobs/resume-all');
  Future<void> clearFinished() => _send('POST', '/api/jobs/clear-finished');

  // Library -----------------------------------------------------------------

  Future<(List<LibraryFile>, List<FolderInfo>)> files() async {
    final data = _map(await _send('GET', '/api/files'));
    final files = ((data['files'] as List?) ?? []).map((f) => LibraryFile.fromJson(_map(f))).toList();
    final folders = ((data['folders'] as List?) ?? []).map((f) => FolderInfo.fromJson(_map(f))).toList();
    return (files, folders);
  }

  Future<LibraryFile> updateFile(LibraryFile f, Map<String, dynamic> changes) async =>
      LibraryFile.fromJson(_map(await _send('PATCH', _filePath(f), body: changes)));

  Future<LibraryFile> copyFile(LibraryFile f) async =>
      LibraryFile.fromJson(_map(await _send('POST', '${_filePath(f)}/copy')));

  Future<void> deleteFile(LibraryFile f) => _send('DELETE', _filePath(f));

  Future<Waveform> waveform(LibraryFile f, {int points = 120}) async {
    final data = _map(await _send('GET', '${_filePath(f)}/waveform',
        query: {'points': '$points'}, timeout: const Duration(minutes: 2)));
    final peaks = ((data['peaks'] as List?) ?? []).map((p) => (p as num).toDouble()).toList();
    return Waveform(peaks, (data['duration'] as num?)?.toDouble() ?? 0);
  }

  Future<LibraryFile> upload(String fileName, Uint8List bytes, {String? folder}) async {
    final request = http.Request('POST', _u('/api/files/upload'))
      ..headers['Content-Type'] = 'application/octet-stream'
      ..headers['X-File-Name'] = Uri.encodeComponent(fileName)
      ..bodyBytes = bytes;
    if (folder != null && folder.isNotEmpty) request.headers['X-Folder'] = Uri.encodeComponent(folder);
    http.Response response;
    try {
      response = await http.Response.fromStream(await _client.send(request).timeout(const Duration(minutes: 10)));
    } catch (_) {
      throw const ApiException(_offline);
    }
    return LibraryFile.fromJson(_map(_decode(response)));
  }

  Future<void> createFolder(String name) => _send('POST', '/api/folders', body: {'name': name});
  Future<void> renameFolder(String from, String to) =>
      _send('PATCH', '/api/folders/${Uri.encodeComponent(from)}', body: {'name': to});
  Future<void> deleteFolder(String name) => _send('DELETE', '/api/folders/${Uri.encodeComponent(name)}');

  // Tools -------------------------------------------------------------------

  Future<Job> _tool(String path, Map<String, dynamic> body) async {
    final data = _map(await _send('POST', '/api/tools/$path', body: body));
    return Job.fromJson(_map(data['job']));
  }

  Future<Job> trim(LibraryFile f,
          {required double start, required double end, bool fadeIn = false, bool fadeOut = false, String purpose = 'clip'}) =>
      _tool('trim', {
        'type': f.type,
        'name': f.name,
        'start': start,
        'end': end,
        'fadeIn': fadeIn,
        'fadeOut': fadeOut,
        'purpose': purpose,
      });

  Future<Job> compress(LibraryFile f, {String level = 'medium'}) =>
      _tool('compress', {'name': f.name, 'level': level});

  Future<Job> separate(LibraryFile f, {required String remove}) =>
      _tool('separate', {'type': f.type, 'name': f.name, 'remove': remove});

  Future<Job> removeBackground(LibraryFile f) => _tool('remove-background', {'name': f.name});

  Future<Job> sticker(LibraryFile f, {bool removeBg = false}) =>
      _tool('sticker', {'name': f.name, 'removeBg': removeBg});
}
