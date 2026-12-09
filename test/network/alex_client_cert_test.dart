import 'dart:convert';
import 'dart:typed_data';

import 'package:alex_client_cert/alex_client_cert.dart';
import 'package:dio/dio.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

const MethodChannel _channel = MethodChannel('uk.a09.alexclientcert');

/// Stands in for the app's usual (Cronet) adapter.
class _FallbackAdapter implements HttpClientAdapter {
  int calls = 0;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    calls++;
    return ResponseBody.fromString('{"via":"fallback"}', 200, headers: {
      Headers.contentTypeHeader: ['application/json'],
    });
  }

  @override
  void close({bool force = false}) {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late List<MethodCall> calls;
  late Future<Object?> Function(MethodCall call) handler;

  setUp(() {
    calls = [];
    handler = (_) async => null;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_channel, (call) {
      calls.add(call);
      return handler(call);
    });
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_channel, null);
  });

  Dio dioWith(String? alias, _FallbackAdapter fallback) {
    final Dio dio = Dio(BaseOptions(
      baseUrl: 'https://dawarich.example',
      connectTimeout: const Duration(seconds: 20),
      receiveTimeout: const Duration(seconds: 21),
      sendTimeout: const Duration(seconds: 60),
    ));
    dio.httpClientAdapter =
        AlexClientCertAdapter(fallback: fallback, alias: () async => alias);
    return dio;
  }

  test('no certificate chosen: the usual adapter, unchanged', () async {
    final fallback = _FallbackAdapter();
    final res = await dioWith(null, fallback).get<Map<String, dynamic>>('/api/v1/health');

    expect(fallback.calls, 1);
    expect(calls, isEmpty);
    expect(res.data, {'via': 'fallback'});
  });

  test('certificate chosen: the request goes to Android with it', () async {
    handler = (call) async => {
          'status': 201,
          'message': 'Created',
          'headers': {
            'Content-Type': ['application/json'],
          },
          'body': Uint8List.fromList(utf8.encode('{"ok":true}')),
          'redirected': false,
        };
    final fallback = _FallbackAdapter();

    final res = await dioWith('alex-phone', fallback).patch<Map<String, dynamic>>(
      '/api/v1/places/7',
      data: {'note': 'hi'},
      options: Options(headers: {'Authorization': 'Bearer k'}),
    );

    expect(fallback.calls, 0);
    expect(res.statusCode, 201);
    expect(res.data, {'ok': true});

    final args = calls.single.arguments as Map;
    expect(calls.single.method, 'request');
    expect(args['alias'], 'alex-phone');
    expect(args['url'], 'https://dawarich.example/api/v1/places/7');
    expect(args['method'], 'PATCH');
    expect(utf8.decode(args['body'] as Uint8List), '{"note":"hi"}');
    expect((args['headers'] as Map)['Authorization'], ['Bearer k']);
    expect(args['connectTimeoutMs'], 20000);
    expect(args['receiveTimeoutMs'], 21000);
    expect(args['sendTimeoutMs'], 60000);
  });

  test('a GET sends no body', () async {
    handler = (call) async => {
          'status': 200,
          'headers': <String, List<String>>{},
          'body': Uint8List(0),
        };
    await dioWith('a', _FallbackAdapter()).get<void>('/api/v1/health');

    expect((calls.single.arguments as Map)['body'], isNull);
  });

  test('Android errors become the matching DioException', () async {
    Future<DioException> failWith(String code) async {
      handler = (call) async => throw PlatformException(code: code, message: 'boom');
      try {
        await dioWith('a', _FallbackAdapter()).get<void>('/x');
      } on DioException catch (e) {
        return e;
      }
      fail('no exception for $code');
    }

    expect((await failWith('TIMEOUT_CONNECT')).type, DioExceptionType.connectionTimeout);
    expect((await failWith('TIMEOUT_RECEIVE')).type, DioExceptionType.receiveTimeout);
    expect((await failWith('CANCELLED')).type, DioExceptionType.cancel);
    expect((await failWith('CONNECTION')).type, DioExceptionType.connectionError);

    final key = await failWith('KEY');
    expect(key.type, DioExceptionType.connectionError);
    expect(key.error, isA<ClientCertUnavailable>());
  });

  test('certificate names come from the CN', () {
    final info = ClientCertInfo(
      subject: 'CN=alex-phone,O=Home',
      issuer: 'O=Home,CN=Home CA',
      notAfter: DateTime(2030),
    );
    expect(info.commonName, 'alex-phone');
    expect(info.issuerName, 'Home CA');
    expect(
      ClientCertInfo(subject: 'O=Home', issuer: '', notAfter: DateTime(2030)).commonName,
      'O=Home',
    );
  });
}
