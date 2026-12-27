import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pica_comic/embedded/bookshelf.dart';
import 'package:pica_comic/embedded/library.dart';
import 'package:pica_comic/suwayomi/suwayomi_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory root;
  late Library lib;
  late bool savedIncognito;

  setUp(() {
    savedIncognito = SuwayomiService.instance.incognitoMode;
    SuwayomiService.instance.incognitoMode = false;
    root = Directory.systemTemp.createTempSync('yomihime_tier4_ux_');
    lib = Library(root);
  });

  tearDown(() async {
    SuwayomiService.instance.incognitoMode = savedIncognito;
    await lib.host.close();
    lib.dispose();
    if (root.existsSync()) {
      await root.delete(recursive: true);
    }
  });

  void seedBook({
    required String title,
    String source = 'mock-source',
    String url = '/manga/1',
    String chapterName = '第 1 话',
    int visited = 0,
    int page = 1,
    int total = 10,
  }) {
    lib.db.execute(
      'INSERT INTO books(source,url,title,cover,favorite) VALUES(?,?,?,?,1)',
      [source, url, title, ''],
    );
    final bookId = lib.db.lastInsertRowId;
    lib.db.execute(
      '''INSERT INTO chapters(book,url,name,ordinal,added,active,page,total,visited,finished)
         VALUES(?,?,?,0,1000,1,?,?,?,0)''',
      [bookId, '$url/ch1', chapterName, page, total, visited],
    );
  }

  Widget wrap(Widget child) => MaterialApp(
        home: SizedBox(width: 1200, height: 800, child: child),
      );

  testWidgets(
      'Tab 0 shows continue reading strip when history exists and hides while searching',
      (tester) async {
    tester.view.physicalSize = const Size(1200, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    seedBook(
      title: 'Alpha Comic',
      url: '/manga/alpha',
      chapterName: '第 3 话',
      visited: DateTime.now().microsecondsSinceEpoch,
      page: 4,
      total: 20,
    );

    await tester.pumpWidget(wrap(Bookshelf(tab: 0, library: lib)));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    expect(find.text('继续阅读'), findsOneWidget);
    expect(find.text('第 3 话'), findsOneWidget);
    expect(find.text('第 4 / 20 页'), findsOneWidget);

    await tester.tap(find.byTooltip('搜索书架'));
    await tester.pump();
    await tester.enterText(find.byType(TextField), 'Alpha');
    await tester.pump();

    expect(find.text('继续阅读'), findsNothing);
  });

  testWidgets(
      'Density toggle cycles ui.density standard -> comfortable -> compact',
      (tester) async {
    tester.view.physicalSize = const Size(1200, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    expect(lib.option('ui.density', 'standard'), 'standard');

    await tester.pumpWidget(wrap(Bookshelf(tab: 0, library: lib)));
    await tester.pump();

    Future<void> cycleDensity() async {
      await tester.tap(find.byTooltip('更多操作'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('切换书架密度'));
      await tester.pumpAndSettle();
    }

    await cycleDensity();
    expect(lib.option('ui.density'), 'comfortable');

    await cycleDensity();
    expect(lib.option('ui.density'), 'compact');

    await cycleDensity();
    expect(lib.option('ui.density'), 'standard');
  });

  testWidgets('Quick switcher button opens dialog and lists bookshelf books',
      (tester) async {
    tester.view.physicalSize = const Size(1200, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    seedBook(title: 'Beta Adventure', url: '/manga/beta');
    seedBook(title: 'Gamma Mystery', url: '/manga/gamma');

    await tester.pumpWidget(wrap(Bookshelf(tab: 0, library: lib)));
    await tester.pump();

    await tester.tap(find.byTooltip('更多操作'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('快捷切换 (Ctrl+K)'));
    await tester.pumpAndSettle();

    expect(find.text('搜索页面、操作、漫画或图源…'), findsOneWidget);
    expect(find.text('更多'), findsOneWidget);
    expect(find.text('Beta Adventure'), findsWidgets);
    expect(find.text('Gamma Mystery'), findsWidgets);
  });
}
