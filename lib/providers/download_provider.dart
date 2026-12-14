import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:url_launcher/url_launcher.dart';

import '../models/models.dart';
import '../services/api.dart';
import '../services/file_share.dart';
import '../services/native_bridge.dart';
import '../utils/format.dart';

export '../models/models.dart';
export '../services/api.dart' show ApiException;

/// Everything the screens show: the download list, the files and folders on
/// the server, and what the server can do.
class DownloadProvider extends ChangeNotifier {
  DownloadProvider({
    required String serverUrl,
    this.pollInterval = const Duration(milliseconds: 900),
    http.Client? client,
  })  : _client = client,
        _api = Api(serverUrl, client: client);

  final http.Client? _client;

  Api _api;
  final Duration pollInterval;
  Timer? _timer;
  bool _polling = false;
  bool notificationsEnabled = true;

  List<Job> jobs = [];
  List<LibraryFile> files = [];
  List<FolderInfo> folders = [];
  ServerStatus? status;
  String? statusError;
  bool loadingFiles = false;
  bool filesLoaded = false;

  /// A link that arrived from the share menu, waiting for the home screen.
  String? pendingSharedText;

  Api get api => _api;
  String get serverUrl => _api.baseUrl;

  void setServerUrl(String url) {
    if (url == _api.baseUrl) return;
    _api = Api(url, client: _client);
    jobs = [];
    files = [];
    folders = [];
    status = null;
    filesLoaded = false;
    notifyListeners();
    refreshAll();
  }

  Future<void> refreshAll() async {
    await Future.wait([checkServer(), refreshFiles(), refreshJobs()]);
  }

  Future<ServerStatus?> checkServer() async {
    try {
      status = await _api.health();
      statusError = null;
    } on ApiException catch (e) {
      status = null;
      statusError = e.message;
    }
    notifyListeners();
    return status;
  }

  // Download list -----------------------------------------------------------

  List<Job> get activeJobs => jobs.where((j) => j.isActive || j.isPaused).toList();
  List<Job> get finishedJobs => jobs.where((j) => j.isFinished).toList();
  bool get hasRunning => jobs.any((j) => j.isActive);

  Future<void> refreshJobs() async {
    try {
      final fresh = await _api.jobs();
      _applyJobs(fresh);
    } catch (_) {}
  }

  void _applyJobs(List<Job> fresh) {
    final before = {for (final j in jobs) j.id: j};
    var newlyDone = false;
    for (final j in fresh) {
      final old = before[j.id];
      if (j.isDone && (old == null || !old.isDone)) {
        newlyDone = true;
        if (old != null) _notifyDone(j);
      }
    }
    jobs = fresh;
    notifyListeners();
    _updateProgressNotification();
    if (newlyDone) refreshFiles();
    _ensurePolling();
  }

  void _ensurePolling() {
    final needed = jobs.any((j) => j.isActive);
    if (needed && _timer == null) {
      _timer = Timer.periodic(pollInterval, (_) => _poll());
    } else if (!needed && _timer != null) {
      _timer!.cancel();
      _timer = null;
    }
  }

  Future<void> _poll() async {
    if (_polling) return;
    _polling = true;
    try {
      _applyJobs(await _api.jobs());
    } catch (_) {
      // Keep the last list; the next tick tries again.
    } finally {
      _polling = false;
    }
  }

  void _updateProgressNotification() {
    if (!notificationsEnabled) return;
    final running = jobs.where((j) => j.isActive).toList();
    if (running.isEmpty) {
      NativeBridge.clearProgress();
      return;
    }
    final first = running.firstWhere((j) => j.isRunning, orElse: () => running.first);
    final more = running.length > 1 ? '‏ · ‏${running.length} في القائمة' : '';
    final sizes = first.totalBytes > 0
        ? '${formatBytes(first.downloadedBytes)} من ${formatBytes(first.totalBytes)}'
        : (first.isQueued ? 'في الانتظار' : 'جارٍ العمل');
    NativeBridge.showProgress(
      title: first.displayTitle,
      text: '$sizes$more',
      percent: (first.progress * 100).round(),
      indeterminate: first.progress <= 0,
    );
  }

  void _notifyDone(Job j) {
    if (!notificationsEnabled) return;
    NativeBridge.showDone(
      title: j.isTool ? 'اكتمل العمل' : 'اكتمل التحميل',
      text: j.file ?? j.displayTitle,
    );
  }

  void _addJobs(List<Job> added) {
    final ids = added.map((j) => j.id).toSet();
    jobs = [...added, ...jobs.where((j) => !ids.contains(j.id))];
    notifyListeners();
    _ensurePolling();
    _updateProgressNotification();
  }

  Future<MediaInfo> fetchInfo(String url) => _api.info(url);

  Future<Job> startDownload({
    required String url,
    required String mode,
    String? quality,
    String? format,
    String? title,
    String? thumbnail,
    String? folder,
  }) async {
    final job = await _api.download(
      url: url,
      mode: mode,
      quality: quality,
      format: format,
      title: title,
      thumbnail: thumbnail,
      folder: folder,
    );
    _addJobs([job]);
    if (folder != null && folder.isNotEmpty) refreshFiles();
    return job;
  }

  Future<List<Job>> startMany(List<String> urls, {required String mode, String? quality, String? format, String? folder}) async {
    final added = await _api.downloadMany(urls: urls, mode: mode, quality: quality, format: format, folder: folder);
    _addJobs(added);
    return added;
  }

  Future<void> _jobAction(Future<void> Function() action) async {
    await action();
    await refreshJobs();
  }

  Future<void> pause(Job j) => _jobAction(() => _api.pauseJob(j.id));
  Future<void> resume(Job j) => _jobAction(() => _api.resumeJob(j.id));
  Future<void> remove(Job j) => _jobAction(() => _api.removeJob(j.id));
  Future<void> pauseAll() => _jobAction(_api.pauseAll);
  Future<void> resumeAll() => _jobAction(_api.resumeAll);
  Future<void> clearFinished() => _jobAction(_api.clearFinished);

  // Files -------------------------------------------------------------------

  Future<void> refreshFiles() async {
    loadingFiles = true;
    notifyListeners();
    try {
      final (f, d) = await _api.files();
      files = f;
      folders = d;
      filesLoaded = true;
    } catch (_) {
    } finally {
      loadingFiles = false;
      notifyListeners();
    }
  }

  LibraryFile? findFile(String type, String name) {
    for (final f in files) {
      if (f.type == type && f.name == name) return f;
    }
    return null;
  }

  Future<LibraryFile> _change(LibraryFile f, Map<String, dynamic> changes) async {
    final updated = await _api.updateFile(f, changes);
    await refreshFiles();
    return updated;
  }

  Future<LibraryFile> rename(LibraryFile f, String title) => _change(f, {'title': title});
  Future<LibraryFile> move(LibraryFile f, String? folder) => _change(f, {'folder': folder});
  Future<LibraryFile> setPinned(LibraryFile f, bool pinned) => _change(f, {'pinned': pinned});

  Future<LibraryFile> copy(LibraryFile f) async {
    final c = await _api.copyFile(f);
    await refreshFiles();
    return c;
  }

  Future<void> delete(LibraryFile f) async {
    await _api.deleteFile(f);
    files = files.where((x) => x.key != f.key).toList();
    notifyListeners();
    await refreshFiles();
  }

  Future<LibraryFile> upload(String name, Uint8List bytes, {String? folder}) async {
    final f = await _api.upload(name, bytes, folder: folder);
    await refreshFiles();
    return f;
  }

  Future<void> createFolder(String name) async {
    await _api.createFolder(name);
    await refreshFiles();
  }

  Future<void> renameFolder(String from, String to) async {
    await _api.renameFolder(from, to);
    await refreshFiles();
  }

  Future<void> deleteFolder(String name) async {
    await _api.deleteFolder(name);
    await refreshFiles();
  }

  String fileUrl(LibraryFile f) => _api.fileUrl(f);
  String thumbnailUrl(LibraryFile f) => _api.thumbnailUrl(f);

  Future<void> share(LibraryFile f) => shareRemoteFile(fileUrl(f), f.name, text: f.title);

  Future<void> openExternally(LibraryFile f) async {
    final ok = await launchUrl(Uri.parse(fileUrl(f)), mode: LaunchMode.externalApplication);
    if (!ok) throw const ApiException('لا يوجد تطبيق يفتح هذا الملف');
  }

  // Tools -------------------------------------------------------------------

  Future<Job> _runTool(Future<Job> Function() start) async {
    final job = await start();
    _addJobs([job]);
    return job;
  }

  Future<Waveform> waveform(LibraryFile f, {int points = 120}) => _api.waveform(f, points: points);

  Future<Job> trim(LibraryFile f,
          {required double start, required double end, bool fadeIn = false, bool fadeOut = false, String purpose = 'clip'}) =>
      _runTool(() => _api.trim(f, start: start, end: end, fadeIn: fadeIn, fadeOut: fadeOut, purpose: purpose));

  Future<Job> compress(LibraryFile f, {String level = 'medium'}) => _runTool(() => _api.compress(f, level: level));
  Future<Job> separate(LibraryFile f, {required String remove}) => _runTool(() => _api.separate(f, remove: remove));
  Future<Job> removeBackground(LibraryFile f) => _runTool(() => _api.removeBackground(f));
  Future<Job> sticker(LibraryFile f, {bool removeBg = false}) => _runTool(() => _api.sticker(f, removeBg: removeBg));

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }
}
