import 'dart:io';

import 'package:flutter/services.dart';

/// Small requests to the Android system that need no plugin.
class SystemBridge {
  SystemBridge._();

  static const MethodChannel _channel = MethodChannel('xtremflow/system');

  /// Whether [openUrl] can work here.
  static bool get canOpenUrls => Platform.isAndroid;

  /// Opens [url] in the app the device has for it (YouTube for a trailer,
  /// else the browser). False when nothing on the device can open it.
  static Future<bool> openUrl(String url) async {
    if (!canOpenUrls) return false;
    try {
      return await _channel.invokeMethod<bool>('openUrl', {'url': url}) ??
          false;
    } catch (_) {
      return false;
    }
  }
}
