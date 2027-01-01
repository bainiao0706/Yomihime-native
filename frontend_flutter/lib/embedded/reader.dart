import 'package:pica_comic/hime/hime_hooks.dart' show HimeEventBus;
import 'dart:convert';

import 'package:flutter/foundation.dart' show VoidCallback;
import 'package:pica_comic/foundation/def.dart';
import 'package:pica_comic/foundation/image_manager.dart';
import 'package:pica_comic/foundation/image_translation/translation_store.dart';
import 'package:pica_comic/foundation/local_favorites.dart';
import 'package:pica_comic/network/res.dart';
import 'package:pica_comic/pages/reader/comic_reading_page.dart';
import 'package:pica_comic/suwayomi/suwayomi_service.dart';
import 'extension_host.dart';
import 'library.dart';

class EmbeddedReadingData extends ReadingData {
  EmbeddedReadingData(
    this.library,
    this.book,
    this.chapters, {
    bool private = false,
    this.onRequestBookDetail,
  }) : _private = private {
    downloadedEps = [
      for (var i = 0; i < chapters.length; i++)
        if (chapters[i]['offline'] != null) i,
    ];
  }

  final Library library;
  final JsonMap book;
  final List<JsonMap> chapters;
  @override
  final VoidCallback? onRequestBookDetail;
  bool _private;
  final _pages = <int, List<JsonMap>>{};
  final _activeChapterIds = <int>{};
  int? _currentChapterId;
  bool _disposed = false;
  int _generation = 0;

  int? _chapterIdForEp(int ep) {
    final raw = chapters.elementAtOrNull(ep - 1)?['id'];
    return raw is int ? raw : (raw is num ? raw.toInt() : null);
  }

  void _activateChapter(int chapterId) {
    if (_disposed) return;
    final previous = _currentChapterId;
    if (previous != null && previous != chapterId) {
      if (_activeChapterIds.remove(previous)) {
        library.unregisterActiveChapter(previous);
      }
    }
    _currentChapterId = chapterId;
    if (_activeChapterIds.add(chapterId)) {
      library.registerActiveChapter(chapterId);
    }
  }

  // Once incognito mode is observed on this session, latch private=true so
  // progress/history writes never leak if incognito is toggled off mid-session.
  bool get _isPrivate {
    if (!_private && SuwayomiService.instance.incognitoMode) {
      _private = true;
    }
    return _private;
  }

  bool get private => _isPrivate;

  @override
  String get id => 'native-${book['id']}';
  @override
  String get sourceKey => 'embedded-${book['source']}';
  @override
  String get title => book['title'] as String? ?? '';
  @override
  String get historyCover => book['cover'] as String? ?? '';
  @override
  String get downloadId => id;
  @override
  bool get downloaded => false;
  @override
  FavoriteType get favoriteType => FavoriteType(sourceKey.hashCode);
  @override
  ComicType get type => ComicType.other;
  @override
  bool get hasEp => true;
  @override
  bool get recordHistory => !_isPrivate;
  @override
  Map<String, String> get eps => {
        for (final chapter in chapters)
          chapter['id'].toString(): chapter['name']
      };
  double? _chapterNumber(JsonMap chapter) {
    final raw = chapter['number'];
    final double? value = switch (raw) {
      num n => n.toDouble(),
      String s => double.tryParse(s.trim()),
      _ => null,
    };
    if (value == null || !value.isFinite || value <= 0) return null;
    return value;
  }

  Set<String> _filteredScanlators() {
    final raw = library.option('reader.filteredScanlators');
    if (raw.trim().isEmpty) return const {};
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) return const {};
      return {
        for (final entry in decoded)
          if (entry is String && entry.trim().isNotEmpty)
            entry.trim().toLowerCase(),
      };
    } catch (_) {
      return const {};
    }
  }

  @override
  bool isEpRead(int ep) =>
      ep >= 1 && ep <= chapters.length && chapters[ep - 1]['finished'] == 1;
  @override
  bool isEpFiltered(int ep) {
    final idx = ep - 1;
    if (idx < 0 || idx >= chapters.length) return false;
    final raw = chapters[idx]['scanlator'];
    final scanlator = raw is String ? raw.trim().toLowerCase() : '';
    if (scanlator.isEmpty) return false;
    return _filteredScanlators().contains(scanlator);
  }

  @override
  bool isEpDuplicate(int ep) {
    final idx = ep - 1;
    if (idx < 0 || idx >= chapters.length) return false;
    final number = _chapterNumber(chapters[idx]);
    if (number == null) return false;
    for (var i = 0; i < idx; i++) {
      if (_chapterNumber(chapters[i]) == number) return true;
    }
    return false;
  }

  @override
  int? resumePage(int ep) => chapters.elementAtOrNull(ep - 1)?['page'];
  @override
  void invalidateEpisodeLoad() {
    _generation++;
  }

  @override
  void dispose() {
    _disposed = true;
    invalidateEpisodeLoad();
    _pages.clear();
    final ids = List<int>.of(_activeChapterIds);
    _activeChapterIds.clear();
    _currentChapterId = null;
    for (final id in ids) {
      library.unregisterActiveChapter(id);
    }
  }

  @override
  Future<Res<List<String>>> loadEpNetwork(int ep) async {
    final ch = chapters.elementAtOrNull(ep - 1);
    if (ch == null) return const Res.error('章节已移除');
    final chId = _chapterIdForEp(ep);
    if (chId != null) {
      final latest = library
          .rows('SELECT offline FROM chapters WHERE id=?', [chId]).firstOrNull;
      if (latest != null) {
        ch['offline'] = latest['offline'];
      }
    }
    final current = ++_generation;
    try {
      final list = await library.pages(book, ch);
      if (current != _generation || _disposed) {
        return const Res.error('已切换章节');
      }
      if (chId != null) {
        _activateChapter(chId);
      }
      _pages.remove(ep);
      _pages[ep] = list;
      while (_pages.length > 3) {
        _pages.remove(_pages.keys.first);
      }
      if (!_isPrivate) {
        if (!library.isBookHidden(book['id'])) {
          HimeEventBus.emitAppEvent(HimeEventBus.readerChapterOpened);
        }
        if (chId != null && library.readAheadCount > 0) {
          library.triggerReadAhead(book, chId);
        }
        try {
          TranslationStore().recordChapterPageCount(
            sourceKey,
            id,
            ch['id'].toString(),
            list.length,
          );
        } catch (_) {}
      }
      return Res(List.generate(
          list.length, (i) => 'embedded://${book['id']}/${ch['id']}/$i'));
    } catch (e) {
      return Res.error(e.toString());
    }
  }

  @override
  Stream<DownloadProgress> loadImageNetwork(
      int ep, int page, String url) async* {
    final item = _pages[ep]?.elementAtOrNull(page);
    if (item == null) throw StateError('章节目录已过期');
    final ch = chapters.elementAtOrNull(ep - 1);
    if (ch == null) throw StateError('章节已移除');
    final chId = _chapterIdForEp(ep);
    if (chId != null) {
      library.beginChapterRead(chId);
    }
    try {
      final result = await library.imageWithPath(
        book,
        ch,
        item,
        page,
        useCache: !_isPrivate,
      );
      yield DownloadProgress(result.bytes.length, result.bytes.length, url,
          result.filePath, result.bytes);
    } finally {
      if (chId != null) {
        library.endChapterRead(chId);
      }
    }
  }

  @override
  void onReadingProgress(int ep, int page, int totalPages,
      {bool immediate = false, bool isTwoPage = false}) {
    if (_isPrivate ||
        ep < 1 ||
        ep > chapters.length ||
        totalPages < 1 ||
        page < 1 ||
        page > totalPages) {
      return;
    }
    final chapter = chapters[ep - 1];
    final chId = _chapterIdForEp(ep);
    if (chId != null) {
      _activateChapter(chId);
    }
    final done = page == totalPages || (isTwoPage && page + 1 == totalPages);
    if (!library.isBookHidden(book['id'])) {
      HimeEventBus.emitAppEvent(HimeEventBus.readerPageChanged);
    }
    library.progress(chapter['id'], page, totalPages, finished: done);
    chapter['page'] = page;
    if (done) chapter['finished'] = 1;
  }
}
