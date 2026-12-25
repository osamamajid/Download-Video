import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Android only: links shared to the app from other apps, and the download
/// notification. Everywhere else these calls do nothing.
class NativeBridge {
  NativeBridge._();

  static const _channel = MethodChannel('video_downloader/native');
  static bool get _supported => !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  /// Called with the text another app shared (usually a link).
  static void listenForShares(void Function(String text) onShared) {
    if (!_supported) return;
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'sharedText' && call.arguments is String) {
        onShared(call.arguments as String);
      }
    });
  }

  /// The text the app was opened with from the share menu, if any.
  static Future<String?> initialSharedText() async {
    if (!_supported) return null;
    try {
      return await _channel.invokeMethod<String>('initialSharedText');
    } catch (_) {
      return null;
    }
  }

  /// Shows or updates the ongoing download notification.
  static Future<void> showProgress({
    required String title,
    required String text,
    required int percent,
    bool indeterminate = false,
  }) async {
    if (!_supported) return;
    try {
      await _channel.invokeMethod('showProgress', {
        'title': title,
        'text': text,
        'percent': percent,
        'indeterminate': indeterminate,
      });
    } catch (_) {}
  }

  /// Replaces the progress notification with a finished one.
  static Future<void> showDone({required String title, required String text}) async {
    if (!_supported) return;
    try {
      await _channel.invokeMethod('showDone', {'title': title, 'text': text});
    } catch (_) {}
  }

  static Future<void> clearProgress() async {
    if (!_supported) return;
    try {
      await _channel.invokeMethod('clearProgress');
    } catch (_) {}
  }
}
