import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:math';

import 'package:dio/dio.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_qjs/flutter_qjs.dart';
import 'package:html/parser.dart';
import 'package:pica_comic/foundation/comic_source/comic_source.dart';
import 'package:pica_comic/foundation/cache_manager.dart';
import 'package:pica_comic/foundation/image_loader/image_recombine.dart';
import 'package:pica_comic/foundation/image_loader/script_image.dart';
import 'package:pica_comic/foundation/log.dart';
import 'package:pica_comic/network/app_dio.dart';
import 'package:pica_comic/network/cloudflare.dart';
import 'package:pica_comic/network/cookie_jar.dart';
import 'package:pica_comic/network/eh_network/eh_models.dart';
import 'package:pica_comic/network/eh_network/get_gallery_id.dart';
import 'package:pica_comic/network/hitomi_network/hitomi_models.dart';
import 'package:pica_comic/utils/extensions.dart';
import 'package:pica_comic/utils/file_type.dart';

import '../base.dart';
import '../network/eh_network/eh_main_network.dart';
import '../network/hitomi_network/image.dart';
import '../network/jm_network/headers.dart';
import '../network/res.dart';

class BadRequestException {
  final String message;

  const BadRequestException(this.message);

  @override
  String toString() => message;
}

class ImageManager {
  static ImageManager? cache;

  static final Map<String, String> _modifiedImageCacheKeys = {};

  /// Returns the actual disk cache key used by [ImageManager] for [baseKey],
  /// including `:modifyImage:<md5>` when a custom source transformed the image.
  static String resolveCustomCacheKey(String baseKey) =>
      _modifiedImageCacheKeys[baseKey] ?? baseKey;

  static void _recordModifiedImageCacheKey(String baseKey, String fullKey) {
    if (baseKey == fullKey) {
      _modifiedImageCacheKeys.remove(baseKey);
      return;
    }
    _modifiedImageCacheKeys.remove(baseKey);
    while (_modifiedImageCacheKeys.length >= 512) {
      _modifiedImageCacheKeys.remove(_modifiedImageCacheKeys.keys.first);
    }
    _modifiedImageCacheKeys[baseKey] = fullKey;
  }

  ///用于标记正在加载的项目, 避免出现多个异步函数加载同一张图片
  static Map<String, DownloadProgress> loadingItems = {};

  /// Image cache manager for reader and download manager
  factory ImageManager() => cache ??= ImageManager._create();

  static bool get haveTask => loadingItems.isNotEmpty;

  static void clearTasks() {
    loadingItems.clear();
  }

  ImageManager._create();

  final dio = logDio(BaseOptions())
    ..interceptors.addAll([
      CookieManagerSql(SingleInstanceCookieJar.instance!),
      CloudflareInterceptor(),
    ]);

  int ehgtLoading = 0;
  final List<Completer<void>> _ehgtWaiters = [];

  Future<void> _acquireEhgtSlot() async {
    if (ehgtLoading < 3) {
      ehgtLoading++;
      await Future.delayed(const Duration(milliseconds: 10));
      return;
    }
    final completer = Completer<void>();
    _ehgtWaiters.add(completer);
    await completer.future;
  }

  void _releaseEhgtSlot() {
    if (_ehgtWaiters.isNotEmpty) {
      final next = _ehgtWaiters.removeAt(0);
      if (!next.isCompleted) {
        next.complete();
        return;
      }
    }
    if (ehgtLoading > 0) {
      ehgtLoading--;
    }
  }

  String? _readHeaderValue(Map<String, List<String>> headers, String name) {
    final target = name.toLowerCase();
    for (final entry in headers.entries) {
      if (entry.key.toLowerCase() == target && entry.value.isNotEmpty) {
        return entry.value.first;
      }
    }
    return null;
  }

  int? _readContentLength(Map<String, List<String>> headers) {
    final raw = _readHeaderValue(headers, 'content-length');
    if (raw == null) return null;
    final parsed = int.tryParse(raw.trim());
    return parsed != null && parsed >= 0 ? parsed : null;
  }

  /// 获取图片, 适用于没有任何限制的图片链接
  Stream<DownloadProgress> getImage(final String url,
      [Map<String, String>? headers]) async* {
    await wait(url);
    loadingItems[url] = DownloadProgress(0, 1, url, "");
    CachingFile? caching;
    var countedEhgt = false;

    try {
      final key = url;
      var cache = await CacheManager().findCache(key);
      if (cache != null) {
        yield DownloadProgress(
            1, 1, url, cache, null, CacheManager().getType(key));
        loadingItems.remove(url);
        return;
      }

      final cachingFile = await CacheManager().openWrite(key);
      caching = cachingFile;
      final savePath = cachingFile.file.path;
      yield DownloadProgress(0, 100, url, savePath);
      headers = headers ?? {};
      headers["User-Agent"] ??= effectiveWebUA;
      headers["Connection"] = "Keep-Alive";
      var realUrl = url;
      if (url.contains("s.exhentai.org")) {
        // s.exhentai.org 有严格的加载限制
        realUrl = url.replaceFirst("s.exhentai.org", "ehgt.org");
      }
      if (realUrl.contains("ehgt.org")) {
        await _acquireEhgtSlot();
        countedEhgt = true;
      }
      var dioRes = await dio.get<ResponseBody>(realUrl,
          options:
              Options(responseType: ResponseType.stream, headers: headers));
      if (dioRes.data == null) {
        throw Exception("Empty Data");
      }
      final imageData = BytesBuilder();
      final contentLength = _readContentLength(dioRes.data!.headers);
      final expectedBytes = contentLength != null ? contentLength + 1 : null;
      await for (var res in dioRes.data!.stream) {
        imageData.add(res);
        await cachingFile.writeBytes(res);
        var progress = DownloadProgress(imageData.length,
            (expectedBytes ?? imageData.length + 1), url, savePath);
        yield progress;
        loadingItems[url] = progress;
      }
      await cachingFile.close();
      var ext = getExt(dioRes);
      CacheManager().setType(key, ext);
      var length = imageData.length;
      yield DownloadProgress(
        length,
        length,
        url,
        savePath,
        imageData.takeBytes(),
        ext,
      );
    } catch (e, s) {
      caching?.cancel();
      log("$e\n$s", "Network", LogLevel.error);
      if (e is DioException && e.type == DioExceptionType.badResponse) {
        var statusCode = e.response?.statusCode;
        if (statusCode != null && statusCode >= 400 && statusCode < 500) {
          throw BadRequestException(e.message.toString());
        }
      }
      rethrow;
    } finally {
      if (countedEhgt) {
        _releaseEhgtSlot();
      }
      // Also runs when the listener cancels: drop the partial file.
      caching?.cancel();
      loadingItems.remove(url);
    }
  }

  Stream<DownloadProgress> getEhImageNew(
      final Gallery gallery, final int page) async* {
    final galleryLink = gallery.link;
    final cacheKey = "$galleryLink$page";
    final gid = getGalleryId(galleryLink);

    // check whether this image is loading
    await wait(cacheKey);
    loadingItems[cacheKey] = DownloadProgress(0, 1, cacheKey, "");

    CachingFile? caching;

    try {
      final key = cacheKey;
      var cache = await CacheManager().findCache(key);
      if (cache != null) {
        yield DownloadProgress(
            1, 1, key, cache, null, CacheManager().getType(key));
        loadingItems.remove(key);
        return;
      }

      final cachingFile = await CacheManager().openWrite(key);
      caching = cachingFile;
      final savePath = cachingFile.file.path;
      yield DownloadProgress(0, 100, key, savePath);

      final options = BaseOptions(
          followRedirects: true,
          connectTimeout: const Duration(seconds: 8),
          receiveTimeout: const Duration(seconds: 20),
          headers: {"user-agent": effectiveWebUA, "cookie": EhNetwork().cookiesStr});

      var dio = logDio(options);

      // Get imgKey
      final readerLink =
          (await EhNetwork().getReaderLink(galleryLink, page)).data;

      Future<void> getShowKey() async {
        final auth = gallery.auth;
        if (auth == null) {
          throw Exception("Missing gallery auth state");
        }
        while (auth["showKey"] == "loading") {
          await Future.delayed(const Duration(milliseconds: 100));
        }
        if (auth["showKey"] != null || auth["mpvKey"] != null) {
          return;
        }
        auth["showKey"] = "loading";
        try {
          var res = await EhNetwork().request(readerLink);

          var html = parse(res.data);
          var script = html
              .querySelectorAll("script")
              .firstWhereOrNull((element) => element.text.contains("showkey"));
          final showKeyMatch = script != null
              ? RegExp(r'showkey="(.*?)"').firstMatch(script.text)
              : null;
          final showKey = showKeyMatch?.group(1);
          if (showKey != null && showKey.isNotEmpty) {
            auth["showKey"] = showKey;
          } else {
            final mpvScript = html
                .querySelectorAll("script")
                .firstWhereOrNull((element) => element.text.contains("mpvkey"))
                ?.text;
            if (mpvScript == null) {
              throw Exception("Failed to get showKey or mpvkey");
            }
            final statements = mpvScript.split(";");
            final mpvKeyStmt = statements
                .firstWhereOrNull((element) => element.contains("mpvkey"));
            final imageListStmt = statements
                .firstWhereOrNull((element) => element.contains("imagelist"));
            if (mpvKeyStmt == null || imageListStmt == null) {
              throw Exception("Failed to parse mpvkey or imagelist");
            }
            auth["mpvKey"] = mpvKeyStmt.removeAllBlank
                .replaceFirst("varmpvkey=", "")
                .replaceAll('"', "");
            final imageListJson = imageListStmt.removeAllBlank
                .replaceFirst("varimagelist=", "");
            final decoded = jsonDecode(imageListJson);
            if (decoded is! List) {
              throw Exception("Invalid mpv imagelist payload");
            }
            auth["imgKey"] = decoded
                .whereType<Map>()
                .map((e) => e["k"])
                .where((k) => k != null)
                .join(",");
            auth.remove("showKey");
          }
        } catch (e) {
          auth.remove("showKey");
          rethrow;
        }
      }

      await getShowKey();
      assert(
          gallery.auth?["showKey"] != null || gallery.auth?["mpvKey"] != null);

      yield DownloadProgress(0, 100, cacheKey, savePath);

      Response<ResponseBody>? res;

      var imgKey = readerLink.split('/')[4];

      int totalBytes = 0;
      final data = BytesBuilder();

      if (gallery.auth?["mpvKey"] != null) {
        Future<(String image, String nl)> getImageFromApi([String? nl]) async {
          final rawKeys = gallery.auth?["imgKey"];
          final keys = rawKeys == null || rawKeys.isEmpty
              ? const <String>[]
              : rawKeys.split(',');
          if (page < 1 || page > keys.length) {
            throw Exception("Missing imgkey for page $page");
          }
          Res<String> apiRes = await EhNetwork().apiRequest({
            "gid": int.parse(gid),
            "imgkey": keys[page - 1],
            "method": "imagedispatch",
            "page": page,
            "mpvkey": gallery.auth?["mpvKey"],
            if (nl != null) "nl": nl
          });
          if (apiRes.error) {
            throw Exception(apiRes.errorMessage ?? "MPV API request failed");
          }
          var apiJson = const JsonDecoder().convert(apiRes.data);
          return (apiJson["i"].toString(), apiJson["s"].toString());
        }

        var (image, nl) = await getImageFromApi();
        int retryTimes = 0;
        var currentBytes = 0;
        while (true) {
          try {
            data.clear();
            cachingFile.reset();
            currentBytes = 0;
            if (image == "") {
              throw "empty url";
            }
            res = await dio.get<ResponseBody>(image,
                options: Options(responseType: ResponseType.stream));
            final contentType =
                _readHeaderValue(res.data!.headers, "content-type");
            if (contentType == "text/html; charset=UTF-8") {
              throw ImageExceedError();
            }
            final expectedBytes = _readContentLength(res.data!.headers);
            await for (var b in res.data!.stream) {
              await cachingFile.writeBytes(b);
              currentBytes += b.length;
              data.add(b);
              var progress = DownloadProgress(
                currentBytes,
                (expectedBytes ?? currentBytes) + 1,
                cacheKey,
                savePath,
              );
              yield progress;
              loadingItems[cacheKey] = progress;
            }
            totalBytes = currentBytes;
            break;
          } catch (e) {
            retryTimes++;
            if (retryTimes == 4) {
              throw "Failed to load image.\nMaximum number of retries reached.";
            }
            (image, nl) = await getImageFromApi(nl);
          }
        }
      } else {
        Future<(String, String, String?)> getImageFromApi() async {
          // get image url through api
          Res<String>? apiRes = await EhNetwork().apiRequest({
            "gid": int.parse(gid),
            "imgkey": imgKey,
            "method": "showpage",
            "page": page,
            "showkey": gallery.auth!["showKey"]
          });

          if (apiRes.error && apiRes.errorMessage!.contains("handshake")) {
            throw "Failed to make api request.\n"
                "This may be due to too frequent requests.\n"
                "Try to wait for some time and retry.";
          }

          var apiJson = const JsonDecoder().convert(apiRes.data);

          var i6 = apiJson["i6"] as String;

          RegExp regex = RegExp(r"nl\('(.+?)'\)");
          var nl = regex.firstMatch(i6)?.group(1);

          var originImage = i6.split("<a href=\"").last.split("\">").first;

          var image = apiJson["i3"] as String;
          final srcMarker = image.indexOf("src=\"");
          final styleMarker =
              srcMarker >= 0 ? image.indexOf("\" style", srcMarker + 5) : -1;
          if (srcMarker < 0 || styleMarker < 0) {
            throw const FormatException("Failed to parse EH image src");
          }
          image = image.substring(srcMarker + 5, styleMarker);

          return (image, originImage, nl);
        }

        Future<(String, String, String?)> getImageFromHtml() async {
          var res = await EhNetwork().request(readerLink);
          if (res.error) {
            throw res.errorMessage ?? "error";
          } else {
            var document = parse(res.data);
            var image =
                document.querySelector("div#i3 > a > img")?.attributes["src"];
            var nl = document
                .querySelector("div#i6 > div > a#loadfail")
                ?.attributes["onclick"]
                ?.split('\'')
                .firstWhereOrNull((element) => element.contains('-'));
            var originImage = document
                    .querySelectorAll("div#i6 > div > a")
                    .firstWhereOrNull(
                        (element) => element.text.contains("original"))
                    ?.attributes["href"] ??
                "";
            return (image ?? "", originImage, nl);
          }
        }

        String image, originImage;
        String? nl;

        try {
          (image, originImage, nl) = await getImageFromApi();
        } catch (e) {
          (image, originImage, nl) = await getImageFromHtml();
        }

        if (image.contains("509.gif")) {
          throw ImageExceedError();
        }

        if (appdata.settings[29] == "1" && originImage.isURL) {
          image = originImage;
        }

        int retryTimes = 0;
        var currentBytes = 0;

        while (true) {
          try {
            data.clear();
            cachingFile.reset();
            currentBytes = 0;
            if (image == "") {
              throw "empty url";
            }
            res = await dio.get<ResponseBody>(image,
                options: Options(responseType: ResponseType.stream));
            final contentType =
                _readHeaderValue(res.data!.headers, "content-type");
            if (contentType == "text/html; charset=UTF-8") {
              throw ImageExceedError();
            }
            var stream = res.data!.stream;
            final expectedBytes = _readContentLength(res.data!.headers);

            await for (var b in stream) {
              await cachingFile.writeBytes(b);
              currentBytes += b.length;
              data.add(b);
              var progress = DownloadProgress(
                currentBytes,
                (expectedBytes ?? currentBytes) + 1,
                cacheKey,
                savePath,
              );
              yield progress;
              loadingItems[cacheKey] = progress;
            }
            totalBytes = currentBytes;
            break;
          } catch (e) {
            retryTimes++;
            if (retryTimes == 4) {
              throw "Failed to load image.\nMaximum number of retries reached.";
            }
            if (nl == null) {
              rethrow;
            }
            var (newImage, newNl) = await EhNetwork().getImageLinkWithNL(
                getGalleryId(galleryLink), imgKey, page, nl);
            image = newImage;
            if (kDebugMode) {
              print("Get new image: $image, new nl $newNl");
            }
            if (newNl != null) {
              nl = newNl;
            }
          }
        }
      }

      await cachingFile.close();
      var bytes = data.takeBytes();
      var ext = detectFileType(bytes).ext.replaceFirst(('.'), '');
      CacheManager().setType(key, ext);
      yield DownloadProgress(
        totalBytes,
        totalBytes,
        cacheKey,
        savePath,
        bytes,
        ext,
      );
    } catch (e, s) {
      caching?.cancel();
      LogManager.addLog(LogLevel.error, "Network", "$e\n$s");
      if (e is DioException && e.type == DioExceptionType.badResponse) {
        var statusCode = e.response?.statusCode;
        if (statusCode != null && statusCode >= 400 && statusCode < 500) {
          throw BadRequestException(e.message.toString());
        }
      }
      rethrow;
    } finally {
      // Also runs when the listener cancels: drop the partial file.
      caching?.cancel();
      loadingItems.remove(cacheKey);
    }
  }

  ///为Hitomi设计的图片加载函数
  ///
  /// 使用hash标识图片
  Stream<DownloadProgress> getHitomiImage(
      HitomiFile image, String galleryId) async* {
    await wait(image.hash);
    loadingItems[image.hash] = DownloadProgress(0, 1, image.hash, "");
    CachingFile? caching;

    try {
      final key = image.hash;
      var cache = await CacheManager().findCache(key);
      if (cache != null) {
        yield DownloadProgress(
            1, 1, key, cache, null, CacheManager().getType(key));
        loadingItems.remove(key);
        return;
      }

      final cachingFile = await CacheManager().openWrite(key);
      caching = cachingFile;
      final savePath = cachingFile.file.path;
      yield DownloadProgress(0, 100, key, savePath);

      final gg = GG();
      var url = await gg.urlFromUrlFromHash(galleryId, image, 'webp', null);
      int l;
      for (l = url.length - 1; l >= 0; l--) {
        if (url[l] == '.') {
          break;
        }
      }
      var dio = logDio();
      dio.options.headers = {
        "User-Agent": effectiveWebUA,
        "Referer": "https://hitomi.la/reader/$galleryId.html"
      };

      var res = await dio.get<ResponseBody>(url,
          options: Options(responseType: ResponseType.stream));
      var stream = res.data!.stream;
      final expectedBytes = _readContentLength(res.data!.headers);
      var currentBytes = 0;
      final data = BytesBuilder();
      await for (var b in stream) {
        data.add(b);
        await cachingFile.writeBytes(b);
        currentBytes += b.length;
        var progress = DownloadProgress(
            currentBytes, (expectedBytes ?? currentBytes + 1), url, savePath);
        yield progress;
        loadingItems[image.hash] = progress;
      }
      await cachingFile.close();
      var ext = getExt(res);
      CacheManager().setType(key, ext);
      yield DownloadProgress(
          currentBytes, currentBytes, url, savePath, data.takeBytes(), ext);
    } catch (e) {
      caching?.cancel();
      if (e is DioException && e.type == DioExceptionType.badResponse) {
        var statusCode = e.response?.statusCode;
        if (statusCode != null && statusCode >= 400 && statusCode < 500) {
          throw BadRequestException(e.message.toString());
        }
      }
      rethrow;
    } finally {
      // Also runs when the listener cancels: drop the partial file.
      caching?.cancel();
      loadingItems.remove(image.hash);
    }
  }

  ///获取禁漫图片, 如果缓存中没有, 则尝试下载
  Stream<DownloadProgress> getJmImage(String url, Map<String, String>? headers,
      {required String epsId,
      required String scrambleId,
      required String bookId}) async* {
    bookId = bookId.replaceAll(RegExp(r"\..+"), "");
    final urlWithoutParam = url.replaceAll(RegExp(r"\?.+"), "");
    await wait(urlWithoutParam);
    loadingItems[urlWithoutParam] = DownloadProgress(0, 1, url, "");
    CachingFile? caching;

    try {
      final key = urlWithoutParam;
      var cache = await CacheManager().findCache(key);
      if (cache != null) {
        yield DownloadProgress(
            1, 1, url, cache, null, CacheManager().getType(key));
        return;
      }

      final cachingFile = await CacheManager().openWrite(key);
      caching = cachingFile;
      final savePath = cachingFile.file.path;
      yield DownloadProgress(0, 1, url, savePath);

      var dio = logDio();

      final received = BytesBuilder();
      String? ext;
      try {
        var res = await dio.get<ResponseBody>(url,
            options: Options(
                responseType: ResponseType.stream, headers: getImgHeaders()));
        ext = getExt(res);
        var stream = res.data!.stream;
        await for (var b in stream) {
          //不直接写入文件, 因为需要对图片进行重组, 处理完成后再写入
          received.add(b);
          //构建虚假的进度条, 因为无法获取jm文件大小
          var total = max(1 << 20, received.length + 1);
          var progress = DownloadProgress(received.length, total, url, savePath);
          yield progress;
          loadingItems[urlWithoutParam] = progress;
        }
      } catch (e) {
        rethrow;
      }
      var bytes = received.takeBytes();
      var progress = DownloadProgress(
        bytes.length,
        (bytes.length / 0.75).toInt(),
        url,
        savePath,
      );
      yield progress;
      loadingItems[urlWithoutParam] = progress;
      if (url.split('#').first.split('?').first.split('.').last.toLowerCase() !=
          "gif") {
        bytes = await startRecombineAndWriteImage(
            bytes, epsId, scrambleId, bookId, savePath);
      }
      await cachingFile.writeBytes(bytes);
      await cachingFile.close();
      CacheManager().setType(key, ext);
      progress = DownloadProgress(
        bytes.length,
        bytes.length,
        url,
        savePath,
        bytes,
        ext,
      );
      yield progress;
    } catch (e) {
      caching?.cancel();
      if (e is DioException && e.type == DioExceptionType.badResponse) {
        var statusCode = e.response?.statusCode;
        if (statusCode != null && statusCode >= 400 && statusCode < 500) {
          throw BadRequestException(e.message.toString());
        }
      }
      rethrow;
    } finally {
      // Also runs when the listener cancels: drop the partial file.
      caching?.cancel();
      loadingItems.remove(urlWithoutParam);
    }
  }

  Stream<DownloadProgress> getCustomImage(
      String url, String comicId, String epId, String sourceKey) async* {
    final source = ComicSource.find(sourceKey) ??
        (throw "Unknown Comic Source $sourceKey");
    final config = source.getImageLoadingConfig == null
        ? <String, dynamic>{}
        : await source.getImageLoadingConfig!(url, comicId, epId);
    CachingFile? caching;
    String? cacheKey;
    var registeredLoading = false;

    try {
      final script = config['modifyImage'];
      if (script != null && script is! String) {
        throw 'Invalid Config: onImageLoad.modifyImage must be a string';
      }
      var baseCacheKey = "$sourceKey$comicId$epId$url";
      var resolvedCacheKey = baseCacheKey;
      if (script != null) {
        // Do not reuse images cached before script processing was supported.
        resolvedCacheKey +=
            ':modifyImage:${md5.convert(utf8.encode(script as String))}';
      }
      _recordModifiedImageCacheKey(baseCacheKey, resolvedCacheKey);
      cacheKey = resolvedCacheKey;
      await wait(cacheKey);
      loadingItems[cacheKey] = DownloadProgress(0, 1, cacheKey, "");
      registeredLoading = true;
      var cache = await CacheManager().findCache(cacheKey);
      if (cache != null) {
        yield DownloadProgress(
            1, 1, cacheKey, cache, null, CacheManager().getType(cacheKey));
        return;
      }
      caching = await CacheManager().openWrite(cacheKey);
      final savePath = caching.file.path;

      var res = await dio.request<ResponseBody>(config['url'] ?? url,
          data: config['data'],
          options: Options(
              method: config['method'] ?? 'GET',
              headers: config['headers'] ?? {'user-agent': effectiveWebUA},
              responseType: ResponseType.stream));

      final imageData = BytesBuilder();

      int? expectedBytes = res.data!.contentLength;
      if (expectedBytes == -1) {
        expectedBytes = null;
      }

      bool shouldModifyData = config['onResponse'] != null || script != null;

      await for (var data in res.data!.stream) {
        if (!shouldModifyData) {
          await caching.writeBytes(data);
        }
        imageData.add(data);
        var progress = DownloadProgress(
          imageData.length,
          shouldModifyData
              ? max(expectedBytes ?? 0, imageData.length + 1)
              : (expectedBytes ?? imageData.length + 1),
          url,
          savePath,
        );
        yield progress;
        loadingItems[cacheKey] = progress;
      }

      Uint8List? result;

      if (shouldModifyData) {
        var data = imageData.toBytes();
        imageData.clear();
        if (config['onResponse'] != null) {
          final callback = config['onResponse'] as JSInvokable;
          dynamic response = callback([data]);
          if (response is Future) response = await response;
          if (response is! Uint8List) {
            throw "Invalid Config: onImageLoad.onResponse return invalid type\n"
                "Expected: Uint8List(ArrayBuffer)\n"
                "Got: ${response.runtimeType}";
          }
          data = response;
        }
        if (script != null) {
          data = await modifyImageWithScript(data, script as String);
        }
        result = data;
        await caching.writeBytes(data);
      }

      var ext = script != null ? 'png' : getExt(res);
      CacheManager().setType(cacheKey, ext);
      await caching.close();
      var length = result?.length ?? imageData.length;
      yield DownloadProgress(
        length,
        length,
        url,
        savePath,
        result ?? imageData.takeBytes(),
        ext,
      );
    } catch (e) {
      caching?.cancel();
      if (e is DioException && e.type == DioExceptionType.badResponse) {
        var statusCode = e.response?.statusCode;
        if (statusCode != null && statusCode >= 400 && statusCode < 500) {
          throw BadRequestException(e.message.toString());
        }
      }
      rethrow;
    } finally {
      // Also runs when the listener cancels: drop the partial file.
      caching?.cancel();
      (config['onResponse'] as JSInvokable?)?.free();
      if (registeredLoading && cacheKey != null) {
        loadingItems.remove(cacheKey);
      }
    }
  }

  Future<void> wait(String cacheKey) {
    if (loadingItems[cacheKey] == null) {
      return Future.value();
    }
    int timeout = 50;
    return Future.doWhile(() async {
      await Future.delayed(const Duration(milliseconds: 300));
      timeout--;
      if (timeout == 0) {
        return false;
      }
      return loadingItems[cacheKey] != null;
    });
  }

  Stream<DownloadProgress> getCustomThumbnail(String url, String sourceKey,
      [Map<String, String>? headers]) async* {
    var source = ComicSource.find(sourceKey) ??
        (throw "Unknown Comic Source $sourceKey");
    var cacheKey = "$sourceKey$url";
    await wait(cacheKey);
    loadingItems[cacheKey] = DownloadProgress(0, 1, cacheKey, "");

    CachingFile? caching;

    Map<String, dynamic> config = {};

    try {
      var cache = await CacheManager().findCache(cacheKey);
      if (cache != null) {
        yield DownloadProgress(1, 1, cacheKey, cache);
        return;
      }
      if (source.getThumbnailLoadingConfig == null) {
        config = {};
      } else {
        config = await source.getThumbnailLoadingConfig!(url);
      }

      config['headers'] ??= headers;

      caching = await CacheManager().openWrite(cacheKey);
      final savePath = caching.file.path;

      var res = await dio.request<ResponseBody>(config['url'] ?? url,
          data: config['data'],
          options: Options(
              method: config['method'] ?? 'GET',
              headers: config['headers'] ?? {'user-agent': effectiveWebUA},
              responseType: ResponseType.stream));

      final imageData = BytesBuilder();

      int? expectedBytes = res.data!.contentLength;
      if (expectedBytes == -1) {
        expectedBytes = null;
      }

      bool shouldModifyData = config['onResponse'] != null;

      await for (var data in res.data!.stream) {
        if (!shouldModifyData) {
          await caching.writeBytes(data);
        }
        imageData.add(data);
        var progress = DownloadProgress(imageData.length,
            expectedBytes ?? (imageData.length + 1), url, savePath);
        yield progress;
        loadingItems[cacheKey] = progress;
      }

      Uint8List? result;

      if (shouldModifyData) {
        final callback = config['onResponse'] as JSInvokable;
        dynamic data = callback([imageData.toBytes()]);
        if (data is Future) data = await data;
        imageData.clear();
        if (data is! Uint8List) {
          throw "Invalid Config: onImageLoad.onResponse return invalid type\n"
              "Expected: Uint8List(ArrayBuffer)\n"
              "Got: ${data.runtimeType}";
        }
        result = data;
        await caching.writeBytes(data);
      }

      await caching.close();
      yield DownloadProgress(
          1, 1, url, savePath, result ?? imageData.takeBytes());
    } catch (e) {
      Log.error("Network", "Failed to load a image:\nUrl:$url\nError:$e");
      caching?.cancel();
      if (e is DioException && e.type == DioExceptionType.badResponse) {
        var statusCode = e.response?.statusCode;
        if (statusCode != null && statusCode >= 400 && statusCode < 500) {
          throw BadRequestException(e.message.toString());
        }
      }
      rethrow;
    } finally {
      // Also runs when the listener cancels: drop the partial file.
      caching?.cancel();
      (config['onResponse'] as JSInvokable?)?.free();
      loadingItems.remove(cacheKey);
    }
  }

  Future<File?> getFile(String key) async {
    var cache = await CacheManager().findCache(key);
    if (cache != null) {
      return File(cache);
    }
    return null;
  }

  Future<void> clear() async {
    await CacheManager().clear();
  }

  Future<bool> find(String key) async {
    return await CacheManager().findCache(key) != null;
  }

  Future<void> delete(String key) async {
    await CacheManager().delete(key);
  }

  String? getExt(Response res) {
    String? ext;
    var url = res.realUri.toString();
    var contentType =
        (res.headers["Content-Type"] ?? res.headers["content-type"])?[0]
            .split(';')
            .first
            .trim()
            .toLowerCase();
    if (contentType != null) {
      ext = switch (contentType) {
        "image/jpeg" => "jpg",
        "image/png" => "png",
        "image/gif" => "gif",
        "image/webp" => "webp",
        _ => null
      };
    }
    final cleanUrl = url.split('#').first.split('?').first;
    ext ??= cleanUrl.split('.').last.toLowerCase();
    if (!["jpg", "jpeg", "png", "gif", "webp"].contains(ext)) {
      ext = "jpg";
      LogManager.addLog(
          LogLevel.warning,
          "ImageManager",
          "Unknown image extension: \n"
              "Content-Type: $contentType\n"
              "URL: $url");
    }
    return ext;
  }
}

class DownloadProgress {
  final int _currentBytes;
  final int _expectedBytes;
  final String url;
  final String savePath;
  final Uint8List? data;
  final String? ext;

  int get currentBytes => _currentBytes;

  int get expectedBytes => _expectedBytes;

  bool get finished => _currentBytes == _expectedBytes;

  const DownloadProgress(
      this._currentBytes, this._expectedBytes, this.url, this.savePath,
      [this.data, this.ext]);

  File getFile() => File(savePath);
}

class ImageExceedError extends Error {
  @override
  String toString() => "Maximum image loading limit reached.";
}
