import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:google_mlkit_translation/google_mlkit_translation.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:screen_translate/services/custom_model_manager.dart';
import 'package:screen_translate/services/model_download_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Google's ML Kit download: never finishes (stalled DownloadManager), or
/// throws, depending on [hang].
class _FakeGoogle extends OnDeviceTranslatorModelManager {
  bool hang;
  bool downloaded = false;
  bool failRecognition = false;
  int downloadCalls = 0;
  final pendingDownload = Completer<bool>();
  _FakeGoogle({this.hang = true});

  @override
  Future<bool> downloadModel(String model, {bool isWifiRequired = true}) {
    downloadCalls++;
    if (hang) return pendingDownload.future;
    return Future.error(Exception('google failed'));
  }

  @override
  Future<bool> isModelDownloaded(String model) async {
    if (failRecognition) throw Exception('SDK model query failed');
    return downloaded;
  }
}

/// The backup server; fails the first [failures] calls.
class _FakeBackup extends CustomModelManager {
  int failures;
  int calls = 0;
  bool? sawAlreadyInstalled;
  bool installed = false;
  final void Function()? onInstalled;
  Future<void>? waitBeforeInstall;
  final started = Completer<void>();
  final finished = Completer<void>();
  _FakeBackup({this.failures = 0, this.onInstalled});

  @override
  Future<void> downloadAndInstallModel(String langCode,
      {void Function(double progress)? onProgress,
      Future<bool> Function()? isAlreadyInstalled}) async {
    calls++;
    if (!started.isCompleted) started.complete();
    if (calls <= failures) throw Exception('backup failed');
    await waitBeforeInstall;
    try {
      sawAlreadyInstalled = await isAlreadyInstalled?.call();
      onProgress?.call(1.0);
      if (sawAlreadyInstalled != true) {
        installed = true;
        onInstalled?.call();
      }
    } finally {
      if (!finished.isCompleted) finished.complete();
    }
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Future<QuickDownloadReading?> Function(String) originalProbe;
  late Duration originalGoogleTimeout;
  late Duration originalBackoff;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    ModelDownloadService.resetQuickStateForTesting();
    originalProbe = ModelDownloadService.quickProgressProbe;
    originalGoogleTimeout = ModelDownloadService.quickGoogleTimeout;
    originalBackoff = ModelDownloadService.quickRetryBackoff;
    ModelDownloadService.quickProgressProbe = (_) async => null;
    ModelDownloadService.quickGoogleTimeout = const Duration(milliseconds: 50);
    ModelDownloadService.quickRetryBackoff = Duration.zero;
  });

  tearDown(() {
    ModelDownloadService.quickProgressProbe = originalProbe;
    ModelDownloadService.quickGoogleTimeout = originalGoogleTimeout;
    ModelDownloadService.quickRetryBackoff = originalBackoff;
    ModelDownloadService.resetQuickStateForTesting();
  });

  test('Quick downloads give Google a 30-second head start and leave the backup stall-based', () {
    expect(originalGoogleTimeout, const Duration(seconds: 30));
    expect(ModelDownloadService.quickAttemptTimeout, isNull);
    expect(CustomModelManager().stallTimeout, const Duration(seconds: 30));
  });

  test('a stalled Google download falls through to the backup server', () async {
    final google = _FakeGoogle(hang: true);
    final backup = _FakeBackup(onInstalled: () => google.downloaded = true);
    await ModelDownloadService.withManagers(google, backup).downloadModelWithFallback('ar');
    expect(google.downloadCalls, 1);
    expect(backup.calls, 1);
    expect(ModelDownloadService.quickDownloadFailed('ar'), isFalse);
  });

  test('Google finishing during a stalled backup unblocks joined callers', () async {
    final google = _FakeGoogle();
    final releaseBackup = Completer<void>();
    final backup = _FakeBackup()..waitBeforeInstall = releaseBackup.future;
    final service = ModelDownloadService.withManagers(google, backup);
    final progress = <double>[];
    final first = service.downloadModelWithFallback('ja', onProgress: progress.add);
    final joined = service.downloadModelWithFallback('ja');
    await backup.started.future;

    google.downloaded = true;
    google.pendingDownload.complete(true);
    try {
      await Future.wait([first, joined]).timeout(const Duration(seconds: 2));
      expect(progress.last, 1.0);
    } finally {
      releaseBackup.complete();
    }
    await backup.finished.future;
    expect(backup.sawAlreadyInstalled, isTrue);
    expect(backup.installed, isFalse);
  });

  test('after Google fails once, retries go straight to the backup', () async {
    final google = _FakeGoogle(hang: true);
    final backup = _FakeBackup(failures: 2, onInstalled: () => google.downloaded = true);
    await ModelDownloadService.withManagers(google, backup).downloadModelWithFallback('fa');
    expect(google.downloadCalls, 1, reason: 'Retries should go directly to the backup');
    expect(backup.calls, 3);
  });

  test('a retry stops early if the model arrived meanwhile', () async {
    final google = _FakeGoogle(hang: false);
    final backup = _FakeBackup(failures: 99);
    // First attempt fails; then Google's background download completes.
    final future = ModelDownloadService.withManagers(google, backup)
        .downloadModelWithFallback('tr', onProgress: (_) {});
    google.downloaded = true;
    await future;
    expect(backup.calls, 1);
  });

  test('a background failure is recorded silently and cleared on the next try', () async {
    final service = ModelDownloadService.withManagers(_FakeGoogle(hang: false), _FakeBackup(failures: 99));
    await expectLater(service.downloadModelWithFallback('he'), throwsA(anything));
    expect(ModelDownloadService.quickDownloadFailed('he'), isTrue);
    expect(ModelDownloadService.quickDownloadFailed('en'), isFalse);

    final retryGoogle = _FakeGoogle(hang: false);
    final ok = ModelDownloadService.withManagers(retryGoogle,
        _FakeBackup(onInstalled: () => retryGoogle.downloaded = true));
    final retry = ok.downloadModelWithFallback('he');
    expect(ModelDownloadService.quickDownloadFailed('he'), isFalse,
        reason: 'a running retry is not a failure');
    await retry;
    expect(ModelDownloadService.quickDownloadFailed('he'), isFalse);
  });

  test('clearQuickDownloadFailure forgets a recorded failure', () async {
    final service = ModelDownloadService.withManagers(_FakeGoogle(hang: false), _FakeBackup(failures: 99));
    await expectLater(service.downloadModelWithFallback('ur'), throwsA(anything));
    ModelDownloadService.clearQuickDownloadFailure('ur');
    expect(ModelDownloadService.quickDownloadFailed('ur'), isFalse);
  });

  test('a recorded failure is dropped once the pack is on disk after all', () async {
    // Google's DownloadManager keeps going after our timeout and
    // can finish after the backup failed too.
    final google = _FakeGoogle(hang: false);
    final service = ModelDownloadService.withManagers(google, _FakeBackup(failures: 99));
    await expectLater(service.downloadModelWithFallback('ar'), throwsA(anything));
    expect(await service.quickDownloadStillFailed('ar'), isTrue);

    google.downloaded = true;
    expect(await service.quickDownloadStillFailed('ar'), isFalse);
    expect(ModelDownloadService.quickDownloadFailed('ar'), isFalse,
        reason: 'the stale record is cleared, not just hidden');
    expect(await service.quickDownloadStillFailed('en'), isFalse);
  });

  test('the backup is told whether Google installed the pack meanwhile', () async {
    final google = _FakeGoogle(hang: true);
    final backup = _FakeBackup();
    final service = ModelDownloadService.withManagers(google, backup);
    google.downloaded = true;
    await service.downloadModelWithFallback('ko');
    expect(backup.sawAlreadyInstalled, isTrue);
  });

  test('an unpacked but unrecognized Tamil model never reports ready', () async {
    final google = _FakeGoogle(hang: false);
    final backup = _FakeBackup(); // Unzip succeeds, SDK still sees no model.
    final progress = <double>[];
    final service = ModelDownloadService.withManagers(google, backup);
    await expectLater(
      service.downloadModelWithFallback('ta', onProgress: progress.add),
      throwsA(isA<QuickModelVerificationException>()),
    );
    expect(backup.calls, 3, reason: 'verification failure uses normal retries');
    expect(progress, isNot(contains(1.0)), reason: 'unzip alone is not completion');
    expect(ModelDownloadService.quickDownloadFailed('ta'), isTrue);
    expect(ModelDownloadService.isQuickDownloading('ta'), isFalse);
    expect(await service.quickDownloadStillFailed('ta'), isTrue);

    // No stale in-flight future/failure prevents a successful later attempt.
    final installed = _FakeBackup(onInstalled: () => google.downloaded = true);
    final retryProgress = <double>[];
    await ModelDownloadService.withManagers(google, installed)
        .downloadModelWithFallback('ta', onProgress: retryProgress.add);
    expect(installed.calls, 1);
    expect(retryProgress.last, 1.0);
    expect(ModelDownloadService.quickDownloadFailed('ta'), isFalse);
  });

  test('a model that becomes recognized on retry completes only then', () async {
    final google = _FakeGoogle(hang: false);
    var installs = 0;
    final backup = _FakeBackup(onInstalled: () {
      if (++installs == 2) google.downloaded = true;
    });
    await ModelDownloadService.withManagers(google, backup)
        .downloadModelWithFallback('ta');
    expect(backup.calls, 2);
    expect(google.downloadCalls, 1);
    expect(ModelDownloadService.quickDownloadFailed('ta'), isFalse);
  });

  test('a failed SDK recognition query cannot report backup success', () async {
    final google = _FakeGoogle(hang: false)..failRecognition = true;
    final progress = <double>[];
    await expectLater(
      ModelDownloadService.withManagers(google, _FakeBackup())
          .downloadModelWithFallback('ta', onProgress: progress.add),
      throwsA(isA<QuickModelVerificationException>()),
    );
    expect(progress, isNot(contains(1.0)));
    expect(ModelDownloadService.quickDownloadFailed('ta'), isTrue);
    expect(ModelDownloadService.isQuickDownloading('ta'), isFalse);
  });

  group('backup server download', () {
    final body = List<int>.generate(1000, (i) => i % 256);
    late Directory dir;
    setUp(() => dir = Directory.systemTemp.createTempSync('backup_test_'));
    tearDown(() => dir.deleteSync(recursive: true));

    /// Serves [body] with Range support. Requests up to [stallUntil] send
    /// half of what they promise and then stall.
    MockClient server(List<String?> ranges,
        {int stallUntil = 0, Duration chunkDelay = Duration.zero, int chunkSize = 100}) {
      var n = 0;
      return MockClient.streaming((request, _) async {
        n++;
        final range = request.headers['range'];
        ranges.add(range);
        final start = range == null ? 0 : int.parse(range.substring(6, range.length - 1));
        final rest = body.sublist(start);
        final controller = StreamController<List<int>>();
        if (n <= stallUntil) {
          controller.add(rest.sublist(0, rest.length ~/ 2));
        } else {
          () async {
            for (var i = 0; i < rest.length; i += chunkSize) {
              await Future<void>.delayed(chunkDelay);
              controller.add(rest.sublist(i, (i + chunkSize).clamp(0, rest.length)));
            }
            await controller.close();
          }();
        }
        return http.StreamedResponse(controller.stream, range == null ? 200 : 206,
            contentLength: rest.length,
            headers: range == null ? {} : {'content-range': 'bytes $start-${body.length - 1}/${body.length}'});
      });
    }

    CustomModelManager manager(MockClient client, {int maxAttempts = 4}) => CustomModelManager(
          clientFactory: () => client,
          cacheDir: () async => dir,
          // Only the gap between chunks is measured against this, and the
          // tests below keep their gaps 50x under it. Flushing and renaming
          // the finished file — real disk work, and what actually flaked
          // here when this budget was 100 ms and then 400 ms — is charged to
          // finalizeTimeout instead, which is set far above any plausible
          // scheduling hiccup on a loaded machine.
          stallTimeout: const Duration(milliseconds: 500),
          finalizeTimeout: const Duration(seconds: 10),
          maxAttempts: maxAttempts,
          retryDelay: Duration.zero,
        );

    test('a stalled backup download resumes with a Range request', () async {
      final ranges = <String?>[];
      final zip = await manager(server(ranges, stallUntil: 1)).downloadZip('ar');
      expect(zip.readAsBytesSync(), body);
      expect(ranges, [null, 'bytes=500-']);
    });

    test('the partial file survives a failed call and the next call resumes it', () async {
      final ranges = <String?>[];
      final client = server(ranges, stallUntil: 1);
      await expectLater(manager(client, maxAttempts: 1).downloadZip('fa'), throwsA(anything));
      expect(File('${dir.path}/fa.zip.tmp').lengthSync(), 500);
      final zip = await manager(client, maxAttempts: 1).downloadZip('fa');
      expect(zip.readAsBytesSync(), body);
      expect(ranges, [null, 'bytes=500-']);
    });

    test('no unpacking over a pack ML Kit installed meanwhile', () async {
      // The served bytes aren't a zip, so unpacking would throw.
      await manager(server([])).downloadAndInstallModel('ja', isAlreadyInstalled: () async => true);
      expect(File('${dir.path}/ja.zip').existsSync(), isFalse, reason: 'downloaded zip is cleaned up');
    });

    test('slow but steady is never cut off: only a stall fails', () async {
      // 100 chunks 10 ms apart: ~1 s in total, twice the 500 ms stall
      // timeout, so this still proves there is no total-duration cap — but
      // every individual gap is 50x under the timeout, so the result does
      // not depend on how loaded the machine is. The previous shape (10
      // chunks 60 ms apart against a 400 ms timeout) left only 6.7x, and
      // flaked in a full-suite run.
      final ranges = <String?>[];
      final zip = await manager(
              server(ranges, chunkDelay: const Duration(milliseconds: 10), chunkSize: 10),
              maxAttempts: 1)
          .downloadZip('tr');
      expect(zip.readAsBytesSync(), body);
      expect(ranges, [null]);
    });
  });
}
