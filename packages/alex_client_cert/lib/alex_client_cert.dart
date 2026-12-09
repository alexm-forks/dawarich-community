import 'dart:async';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/services.dart';

const MethodChannel _channel = MethodChannel('uk.a09.alexclientcert');

/// A keychain certificate's details, for showing in the settings.
final class ClientCertInfo {
  final String subject;
  final String issuer;
  final DateTime notAfter;

  const ClientCertInfo({
    required this.subject,
    required this.issuer,
    required this.notAfter,
  });

  /// The CN from [subject], or the whole subject if it has none.
  String get commonName => _cn(subject) ?? subject;

  /// The CN from [issuer], or the whole issuer if it has none.
  String get issuerName => _cn(issuer) ?? issuer;

  static String? _cn(String dn) {
    for (final String part in dn.split(',')) {
      final String trimmed = part.trim();
      if (trimmed.toUpperCase().startsWith('CN=')) return trimmed.substring(3);
    }
    return null;
  }
}

/// alex-hack: client certificates (mTLS) from the Android keychain.
///
/// Certificates are installed in Android (Settings > Security > Encryption &
/// credentials > Install a certificate > VPN & app user certificate). The app
/// is granted one through Android's picker and never holds the key itself.
class AlexClientCert {
  const AlexClientCert._();

  /// Shows Android's certificate picker. Returns the chosen alias, or null if
  /// cancelled. [url] is the server it's for (shown by the picker);
  /// [alias] pre-selects the current one.
  static Future<String?> choose({String? url, String? alias}) =>
      _channel.invokeMethod<String>('choose', {'url': url, 'alias': alias});

  /// The certificate behind [alias], or null if it can't be read (removed,
  /// or the app's access withdrawn).
  static Future<ClientCertInfo?> describe(String alias) async {
    try {
      final Map<Object?, Object?>? raw =
          await _channel.invokeMapMethod<Object?, Object?>('describe', {'alias': alias});
      if (raw == null) return null;
      return ClientCertInfo(
        subject: '${raw['subject'] ?? ''}',
        issuer: '${raw['issuer'] ?? ''}',
        notAfter: DateTime.fromMillisecondsSinceEpoch(
          (raw['notAfterMs'] as num?)?.toInt() ?? 0,
        ),
      );
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return null;
    }
  }
}

/// A Dio adapter that presents a keychain client certificate.
///
/// Before each request it asks [alias] which certificate to use. With none,
/// the request goes through [fallback] (the app's usual Cronet adapter)
/// unchanged. With one, it goes through Android's own HTTP stack (OkHttp with
/// Android's TLS), since Cronet can't present client certificates.
class AlexClientCertAdapter implements HttpClientAdapter {
  final HttpClientAdapter fallback;
  final Future<String?> Function() alias;

  AlexClientCertAdapter({required this.fallback, required this.alias});

  static int _nextId = 0;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final String? certAlias = await alias();
    if (certAlias == null || certAlias.isEmpty) {
      return fallback.fetch(options, requestStream, cancelFuture);
    }

    final Uint8List? body = requestStream == null ? null : await _collect(requestStream);
    final int id = _nextId++;
    unawaited(cancelFuture?.then((_) {
      _channel.invokeMethod<void>('cancel', {'id': id}).catchError((_) {});
    }));

    final Map<String, List<String>> headers = {};
    options.headers.forEach((name, value) {
      if (value == null) return;
      headers[name] = value is Iterable
          ? [for (final Object? v in value) '$v']
          : ['$value'];
    });

    final Map<Object?, Object?>? raw;
    try {
      raw = await _channel.invokeMapMethod<Object?, Object?>('request', {
        'id': id,
        'alias': certAlias,
        'url': options.uri.toString(),
        'method': options.method,
        'headers': headers,
        'body': body,
        'connectTimeoutMs': options.connectTimeout?.inMilliseconds ?? 0,
        'receiveTimeoutMs': options.receiveTimeout?.inMilliseconds ?? 0,
        'sendTimeoutMs': options.sendTimeout?.inMilliseconds ?? 0,
        'followRedirects': options.followRedirects,
      });
    } on PlatformException catch (e) {
      throw toDioException(options, e.code, e.message ?? e.code);
    } on MissingPluginException catch (e) {
      throw DioException.connectionError(
        requestOptions: options,
        reason: 'Client certificates are only supported on Android',
        error: e,
      );
    }
    if (raw == null) {
      throw DioException.connectionError(requestOptions: options, reason: 'No response');
    }

    final Map<String, List<String>> responseHeaders = {};
    final Object? rawHeaders = raw['headers'];
    if (rawHeaders is Map) {
      rawHeaders.forEach((name, values) {
        responseHeaders['$name'.toLowerCase()] = [
          if (values is Iterable) for (final Object? v in values) '$v',
        ];
      });
    }
    final Object? rawBody = raw['body'];
    return ResponseBody.fromBytes(
      rawBody is Uint8List ? rawBody : Uint8List(0),
      (raw['status'] as num?)?.toInt() ?? 0,
      statusMessage: raw['message'] as String?,
      isRedirect: raw['redirected'] == true,
      headers: responseHeaders,
    );
  }

  /// The DioException matching an error from the Android side, so callers
  /// see the same kinds of failure as with Cronet.
  static DioException toDioException(RequestOptions options, String code, String message) {
    switch (code) {
      case 'TIMEOUT_CONNECT':
        return DioException.connectionTimeout(
          timeout: options.connectTimeout ?? Duration.zero,
          requestOptions: options,
          error: message,
        );
      case 'TIMEOUT_RECEIVE':
        return DioException.receiveTimeout(
          timeout: options.receiveTimeout ?? Duration.zero,
          requestOptions: options,
          error: message,
        );
      case 'CANCELLED':
        return DioException.requestCancelled(requestOptions: options, reason: message);
      case 'KEY':
        return DioException.connectionError(
          requestOptions: options,
          reason: message,
          error: ClientCertUnavailable(message),
        );
      case 'TLS':
        return DioException.connectionError(
          requestOptions: options,
          reason: 'TLS handshake failed (client certificate refused, or the '
              'server certificate isn\'t trusted): $message',
          error: message,
        );
      default:
        return DioException.connectionError(
          requestOptions: options,
          reason: message,
          error: message,
        );
    }
  }

  static Future<Uint8List> _collect(Stream<Uint8List> stream) async {
    final BytesBuilder builder = BytesBuilder(copy: false);
    await for (final Uint8List chunk in stream) {
      builder.add(chunk);
    }
    return builder.takeBytes();
  }

  @override
  void close({bool force = false}) => fallback.close(force: force);
}

/// The chosen keychain certificate can't be used (removed from Android, or
/// the app's access withdrawn). Choose it again in the settings.
final class ClientCertUnavailable implements Exception {
  final String message;

  const ClientCertUnavailable(this.message);

  @override
  String toString() => message;
}
