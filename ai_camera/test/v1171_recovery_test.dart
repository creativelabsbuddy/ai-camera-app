// v11.71 item 9: result recovery after a network drop (server path).
// Mocked HTTP only — no network, no paid calls.
import 'dart:async';
import 'dart:io';

import 'package:ai_camera/config/features_v1171.dart';
import 'package:ai_camera/services/account_service.dart';
import 'package:ai_camera/services/ai_call.dart';
import 'package:ai_camera/services/enhance_service.dart';
import 'package:ai_camera/services/local_ledger.dart';
import 'package:ai_camera/services/network_check.dart';
import 'package:ai_camera/services/openrouter_client.dart';
import 'package:ai_camera/services/server_api_client.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:image/image.dart' as img;
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory dir;
  late File photo;
  final png = img.encodePng(img.Image(width: 8, height: 8));

  setUp(() {
    UploadPrep.nativeDecode = false;
    SharedPreferences.setMockInitialValues({
      'enhance_server_url': 'http://srv:8787/',
    });
    AccountService.resetForTest(
      ledger: LocalLedger(clock: () => DateTime.utc(2026, 12, 3, 6)),
    );
    dir = Directory.systemTemp.createTempSync('v1171rec');
    final im = img.Image(width: 64, height: 48);
    img.fill(im, color: img.ColorRgb8(120, 110, 100));
    photo = File('${dir.path}/p.jpg')..writeAsBytesSync(img.encodeJpg(im));
  });
  tearDown(() => dir.deleteSync(recursive: true));

  EnhanceService svc(http.Client c) => EnhanceService(
    server: ServerApiClient(httpClient: c),
    openRouter: OpenRouterClient(httpClient: c, apiKey: ''),
    tempDir: () async => dir,
    net: NetworkCheck(probes: [(_) async => true]),
  )..recoveryWait = const Duration(milliseconds: 1);

  String? rid(String body) =>
      RegExp(r'name="request_id"\r\n\r\n([A-Za-z0-9]+)').firstMatch(body)?.group(1);

  test('flag on; request ids are random 24-char ids', () {
    expect(kResultRecovery, isTrue);
    final a = newRequestId(), b = newRequestId();
    expect(a, hasLength(24));
    expect(a, isNot(b));
    expect(RegExp(r'^[A-Za-z0-9]{24}$').hasMatch(a), isTrue);
  });

  test('connection drop → kept result delivered, marked recovered', () async {
    final ids = <String?>[];
    final gets = <String>[];
    final c = MockClient((r) async {
      if (r.url.path == '/v1/enhance') {
        ids.add(rid(String.fromCharCodes(r.bodyBytes)));
        throw const SocketException('Connection reset by peer');
      }
      if (r.url.path.startsWith('/v1/enhance/result/')) {
        gets.add(r.url.path);
        return http.Response.bytes(png, 200, headers: {
          'x-recovered': '1',
          'x-credits-charged': '1',
        });
      }
      return http.Response('{}', 404);
    });
    final r = await svc(c).enhance(EnhanceJob(image: photo));
    expect(ids.single, isNotNull);
    expect(gets.single, '/v1/enhance/result/${ids.single}');
    expect(r.usedAi, isTrue, reason: '${r.aiError} ${r.guard}');
    expect(r.recovered, isTrue);
    expect(r.creditsCharged, 1);
  });

  test('nothing kept → offline message; Retry re-uses the same id', () async {
    final ids = <String?>[];
    var n = 0;
    final c = MockClient((r) async {
      if (r.url.path == '/v1/enhance') {
        ids.add(rid(String.fromCharCodes(r.bodyBytes)));
        if (n++ == 0) throw const SocketException('Network is unreachable');
        return http.Response.bytes(png, 200, headers: {'x-credits-charged': '1'});
      }
      if (r.url.path.startsWith('/v1/enhance/result/')) {
        return http.Response('{"detail":{"reason":"not_found"}}', 404);
      }
      return http.Response('{}', 404);
    });
    final s = svc(c);
    final job = EnhanceJob(image: photo);
    final r1 = await s.enhance(job);
    expect(r1.guard, AiFailureKind.network);
    expect(r1.creditsCharged, 0);
    final r2 = await s.enhance(job);
    expect(r2.usedAi, isTrue);
    expect(r2.recovered, isFalse);
    expect(ids, hasLength(2));
    expect(ids[0], ids[1]); // same id → the server serves a kept result
    // a third, fresh run gets a new id
    await s.enhance(job);
    expect(ids[2], isNot(ids[0]));
  });

  test('Cancel tells the server (no charge), no recovery poll', () async {
    final paths = <String>[];
    final token = AiCancelToken();
    final started = Completer<void>();
    final c = MockClient((r) async {
      paths.add(r.url.path);
      if (r.url.path == '/v1/enhance') {
        started.complete();
        await Future<void>.delayed(const Duration(seconds: 2));
        return http.Response.bytes(png, 200);
      }
      return http.Response('{"ok": true}', 200);
    });
    final f = svc(c).enhance(EnhanceJob(image: photo), cancel: token);
    await started.future;
    token.cancel();
    final r = await f;
    expect(r.cancelled, isTrue);
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(paths, contains('/v1/enhance/cancel'));
    expect(paths.where((p) => p.startsWith('/v1/enhance/result')), isEmpty);
  });

  test('server failure (HTTP 502) is not recovered, nothing charged', () async {
    final paths = <String>[];
    final c = MockClient((r) async {
      paths.add(r.url.path);
      return http.Response('{"detail":{"reason":"upstream"}}', 502);
    });
    final r = await svc(c).enhance(EnhanceJob(image: photo));
    expect(r.creditsCharged, 0);
    expect(paths.where((p) => p.startsWith('/v1/enhance/result')), isEmpty);
  });
}
