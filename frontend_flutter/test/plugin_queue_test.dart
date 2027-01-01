import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:pica_comic/embedded/extension_host.dart';
import 'package:pica_comic/embedded/library.dart';

class _NoopHost extends ExtensionHost {
  _NoopHost(super.home);

  @override
  Future<void> close() async {}
}

void main() {
  late Directory root;
  late Library lib;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('yomihime-plugin-queue-');
    lib = Library(root, host: _NoopHost(root));
  });

  tearDown(() async {
    lib.dispose();
    if (root.existsSync()) {
      await root.delete(recursive: true);
    }
  });

  test('PluginOpState labels match contract for all phases and kinds', () {
    expect(
      const PluginOpState(
        key: 'a',
        name: 'A',
        kind: PluginOpKind.install,
        phase: PluginOpPhase.queued,
      ).label,
      '排队中',
    );
    expect(
      const PluginOpState(
        key: 'a',
        name: 'A',
        kind: PluginOpKind.update,
        phase: PluginOpPhase.queued,
      ).label,
      '排队中',
    );
    expect(
      const PluginOpState(
        key: 'a',
        name: 'A',
        kind: PluginOpKind.uninstall,
        phase: PluginOpPhase.queued,
      ).label,
      '排队中',
    );
    expect(
      const PluginOpState(
        key: 'a',
        name: 'A',
        kind: PluginOpKind.install,
        phase: PluginOpPhase.running,
      ).label,
      '安装中…',
    );
    expect(
      const PluginOpState(
        key: 'a',
        name: 'A',
        kind: PluginOpKind.update,
        phase: PluginOpPhase.running,
      ).label,
      '更新中…',
    );
    expect(
      const PluginOpState(
        key: 'a',
        name: 'A',
        kind: PluginOpKind.uninstall,
        phase: PluginOpPhase.running,
      ).label,
      '卸载中…',
    );
  });

  test('pluginOpKey prefers trimmed pkg and falls back to trimmed jar', () {
    expect(
      Library.pluginOpKey(pkg: '  eu.test.a  ', jar: '/tmp/a.jar'),
      'eu.test.a',
    );
    expect(
      Library.pluginOpKey(pkg: '   ', jar: '  /tmp/a.jar  '),
      '/tmp/a.jar',
    );
    expect(
      Library.pluginOpKey(jar: '/tmp/b.jar'),
      '/tmp/b.jar',
    );
  });

  test('rapid multi-click enqueueing of 3 plugins runs strictly FIFO', () async {
    final gates = <String, Completer<JsonMap>>{
      'pkg.1': Completer<JsonMap>(),
      'pkg.2': Completer<JsonMap>(),
      'pkg.3': Completer<JsonMap>(),
    };
    final started = <String>[];
    var inFlight = 0;
    var maxInFlight = 0;

    lib.installEntryRunner = (entry) async {
      final pkg = entry['pkg'] as String;
      started.add(pkg);
      inFlight++;
      if (inFlight > maxInFlight) maxInFlight = inFlight;
      try {
        return await gates[pkg]!.future;
      } finally {
        inFlight--;
      }
    };

    final f1 = lib.enqueueInstallEntry({'pkg': 'pkg.1', 'name': 'Tachiyomi: One'});
    final f2 = lib.enqueueInstallEntry({'pkg': 'pkg.2', 'name': 'Two'}, isUpdate: true);
    final f3 = lib.enqueueInstallEntry({'pkg': 'pkg.3', 'name': 'Three'});

    expect(lib.hasPendingPluginOps, isTrue);
    expect(lib.pendingPluginOpCount, 3);

    // Head is running immediately; tail items are queued.
    expect(lib.pluginOpState('pkg.1')?.phase, PluginOpPhase.running);
    expect(lib.pluginOpState('pkg.1')?.label, '安装中…');
    expect(lib.pluginOpState('pkg.1')?.name, 'One');
    expect(lib.pluginOpState('pkg.2')?.phase, PluginOpPhase.queued);
    expect(lib.pluginOpState('pkg.2')?.label, '排队中');
    expect(lib.pluginOpState('pkg.3')?.phase, PluginOpPhase.queued);
    expect(lib.pluginOpState('pkg.3')?.label, '排队中');
    expect(started, ['pkg.1']);

    // Complete 1 -> 2 starts running, 3 remains queued.
    gates['pkg.1']!.complete({'ok': 1});
    expect(await f1, {'ok': 1});
    await Future<void>.delayed(Duration.zero);

    expect(lib.pluginOpState('pkg.1'), isNull);
    expect(lib.pluginOpState('pkg.2')?.phase, PluginOpPhase.running);
    expect(lib.pluginOpState('pkg.2')?.label, '更新中…');
    expect(lib.pluginOpState('pkg.3')?.phase, PluginOpPhase.queued);
    expect(lib.pendingPluginOpCount, 2);
    expect(started, ['pkg.1', 'pkg.2']);

    // Complete 2 -> 3 starts running.
    gates['pkg.2']!.complete({'ok': 2});
    expect(await f2, {'ok': 2});
    await Future<void>.delayed(Duration.zero);

    expect(lib.pluginOpState('pkg.2'), isNull);
    expect(lib.pluginOpState('pkg.3')?.phase, PluginOpPhase.running);
    expect(lib.pluginOpState('pkg.3')?.label, '安装中…');
    expect(lib.pendingPluginOpCount, 1);
    expect(started, ['pkg.1', 'pkg.2', 'pkg.3']);

    // Complete 3 -> queue empty.
    gates['pkg.3']!.complete({'ok': 3});
    expect(await f3, {'ok': 3});
    await Future<void>.delayed(Duration.zero);

    expect(lib.hasPendingPluginOps, isFalse);
    expect(lib.pendingPluginOpCount, 0);
    expect(lib.pluginOpState('pkg.3'), isNull);
    expect(maxInFlight, 1);
  });

  test('deduplication returns same future and runs task once for same pkg', () async {
    final gate1 = Completer<JsonMap>();
    final gate2 = Completer<JsonMap>();
    var calls1 = 0;
    var calls2 = 0;

    lib.installEntryRunner = (entry) async {
      final pkg = entry['pkg'] as String;
      if (pkg == 'pkg.dup1') {
        calls1++;
        return gate1.future;
      }
      calls2++;
      return gate2.future;
    };

    final f1a = lib.enqueueInstallEntry({'pkg': 'pkg.dup1', 'name': 'Dup1'});
    final f1b = lib.enqueueInstallEntry({'pkg': 'pkg.dup1', 'name': 'Dup1'});
    expect(identical(f1a, f1b), isTrue);

    final f2a = lib.enqueueInstallEntry({'pkg': 'pkg.dup2', 'name': 'Dup2'});
    final f2b = lib.enqueueInstallEntry({'pkg': 'pkg.dup2', 'name': 'Dup2'});
    expect(identical(f2a, f2b), isTrue);
    expect(lib.pendingPluginOpCount, 2);

    gate1.complete({'id': 1});
    gate2.complete({'id': 2});

    expect(await f1a, {'id': 1});
    expect(await f1b, {'id': 1});
    expect(await f2a, {'id': 2});
    expect(await f2b, {'id': 2});
    expect(calls1, 1);
    expect(calls2, 1);
    expect(lib.hasPendingPluginOps, isFalse);
  });

  test('error isolation: failed first op does not stall subsequent ops', () async {
    final gate1 = Completer<JsonMap>();
    final gate2 = Completer<JsonMap>();
    final executed = <String>[];

    lib.installEntryRunner = (entry) async {
      final pkg = entry['pkg'] as String;
      executed.add(pkg);
      if (pkg == 'pkg.fail') return gate1.future;
      return gate2.future;
    };

    final fFail = lib.enqueueInstallEntry({'pkg': 'pkg.fail', 'name': 'Fail'});
    final fOk = lib.enqueueInstallEntry({'pkg': 'pkg.ok', 'name': 'Ok'});

    // Attach error expectation before completing with error to avoid unhandled zone error.
    final failCheck = expectLater(fFail, throwsA(isA<StateError>()));

    gate1.completeError(StateError('boom'));
    await failCheck;
    await Future<void>.delayed(Duration.zero);

    expect(executed, ['pkg.fail', 'pkg.ok']);
    expect(lib.pluginOpState('pkg.fail'), isNull);
    expect(lib.pluginOpState('pkg.ok')?.phase, PluginOpPhase.running);

    gate2.complete({'recovered': true});
    expect(await fOk, {'recovered': true});
    expect(lib.hasPendingPluginOps, isFalse);
    expect(lib.pendingPluginOpCount, 0);
  });

  test('uninstall interleaving runs strictly FIFO in the same queue', () async {
    final gateInstall = Completer<JsonMap>();
    final gateUninstall = Completer<void>();
    final gateUpdate = Completer<JsonMap>();
    final events = <String>[];
    var inFlight = 0;
    var maxInFlight = 0;

    lib.installEntryRunner = (entry) async {
      final pkg = entry['pkg'] as String;
      events.add('start:$pkg');
      inFlight++;
      if (inFlight > maxInFlight) maxInFlight = inFlight;
      try {
        final res = pkg == 'pkg.a'
            ? await gateInstall.future
            : await gateUpdate.future;
        events.add('end:$pkg');
        return res;
      } finally {
        inFlight--;
      }
    };

    lib.uninstallRunner = (jar) async {
      events.add('start:uninstall:$jar');
      inFlight++;
      if (inFlight > maxInFlight) maxInFlight = inFlight;
      try {
        await gateUninstall.future;
        events.add('end:uninstall:$jar');
      } finally {
        inFlight--;
      }
    };

    final fInstall = lib.enqueueInstallEntry({'pkg': 'pkg.a', 'name': 'A'});
    final fUninstall = lib.enqueueUninstall('/plugins/b.jar', pkg: 'pkg.b', name: 'B');
    final fUninstallDup = lib.enqueueUninstall('/plugins/b.jar', pkg: 'pkg.b', name: 'B');
    final fUpdate = lib.enqueueInstallEntry({'pkg': 'pkg.c', 'name': 'C'}, isUpdate: true);

    expect(identical(fUninstall, fUninstallDup), isTrue);
    expect(lib.pendingPluginOpCount, 3);
    expect(lib.pluginOpState('pkg.b')?.phase, PluginOpPhase.queued);
    expect(lib.pluginOpState('pkg.b')?.label, '排队中');

    gateInstall.complete({'ok': 'a'});
    await fInstall;
    await Future<void>.delayed(Duration.zero);

    expect(lib.pluginOpState('pkg.b')?.phase, PluginOpPhase.running);
    expect(lib.pluginOpState('pkg.b')?.label, '卸载中…');
    expect(events, ['start:pkg.a', 'end:pkg.a', 'start:uninstall:/plugins/b.jar']);

    gateUninstall.complete();
    await fUninstall;
    await Future<void>.delayed(Duration.zero);

    expect(lib.pluginOpState('pkg.c')?.phase, PluginOpPhase.running);
    expect(lib.pluginOpState('pkg.c')?.label, '更新中…');

    gateUpdate.complete({'ok': 'c'});
    await fUpdate;

    expect(events, [
      'start:pkg.a',
      'end:pkg.a',
      'start:uninstall:/plugins/b.jar',
      'end:uninstall:/plugins/b.jar',
      'start:pkg.c',
      'end:pkg.c',
    ]);
    expect(maxInFlight, 1);
    expect(lib.hasPendingPluginOps, isFalse);
  });

  test('dispose fails pending completers cleanly and clears queue', () async {
    final gate1 = Completer<JsonMap>();
    lib.installEntryRunner = (_) => gate1.future;

    final f1 = lib.enqueueInstallEntry({'pkg': 'pkg.1', 'name': 'One'});
    final f2 = lib.enqueueInstallEntry({'pkg': 'pkg.2', 'name': 'Two'});

    final err1 = expectLater(f1, throwsA(isA<StateError>()));
    final err2 = expectLater(f2, throwsA(isA<StateError>()));

    lib.dispose();
    await err1;
    await err2;

    expect(lib.hasPendingPluginOps, isFalse);
    expect(lib.pendingPluginOpCount, 0);
    await expectLater(
      lib.enqueueInstallEntry({'pkg': 'pkg.3', 'name': 'Three'}),
      throwsA(isA<StateError>()),
    );
  });

  test('plugins getter exposes repo field from packages table', () {
    lib.db.execute(
      "INSERT INTO plugins(jar, label, runtime) VALUES('/tmp/demo.jar', 'Demo', 0)",
    );
    lib.db.execute(
      "INSERT INTO packages(repo, pkg, code, jar) VALUES('https://repo.example/index.min.json', 'eu.demo.pkg', 42, '/tmp/demo.jar')",
    );

    final list = lib.plugins;
    expect(list, hasLength(1));
    expect(list.first['pkg'], 'eu.demo.pkg');
    expect(list.first['repo'], 'https://repo.example/index.min.json');
  });
}
