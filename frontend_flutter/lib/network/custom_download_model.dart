import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart' show compute;
import 'package:pica_comic/base.dart';
import 'package:pica_comic/components/components.dart' show showToast;
import 'package:pica_comic/foundation/comic_source/comic_source.dart';
import 'package:pica_comic/foundation/image_manager.dart';
import 'package:pica_comic/foundation/log.dart';
import 'package:pica_comic/network/app_dio.dart';
import 'package:pica_comic/network/download_model.dart';
import 'package:pica_comic/network/jm_network/jm_download.dart';
import 'package:pica_comic/network/picacg_network/picacg_download_model.dart';
import 'package:pica_comic/utils/translations.dart';
import 'package:pica_comic/utils/zip_utils.dart';

import '../utils/io_tools.dart';
import 'download.dart';

class CustomDownloadedItem extends DownloadedItem {
  @override
  double? comicSize;

  @override
  final List<int> downloadedEps;

  final ComicChapters? chapters;

  @override
  List<String> get eps => chapters?.titles.toList() ?? ["EP 1"];

  final String comicId;

  final String? subId;

  @override
  final String id;

  @override
  final String name;

  @override
  final String subTitle;

  @override
  final List<String> tags;

  final List<String> categories;

  @override
  DownloadType get type => DownloadType.other;

  final String sourceKey;

  final String sourceName;

  final String cover;

  CustomDownloadedItem(
      this.comicSize,
      this.downloadedEps,
      this.chapters,
      this.id,
      this.name,
      this.subTitle,
      this.tags,
      this.sourceKey,
      this.sourceName,
      this.cover,
      this.comicId,
      [this.subId, this.categories = const []]);

  @override
  Map<String, dynamic> toJson() => {
        "comicSize": comicSize,
        "downloadedEps": downloadedEps,
        "chapters": chapters?.toJson(),
        "id": id,
        "name": name,
        "subTitle": subTitle,
        "tags": tags,
        "categories": categories,
        "sourceKey": sourceKey,
        "sourceName": sourceName,
        "cover": cover,
        "comicId": comicId,
        "subId": subId,
      };

  CustomDownloadedItem.fromJson(Map<String, dynamic> json)
      : comicSize = json["comicSize"],
        downloadedEps = List<int>.from(json["downloadedEps"]),
        chapters = ComicChapters.fromJsonOrNull(json["chapters"]),
        id = json["id"],
        name = json["name"],
        subTitle = json["subTitle"],
        tags = List<String>.from(json["tags"]),
        categories = List<String>.from(json["categories"] ?? const <String>[]),
        sourceKey = json["sourceKey"],
        sourceName = json["sourceName"],
        cover = json["cover"],
        comicId = json["comicId"],
        subId = json["subId"];
}

class CustomDownloadingItem extends DownloadingItem {
  CustomDownloadingItem(this.comic, this._downloadEps, super.whenFinish,
      super.whenError, super.updateInfo, super.id,
      {super.type = DownloadType.other});

  final ComicInfoData comic;

  final List<int> _downloadEps;

  ComicSource get source {
    final source = ComicSource.find(comic.sourceKey);
    if (source == null || source.isBuiltIn) {
      throw '请先添加对应漫画源'.tl;
    }
    return source;
  }

  @override
  void start() {
    final current = ComicSource.find(comic.sourceKey);
    if (current == null || current.isBuiltIn) {
      Future.microtask(() {
        if (!identical(DownloadManager().downloading.firstOrNull, this)) return;
        showToast(message: '请先添加对应漫画源'.tl);
        onError?.call();
      });
      return;
    }
    super.start();
  }

  @override
  Future<void> onStart() async {
    if (this is! CustomArchiveDownloadingItem && source.loadComicPages == null) {
      throw '漫画源不支持下载'.tl;
    }
    final previous = await DownloadManager().getComicOrNull(id);
    if (previous != null) {
      final previousHasEps = previous is CustomDownloadedItem
          ? previous.chapters != null
          : previous is DownloadedComic || previous is DownloadedJmComic;
      if (previousHasEps != haveEps) {
        throw '章节目录格式已变化，已保留旧下载文件'.tl;
      }
      final ids = comic.chapters?.ids.toList() ?? <String>[];
      if (previous is DownloadedJmComic) {
        final oldIds = previous.comic.series.isEmpty
            ? {1: previous.comic.id}
            : previous.comic.series;
        for (final ep in oldIds.entries) {
          if (ids.elementAtOrNull(ep.key - 1) != ep.value) {
            throw '章节顺序已变化，已保留旧下载文件'.tl;
          }
        }
      } else if (previous is DownloadedComic) {
        if (ids.length < previous.eps.length ||
            ids.indexed.any((entry) => entry.$2 != '${entry.$1 + 1}')) {
          throw '章节顺序已变化，已保留旧下载文件'.tl;
        }
      } else if (previous is CustomDownloadedItem) {
        final oldIds = previous.chapters?.ids.toList() ?? <String>[];
        for (int i = 0; i < oldIds.length; i++) {
          if (ids.elementAtOrNull(i) != oldIds[i]) {
            throw '章节顺序已变化，已保留旧下载文件'.tl;
          }
        }
      }
    }
    await super.onStart();
  }

  @override
  String get cover => comic.cover;

  @override
  bool get haveEps => comic.chapters != null && comic.chapters!.length > 0;

  Future<Stream<DownloadProgress>> _getImage(String url) async {
    final ep = links!.keys.elementAt(downloadingEp);
    return ImageManager().getCustomImage(
      url,
      comic.comicId,
      comic.chapters?.ids.elementAtOrNull(ep - 1) ?? comic.comicId,
      source.key,
    );
  }

  @override
  Map<String, String> get headers => {
        "User-Agent": effectiveWebUA,
      };

  @override
  Future<void> downloadCover() async {
    if (source.getThumbnailLoadingConfig == null) {
      return super.downloadCover();
    }
    final file = File("$path/cover.jpg");
    if (file.existsSync()) return;

    DownloadProgress? result;
    await for (final progress
        in ImageManager().getCustomThumbnail(cover, source.key, headers)) {
      if (progress.finished) {
        result = progress;
      }
    }
    if (result == null) {
      throw StateError("Cover download did not complete");
    }
    final bytes = result.data ?? await result.getFile().readAsBytes();
    if (file.existsSync()) return;
    await file.parent.create(recursive: true);
    final tmp = File('${file.path}.tmp');
    await tmp.writeAsBytes(bytes, flush: true);
    await tmp.rename(file.path);
  }

  Future<void> getOneEp(int i, Map<int, List<String>> links) async {
    if (links[i + 1] != null) return;
    final ids = comic.chapters!.ids.toList();
    if (i < 0 || i >= ids.length) {
      throw RangeError.index(i, ids, 'episode index');
    }

    Object? lastError;
    int retry = 0;

    while (retry < 3) {
      try {
        final res = await source.loadComicPages!(
            comic.comicId, ids[i]);
        if (res.error) {
          throw Exception(res.errorMessage ?? "Failed to load chapter pages");
        }
        links[i + 1] = res.data;
        return;
      } catch (e) {
        lastError = e;
        retry++;
        if (retry < 3) {
          await Future.delayed(const Duration(seconds: 3));
        }
      }
    }

    throw Exception("Failed to get chapters: $lastError");
  }

  @override
  Future<Map<int, List<String>>> getLinks() async {
    var links = <int, List<String>>{};
    if (comic.chapters != null && comic.chapters!.length > 0) {
      var futures = <Future>[];
      for (var i in _downloadEps) {
        futures.add(getOneEp(i, links));
        await Future.delayed(const Duration(milliseconds: 200));
        if (futures.length % 5 == 0) {
          await Future.wait(futures);
          futures.clear();
        }
      }
      await Future.wait(futures);
    } else {
      var res = await source.loadComicPages!(comic.comicId, null);
      if (res.error) {
        throw Exception(res.errorMessage ?? "Failed to load comic pages");
      }
      links[0] = res.data;
    }
    await source.resetWebFallback();
    return links;
  }

  @override
  String get title => comic.title;

  @override
  Map<String, dynamic> toMap() => {
        "comic": comic.toJson(),
        "_downloadEps": _downloadEps,
        ...super.toBaseMap()
      };

  CustomDownloadingItem.fromMap(
      Map<String, dynamic> map,
      DownloadProgressCallback whenFinish,
      DownloadProgressCallback whenError,
      DownloadProgressCallbackAsync updateInfo,
      String id)
      : comic = ComicInfoData.fromJson(map["comic"]),
        _downloadEps = List<int>.from(map["_downloadEps"]),
        super.fromMap(map, whenFinish, whenError, updateInfo);

  @override
  Future<DownloadedItem> toDownloadedItem() async {
    final existing = await DownloadManager().getComicOrNull(id);
    final previous = existing?.downloadedEps ?? <int>[];
    var downloaded = (_downloadEps + previous).toSet().toList();
    downloaded.sort();
    final size = await getFolderSize(Directory(path));
    // Retain the legacy record format as well as its ID and chapter directory.
    if (existing is DownloadedComic) {
      existing.chapters = comic.chapters!.titles.toList();
      existing.downloadedChapters = downloaded;
      existing.comicSize = size;
      return existing;
    }
    if (existing is DownloadedJmComic) {
      final ids = comic.chapters!.ids.toList();
      existing.comic.series = {
        for (int i = 0; i < ids.length; i++) i + 1: ids[i],
      };
      existing.comic.epNames = comic.chapters!.titles.toList();
      existing.downloadedChapters = downloaded;
      existing.comicSize = size;
      return existing;
    }
    if (existing != null && existing is! CustomDownloadedItem) {
      existing.comicSize = size;
      return existing;
    }
    var tags = <String>[];
    comic.tags.forEach((key, value) => tags.addAll(value));
    final categories = comic.tags.entries
        .where((entry) => const {
              '分类', '分類', '类别', '類別', 'category', 'categories',
            }.contains(entry.key.trim().toLowerCase()))
        .expand((entry) => entry.value)
        .where((value) => value.trim().isNotEmpty)
        .toSet()
        .toList();
    return CustomDownloadedItem(
      size,
      downloaded,
      haveEps ? comic.chapters : null,
      id,
      comic.title,
      comic.subTitle ?? "",
      tags,
      comic.sourceKey,
      source.name,
      comic.cover,
      comic.comicId,
      comic.subId,
      categories,
    );
  }

  @override
  Future<Stream<DownloadProgress>> downloadImage(String link) async {
    return await _getImage(link);
  }

  @override
  Future<void> saveChapterComments() async {
    if (!(appdata.settings.length > 102 && appdata.settings[102] == "1")) {
      return;
    }
    if (source.chapterCommentsLoader == null || comic.chapters == null) return;
    for (var ep in _downloadEps) {
      try {
        var epId = comic.chapters!.ids.elementAt(ep);
        var chapterTitle = comic.chapters!.titles.elementAt(ep);
        var res = await source.chapterCommentsLoader!(
          comic.comicId,
          epId,
          1,
          null,
        );
        if (!res.error && res.data.isNotEmpty) {
          var allComments = res.data.toList();
          var maxP = res.subData;
          const maxCommentPages = 50;
          final pageLimit = maxP is num
              ? (maxP.toInt() > maxCommentPages ? maxCommentPages : maxP.toInt())
              : 0;
          for (var p = 2; p <= pageLimit; p++) {
            var r = await source.chapterCommentsLoader!(
              comic.comicId,
              epId,
              p,
              null,
            );
            if (r.error) break;
            allComments.addAll(r.data);
          }
          await ChapterCommentsStorage.saveComments(
            sourceKey: source.key,
            comicId: comic.comicId,
            epId: epId,
            comments: allComments.map((c) => c.toJson()).toList(),
            comicName: comic.title,
            chapterTitle: chapterTitle,
          );
        }
      } catch (e, s) {
        LogManager.addLog(LogLevel.warning, "Download",
            "Failed to save chapter comments for ep $ep: $e\n$s");
        continue;
      }
    }
  }
}

class CustomArchiveDownloadingItem extends CustomDownloadingItem {
  CustomArchiveDownloadingItem(
      ComicInfoData comic, this.archiveUrl,
      DownloadProgressCallback onFinish, DownloadProgressCallback onError,
      DownloadProgressCallbackAsync updateInfo, String id)
      : super(comic, [0], onFinish, onError, updateInfo, id);

  CustomArchiveDownloadingItem.fromMap(
      Map<String, dynamic> map,
      DownloadProgressCallback onFinish, DownloadProgressCallback onError,
      DownloadProgressCallbackAsync updateInfo, String id)
      : archiveUrl = map['archiveUrl'] as String,
        super.fromMap(map, onFinish, onError, updateInfo, id);

  final String archiveUrl;
  CancelToken? _cancel;
  Future<void>? _work;
  bool _stopped = false;
  int _received = 0;
  int _total = 1;
  int _speed = 0;

  @override
  bool get haveEps => false;

  @override
  int get totalPages => _total;

  @override
  int get downloadedPages => _received;

  @override
  int get currentSpeed => _speed;

  @override
  Map<String, dynamic> toMap() => {...super.toMap(), 'archiveUrl': archiveUrl};

  @override
  void start() {
    if (_stopped) return;
    _cancel?.cancel();
    final previous = _work;
    final cancel = CancelToken();
    _cancel = cancel;
    _work = _downloadArchive(cancel, previous);
  }

  static const int _maxArchiveBytes = 2 * 1024 * 1024 * 1024;
  static const int _maxArchiveRedirects = 5;
  static final RegExp _numericImageName = RegExp(
    r'^\d+\.(jpg|jpeg|png|gif|webp|avif|bmp)$',
    caseSensitive: false,
  );

  static InternetAddress? _tryParseNonCanonicalIpv4(String rawHost) {
    final host = rawHost.trim().toLowerCase();
    if (host.isEmpty) return null;
    final parts = host.split('.');
    if (parts.isEmpty || parts.length > 4) return null;
    final values = <int>[];
    for (final part in parts) {
      if (part.isEmpty) return null;
      int? parsed;
      if (part.startsWith('0x') && part.length > 2) {
        parsed = int.tryParse(part.substring(2), radix: 16);
      } else if (part.startsWith('0') && part.length > 1) {
        parsed = int.tryParse(part.substring(1), radix: 8);
      } else if (RegExp(r'^[0-9]+$').hasMatch(part)) {
        parsed = int.tryParse(part, radix: 10);
      } else {
        return null;
      }
      if (parsed == null || parsed < 0) return null;
      values.add(parsed);
    }
    int ip;
    switch (values.length) {
      case 1:
        if (values[0] > 0xffffffff) return null;
        ip = values[0];
      case 2:
        if (values[0] > 0xff || values[1] > 0xffffff) return null;
        ip = (values[0] << 24) | values[1];
      case 3:
        if (values[0] > 0xff || values[1] > 0xff || values[2] > 0xffff) {
          return null;
        }
        ip = (values[0] << 24) | (values[1] << 16) | values[2];
      case 4:
        if (values.any((v) => v > 0xff)) return null;
        ip = (values[0] << 24) |
            (values[1] << 16) |
            (values[2] << 8) |
            values[3];
      default:
        return null;
    }
    return InternetAddress.fromRawAddress(
      Uint8List.fromList([
        (ip >> 24) & 0xff,
        (ip >> 16) & 0xff,
        (ip >> 8) & 0xff,
        ip & 0xff,
      ]),
      type: InternetAddressType.IPv4,
    );
  }

  static bool _isBlockedArchiveIp(InternetAddress address) {
    if (address.isLoopback || address.isLinkLocal || address.isMulticast) {
      return true;
    }
    final bytes = address.rawAddress;
    if (address.type == InternetAddressType.IPv4 && bytes.length == 4) {
      final a = bytes[0];
      final b = bytes[1];
      if (a == 0 || a == 10 || a == 127 || a >= 240) return true;
      if (a == 100 && b >= 64 && b <= 127) return true;
      if (a == 169 && b == 254) return true;
      if (a == 172 && b >= 16 && b <= 31) return true;
      if (a == 192 && b == 168) return true;
      return false;
    }
    if (address.type == InternetAddressType.IPv6 && bytes.length == 16) {
      if (bytes.every((x) => x == 0)) return true;
      if ((bytes[0] & 0xfe) == 0xfc) return true;
      if (bytes[0] == 0xfe && (bytes[1] & 0xc0) == 0x80) return true;
      final isV4Mapped = bytes.sublist(0, 10).every((x) => x == 0) &&
          bytes[10] == 0xff &&
          bytes[11] == 0xff;
      if (isV4Mapped) {
        return _isBlockedArchiveIp(InternetAddress.fromRawAddress(
            bytes.sublist(12, 16),
            type: InternetAddressType.IPv4));
      }
      final isV4Compat = bytes.sublist(0, 12).every((x) => x == 0);
      if (isV4Compat) {
        return _isBlockedArchiveIp(InternetAddress.fromRawAddress(
            bytes.sublist(12, 16),
            type: InternetAddressType.IPv4));
      }
      final isNat64 = bytes[0] == 0x00 &&
          bytes[1] == 0x64 &&
          bytes[2] == 0xff &&
          bytes[3] == 0x9b &&
          bytes.sublist(4, 12).every((x) => x == 0);
      if (isNat64) {
        return _isBlockedArchiveIp(InternetAddress.fromRawAddress(
            bytes.sublist(12, 16),
            type: InternetAddressType.IPv4));
      }
      if (bytes[0] == 0x20 && bytes[1] == 0x02) {
        return _isBlockedArchiveIp(InternetAddress.fromRawAddress(
            bytes.sublist(2, 6),
            type: InternetAddressType.IPv4));
      }
    }
    return false;
  }

  static Future<void> _validateArchiveUri(Uri uri) async {
    final scheme = uri.scheme.toLowerCase();
    if (scheme != 'http' && scheme != 'https') {
      throw ArgumentError('Blocked non-http(s) archive URL scheme: $scheme');
    }
    var host = uri.host.trim().toLowerCase();
    if (host.startsWith('[') && host.endsWith(']')) {
      host = host.substring(1, host.length - 1);
    }
    host = host.replaceAll(RegExp(r'\.+$'), '');
    if (host.isEmpty || host == 'localhost' || host.endsWith('.localhost')) {
      throw ArgumentError('Blocked archive host: $host');
    }
    final literal =
        InternetAddress.tryParse(host) ?? _tryParseNonCanonicalIpv4(host);
    if (literal != null) {
      if (_isBlockedArchiveIp(literal)) {
        throw ArgumentError('Blocked private/loopback archive IP: $host');
      }
      return;
    }
    try {
      final resolved = await InternetAddress.lookup(host)
          .timeout(const Duration(seconds: 5));
      for (final addr in resolved) {
        if (_isBlockedArchiveIp(addr)) {
          throw ArgumentError(
              'Archive host resolved to private/loopback IP: $host');
        }
      }
    } on ArgumentError {
      rethrow;
    } catch (_) {
      // Allow DNS failures to surface via Dio / proxy.
    }
  }

  Future<void> _downloadArchive(CancelToken cancel, Future<void>? previous) async {
    final dio = logDio();
    try {
      final initialUri = Uri.tryParse(archiveUrl);
      if (initialUri == null) {
        throw ArgumentError('Invalid archive URL: $archiveUrl');
      }
      await _validateArchiveUri(initialUri);
      // Serialize runs so resumed downloads cannot race extraction or file writes.
      await previous;
      if (cancel.isCancelled) return;
      await onStart();
      if (cancel.isCancelled) return;
      await updateInfo?.call();
      await downloadCover();
      if (cancel.isCancelled) return;
      _received = 0;
      _total = 1;
      _speed = 0;
      final clock = Stopwatch()..start();
      var lastBytes = 0;
      final zip = File('$path/.archive.zip');
      // Resolve redirects manually so every hop is validated.
      var targetUri = initialUri;
      final visited = <String>{targetUri.removeFragment().toString()};
      for (int hop = 0; hop <= _maxArchiveRedirects; hop++) {
        final headResp = await dio.getUri<ResponseBody>(
          targetUri,
          cancelToken: cancel,
          options: Options(
            responseType: ResponseType.stream,
            followRedirects: false,
            validateStatus: (s) => s != null && s >= 200 && s < 400,
          ),
        );
        final status = headResp.statusCode ?? 0;
        if (status >= 300 && status < 400) {
          final loc = headResp.headers.value('location')?.trim();
          headResp.data?.stream.drain<void>().catchError((_) {});
          if (loc == null || loc.isEmpty) {
            throw StateError('Redirect missing Location header');
          }
          if (hop == _maxArchiveRedirects) {
            throw StateError('Exceeded maximum archive redirects');
          }
          final next = targetUri.resolve(loc);
          await _validateArchiveUri(next);
          if (!visited.add(next.removeFragment().toString())) {
            throw StateError('Redirect loop detected');
          }
          targetUri = next;
          continue;
        }
        final contentLen =
            int.tryParse(headResp.headers.value('content-length') ?? '');
        if (contentLen != null && contentLen > _maxArchiveBytes) {
          headResp.data?.stream.drain<void>().catchError((_) {});
          throw StateError('Archive exceeds maximum allowed size');
        }
        final bodyStream = headResp.data?.stream;
        if (bodyStream == null) {
          throw StateError('Archive response body is empty');
        }
        final tmpZip = File('${zip.path}.tmp');
        final sink = tmpZip.openWrite();
        int received = 0;
        final total = contentLen ?? 0;
        try {
          await for (final chunk in bodyStream) {
            if (cancel.isCancelled) break;
            received += chunk.length;
            if (received > _maxArchiveBytes) {
              cancel.cancel('Archive exceeds maximum allowed size');
              throw StateError('Archive exceeds maximum allowed size');
            }
            sink.add(chunk);
            _received = received;
            _total = (total > received ? total : received) + 1;
            if (clock.elapsedMilliseconds >= 500) {
              _speed = (received - lastBytes) * 1000 ~/ clock.elapsedMilliseconds;
              lastBytes = received;
              clock.reset();
              updateInfo?.call();
            }
          }
          await sink.flush();
        } finally {
          await sink.close();
        }
        if (cancel.isCancelled) {
          if (await tmpZip.exists()) await tmpZip.delete();
          return;
        }
        await tmpZip.rename(zip.path);
        break;
      }
      if (cancel.isCancelled) return;
      _speed = 0;
      await updateInfo?.call();
      final staging = Directory('$path/.archive-pages');
      await compute(extractComicArchive, [zip.path, staging.path]);
      if (cancel.isCancelled) return;
      // Remove pages from an interrupted publish before copying the new result.
      await for (final file in Directory(path).list()) {
        if (cancel.isCancelled) return;
        if (file is File &&
            _numericImageName.hasMatch(file.uri.pathSegments.last)) {
          await file.delete();
        }
      }
      await for (final file in staging.list()) {
        if (cancel.isCancelled) return;
        if (file is File) {
          final fileName = file.uri.pathSegments.last;
          if (!_numericImageName.hasMatch(fileName)) continue;
          final dest = File('$path/$fileName');
          final tmpDest = File('$path/$fileName.tmp');
          await file.copy(tmpDest.path);
          await tmpDest.rename(dest.path);
        }
      }
      if (cancel.isCancelled) return;
      if (await staging.exists()) await staging.delete(recursive: true);
      if (await zip.exists()) await zip.delete();
      if (cancel.isCancelled) return;
      _received = _total;
      if (identical(DownloadManager().downloading.firstOrNull, this)) {
        onFinish?.call();
      }
    } catch (e, s) {
      if (!cancel.isCancelled) {
        log('$e\n$s', 'Download', LogLevel.error);
        onError?.call();
      }
    } finally {
      dio.close(force: true);
    }
  }

  @override
  void pause() {
    _cancel?.cancel();
    _speed = 0;
    super.pause();
  }

  @override
  void stop() async {
    _stopped = true;
    final token = _cancel;
    token?.cancel();
    final work = _work;
    final capturedDir = directory;
    await work;
    if (capturedDir == null || capturedDir.isEmpty) return;
    if (!identical(_cancel, token)) return;
    final archiveZip = File('$path/.archive.zip');
    final archiveZipTmp = File('$path/.archive.zip.tmp');
    final archivePages = Directory('$path/.archive-pages');
    try {
      if (await archiveZip.exists()) await archiveZip.delete();
      if (await archiveZipTmp.exists()) await archiveZipTmp.delete();
      if (await archivePages.exists()) {
        await archivePages.delete(recursive: true);
      }
    } catch (_) {}
    if (DownloadManager()
        .downloading
        .any((e) => !identical(e, this) && e.id == id)) {
      return;
    }
    directory = capturedDir;
    super.stop();
  }

  @override
  Future<void> saveChapterComments() async {}
}
