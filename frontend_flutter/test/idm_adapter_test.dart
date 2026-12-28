import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive_io.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:pica_comic/embedded/idm_adapter.dart';

/// Minimal valid 1x1 transparent PNG bytes.
final Uint8List _validPngBytes = Uint8List.fromList(<int>[
  0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, // signature
  0x00, 0x00, 0x00, 0x0D, 0x49, 0x48, 0x44, 0x52, // IHDR length + type
  0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01, // 1x1
  0x08, 0x06, 0x00, 0x00, 0x00, 0x1F, 0x15, 0xC4, 0x89, // RGBA + CRC
  0x00, 0x00, 0x00, 0x0A, 0x49, 0x44, 0x41, 0x54, // IDAT length + type
  0x78, 0x9C, 0x63, 0x00, 0x01, 0x00, 0x00, 0x05, 0x00, 0x01, // data
  0x0D, 0x0A, 0x2D, 0xB4, // CRC
  0x00, 0x00, 0x00, 0x00, 0x49, 0x45, 0x4E, 0x44, // IEND
  0xAE, 0x42, 0x60, 0x82, // CRC
]);

void main() {
  const adapter = IdmDownloadAdapter();

  late Directory tempDir;
  late File fakeIdmExe;
  late Directory spacedSaveDir;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('idm_adapter_test_');
    final exeDir = Directory(p.join(tempDir.path, 'Program Files', 'IDM App'));
    await exeDir.create(recursive: true);
    fakeIdmExe = File(p.join(exeDir.path, 'IDMan.exe'));
    await fakeIdmExe.writeAsBytes(<int>[0x4D, 0x5A]);

    spacedSaveDir = Directory(p.join(tempDir.path, 'My Comics', 'Chapter 01'));
    await spacedSaveDir.create(recursive: true);
  });

  tearDown(() async {
    if (tempDir.existsSync()) {
      await tempDir.delete(recursive: true);
    }
  });

  group('validateExecutable', () {
    test('rejects missing, empty, directory, and control-char paths', () {
      expect(adapter.validateExecutable('').ok, isFalse);
      expect(adapter.validateExecutable('   ').ok, isFalse);
      expect(adapter.validateExecutable(tempDir.path).ok, isFalse);
      expect(
        adapter.validateExecutable(p.join(tempDir.path, 'IDMan.exe')).ok,
        isFalse,
      );
      expect(
        adapter.validateExecutable('${fakeIdmExe.path}\x00').ok,
        isFalse,
      );
      expect(
        adapter.validateExecutable('${fakeIdmExe.path}\n').ok,
        isFalse,
      );
    });

    test('accepts existing executable path including spaces', () {
      final result = adapter.validateExecutable(fakeIdmExe.path);
      expect(result.ok, isTrue);
      expect(result.error, isNull);
    });
  });

  group('buildPreview and sanitization', () {
    test('routes non-http(s), userInfo, auth, and decryption items to fallback',
        () {
      final preview = adapter.buildPreview(
        const <ExternalDownloadItem>[
          ExternalDownloadItem(
            pageIndex: 0,
            url: 'https://cdn.example.com/1.png',
            suggestedFileName: '1.png',
          ),
          ExternalDownloadItem(
            pageIndex: 1,
            url: 'file:///C:/secret.png',
            suggestedFileName: '2.png',
          ),
          ExternalDownloadItem(
            pageIndex: 2,
            url: 'ftp://cdn.example.com/3.png',
            suggestedFileName: '3.png',
          ),
          ExternalDownloadItem(
            pageIndex: 3,
            url: 'https://user:pass@cdn.example.com/4.png',
            suggestedFileName: '4.png',
          ),
          ExternalDownloadItem(
            pageIndex: 4,
            url: 'https://cdn.example.com/5.png',
            suggestedFileName: '5.png',
            requiresAuthOrCustomHeaders: true,
          ),
          ExternalDownloadItem(
            pageIndex: 5,
            url: 'https://cdn.example.com/6.png',
            suggestedFileName: '6.png',
            requiresDecryption: true,
          ),
        ],
        spacedSaveDir.path,
      );

      expect(preview.fileCount, 1);
      expect(preview.eligibleItems.length, 1);
      expect(preview.targetDomains, <String>['cdn.example.com']);
      expect(preview.fallbackBuiltinItems.length, 5);
      for (final fb in preview.fallbackBuiltinItems) {
        expect(fb.reason, isNotNull);
        expect(fb.reason!.isNotEmpty, isTrue);
      }
      expect(
        preview.fallbackBuiltinItems[3].reason,
        contains('登录态或自定义请求头'),
      );
      expect(
        preview.fallbackBuiltinItems[4].reason,
        contains('解密'),
      );
    });

    test('sanitizes traversal and Windows reserved filenames', () {
      final preview = adapter.buildPreview(
        const <ExternalDownloadItem>[
          ExternalDownloadItem(
            pageIndex: 0,
            url: 'https://cdn.example.com/page',
            suggestedFileName: '../../evil.exe',
          ),
          ExternalDownloadItem(
            pageIndex: 1,
            url: 'https://cdn.example.com/a.jpg',
            suggestedFileName: 'CON.jpg',
          ),
          ExternalDownloadItem(
            pageIndex: 2,
            url: 'https://cdn.example.com/b',
            suggestedFileName: 'LPT1.png',
          ),
          ExternalDownloadItem(
            pageIndex: 3,
            url: 'https://cdn.example.com/c.webp',
            suggestedFileName: r'sub\NUL.webp',
          ),
        ],
        spacedSaveDir.path,
      );

      expect(
        preview.eligibleItems.map((e) => e.suggestedFileName).toList(),
        <String>[
          'page_0001.img',
          'page_0002.jpg',
          'page_0003.img',
          'page_0004.webp',
        ],
      );
    });

    test('detects signed URLs and redacts query/fragment from logs', () {
      const signedUrl =
          'https://img.example.com/ch/01.jpg?X-Amz-Signature=deadbeef&token=secret123#frag';
      final preview = adapter.buildPreview(
        const <ExternalDownloadItem>[
          ExternalDownloadItem(
            pageIndex: 0,
            url: signedUrl,
            suggestedFileName: '01.jpg',
          ),
        ],
        spacedSaveDir.path,
      );

      expect(preview.hasSignedUrls, isTrue);
      expect(preview.signedUrlReasons, isNotEmpty);
      expect(preview.signedUrlReasons.join(' '), isNot(contains('deadbeef')));
      expect(preview.signedUrlReasons.join(' '), isNot(contains('secret123')));

      expect(
        IdmDownloadAdapter.redactUrlForLog(signedUrl),
        'https://img.example.com/ch/01.jpg',
      );
      expect(
        IdmDownloadAdapter.redactUrlForLog(
          'https://alice:hunter2@img.example.com/02.png?sig=xyz#top',
        ),
        'https://img.example.com/02.png',
      );
    });
  });

  group('submitBatch', () {
    test('passes exact list args for paths with spaces and no auth flags',
        () async {
      final calls = <({String exe, List<String> args})>[];
      final preview = adapter.buildPreview(
        const <ExternalDownloadItem>[
          ExternalDownloadItem(
            pageIndex: 0,
            url: 'https://cdn.example.com/1.png',
            suggestedFileName: '1.png',
          ),
          ExternalDownloadItem(
            pageIndex: 1,
            url: 'https://cdn.example.com/2.jpg',
            suggestedFileName: '2.jpg',
          ),
          ExternalDownloadItem(
            pageIndex: 2,
            url: 'https://cdn.example.com/3.webp',
            suggestedFileName: '3.webp',
            requiresAuthOrCustomHeaders: true,
          ),
        ],
        spacedSaveDir.path,
      );

      final result = await adapter.submitBatch(
        preview,
        executablePath: fakeIdmExe.path,
        batchSize: 1,
        processStarter: (exe, args) async {
          calls.add((exe: exe, args: List<String>.from(args)));
          return 0;
        },
      );

      expect(result.status, 'submitted');
      expect(result.status, isNot('offline'));
      expect(result.status, isNot('downloaded'));
      expect(result.submittedCount, 2);
      expect(result.fallbackCount, 1);
      expect(result.batchCount, 2);
      expect(result.errors, isEmpty);
      expect(result.expectedFiles, <String>['page_0001.png', 'page_0002.jpg']);

      expect(calls.length, 2);
      expect(calls[0].exe, fakeIdmExe.path);
      expect(
        calls[0].args,
        <String>[
          '/d',
          'https://cdn.example.com/1.png',
          '/p',
          spacedSaveDir.path,
          '/f',
          'page_0001.png',
          '/a',
        ],
      );
      expect(
        calls[1].args,
        <String>[
          '/d',
          'https://cdn.example.com/2.jpg',
          '/p',
          spacedSaveDir.path,
          '/f',
          'page_0002.jpg',
          '/a',
        ],
      );

      for (final call in calls) {
        final joined = call.args.join(' ').toLowerCase();
        expect(joined, isNot(contains('cookie')));
        expect(joined, isNot(contains('authorization')));
        expect(joined, isNot(contains('user-agent')));
        expect(joined, isNot(contains('referer')));
        expect(joined, isNot(contains('profile')));
      }
    });

    test('fails cleanly on missing executable without launching process',
        () async {
      var called = false;
      final preview = adapter.buildPreview(
        const <ExternalDownloadItem>[
          ExternalDownloadItem(
            pageIndex: 0,
            url: 'https://cdn.example.com/1.png',
            suggestedFileName: '1.png',
          ),
        ],
        spacedSaveDir.path,
      );

      final result = await adapter.submitBatch(
        preview,
        executablePath: p.join(tempDir.path, 'missing', 'IDMan.exe'),
        processStarter: (exe, args) async {
          called = true;
          return 0;
        },
      );

      expect(called, isFalse);
      expect(result.status, 'failed');
      expect(result.submittedCount, 0);
      expect(result.errors, isNotEmpty);
    });

    test('redacts signed URLs in launch errors', () async {
      const signed =
          'https://cdn.example.com/secret.png?token=SUPERSECRET&expires=9999#frag';
      final preview = adapter.buildPreview(
        const <ExternalDownloadItem>[
          ExternalDownloadItem(
            pageIndex: 0,
            url: signed,
            suggestedFileName: 'secret.png',
          ),
        ],
        spacedSaveDir.path,
      );

      final result = await adapter.submitBatch(
        preview,
        executablePath: fakeIdmExe.path,
        processStarter: (exe, args) async => 1,
      );

      expect(result.status, 'failed');
      expect(result.submittedCount, 0);
      final errorText = result.errors.join('\n');
      expect(errorText, contains('https://cdn.example.com/secret.png'));
      expect(errorText, isNot(contains('SUPERSECRET')));
      expect(errorText, isNot(contains('expires=')));
      expect(errorText, isNot(contains('#frag')));
    });
  });

  group('verifyAndImportToCbz', () {
    test('atomically packs valid PNGs in order into CBZ', () async {
      await File(p.join(spacedSaveDir.path, 'page_0001.png'))
          .writeAsBytes(_validPngBytes);
      await File(p.join(spacedSaveDir.path, 'page_0002.png'))
          .writeAsBytes(_validPngBytes);

      final targetCbz = p.join(tempDir.path, 'out', 'chapter.cbz');
      final result = await adapter.verifyAndImportToCbz(
        saveDirectory: spacedSaveDir.path,
        expectedFiles: const <String>['page_0001.png', 'page_0002.png'],
        targetCbzPath: targetCbz,
      );

      expect(result.verified, isTrue);
      expect(result.error, isNull);
      expect(result.missingFiles, isEmpty);
      expect(result.invalidFiles, isEmpty);
      expect(result.verifiedFiles, <String>['page_0001.png', 'page_0002.png']);
      expect(result.cbzPath, targetCbz);
      expect(File(targetCbz).existsSync(), isTrue);
      expect(File('$targetCbz.tmp').existsSync(), isFalse);

      final archiveBytes = await File(targetCbz).readAsBytes();
      final decoded = ZipDecoder().decodeBytes(archiveBytes);
      expect(
        decoded.files.map((f) => f.name).toList(),
        <String>['page_0001.png', 'page_0002.png'],
      );
      expect(decoded.files[0].content, _validPngBytes);
    });

    test('fails without creating CBZ on missing, corrupt, or escaping paths',
        () async {
      await File(p.join(spacedSaveDir.path, 'page_0001.png'))
          .writeAsBytes(_validPngBytes);
      await File(p.join(spacedSaveDir.path, 'page_0002.png'))
          .writeAsBytes(<int>[0x00, 0x01, 0x02, 0x03, 0x04]);
      final outsideFile = File(p.join(tempDir.path, 'outside.png'));
      await outsideFile.writeAsBytes(_validPngBytes);

      final targetCbz = p.join(tempDir.path, 'should_not_exist.cbz');
      final result = await adapter.verifyAndImportToCbz(
        saveDirectory: spacedSaveDir.path,
        expectedFiles: <String>[
          'page_0001.png',
          'page_0002.png',
          'page_0003.png',
          p.join('..', '..', 'outside.png'),
        ],
        targetCbzPath: targetCbz,
      );

      expect(result.verified, isFalse);
      expect(result.cbzPath, isNull);
      expect(result.verifiedFiles, <String>['page_0001.png']);
      expect(result.missingFiles, <String>['page_0003.png']);
      expect(
        result.invalidFiles,
        <String>['page_0002.png', p.join('..', '..', 'outside.png')],
      );
      expect(File(targetCbz).existsSync(), isFalse);
      expect(File('$targetCbz.tmp').existsSync(), isFalse);
    });
  });
}
