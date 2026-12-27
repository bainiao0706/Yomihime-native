import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pica_comic/suwayomi/suwayomi_client.dart';
import 'package:pica_comic/suwayomi/suwayomi_models.dart';
import 'package:pica_comic/suwayomi/suwayomi_privacy_advanced_pages.dart';
import 'package:pica_comic/suwayomi/suwayomi_process.dart';
import 'package:pica_comic/suwayomi/suwayomi_service.dart';
import 'package:pica_comic/suwayomi/suwayomi_settings_sections.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _RecordingLegacyClient extends SuwayomiClient {
  _RecordingLegacyClient({required super.baseUrl});

  final List<String> calls = <String>[];

  void _hit(String name) => calls.add(name);

  @override
  Future<SuwayomiServerInfo> bootstrap() async {
    _hit('bootstrap');
    throw StateError('Legacy bootstrap must not be called in embedded mode');
  }

  @override
  Future<Map<String, dynamic>> execute(
    String query, {
    Map<String, dynamic>? variables,
    bool allowRefresh = true,
  }) async {
    _hit('execute');
    throw StateError('Legacy GraphQL execute must not be called in embedded mode');
  }

  @override
  Stream<(bool, List<SuwayomiDownloadItem>)> observeDownloads({
    void Function(List<int> finishedChapterIds)? onFinished,
  }) {
    _hit('observeDownloads');
    return const Stream.empty();
  }

  @override
  Future<List<SuwayomiCategory>> getCategories() async {
    _hit('getCategories');
    return const [];
  }

  @override
  Future<List<SuwayomiManga>> getLibraryMangas() async {
    _hit('getLibraryMangas');
    return const [];
  }

  @override
  Future<List<SuwayomiChapter>> getRecentUpdates({int first = 80}) async {
    _hit('getRecentUpdates');
    return const [];
  }

  @override
  Future<List<SuwayomiUpdateError>> getLibraryUpdateErrors() async {
    _hit('getLibraryUpdateErrors');
    return const [];
  }

  @override
  Future<int> clearLibraryUpdateErrors({List<int>? mangaIds}) async {
    _hit('clearLibraryUpdateErrors');
    return 0;
  }

  @override
  Future<(bool, int, int)> getLibraryUpdateProgress() async {
    _hit('getLibraryUpdateProgress');
    return (false, 0, 0);
  }

  @override
  Future<List<SuwayomiChapter>> getHistory({int first = 200}) async {
    _hit('getHistory');
    return const [];
  }

  @override
  Future<List<SuwayomiSource>> getSources() async {
    _hit('getSources');
    return const [];
  }

  @override
  Future<List<SuwayomiExtension>> getExtensions({bool refresh = false}) async {
    _hit('getExtensions');
    return const [];
  }

  @override
  Future<(List<SuwayomiExtension>, List<SuwayomiStoreError>)>
      fetchExtensionsWithErrors() async {
    _hit('fetchExtensionsWithErrors');
    return (const <SuwayomiExtension>[], const <SuwayomiStoreError>[]);
  }

  @override
  Future<List<SuwayomiExtensionStore>> getExtensionStores() async {
    _hit('getExtensionStores');
    return const [];
  }

  @override
  Future<(List<SuwayomiExtension>, List<SuwayomiStoreError>)>
      addExtensionStoreAndFetch(String indexUrl) async {
    _hit('addExtensionStoreAndFetch');
    return (const <SuwayomiExtension>[], const <SuwayomiStoreError>[]);
  }

  @override
  Future<SuwayomiExtension?> changeExtension(
    String pkgName,
    String action,
  ) async {
    _hit('changeExtension');
    return null;
  }

  @override
  Future<void> updateExtensionsBatch(List<String> pkgNames) async =>
      _hit('updateExtensionsBatch');

  @override
  Future<JarInstallResult> convertAndInstallApkAsJar(String apkPath) async {
    _hit('convertAndInstallApkAsJar');
    throw StateError('Should not run');
  }

  @override
  Future<String> installExternalJar(String jarPath) async {
    _hit('installExternalJar');
    throw StateError('Should not run');
  }

  @override
  Future<(bool, List<SuwayomiDownloadItem>)> getDownloadStatus() async {
    _hit('getDownloadStatus');
    return (false, const <SuwayomiDownloadItem>[]);
  }

  @override
  Future<List<SuwayomiChapter>> getDownloadedChapters({
    int first = 200,
    int maxTotal = 2000,
  }) async {
    _hit('getDownloadedChapters');
    return const [];
  }

  @override
  Future<(String, bool)> getDownloadSettings() async {
    _hit('getDownloadSettings');
    return ('', false);
  }

  @override
  Future<void> deleteDownloadedChapters(List<int> chapterIds) async =>
      _hit('deleteDownloadedChapters');

  @override
  Future<void> updateMangaCategories(
    int mangaId,
    List<int> categoryIds,
  ) async =>
      _hit('updateMangaCategories');

  @override
  Future<(SuwayomiManga, List<SuwayomiChapter>)> getMangaDetail(
    int mangaId, {
    bool refreshFromSource = false,
  }) async {
    _hit('getMangaDetail');
    throw StateError('Should not run');
  }

  @override
  Future<({String userAgent, String customUserAgent, bool forceOverride})>
      setDefaultUserAgent({
    required String userAgent,
    bool? forceOverride,
  }) async {
    _hit('setDefaultUserAgent');
    return (
      userAgent: userAgent,
      customUserAgent: userAgent,
      forceOverride: forceOverride ?? false,
    );
  }

  @override
  Future<({bool conservativeMode, int minIntervalMs, bool throttleImages})>
      setCloudflarePolicy({
    required bool conservativeMode,
    int? minIntervalMs,
    bool? throttleImages,
  }) async {
    _hit('setCloudflarePolicy');
    return (
      conservativeMode: conservativeMode,
      minIntervalMs: minIntervalMs ?? 800,
      throttleImages: throttleImages ?? false,
    );
  }

  @override
  Future<
      ({
        bool createSourceFolder,
        bool createMangaFolder,
        String pathTemplate,
        bool includeComicInfo,
        String previewPath,
      })> setDownloadPathPolicy({
    bool? createSourceFolder,
    bool? createMangaFolder,
    String? pathTemplate,
    bool? includeComicInfo,
  }) async {
    _hit('setDownloadPathPolicy');
    return (
      createSourceFolder: createSourceFolder ?? true,
      createMangaFolder: createMangaFolder ?? true,
      pathTemplate: pathTemplate ?? '',
      includeComicInfo: includeComicInfo ?? true,
      previewPath: '',
    );
  }

  @override
  Future<String> createBackupUrl() async {
    _hit('createBackupUrl');
    throw StateError('Should not run');
  }
}

class _BlockingHttpOverrides extends HttpOverrides {
  final List<String> blockedRequests = <String>[];

  @override
  HttpClient createHttpClient(SecurityContext? context) {
    return _BlockingHttpClient(blockedRequests);
  }
}

class _BlockingHttpClient implements HttpClient {
  _BlockingHttpClient(this.blockedRequests);

  final List<String> blockedRequests;

  Never _deny(String method, Uri url) {
    blockedRequests.add('$method $url');
    throw SocketException('Network blocked in P4 test: $method $url');
  }

  @override
  Future<HttpClientRequest> openUrl(String method, Uri url) async =>
      _deny(method, url);

  @override
  Future<HttpClientRequest> getUrl(Uri url) async => _deny('GET', url);

  @override
  Future<HttpClientRequest> postUrl(Uri url) async => _deny('POST', url);

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('Unexpected HttpClient call: $invocation');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final service = SuwayomiService.instance;
  late _RecordingLegacyClient fakeClient;
  late _BlockingHttpOverrides httpOverrides;
  late HttpOverrides? previousHttpOverrides;
  late Directory tempAppDataDir;
  late int javaProbeCalls;
  late int clientFactoryCalls;

  setUp(() async {
    tempAppDataDir =
        Directory.systemTemp.createTempSync('yomihime_p4_independence_');
    SharedPreferences.setMockInitialValues({
      'suwayomi_url': 'http://127.0.0.1:4567',
      'suwayomi_jar_path': r'C:\nonexistent\Suwayomi-Server.jar',
      'suwayomi_app_data_dir': tempAppDataDir.path,
      'suwayomi_custom_user_agent': 'YomihimeTestUA/1.0',
      'suwayomi_incognito_mode': true,
      'suwayomi_dl_path_template': '{source}/{manga}/{chapter}',
    });

    previousHttpOverrides = HttpOverrides.current;
    httpOverrides = _BlockingHttpOverrides();
    HttpOverrides.global = httpOverrides;

    javaProbeCalls = 0;
    clientFactoryCalls = 0;
    SuwayomiProcessManager.debugVersionRunner = (_, __) async {
      javaProbeCalls++;
      throw StateError('Java must not be probed in embedded mode');
    };
    SuwayomiProcessManager.debugExeDirOverride = tempAppDataDir.path;
    SuwayomiProcessManager.debugDevBuildDirOverride = tempAppDataDir.path;

    fakeClient = _RecordingLegacyClient(baseUrl: 'http://127.0.0.1:4567');
    service.debugClientFactory = ({
      required String baseUrl,
      required SuwayomiAuthMode authMode,
      required String username,
      required String password,
      required String customUserAgent,
    }) {
      clientFactoryCalls++;
      return fakeClient;
    };
    service.client = fakeClient;
    service.status = SuwayomiServerInfo.disconnected;
    service.lastError = null;
    service.managedNotice = null;
    service.initialized = false;
    service.setEmbeddedModeForTesting(false);
  });

  tearDown(() async {
    service.setEmbeddedModeForTesting(false);
    service.debugClientFactory = null;
    service.status = SuwayomiServerInfo.disconnected;
    service.lastError = null;
    service.managedNotice = null;
    service.initialized = false;
    SuwayomiProcessManager.debugVersionRunner = null;
    SuwayomiProcessManager.debugExeDirOverride = null;
    SuwayomiProcessManager.debugDevBuildDirOverride = null;
    HttpOverrides.global = previousHttpOverrides;
    if (tempAppDataDir.existsSync()) {
      await tempAppDataDir.delete(recursive: true);
    }
  });

  test('B01/B06/B08: embedded init runs without Java, JAR, Suwayomi dir, or HTTP',
      () async {
    await service.init(preferencesOnly: true);

    expect(service.isEmbeddedMode, isTrue);
    expect(service.status.connected, isFalse);
    expect(service.effectiveJarPath, isEmpty);
    expect(service.jarResolution.source, SuwayomiJarSource.none);
    expect(service.customUserAgent, 'YomihimeTestUA/1.0');
    expect(service.incognitoMode, isTrue);
    expect(service.downloadPathTemplate, '{source}/{manga}/{chapter}');

    // Zero legacy HTTP, GraphQL, JAR/client rebuild, or Java probing.
    expect(clientFactoryCalls, 0);
    expect(javaProbeCalls, 0);
    expect(fakeClient.calls, isEmpty);
    expect(httpOverrides.blockedRequests, isEmpty);

    // No legacy Suwayomi directory was created inside app data dir.
    expect(tempAppDataDir.listSync(), isEmpty);
    expect(service.processManager.isRunning, isFalse);
  });

  test('B02/B03/B04/B09: embedded mode fences GraphQL, HTTP, and JVM launch',
      () async {
    await service.init(preferencesOnly: true);

    // Even if status were somehow marked connected, every legacy API stays fenced.
    service.status = const SuwayomiServerInfo(
      name: 'Legacy',
      version: '0.0',
      buildType: 'test',
      username: '',
      connected: true,
    );
    final originalUrl = service.serverUrl;
    final originalJar = service.jarPath;

    // B03: saveConnection / checkConnection
    await expectLater(
      service.saveConnection(
        url: 'http://127.0.0.1:4567',
        mode: SuwayomiAuthMode.none,
        user: '',
        pass: '',
      ),
      throwsA(
        isA<StateError>().having(
          (e) => e.message,
          'message',
          SuwayomiService.embeddedModeDisabledMessage,
        ),
      ),
    );
    expect(service.serverUrl, originalUrl);
    expect(await service.checkConnection(), isFalse);
    expect(service.status.connected, isFalse);
    expect(service.lastError, SuwayomiService.embeddedModeDisabledMessage);

    // B04: managed JVM launch / stop
    await expectLater(
      service.startManagedServer(r'C:\fake\Suwayomi-Server.jar'),
      throwsA(
        isA<StateError>().having(
          (e) => e.message,
          'message',
          SuwayomiService.embeddedModeDisabledMessage,
        ),
      ),
    );
    expect(service.jarPath, originalJar);
    expect(service.processManager.isRunning, isFalse);
    expect(javaProbeCalls, 0);
    await service.stopManagedServer();
    expect(service.managedNotice, SuwayomiService.embeddedModeDisabledMessage);

    // Force status connected again to confirm direct GraphQL/HTTP methods still fence.
    service.status = const SuwayomiServerInfo(
      name: 'Legacy',
      version: '0.0',
      buildType: 'test',
      username: '',
      connected: true,
    );

    // B02: non-throwing refresh/action methods return immediately without client calls.
    await service.refreshLibrary();
    await service.refreshUpdates();
    await service.clearUpdateErrors();
    await service.pollLibraryUpdateStatus();
    await service.refreshHistory();
    expect(await service.refreshBrowse(fetchExtensions: true), isFalse);
    expect(
      await service.addRepoAndFetch('https://example.com/index.min.json'),
      SuwayomiService.embeddedModeDisabledMessage,
    );
    final updateAll = await service.updateAllExtensionsResult();
    expect(updateAll.installed, isFalse);
    expect(updateAll.message, SuwayomiService.embeddedModeDisabledMessage);
    final changeExt = await service.changeExtensionResult('pkg.a', 'install');
    expect(changeExt.installed, isFalse);
    expect(changeExt.message, SuwayomiService.embeddedModeDisabledMessage);
    final apkRes = await service.convertAndInstallApkResult('test.apk');
    expect(apkRes.installed, isFalse);
    expect(apkRes.message, SuwayomiService.embeddedModeDisabledMessage);
    final jarRes = await service.installJarFileResult('test.jar');
    expect(jarRes.installed, isFalse);
    expect(jarRes.message, SuwayomiService.embeddedModeDisabledMessage);
    await service.refreshDownloads();
    await service.refreshDownloadedChapters();
    await service.refreshDownloadSettings();
    await service.syncMangaTrackersProgress(1, 5);
    await service.handleChaptersMarkedRead(const [], manual: true);
    await service.triggerReadAheadDownloads(const [], 0);
    await service.applyPostAddToLibraryAutomation(1);

    // Local preference setters still persist cleanly without calling legacy backend sync.
    await service.setCustomUserAgent('NewEmbeddedUA/2.0');
    await service.setForceOverrideUserAgent(true);
    await service.setCloudflarePolicy(
      conservativeMode: true,
      minIntervalMs: 1200,
      throttleImages: true,
    );
    await service.setDownloadPathPolicy(
      createSourceFolder: false,
      createMangaFolder: true,
      pathTemplate: '{manga}/{chapter}',
      includeComicInfo: false,
    );
    expect(service.customUserAgent, 'NewEmbeddedUA/2.0');
    expect(service.forceOverrideUserAgent, isTrue);
    expect(service.cloudflareConservativeMode, isTrue);
    expect(service.downloadPathTemplate, '{manga}/{chapter}');

    // _requireConnected()-guarded mutators fail closed.
    final embeddedError = isA<StateError>().having(
      (e) => e.message,
      'message',
      SuwayomiService.embeddedModeDisabledMessage,
    );
    await expectLater(service.triggerLibraryUpdate(), throwsA(embeddedError));
    await expectLater(service.triggerCategoryUpdate(1), throwsA(embeddedError));
    await expectLater(service.stopLibraryUpdate(), throwsA(embeddedError));
    await expectLater(service.clearHistory(), throwsA(embeddedError));
    await expectLater(
      service.removeRepo('https://example.com/index.min.json'),
      throwsA(embeddedError),
    );
    await expectLater(
      service.exportExtensionToJar('pkg.a'),
      throwsA(embeddedError),
    );
    await expectLater(
      service.updateDownloadSettings(downloadAsCbz: true),
      throwsA(embeddedError),
    );
    await expectLater(service.enqueueDownloads([1]), throwsA(embeddedError));
    await expectLater(service.dequeueDownload(1), throwsA(embeddedError));
    await expectLater(service.reorderDownload(1, 0), throwsA(embeddedError));
    await expectLater(
      service.deleteDownloadedChapters([1]),
      throwsA(embeddedError),
    );
    await expectLater(service.startDownloader(), throwsA(embeddedError));
    await expectLater(service.stopDownloader(), throwsA(embeddedError));
    await expectLater(service.clearDownloader(), throwsA(embeddedError));
    await expectLater(
      service.runLocalAutoBackup(force: true),
      throwsA(embeddedError),
    );

    expect(fakeClient.calls, isEmpty);
    expect(httpOverrides.blockedRequests, isEmpty);
    expect(javaProbeCalls, 0);
  });

  testWidgets('B05/B10: legacy backend settings UI is hidden or marked unavailable',
      (tester) async {
    await service.init(preferencesOnly: true);

    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: Column(
              children: [
                SuwayomiBackendSyncSettingsSection(),
                SuwayomiAdvancedSettingsPage(embedded: true),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Legacy connection / JAR / auto-start controls must be hidden.
    expect(find.text('服务器地址'), findsNothing);
    expect(find.text('本地 Suwayomi-Server JAR 路径'), findsNothing);
    expect(find.text('启动本地后端'), findsNothing);
    expect(find.text('保存并连接'), findsNothing);
    expect(find.text('测试连接'), findsNothing);
    expect(find.text('清除全局 Cookie 与 WebView 缓存'), findsNothing);

    // Clear embedded-mode notices must be displayed.
    expect(find.text('嵌入式本地引擎已启用'), findsOneWidget);
    expect(find.text('备份与恢复（旧版服务器入口已停用）'), findsOneWidget);
    expect(find.textContaining('嵌入式模式：已全局生效'), findsOneWidget);
    expect(find.textContaining('仅保留在本地 WebView'), findsOneWidget);
    expect(httpOverrides.blockedRequests, isEmpty);
  });
}
