import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:video_downloader/main.dart';
import 'package:video_downloader/providers/download_provider.dart';
import 'package:video_downloader/providers/settings_provider.dart';

/// A pretend server: answers the app's requests and records them.
class FakeServer {
  final requests = <String>[];
  List<Map<String, dynamic>> jobs = [
    {
      'id': 'j1',
      'kind': 'video',
      'status': 'downloading',
      'title': 'رحلة إلى وادي رم',
      'progress': 0.65,
      'downloadedBytes': 42 * 1024 * 1024,
      'totalBytes': 65 * 1024 * 1024,
      'speed': 2 * 1024 * 1024,
      'eta': 11,
      'pausable': true,
    },
  ];

  final files = [
    {
      'name': 'podcast-1a2b3c4d.mp3',
      'title': 'بودكاست الحلقة 312',
      'type': 'audio',
      'kind': 'audio',
      'ext': 'mp3',
      'size': 58 * 1024 * 1024,
      'date': DateTime.now().toIso8601String(),
      'path': '/downloads/audios/podcast-1a2b3c4d.mp3',
      'folder': 'صوتيات',
      'pinned': false,
    },
    {
      'name': 'book.pdf',
      'title': 'كتاب الطبخ',
      'type': 'file',
      'kind': 'pdf',
      'ext': 'pdf',
      'size': 2 * 1024 * 1024,
      'date': DateTime.now().subtract(const Duration(days: 1)).toIso8601String(),
      'path': '/downloads/files/book.pdf',
      'folder': null,
      'pinned': true,
    },
  ];

  late final client = MockClient((req) async {
    requests.add('${req.method} ${req.url.path}');
    http.Response json(Object body, [int status = 200]) =>
        http.Response.bytes(utf8.encode(jsonEncode(body)), status, headers: {'content-type': 'application/json'});
    final path = req.url.path;
    if (path == '/api/health') {
      return json({'ok': true, 'ytDlp': '2026.11.01', 'ffmpeg': true, 'removeBg': false, 'aiSeparation': false});
    }
    if (path == '/api/jobs') return json({'jobs': jobs, 'maxActive': 2});
    if (path == '/api/jobs/j1/pause') {
      jobs = [
        {...jobs.first, 'status': 'paused'},
      ];
      return json(jobs.first);
    }
    if (path == '/api/files') {
      return json({
        'files': files,
        'folders': [
          {'name': 'صوتيات', 'count': 1},
          {'name': 'محاضرات', 'count': 0},
        ],
      });
    }
    return json({'error': 'غير موجود'}, 404);
  });
}

Future<FakeServer> pumpApp(WidgetTester tester) async {
  SharedPreferences.setMockInitialValues({'server_url': 'http://server.test'});
  final server = FakeServer();
  await tester.binding.setSurfaceSize(const Size(420, 900));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  await tester.pumpWidget(VideoDownloaderApp(
    downloads: (url) => DownloadProvider(serverUrl: 'http://server.test', client: server.client, pollInterval: const Duration(hours: 1)),
    settings: SettingsProvider(),
  ));
  await tester.pumpAndSettle();
  return server;
}

void main() {
  testWidgets('an unreachable server shows a banner that leads to the settings', (tester) async {
    SharedPreferences.setMockInitialValues({'server_url': 'http://server.test'});
    await tester.binding.setSurfaceSize(const Size(420, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final offline = MockClient((_) async => throw http.ClientException('offline'));
    await tester.pumpWidget(VideoDownloaderApp(
      downloads: (url) => DownloadProvider(serverUrl: 'http://server.test', client: offline),
      settings: SettingsProvider(),
    ));
    await tester.pumpAndSettle();

    expect(find.text('الخادم غير متصل'), findsOneWidget);
    await tester.tap(find.text('ضبط'));
    await tester.pumpAndSettle();
    expect(find.text('عنوان الخادم'), findsOneWidget);
  });

  testWidgets('home shows the link field, tools, downloads and folders', (tester) async {
    await pumpApp(tester);

    expect(find.text('تحميل الفيديوهات'), findsOneWidget);
    expect(find.text('الصق رابطًا أو أكثر'), findsOneWidget);
    expect(find.text('قص الصوت'), findsOneWidget);
    expect(find.text('نغمة رنين'), findsOneWidget);
    expect(find.textContaining('قيد التحميل'), findsOneWidget);
    expect(find.text('رحلة إلى وادي رم'), findsOneWidget);
    expect(find.textContaining(RegExp(r'42 م\.ب\u200F? من 65 م\.ب')), findsOneWidget);
    expect(find.text('محاضرات'), findsOneWidget);

    // Right-to-left Arabic layout.
    final dir = Directionality.of(tester.element(find.text('تحميل الفيديوهات')));
    expect(dir, TextDirection.rtl);
  });

  testWidgets('pausing a download asks the server and shows it paused', (tester) async {
    final server = await pumpApp(tester);

    await tester.tap(find.byTooltip('إيقاف مؤقت'));
    await tester.pumpAndSettle();

    expect(server.requests, contains('POST /api/jobs/j1/pause'));
    expect(find.textContaining('متوقف مؤقتًا'), findsOneWidget);
    expect(find.byTooltip('استئناف'), findsOneWidget);
  });

  testWidgets('files page: pinned first, filters, and the file actions', (tester) async {
    await pumpApp(tester);

    await tester.tap(find.text('ملفاتي').last);
    await tester.pumpAndSettle();

    final pdf = tester.getTopLeft(find.text('كتاب الطبخ'));
    final mp3 = tester.getTopLeft(find.text('بودكاست الحلقة 312'));
    expect(pdf.dy, lessThan(mp3.dy), reason: 'the pinned file comes first');

    final soundChip = find.widgetWithText(FilterChip, 'صوت');
    await tester.ensureVisible(soundChip);
    await tester.pumpAndSettle();
    await tester.tap(soundChip);
    await tester.pumpAndSettle();
    expect(find.text('كتاب الطبخ'), findsNothing);

    await tester.longPress(find.text('بودكاست الحلقة 312'));
    await tester.pumpAndSettle();
    for (final label in ['نقل', 'مشاركة', 'إعادة تسمية', 'حذف', 'تحويل إلى نغمة رنين', 'قص الصوت', 'معلومات الملف']) {
      expect(find.text(label), findsWidgets, reason: label);
    }
    expect(find.text('ضغط الفيديو'), findsNothing, reason: 'sound files cannot be compressed as video');
  });

  testWidgets('settings show the server and what it can do', (tester) async {
    await pumpApp(tester);

    await tester.tap(find.text('الإعدادات').last);
    await tester.pumpAndSettle();

    expect(find.text('http://server.test'), findsOneWidget);
    expect(find.text('متصل'), findsOneWidget);
    expect(find.text('إزالة الخلفية بالذكاء الاصطناعي'), findsOneWidget);

    // Picking a colour recolours the whole app.
    final before = Theme.of(tester.element(find.text('متصل'))).colorScheme.primary;
    final violet = find.text('بنفسجي');
    await tester.scrollUntilVisible(violet, 200, scrollable: find.byType(Scrollable).first);
    await tester.drag(find.byType(Scrollable).first, const Offset(0, -200));
    await tester.pumpAndSettle();
    await tester.tap(violet);
    await tester.pumpAndSettle();
    final after = Theme.of(tester.element(violet)).colorScheme.primary;
    expect(after, isNot(before));
  });
}
