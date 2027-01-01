import 'dart:isolate';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:pica_comic/foundation/image_translation/mcp_translation.dart';
import 'package:pica_comic/foundation/image_translation/inpaint.dart';
import 'package:pica_comic/foundation/image_translation/llm_translator.dart';
import 'package:pica_comic/foundation/image_translation/page_renderer.dart';
import 'package:pica_comic/foundation/image_translation/translation_models.dart';
import 'package:pica_comic/foundation/image_translation/translation_types.dart';
import 'package:pica_comic/foundation/image_translation/translation_worker.dart';
import 'package:pica_comic/foundation/log.dart';
import 'package:pica_comic/utils/opencc.dart';

/// Result of the analysis stage: render-ready regions plus the language
/// distribution of ALL translatable blocks (including ones skipped for
/// already being in the target language) — the service uses the votes to
/// lock a comic's dominant language.
class PageAnalysis {
  PageAnalysis(this.regions, this.languageVotes, [this.newGlossary = const {}]);

  final List<TranslatedRegion> regions;
  final Map<String, int> languageVotes;

  /// Name/proper-noun translations the model reported for this page, to be
  /// merged into the comic's running glossary for later pages.
  final Map<String, String> newGlossary;
}

/// Result of the OCR-only stage ([PageTranslationPipeline.ocrPage]): everything
/// known about a page before the LLM is called. Split out so a batch caller can
/// OCR several pages, send their [pending] blocks in ONE translation request,
/// then fold the results back per page. [ready] holds regions that need no LLM
/// (an already-target-language block converted zh→zh-TW).
class PageOcr {
  PageOcr(this.ready, this.pending, this.languageVotes);

  /// Regions already finalized without translation (e.g. zh→zh-TW conversion).
  final List<TranslatedRegion> ready;

  /// Blocks awaiting LLM translation, in order. Empty means the page needs no
  /// request; combined with an empty [ready] it means nothing translatable.
  final List<OcrBlock> pending;

  final Map<String, int> languageVotes;

  bool get isEmpty => ready.isEmpty && pending.isEmpty;

  List<List<int>> layout(int page) => [
        for (final block in pending)
          [
            page,
            block.rect.left,
            block.rect.top,
            block.rect.right,
            block.rect.bottom
          ],
      ];
}

/// Per-page translation orchestrator. Runs on the main isolate but does no
/// heavy work itself: image decoding goes through the engine, detection/OCR
/// run inside the worker isolate, and translation is one request to the
/// user-configured LLM endpoint.
class PageTranslationPipeline {
  PageTranslationPipeline();

  /// OCR + translation. Returns render-ready regions; an empty list means
  /// the page has no text worth translating.
  Future<PageAnalysis> analyzePage(
    Uint8List imageBytes, {
    required String sourceLang,
    required String targetLang,
    Map<String, String> glossary = const {},
    String? cacheKey,
    bool Function()? shouldCancel,
    void Function(OcrProgressEvent event)? onOcrProgress,
    void Function(int blockCount)? onTranslating,
  }) async {
    final current = McpTranslation.captureRoute();
    void checkCurrent() {
      if (!current() || (shouldCancel?.call() ?? false)) {
        throw const PipelineCanceled();
      }
    }

    checkCurrent();
    if (McpTranslation.useVisionDelegation) {
      final regions = await McpTranslation.translate(
        () => _withImage(imageBytes, (image) async {
          final data = await image.toByteData(format: ui.ImageByteFormat.png);
          if (data == null) throw StateError('PNG encoding failed');
          return (
            png: data.buffer.asUint8List(),
            width: image.width,
            height: image.height
          );
        }),
        sourceLang,
        targetLang,
        glossary,
        shouldCancel: shouldCancel,
      );
      return PageAnalysis(regions, const {});
    }
    if (!McpTranslation.enabled && !TranslationModels.isReadyFor(sourceLang)) {
      final activeProvider = LlmProviderStore.active;
      final isThirdPartyVision = !LlmTranslator.activeIsPublicFree &&
          !(activeProvider?.isCustomScript ?? false);
      if (isThirdPartyVision) {
        final regions = await _withImage(imageBytes, (image) async {
          final data = await image.toByteData(format: ui.ImageByteFormat.png);
          if (data == null) throw StateError('PNG encoding failed');
          checkCurrent();
          return LlmTranslator.translatePageVision(
            data.buffer.asUint8List(),
            image.width,
            image.height,
            targetLang,
            glossary: glossary,
            sourceLang: sourceLang,
            shouldCancel: shouldCancel,
          );
        });
        return PageAnalysis(regions, const {});
      }
      await TranslationModelStore.instance.downloadMissingFor(sourceLang);
      if (!TranslationModels.isReadyFor(sourceLang)) {
        throw StateError('自动下载 OCR 模型失败，请在「翻译模型」中手动下载');
      }
    }
    checkCurrent();
    var ocr = await ocrPage(
      imageBytes,
      sourceLang: sourceLang,
      targetLang: targetLang,
      cacheKey: cacheKey,
      onOcrProgress: onOcrProgress,
    );
    checkCurrent();
    if (ocr.pending.isEmpty) {
      return PageAnalysis(ocr.ready, ocr.languageVotes, const {});
    }
    onTranslating?.call(ocr.pending.length);
    checkCurrent();
    var result = McpTranslation.useLocalOcr
        ? await McpTranslation.translateTexts(
            ocr.pending.map((b) => b.text).toList(),
            targetLang,
            glossary: glossary,
            layout: ocr.layout(0),
            sourceLang: sourceLang,
            shouldCancel: shouldCancel,
          )
        : await LlmTranslator.translateBatch(
            ocr.pending.map((b) => b.text).toList(),
            targetLang,
            glossary: glossary,
            layout: ocr.layout(0),
            sourceLang: sourceLang,
            shouldCancel: shouldCancel,
          );
    var regions = [
      ...ocr.ready,
      ...regionsFromTranslation(ocr.pending, result.texts,
          issues: result.issues),
    ];
    return PageAnalysis(regions, ocr.languageVotes, result.glossary);
  }

  /// Whether the OCR isolate already holds its models — see
  /// [TranslationWorker.isWarm]. Lets a caller tell "loading the model" apart
  /// from "recognizing", which look identical from the outside but differ by
  /// seconds on the first page.
  bool get ocrIsWarm => TranslationWorker.instance.isWarm;

  /// OCR-only stage: decode, recognize, vote on language and apply the
  /// no-LLM zh→zh-TW conversion, returning the blocks still awaiting the model.
  /// Shared by [analyzePage] (reader, one page) and the batch pre-translation
  /// path (several pages, one request).
  Future<PageOcr> ocrPage(
    Uint8List imageBytes, {
    required String sourceLang,
    required String targetLang,
    String? cacheKey,
    void Function(OcrProgressEvent event)? onOcrProgress,
  }) async {
    var image = await _decode(imageBytes);
    var paths = TranslationModels.workerPaths(sourceLang);
    var blocks = await TranslationWorker.instance.ocrPage(
      image,
      sourceLang: sourceLang,
      paths: paths,
      tag: cacheKey,
      onProgress: onOcrProgress,
    );
    blocks = blocks.where((b) => isDialogueText(b.text)).toList();
    // The worker labels all Han text 'zh'; tell Traditional apart so it is
    // not mistaken for an already-Simplified page, and so a Traditional
    // comic locks as such.
    var langs = [
      for (var b in blocks)
        b.language == 'zh' && _isMostlyTraditional(b.text)
            ? 'zh-TW'
            : b.language,
    ];
    var votes = <String, int>{};
    for (var lang in langs) {
      votes[lang] = (votes[lang] ?? 0) + 1;
    }
    if (blocks.isEmpty) {
      return PageOcr(const [], const [], votes);
    }

    var ready = <TranslatedRegion>[];
    var pending = <OcrBlock>[];
    for (var i = 0; i < blocks.length; i++) {
      var block = blocks[i];
      switch (sameLanguageAction(langs[i], targetLang)) {
        case SameLanguageAction.translate:
          pending.add(block);
        case SameLanguageAction.toTraditional:
          var converted = OpenCC.simplifiedToTraditional(block.text);
          if (converted != block.text) {
            ready.add(_region(block, converted));
          }
        case SameLanguageAction.skip:
          break;
      }
    }
    return PageOcr(ready, pending, votes);
  }

  /// Turns [pending] blocks and their aligned [texts] into render-ready
  /// regions, dropping no-ops. Incomplete replies must remain failures instead
  /// of being cached as pages without text.
  List<TranslatedRegion> regionsFromTranslation(
    List<OcrBlock> pending,
    List<String> texts, {
    Map<int, String> issues = const {},
    int offset = 0,
  }) {
    if (texts.length != pending.length) {
      throw FormatException(
          '需要 ${pending.length} 处译文，收到 ${texts.length} 处，已保留原图');
    }
    final missing = <String>[];
    for (var i = 0; i < texts.length; i++) {
      if (texts[i].trim().isEmpty) {
        missing.add('第 ${i + 1} 处${issues[offset + i] ?? "译文为空"}');
      }
    }
    if (missing.isNotEmpty) {
      throw FormatException(
          '共 ${texts.length} 处，${missing.take(5).join("、")}${missing.length > 5 ? "等 ${missing.length} 处" : ""}，已保留原图');
    }
    var regions = <TranslatedRegion>[];
    for (var i = 0; i < pending.length; i++) {
      var text = texts[i].trim();
      if (text == kSkippedTranslationSentinel) continue;
      if (text == pending[i].text) continue;
      regions.add(_region(pending[i], text));
    }
    return regions;
  }

  /// Renders [regions] over the page. Split from [analyzePage] so a page
  /// whose rendered image was evicted can be rebuilt from the cached text
  /// results alone. In [InpaintMode.smart] the original lettering is removed
  /// from the decoded pixels first with the pure-Dart eraser, so the renderer
  /// draws over a clean background.
  Future<Uint8List> renderPage(
    Uint8List imageBytes,
    List<TranslatedRegion> regions, {
    InpaintMode mode = InpaintMode.smart,
  }) async {
    var image = await _decode(imageBytes);
    if (mode != InpaintMode.patch && regions.isNotEmpty) {
      final eraseRects = [
        for (var region in regions) ...region.eraseRects,
      ];
      final width = image.width;
      final height = image.height;
      final transferred = TransferableTypedData.fromList([image.pixels]);
      final erased = await Isolate.run(() {
        final src = RgbaImage(
          width,
          height,
          transferred.materialize().asUint8List(),
        );
        final out = TextInpainter.erase(src, eraseRects);
        return TransferableTypedData.fromList([out.pixels]);
      });
      image = RgbaImage(width, height, erased.materialize().asUint8List());
    }
    return await renderTranslatedPage(image, regions, mode: mode);
  }

  TranslatedRegion _region(OcrBlock block, String text) {
    return TranslatedRegion(
      rect: block.rect,
      eraseRect: block.eraseRect,
      eraseRects: block.eraseRects,
      text: text,
      backgroundColor: block.backgroundColor,
      textColor: block.textColor,
      lineHeight: block.lineHeight,
    );
  }

  Future<RgbaImage> _decode(Uint8List bytes) =>
      _withImage(bytes, (image) async {
        final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
        if (data == null) throw StateError('Failed to read image pixels');
        return RgbaImage(image.width, image.height, data.buffer.asUint8List());
      });

  Future<T> _withImage<T>(
      Uint8List bytes, Future<T> Function(ui.Image) read) async {
    var buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
    ui.ImageDescriptor? descriptor;
    ui.Codec? codec;
    ui.Image? image;
    try {
      descriptor = await ui.ImageDescriptor.encoded(buffer);
      // Bound decoded size: huge pages (webtoon strips) are downscaled so the
      // pipeline's RGBA buffers stay within a sane memory budget, and no
      // dimension exceeds common GPU texture limits (the rendered result goes
      // through Picture.toImage).
      const maxPixels = 12 * 1024 * 1024;
      const maxDimension = 8000;
      var w = descriptor.width;
      var h = descriptor.height;
      var scale = 1.0;
      if (w * h > maxPixels) {
        scale = math.sqrt(maxPixels / (w * h));
      }
      if (math.max(w, h) * scale > maxDimension) {
        scale = maxDimension / math.max(w, h);
      }
      int? targetW;
      int? targetH;
      if (scale < 1.0) {
        // Both dimensions must be passed: instantiateCodec does not derive the
        // missing one from the aspect ratio.
        targetW = math.max(1, (w * scale).round());
        targetH = math.max(1, (h * scale).round());
      }
      codec = await descriptor.instantiateCodec(
        targetWidth: targetW,
        targetHeight: targetH,
      );
      var frame = await codec.getNextFrame();
      image = frame.image;
      return await read(image);
    } finally {
      image?.dispose();
      codec?.dispose();
      descriptor?.dispose();
      buffer.dispose();
    }
  }

  Future<void> release() async {
    TranslationWorker.instance.release();
  }
}

enum SameLanguageAction { translate, toTraditional, skip }

/// Whether [text] has more Traditional-only than Simplified-only characters.
/// Characters both scripts share count for neither, so a tie (including
/// text with no such characters) reads as Simplified.
bool _isMostlyTraditional(String text) {
  var traditional = 0, simplified = 0;
  for (var rune in text.runes) {
    var character = String.fromCharCode(rune);
    if (OpenCC.traditionalToSimplified(character) != character) traditional++;
    if (OpenCC.simplifiedToTraditional(character) != character) simplified++;
  }
  return traditional > simplified;
}

/// What to do with a block already labeled [blockLang] when translating into
/// [targetLang]. Simplified into Traditional is a lossless table lookup;
/// Traditional into Simplified still goes to the model, because the bundled
/// table only maps Simplified to Traditional and mangles the reverse
/// (開 -> 𫔭, 為/裡/髮 untouched).
SameLanguageAction sameLanguageAction(String blockLang, String targetLang) {
  if (blockLang == targetLang) return SameLanguageAction.skip;
  if (targetLang == 'zh-TW' && blockLang == 'zh') {
    return SameLanguageAction.toTraditional;
  }
  return SameLanguageAction.translate;
}

/// Kept for logging clarity when a page fails half-way; the worker reports
/// errors as exceptions already, so this is only used by the service layer.
void logTranslationFailure(Object error, StackTrace stack) {
  Log.error('Image Translation', '$error\n$stack');
}
