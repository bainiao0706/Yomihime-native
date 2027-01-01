import 'dart:io';
import 'package:material_ui/material_ui.dart';
import 'package:pica_comic/base.dart';
import 'package:pica_comic/components/components.dart';
import 'package:pica_comic/foundation/app.dart';
import 'package:pica_comic/main.dart';
import 'package:pica_comic/utils/font_manager.dart';
import 'package:pica_comic/utils/translations.dart';

typedef _FontEntry = ({File file, String name, bool exists, int sizeBytes});

class FontManagementPage extends StatefulWidget {
  const FontManagementPage({super.key});

  @override
  State<FontManagementPage> createState() => _FontManagementPageState();
}

class _FontManagementPageState extends State<FontManagementPage> {
  List<_FontEntry> fonts = [];
  bool loading = true;

  @override
  void initState() {
    super.initState();
    loadFonts();
  }

  String? _activeCustomFontName() {
    final val = appdata.appSettings.customFontFamily.trim();
    return val.isEmpty ? null : val;
  }

  Future<void> loadFonts() async {
    if (!mounted) return;
    setState(() {
      loading = true;
    });
    final nextFonts = <_FontEntry>[];
    var path = await FontManager().getFontsDir();
    if (path != null) {
      var dir = Directory(path);
      if (await dir.exists()) {
        var files = await dir.list().toList();
        final fileList = files.whereType<File>().toList();
        fileList.sort((a, b) =>
            a.uri.pathSegments.last.compareTo(b.uri.pathSegments.last));
        for (final file in fileList) {
          final exists = await file.exists();
          var sizeBytes = 0;
          if (exists) {
            try {
              sizeBytes = await file.length();
            } catch (_) {
              sizeBytes = 0;
            }
          }
          nextFonts.add((
            file: file,
            name: file.uri.pathSegments.last,
            exists: exists,
            sizeBytes: sizeBytes,
          ));
        }
      }
    }
    if (!mounted) return;
    setState(() {
      fonts = nextFonts;
      loading = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text("字体管理".tl),
      ),
      body: loading
          ? const Center(child: CircularProgressIndicator())
          : fonts.isEmpty
              ? Center(child: Text("无字体文件".tl))
              : ListView.builder(
                  itemCount: fonts.length,
                  itemBuilder: (context, index) {
                    final entry = fonts[index];
                    if (!entry.exists) {
                      return const SizedBox();
                    }
                    final file = entry.file;
                    final name = entry.name;
                    return ListTile(
                      leading: const Icon(Icons.font_download),
                      title: Text(name),
                      subtitle: Text(
                          "${(entry.sizeBytes / 1024 / 1024).toStringAsFixed(2)} MB"),
                      trailing: IconButton(
                        icon: const Icon(Icons.delete),
                        onPressed: () => showDialog(
                          context: context,
                          builder: (dialogCtx) => ContentDialog(
                            title: "确认删除".tl,
                            content: Text("要删除字体 $name 吗?".tl).paddingHorizontal(16).paddingVertical(8),
                            actions: [
                              Button.filled(
                                onPressed: () async {
                                  Navigator.pop(dialogCtx);
                                  final dotIndex = name.lastIndexOf('.');
                                  var fontName = dotIndex > 0
                                      ? name.substring(0, dotIndex)
                                      : name;
                                  final activeFont = _activeCustomFontName();
                                  if (activeFont != null &&
                                      activeFont == fontName) {
                                    appdata.appSettings.customFontFamily = "";
                                    appdata.updateSettings();
                                    MyApp.updater?.call();
                                  }
                                  try {
                                    await file.delete();
                                  } catch (e) {
                                    if (mounted) {
                                      showToast(message: e.toString());
                                    }
                                    return;
                                  }
                                  await FontManager().scanFonts();
                                  if (mounted) {
                                    await loadFonts();
                                  }
                                },
                                child: Text("删除".tl),
                              ),
                            ],
                          ),
                        ),
                      ),
                    );
                  },
                ),
    );
  }
}
