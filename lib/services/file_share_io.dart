import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

/// Downloads the file from the server to the phone, then opens the share menu.
Future<void> shareRemoteFile(String url, String fileName, {String? text}) async {
  final dir = await getTemporaryDirectory();
  final local = File('${dir.path}/$fileName');
  final response = await http.get(Uri.parse(url));
  if (response.statusCode != 200) throw Exception('تعذر جلب الملف من الخادم');
  await local.writeAsBytes(response.bodyBytes);
  await SharePlus.instance.share(ShareParams(files: [XFile(local.path)], text: text));
}
