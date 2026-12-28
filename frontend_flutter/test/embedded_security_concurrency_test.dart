import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:archive/archive_io.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:pica_comic/embedded/extension_host.dart';
import 'package:pica_comic/embedded/library.dart';

String _fp(String ch) => List.filled(64, ch).join();

File _writeUnsignedJar(Directory dir, String name) {
  final archive = Archive();
  final manifest = utf8.encode('Manifest-Version: 1.0\r\n\r\n');
  final payload = utf8.encode('sample-payload');
  archive.addFile(
      ArchiveFile('META-INF/MANIFEST.MF', manifest.length, manifest));
  archive.addFile(ArchiveFile('sample.txt', payload.length, payload));
  final file = File(p.join(dir.path, name));
  file.writeAsBytesSync(ZipEncoder().encode(archive)!, flush: true);
  return file;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final bundle = Platform.environment['YOMIHIME_PLUGIN_BUNDLE'];
  final testApk = Platform.environment['YOMIHIME_TEST_APK'];
  final fixtureJarPath =
      p.normalize(p.join('..', 'backend', 'reader-runtime', 'build', 'libs', 'fixture.jar'));
  final originalOverrides = HttpOverrides.current;

  setUpAll(() {
    HttpOverrides.global = null;
  });

  tearDownAll(() {
    HttpOverrides.global = originalOverrides;
  });

  late Directory root;
  late Library lib;

  setUp(() {
    root = Directory.systemTemp.createTempSync('yomihime_sec_test_');
    lib = Library(root, bundle: bundle);
  });

  tearDown(() async {
    await lib.host.close();
    lib.dispose();
    if (root.existsSync()) {
      await root.delete(recursive: true);
    }
  });

  group('P1-01 publisher signature pinning policy', () {
    test('normalizeSignerFingerprint normalizes valid SHA-256 and rejects bad input', () {
      final raw = _fp('A');
      expect(normalizeSignerFingerprint(raw), _fp('a'));
      expect(
        normalizeSignerFingerprint(
          List.generate(32, (_) => 'AB').join(':'),
        ),
        List.filled(32, 'ab').join(),
      );
      expect(normalizeSignerFingerprint('  ${_fp('0')}  '), _fp('0'));
      expect(normalizeSignerFingerprint('not-a-hash'), isEmpty);
      expect(normalizeSignerFingerprint('abcd'), isEmpty);
      expect(normalizeSignerFingerprint('${_fp('a')}a'), isEmpty);
    });

    test('PluginSignature.fromJson filters malformed entries and sorts signers', () {
      final sig = PluginSignature.fromJson({
        'signers': [_fp('B'), 'bad', _fp('a'), _fp('b')],
        'signatureVerified': true,
        'scheme': 'v1',
      });
      expect(sig.verified, isTrue);
      expect(sig.scheme, 'v1');
      expect(sig.signers, [_fp('a'), _fp('b')]);
    });

    test('blocks unsigned candidate', () {
      final check = checkAutoUpdateSignature(
        candidate: const PluginSignature(
          signers: [],
          verified: false,
          scheme: 'none',
        ),
        repoPinnedSigners: [_fp('a')],
        installedPinnedSigners: [_fp('a')],
      );
      expect(check.allowed, isFalse);
    });

    test('blocks candidate when v1 signature verification fails', () {
      final check = checkAutoUpdateSignature(
        candidate: const PluginSignature(
          signers: [],
          verified: false,
          scheme: 'v1-invalid',
          error: 'SHA-256 digest error',
        ),
        repoPinnedSigners: [_fp('a')],
        installedPinnedSigners: [_fp('a')],
      );
      expect(check.allowed, isFalse);
      expect(check.reason, contains('SHA-256 digest error'));
    });

    test('blocks APK v2/v3-only candidate when not cryptographically verified', () {
      final v2 = checkAutoUpdateSignature(
        candidate: const PluginSignature(
          signers: [],
          verified: false,
          scheme: 'v2-unverified',
          apkV2Present: true,
        ),
        repoPinnedSigners: [_fp('a')],
      );
      expect(v2.allowed, isFalse);
      expect(v2.reason, contains('v2/v3'));

      final v3 = checkAutoUpdateSignature(
        candidate: const PluginSignature(
          signers: [],
          verified: false,
          scheme: 'v3-unverified',
          apkV3Present: true,
        ),
        repoPinnedSigners: [_fp('a')],
      );
      expect(v3.allowed, isFalse);
    });

    test('blocks verified candidate when repository has no pinned signer', () {
      final check = checkAutoUpdateSignature(
        candidate: PluginSignature(
          signers: [_fp('a')],
          verified: true,
          scheme: 'v1',
        ),
        repoPinnedSigners: const [],
        installedPinnedSigners: [_fp('a')],
      );
      expect(check.allowed, isFalse);
    });

    test('blocks verified candidate when signer differs from repo pin', () {
      final check = checkAutoUpdateSignature(
        candidate: PluginSignature(
          signers: [_fp('b')],
          verified: true,
          scheme: 'v1',
        ),
        repoPinnedSigners: [_fp('a')],
      );
      expect(check.allowed, isFalse);
    });

    test('blocks verified candidate when signer changed from installed pin', () {
      final check = checkAutoUpdateSignature(
        candidate: PluginSignature(
          signers: [_fp('b')],
          verified: true,
          scheme: 'v1',
        ),
        repoPinnedSigners: [_fp('a'), _fp('b')],
        installedPinnedSigners: [_fp('a')],
      );
      expect(check.allowed, isFalse);
    });

    test('allows verified candidate matching repo and installed pins', () {
      final check = checkAutoUpdateSignature(
        candidate: PluginSignature(
          signers: [_fp('a')],
          verified: true,
          scheme: 'v1',
        ),
        repoPinnedSigners: [_fp('A')],
        installedPinnedSigners: [_fp('a')],
      );
      expect(check.allowed, isTrue);
    });

    test('allows verified candidate matching repo pin with no prior installed pin', () {
      final check = checkAutoUpdateSignature(
        candidate: PluginSignature(
          signers: [_fp('c')],
          verified: true,
          scheme: 'v1',
        ),
        repoPinnedSigners: [_fp('a'), _fp('c')],
      );
      expect(check.allowed, isTrue);
    });

    test('allows verified APK v1/v2/v3/v3.1 schemes when matching pinned signer', () {
      for (final scheme in const ['apk-v1', 'apk-v2', 'apk-v3', 'apk-v3.1']) {
        final check = checkAutoUpdateSignature(
          candidate: PluginSignature(
            signers: [_fp('a')],
            verified: true,
            scheme: scheme,
            apkV2Present: scheme == 'apk-v2',
            apkV3Present: scheme == 'apk-v3' || scheme == 'apk-v3.1',
          ),
          repoPinnedSigners: [_fp('A')],
          installedPinnedSigners: [_fp('a')],
        );
        expect(check.allowed, isTrue, reason: 'expected $scheme to be allowed');
      }
    });

    test('blocks verified APK v2/v3/v3.1 on mismatched or changed pin', () {
      for (final scheme in const ['apk-v2', 'apk-v3', 'apk-v3.1']) {
        final repoMismatch = checkAutoUpdateSignature(
          candidate: PluginSignature(
            signers: [_fp('b')],
            verified: true,
            scheme: scheme,
            apkV2Present: scheme == 'apk-v2',
            apkV3Present: scheme == 'apk-v3' || scheme == 'apk-v3.1',
          ),
          repoPinnedSigners: [_fp('a')],
        );
        expect(repoMismatch.allowed, isFalse);

        final installedChanged = checkAutoUpdateSignature(
          candidate: PluginSignature(
            signers: [_fp('b')],
            verified: true,
            scheme: scheme,
            apkV2Present: scheme == 'apk-v2',
            apkV3Present: scheme == 'apk-v3' || scheme == 'apk-v3.1',
          ),
          repoPinnedSigners: [_fp('a'), _fp('b')],
          installedPinnedSigners: [_fp('a')],
        );
        expect(installedChanged.allowed, isFalse);
      }
    });

    test('rejects unverified APK v2/v3, unsigned entries, and unverified scheme flags', () {
      final failedV2 = checkAutoUpdateSignature(
        candidate: const PluginSignature(
          signers: [],
          verified: false,
          scheme: 'none',
          apkV2Present: true,
          error: 'V2_SIG_DIGEST_MISMATCH',
        ),
        repoPinnedSigners: [_fp('a')],
      );
      expect(failedV2.allowed, isFalse);
      expect(failedV2.reason, contains('V2_SIG_DIGEST_MISMATCH'));

      for (final badScheme in const ['none', 'v1-invalid', 'v2-unverified', 'v3-unverified']) {
        final check = checkAutoUpdateSignature(
          candidate: PluginSignature(
            signers: [_fp('a')],
            verified: true,
            scheme: badScheme,
          ),
          repoPinnedSigners: [_fp('a')],
          installedPinnedSigners: [_fp('a')],
        );
        expect(check.allowed, isFalse, reason: 'expected $badScheme to fail closed');
      }

      final unsignedEntry = checkAutoUpdateSignature(
        candidate: PluginSignature(
          signers: [_fp('a')],
          verified: true,
          scheme: 'apk-v1',
          hasUnsignedEntry: true,
        ),
        repoPinnedSigners: [_fp('a')],
      );
      expect(unsignedEntry.allowed, isFalse);
    });

    test('repo and package pinning helpers validate, persist, and clean up', () {
      final repo = lib.addRepo('http://127.0.0.1:8080/repo');
      expect(lib.repoPinnedSigners(repo), isEmpty);
      expect(() => lib.pinRepoSigners(repo, ['invalid']), throwsFormatException);
      lib.pinRepoSigners(repo, [_fp('B'), _fp('a'), _fp('b')]);
      expect(lib.repoPinnedSigners(repo), [_fp('a'), _fp('b')]);

      lib.pinPackageSigners(repo, 'com.example.ext', [_fp('D')]);
      expect(lib.packagePinnedSigners(repo, 'com.example.ext'), [_fp('d')]);
      expect(
        () => lib.pinPackageSigners(repo, 'com.example.ext', ['xyz']),
        throwsFormatException,
      );

      lib.removeRepo(repo);
      expect(lib.repoPinnedSigners(repo), isEmpty);
    });

    test('installEntry(automatic: true) blocks unsigned package', () async {
      final jar = _writeUnsignedJar(root, 'unsigned.apk');
      final bytes = await jar.readAsBytes();
      final digest = sha256.convert(bytes).toString();
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      server.listen((req) async {
        req.response.add(bytes);
        await req.response.close();
      });
      final repo = lib.addRepo('http://127.0.0.1:${server.port}/index.min.json');
      lib.pinRepoSigners(repo, [_fp('a')]);
      final entry = <String, dynamic>{
        'repo': repo,
        'pkg': 'com.example.unsigned',
        'code': 2,
        'url': 'http://127.0.0.1:${server.port}/unsigned.apk',
        'name': 'Unsigned',
        'sha256': digest,
      };
      await expectLater(
        lib.installEntry(entry, automatic: true),
        throwsStateError,
      );
      expect(lib.plugins, isEmpty);
    }, skip: bundle == null);
  });

  group('P1-02 ExtensionHost lifecycle, concurrency & recovery', () {
    test('missing runtime bundle fails with clear StateError', () async {
      final host = ExtensionHost(root, bundle: p.join(root.path, 'missing'));
      await expectLater(host.ping(), throwsStateError);
    });

    test('op: signature reports unsigned JAR and releases file lock immediately', () async {
      final jar = _writeUnsignedJar(root, 'lock_check.jar');
      final sig = await lib.inspectSignature(jar);
      expect(sig.verified, isFalse);
      expect(sig.signers, isEmpty);
      expect(sig.scheme, 'none');

      // Windows must allow renaming and deleting immediately after signature().
      final moved = await jar.rename(p.join(root.path, 'lock_check_moved.jar'));
      expect(moved.existsSync(), isTrue);
      await moved.delete();
      expect(moved.existsSync(), isFalse);
    }, skip: bundle == null);

    test('op: signature verifies real APK structurally and releases file lock', () async {
      final source = File(testApk!);
      expect(source.existsSync(), isTrue);
      final copy = await source.copy(p.join(root.path, 'sample_check.apk'));
      final raw = await lib.host.signature(copy.path);
      final sig = PluginSignature.fromJson(raw);

      expect(sig.scheme, isA<String>());
      expect(sig.scheme, isNotEmpty);
      expect(raw['apkV2Present'], isA<bool>());
      expect(raw['apkV3Present'], isA<bool>());
      expect(raw['hasUnsignedEntry'], isA<bool>());
      expect(raw['entryCount'], isA<int>());
      if (sig.verified) {
        expect(sig.signers, isNotEmpty);
        for (final fp in sig.signers) {
          expect(fp, matches(RegExp(r'^[0-9a-f]{64}$')));
        }
        expect(
          sig.scheme,
          isIn(const ['v1', 'apk-v1', 'apk-v2', 'apk-v3', 'apk-v3.1']),
        );
      } else {
        expect(sig.signers, isEmpty);
      }

      // Windows must allow renaming and deleting immediately after signature().
      final moved = await copy.rename(p.join(root.path, 'sample_check_moved.apk'));
      expect(moved.existsSync(), isTrue);
      await moved.delete();
      expect(moved.existsSync(), isFalse);
    }, skip: bundle == null || testApk == null);

    test('worker accepts ping with leading UTF-8 BOM', () async {
      final java = p.join(bundle!, 'jre', 'bin', 'java.exe');
      final proc = await Process.start(
        java,
        [
          '-Dfile.encoding=UTF-8',
          '-Dstdout.encoding=UTF-8',
          '-Xmx256m',
          '-Dsuwayomi.tachidesk.config.server.rootDir=${root.path}',
          '-cp',
          p.join(bundle, 'lib', '*'),
          'yomihime.WorkerKt',
        ],
        workingDirectory: root.path,
      );
      try {
        proc.stdin.add([0xEF, 0xBB, 0xBF, ...utf8.encode('{"op":"ping"}\n')]);
        await proc.stdin.flush();
        await proc.stdin.close();
        final stdoutText = await proc.stdout
            .transform(const Utf8Decoder(allowMalformed: true))
            .join()
            .timeout(const Duration(seconds: 30));
        final firstLine = const LineSplitter()
            .convert(stdoutText)
            .firstWhere((l) => l.trim().isNotEmpty);
        final reply = jsonDecode(firstLine) as Map<String, dynamic>;
        expect(reply['data'], 'ready');
        expect(reply['error'], isNull);
        expect(await proc.exitCode.timeout(const Duration(seconds: 10)), 0);
      } finally {
        proc.kill();
      }
    }, skip: bundle == null);

    test('concurrent ping calls serialize cleanly and recover after error/timeout', () async {
      final results = await Future.wait(
        List.generate(8, (_) => lib.host.ping()),
      );
      expect(results, everyElement('ready'));

      // Force a short-timeout failure and confirm the host recovers cleanly.
      final shortHost = ExtensionHost(
        root,
        bundle: bundle,
        requestTimeout: const Duration(milliseconds: 1),
      );
      await expectLater(
        shortHost.ping(),
        throwsA(anyOf(isA<TimeoutException>(), isA<StateError>())),
      );
      await shortHost.close();

      // Recovery after failure on the main host.
      await expectLater(
        lib.host.signature(p.join(root.path, 'does_not_exist.jar')),
        throwsStateError,
      );
      expect(await lib.host.ping(), 'ready');
    }, skip: bundle == null, timeout: const Timeout(Duration(minutes: 2)));

    test('inspect() and close() release JAR file locks on Windows', () async {
      final fixture = File(fixtureJarPath);
      if (!fixture.existsSync()) return;
      final copy = await fixture.copy(p.join(root.path, 'fixture_copy.jar'));

      final sources = (await lib.host.inspect(copy.path))['accepted'] as List;
      expect(sources, isNotEmpty);

      // inspect() closes the worker in finally; rename/delete must succeed now.
      final moved = await copy.rename(p.join(root.path, 'fixture_moved.jar'));
      expect(moved.existsSync(), isTrue);

      final srcId = sources.first['id'] as String;
      await lib.host.request(moved.path, srcId, {'op': 'filters'});
      await lib.host.close();
      await moved.delete();
      expect(moved.existsSync(), isFalse);
    }, skip: bundle == null, timeout: const Timeout(Duration(minutes: 2)));
  });
}
