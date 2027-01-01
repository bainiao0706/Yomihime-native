import 'dart:io';
import 'dart:isolate';

import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:pdf/widgets.dart';
import 'package:pica_comic/foundation/app.dart';

Future<void> createPdfFromComic({
  required String title,
  required String comicPath,
  required String savePath,
  required ByteData font,
  List<String>? chapters,
  List<int>? chapterIndexes,
}) async {
  final pdf = Document(
      theme: ThemeData(defaultTextStyle: TextStyle(font: Font.ttf(font))));

  // add cover
  File? coverFile;
  for (final ext in const ['jpg', 'png', 'webp', 'jpeg', 'gif']) {
    final candidate = File(p.join(comicPath, 'cover.$ext'));
    if (candidate.existsSync()) {
      coverFile = candidate;
      break;
    }
  }
  if (coverFile != null) {
    final imageData = coverFile.readAsBytesSync();
    pdf.addPage(Page(
      build: (Context context) {
        return Column(children: [
          SizedBox(
              width: double.infinity,
              height: 100,
              child: Center(
                child: Text(title, style: const TextStyle(fontSize: 20)),
              )),
          Expanded(child: Image(MemoryImage(imageData), fit: BoxFit.contain))
        ]);
      },
    ));
  } else {
    pdf.addPage(Page(
      build: (Context context) {
        return Center(
          child: Text(title, style: const TextStyle(fontSize: 20)),
        );
      },
    ));
  }

  bool multiChapters = !(File("$comicPath/0.jpg").existsSync() ||
      File("$comicPath/0.png").existsSync() ||
      File("$comicPath/0.webp").existsSync() ||
      File("$comicPath/0.jpeg").existsSync() ||
      File("$comicPath/0.gif").existsSync());

  void reorderFiles(List<FileSystemEntity> files) {
    const ignoredNames = {
      'info.json',
      'cover.jpg',
      'cover.png',
      'cover.webp',
      'cover.jpeg',
      'cover.gif',
    };
    files.removeWhere((element) {
      if (element is! File) return true;
      final baseName = p.basename(element.path).toLowerCase();
      if (ignoredNames.contains(baseName)) return true;
      return int.tryParse(p.basenameWithoutExtension(baseName)) == null;
    });
    files.sort((a, b) {
      final aIndex = int.tryParse(p.basenameWithoutExtension(a.path)) ?? 0;
      final bIndex = int.tryParse(p.basenameWithoutExtension(b.path)) ?? 0;
      return aIndex.compareTo(bIndex);
    });
  }

  if (!multiChapters) {
    var files = Directory(comicPath).listSync();
    reorderFiles(files);

    for (var file in files) {
      var imageData = (file as File).readAsBytesSync();
      pdf.addPage(Page(
        build: (Context context) {
          return Image(MemoryImage(imageData), fit: BoxFit.contain);
        },
      ));
    }
  } else {
    final indexes = chapterIndexes ?? const <int>[];
    final chapterList = chapters ?? const <String>[];
    for (int current = 0; current < indexes.length; current++) {
      final chapterIndex = indexes[current];
      var directory = Directory("$comicPath/${chapterIndex + 1}");
      if (!directory.existsSync()) continue;
      final chapterTitle = chapterIndex >= 0 && chapterIndex < chapterList.length
          ? chapterList[chapterIndex]
          : "Chapter ${chapterIndex + 1}";
      // add chapter title
      pdf.addPage(Page(
        build: (Context context) {
          return Center(
            child: Text(chapterTitle,
                style: const TextStyle(fontSize: 20)),
          );
        },
      ));

      var files = directory.listSync();
      reorderFiles(files);

      for (var file in files) {
        var imageData = (file as File).readAsBytesSync();
        pdf.addPage(Page(
          build: (Context context) {
            return Image(MemoryImage(imageData), fit: BoxFit.contain);
          },
        ));
      }
    }
  }

  final file = File(savePath);
  file.writeAsBytesSync(await pdf.save());
}

Future<void> createPdfFromComicWithIsolate({
  required String title,
  required String comicPath,
  required String savePath,
  List<String>? chapters,
  List<int>? chapterIndexes,
}) async {
  var fontData = await _loadFont();

  return Isolate.run(() => createPdfFromComic(
      title: title,
      comicPath: comicPath,
      savePath: savePath,
      font: fontData,
      chapters: chapters,
      chapterIndexes: chapterIndexes));
}

Future<ByteData> _loadFont() async {
  try {
    return await rootBundle.load("fonts/NotoSansSC-Regular.ttf");
  } catch (_) {
    var fontFile = File("${App.dataPath}/font.ttf");
    if (!fontFile.existsSync()) {
      throw Exception("Font file not found");
    }
    return fontFile.readAsBytes().then((value) => ByteData.sublistView(value));
  }
}
