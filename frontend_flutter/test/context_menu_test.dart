import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pica_comic/suwayomi/suwayomi_context_menu.dart';

void main() {
  testWidgets(
    'tapping a button outside the menu dismisses it AND triggers button onPressed on first click',
    (tester) async {
      var outsidePressed = 0;
      late BuildContext hostContext;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) {
                hostContext = context;
                return Align(
                  alignment: Alignment.bottomRight,
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: ElevatedButton(
                      onPressed: () => outsidePressed++,
                      child: const Text('Outside Target'),
                    ),
                  ),
                );
              },
            ),
          ),
        ),
      );

      final resultFuture = showSuwayomiContextMenu<String>(
        context: hostContext,
        globalPosition: const Offset(20, 20),
        items: const [
          SuwayomiMenuItem(
            value: 'open',
            label: 'Open',
            icon: Icons.open_in_new,
          ),
          SuwayomiMenuItem(
            value: 'delete',
            label: 'Delete',
            icon: Icons.delete_outline,
            destructive: true,
            dividerBefore: true,
          ),
        ],
      );
      await tester.pump();

      expect(find.text('Open'), findsOneWidget);
      expect(find.text('Delete'), findsOneWidget);

      await tester.tap(find.text('Outside Target'));
      await tester.pump();

      expect(outsidePressed, 1);
      expect(find.text('Open'), findsNothing);
      expect(find.text('Delete'), findsNothing);
      expect(await resultFuture, isNull);
    },
  );

  testWidgets(
    'clicking an enabled item inside the menu closes it and returns its value',
    (tester) async {
      late BuildContext hostContext;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) {
                hostContext = context;
                return const SizedBox.expand();
              },
            ),
          ),
        ),
      );

      final resultFuture = showSuwayomiContextMenu<String>(
        context: hostContext,
        globalPosition: const Offset(40, 40),
        items: const [
          SuwayomiMenuItem(
            value: 'copy',
            label: 'Copy Title',
            icon: Icons.copy,
          ),
          SuwayomiMenuItem(
            value: 'disabled',
            label: 'Disabled Item',
            icon: Icons.block,
            enabled: false,
          ),
        ],
      );
      await tester.pump();

      expect(find.text('Copy Title'), findsOneWidget);

      await tester.tap(find.text('Copy Title'));
      await tester.pump();

      expect(find.text('Copy Title'), findsNothing);
      expect(await resultFuture, 'copy');
    },
  );

  testWidgets(
    'opening a second context menu automatically dismisses the first returning null',
    (tester) async {
      late BuildContext hostContext;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) {
                hostContext = context;
                return const SizedBox.expand();
              },
            ),
          ),
        ),
      );

      final firstFuture = showSuwayomiContextMenu<String>(
        context: hostContext,
        globalPosition: const Offset(20, 20),
        items: const [
          SuwayomiMenuItem(
            value: 'first',
            label: 'First Menu Item',
            icon: Icons.looks_one,
          ),
        ],
      );
      await tester.pump();
      expect(find.text('First Menu Item'), findsOneWidget);

      final secondFuture = showSuwayomiContextMenu<String>(
        context: hostContext,
        globalPosition: const Offset(220, 120),
        items: const [
          SuwayomiMenuItem(
            value: 'second',
            label: 'Second Menu Item',
            icon: Icons.looks_two,
          ),
        ],
      );
      await tester.pump();

      expect(await firstFuture, isNull);
      expect(find.text('First Menu Item'), findsNothing);
      expect(find.text('Second Menu Item'), findsOneWidget);

      await tester.tap(find.text('Second Menu Item'));
      await tester.pump();

      expect(await secondFuture, 'second');
      expect(find.text('Second Menu Item'), findsNothing);
    },
  );

  testWidgets(
    'pressing Escape dismisses the menu and returns null',
    (tester) async {
      late BuildContext hostContext;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) {
                hostContext = context;
                return const SizedBox.expand();
              },
            ),
          ),
        ),
      );

      final resultFuture = showSuwayomiContextMenu<String>(
        context: hostContext,
        globalPosition: const Offset(50, 50),
        items: const [
          SuwayomiMenuItem(
            value: 'item',
            label: 'Escape Test Item',
            icon: Icons.info_outline,
          ),
        ],
      );
      await tester.pump();
      expect(find.text('Escape Test Item'), findsOneWidget);

      await tester.sendKeyDownEvent(LogicalKeyboardKey.escape);
      await tester.pump();

      expect(find.text('Escape Test Item'), findsNothing);
      expect(await resultFuture, isNull);
    },
  );
}
