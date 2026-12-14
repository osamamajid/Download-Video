import 'package:share_plus/share_plus.dart';
import 'package:url_launcher/url_launcher.dart';

/// In a browser: share the link when the browser can, else open the file.
Future<void> shareRemoteFile(String url, String fileName, {String? text}) async {
  try {
    await SharePlus.instance.share(ShareParams(uri: Uri.parse(url)));
  } catch (_) {
    await launchUrl(Uri.parse(url), webOnlyWindowName: '_blank');
  }
}
