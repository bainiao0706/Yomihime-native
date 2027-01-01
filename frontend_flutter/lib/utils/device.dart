import 'dart:io';

import 'package:material_ui/material_ui.dart';

Future<bool> isLowResolution() async {
  if (Platform.isMacOS) {
    return false;
  }
  final screenInfo = await getScreenInfo();
  return screenInfo['height']! / screenInfo['ratio']! < 900;
}

Future<Map<String, double>> getScreenInfo() async {
  final dispatcher = WidgetsBinding.instance.platformDispatcher;
  if (dispatcher.views.isEmpty || dispatcher.displays.isEmpty) {
    return {'width': 0, 'height': 0, 'ratio': 1};
  }
  final mediaQuery = MediaQueryData.fromView(dispatcher.views.first);
  final screenSize = dispatcher.displays.first.size;
  return {
    'width': screenSize.width,
    'height': screenSize.height,
    'ratio': mediaQuery.devicePixelRatio,
  };
}

bool isDesktop() {
  return Platform.isWindows || Platform.isMacOS || Platform.isLinux;
}

bool isWideScreen() {
  final views = WidgetsBinding.instance.platformDispatcher.views;
  if (views.isEmpty) return false;
  final mediaQuery = MediaQueryData.fromView(views.first);
  return mediaQuery.size.shortestSide >= 600 &&
      mediaQuery.size.shortestSide / mediaQuery.size.longestSide >= 9 / 16;
}

bool isTablet() {
  return isWideScreen() && !isDesktop();
}

bool isCompact() {
  return !isDesktop() && !isWideScreen();
}
