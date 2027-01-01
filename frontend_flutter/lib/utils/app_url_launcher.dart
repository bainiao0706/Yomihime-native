import 'dart:async';

import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher_string.dart';

import '../foundation/log.dart';
import '../foundation/platform_utils.dart';

class AppUrlLauncher {
  static const _ohosChannel = MethodChannel('pica_comic/ohos_url_launcher');
  static const _allowedSchemes = {'http', 'https', 'mailto'};

  static Future<bool> launchExternalUrl(String url) async {
    if (url.isEmpty) {
      return false;
    }
    final uri = Uri.tryParse(url);
    if (uri == null || !_allowedSchemes.contains(uri.scheme.toLowerCase())) {
      LogManager.addLog(
          LogLevel.warning, 'UrlLauncher', 'Rejected disallowed URL: $url');
      return false;
    }
    if (PlatformUtils.isOhos) {
      try {
        await _ohosChannel.invokeMethod('launch', {'url': url});
        return true;
      } catch (e, s) {
        LogManager.addLog(LogLevel.error, 'UrlLauncher',
            'Failed to open $url on OHOS\n$e\n$s');
        return false;
      }
    }
    try {
      return await launchUrlString(url, mode: LaunchMode.externalApplication);
    } catch (e, s) {
      LogManager.addLog(
          LogLevel.error, 'UrlLauncher', 'Failed to open $url\n$e\n$s');
      return false;
    }
  }
}
