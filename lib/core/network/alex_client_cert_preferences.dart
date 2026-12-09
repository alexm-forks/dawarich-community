import 'package:alex_client_cert/alex_client_cert.dart';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// alex-hack: which Android keychain certificate (if any) to present to the
/// Dawarich server (mTLS).
///
/// Kept in shared preferences rather than the Drift database, like the other
/// alex-hack settings, and read with [SharedPreferencesAsync] (no in-memory
/// cache) before every request, so a change made in the app reaches the
/// background engines that upload points.
final class AlexClientCertPreferences {
  const AlexClientCertPreferences._();

  static const String _aliasKey = 'alex.client_cert.alias';

  /// The chosen certificate's keychain alias, or null for none.
  static Future<String?> alias() async {
    try {
      final String? value = await SharedPreferencesAsync().getString(_aliasKey);
      return value == null || value.isEmpty ? null : value;
    } catch (error) {
      if (kDebugMode) debugPrint('[AlexClientCert] Read failed: $error');
      return null;
    }
  }

  static Future<void> setAlias(String? alias) async {
    final SharedPreferencesAsync prefs = SharedPreferencesAsync();
    if (alias == null || alias.isEmpty) {
      await prefs.remove(_aliasKey);
    } else {
      await prefs.setString(_aliasKey, alias);
    }
  }

  /// [adapter] with the chosen certificate presented when there is one.
  static HttpClientAdapter wrap(HttpClientAdapter adapter) =>
      AlexClientCertAdapter(fallback: adapter, alias: alias);
}
