import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pica_comic/components/components.dart';

void main() {
  testWidgets('initial route outside a frame does not interrupt navigation',
      (tester) async {
    final observer = NaviObserver();
    final navigator = GlobalKey<NavigatorState>();
    final host = GlobalKey();
    var show = false;
    await tester.pumpWidget(MaterialApp(
      home: Builder(
        key: host,
        builder: (_) => !show
            ? const SizedBox.shrink()
            : NaviPane(
                observer: observer,
                navigatorKey: navigator,
                paneItems: [
                  PaneItemEntry(
                    label: 'Home',
                    icon: Icons.home,
                    activeIcon: Icons.home,
                  ),
                ],
                paneActions: const [],
                pageBuilder: (_) => const Text('Library'),
              ),
      ),
    ));
    // Startup can mount the inner navigator synchronously while the scheduler
    // is idle. A normal pump alone only covers the persistent-callback phase.
    show = true;
    final element = host.currentContext! as Element;
    element.markNeedsBuild();
    tester.binding.buildOwner!.buildScope(tester.binding.rootElement!);
    expect(tester.takeException(), isNull);
    await tester.pumpAndSettle();
    expect(find.text('Library'), findsOneWidget);
    navigator.currentState!.push(MaterialPageRoute<void>(
      settings: const RouteSettings(name: NaviObserver.settingsRouteName),
      builder: (_) => const Text('Settings'),
    ));
    await tester.pumpAndSettle();
    expect(find.text('Settings'), findsOneWidget);
    navigator.currentState!.pop();
    await tester.pumpAndSettle();
    expect(find.text('Library'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
