import 'dart:convert';
import 'dart:io';
import 'package:flutter/services.dart';
import 'package:pica_comic/foundation/log.dart';
import 'package:pica_comic/foundation/windows_webview.dart'
    show sanitizeWebViewProxy;
import 'package:pica_comic/utils/extensions.dart';
import '../base.dart';
import '../foundation/app.dart';

String? _cachedRuleJsonPath;
DateTime? _cachedRuleJsonModified;
int? _cachedRuleJsonSize;
Map<String, dynamic>? _cachedRuleJson;

Map<String, dynamic>? _readRuleJson() {
  final path = "${App.dataPath}/rule.json";
  try {
    final file = File(path);
    if (!file.existsSync()) {
      _cachedRuleJsonPath = path;
      _cachedRuleJsonModified = null;
      _cachedRuleJsonSize = null;
      _cachedRuleJson = null;
      return null;
    }
    final modified = file.lastModifiedSync();
    final size = file.lengthSync();
    if (_cachedRuleJsonPath == path &&
        _cachedRuleJsonModified == modified &&
        _cachedRuleJsonSize == size &&
        _cachedRuleJson != null) {
      return _cachedRuleJson;
    }
    final decoded = const JsonDecoder().convert(file.readAsStringSync());
    if (decoded is Map<String, dynamic>) {
      _cachedRuleJsonPath = path;
      _cachedRuleJsonModified = modified;
      _cachedRuleJsonSize = size;
      _cachedRuleJson = decoded;
      return decoded;
    }
    return null;
  } catch (e) {
    Log.error("Network", "Failed to read rule.json: $e");
    return null;
  }
}

///获取系统设置中的代理, 仅windows,安卓有效
Future<String?> getProxy() async {
  if (appdata.settings[58] == "1") {
    final json = _readRuleJson();
    final rawPort = json?["port"];
    final parsedPort = rawPort is int
        ? rawPort
        : (rawPort is String ? int.tryParse(rawPort) : null);
    if (parsedPort != null && parsedPort >= 1 && parsedPort <= 65535) {
      return "${InternetAddress.loopbackIPv4.address}:$parsedPort";
    }
    return null;
  }

  //手动设置的代理
  if (appdata.settings[8].removeAllBlank == "") return null;
  if (appdata.settings[8] != "0") return appdata.settings[8];
  //对于安卓, 将获取WIFI设置中的代理

  String res;
  if (!App.isLinux) {
    const channel = MethodChannel("com.github.pacalini.pica_comic/proxy");
    try {
      res = await channel.invokeMethod("getProxy");
    } catch (e) {
      return null;
    }
  } else {
    res = "No Proxy";
  }
  if (res == "No Proxy") return null;
  //windows上部分代理工具会将代理设置为http=127.0.0.1:8888;https=127.0.0.1:8888;ftp=127.0.0.1:7890的形式
  //下面的代码从中提取正确的代理地址
  if (res.contains("https=")) {
    var proxies = res.split(";");
    for (String proxy in proxies) {
      proxy = proxy.removeAllBlank;
      if (proxy.startsWith('https=')) {
        return sanitizeWebViewProxy(proxy.substring(6));
      }
    }
  }
  // 执行最终检查
  return sanitizeWebViewProxy(res);
}

ProxyHttpOverrides? proxyHttpOverrides;

///获取代理设置并应用
Future<void> setNetworkProxy() async {
  //Image加载使用的是Image.network()和CachedNetworkImage(), 均使用flutter内置http进行网络请求
  var proxy = await getProxy();

  if (proxy != null) {
    proxy = "PROXY $proxy;";
  }

  if (proxyHttpOverrides == null) {
    proxyHttpOverrides = ProxyHttpOverrides(proxy);
    HttpOverrides.global = proxyHttpOverrides;
    Log.info("Network", "Set Proxy $proxy");
  } else if (proxyHttpOverrides!.proxy != proxy) {
    proxyHttpOverrides!.proxy = proxy;
    Log.info("Network", "Set Proxy $proxy");
  }
}

void setProxy(String? proxy) {
  if (proxy != null) {
    proxy = "PROXY $proxy;";
  }
  if (proxyHttpOverrides == null) {
    proxyHttpOverrides = ProxyHttpOverrides(proxy);
    HttpOverrides.global = proxyHttpOverrides;
  } else {
    proxyHttpOverrides!.proxy = proxy;
  }
}

bool _isLoopbackHost(String host) {
  final h = host.toLowerCase();
  return h == 'localhost' ||
      h == '127.0.0.1' ||
      h == '::1' ||
      h == '[::1]' ||
      h.startsWith('127.');
}

class ProxyHttpOverrides extends HttpOverrides {
  String? proxy;
  ProxyHttpOverrides(this.proxy);

  String? get proxyStr =>
      proxy?.replaceAll("PROXY", "").replaceAll(" ", "").replaceAll(";", "");

  @override
  HttpClient createHttpClient(SecurityContext? context) {
    final client = super.createHttpClient(context);
    client.connectionTimeout = const Duration(seconds: 5);
    client.findProxy = (uri) {
      if (_isLoopbackHost(uri.host)) return "DIRECT";
      return proxy ?? "DIRECT";
    };
    client.idleTimeout = const Duration(seconds: 100);
    client.badCertificateCallback =
        (X509Certificate cert, String host, int port) {
      if (appdata.settings.length <= 106 || appdata.settings[106] != "1") {
        return false;
      }
      final rule = _readRuleJson();
      if (rule == null) return false;
      final lowerHost = host.toLowerCase();
      final insecureHosts = rule['insecureHosts'];
      if (insecureHosts is List &&
          insecureHosts
              .any((e) => e is String && e.toLowerCase() == lowerHost)) {
        return true;
      }
      if (appdata.settings[58] != "1") {
        return false;
      }
      final sni = rule['sni'];
      final sniSet = sni is List
          ? sni.whereType<String>().map((e) => e.toLowerCase()).toSet()
          : const <String>{};
      if (sniSet.contains(lowerHost)) {
        return true;
      }
      final ruleMap = rule['rule'];
      if (ruleMap is Map) {
        for (final entry in ruleMap.entries) {
          final key = entry.key;
          final val = entry.value;
          if (key is String &&
              sniSet.contains(key.toLowerCase()) &&
              val is String &&
              val.toLowerCase() == lowerHost) {
            return true;
          }
        }
      }
      return false;
    };
    return client;
  }
}
