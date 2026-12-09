import 'package:alex_client_cert/alex_client_cert.dart';
import 'package:dawarich/core/network/alex_client_cert_preferences.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// alex-hack: choose the Android keychain certificate to present to the
/// Dawarich server (mTLS). Tapping opens Android's certificate picker; the
/// clear button goes back to no certificate.
class AlexClientCertTile extends StatefulWidget {
  /// The server it's for, shown by Android's picker. Optional.
  final String? serverUrl;

  final EdgeInsetsGeometry? contentPadding;

  const AlexClientCertTile({super.key, this.serverUrl, this.contentPadding});

  @override
  State<AlexClientCertTile> createState() => _AlexClientCertTileState();
}

class _AlexClientCertTileState extends State<AlexClientCertTile> {
  bool _loading = true;
  String? _alias;
  ClientCertInfo? _info;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final String? alias = await AlexClientCertPreferences.alias();
    final ClientCertInfo? info =
        alias == null ? null : await AlexClientCert.describe(alias);
    if (!mounted) return;
    setState(() {
      _alias = alias;
      _info = info;
      _loading = false;
    });
  }

  Future<void> _choose() async {
    String? url = widget.serverUrl?.trim();
    if (url != null && url.isNotEmpty && !url.contains('://')) {
      url = 'https://$url';
    }
    try {
      final String? alias = await AlexClientCert.choose(
        url: url == null || url.isEmpty ? null : url,
        alias: _alias,
      );
      if (alias == null) return;
      await AlexClientCertPreferences.setAlias(alias);
      await _load();
    } on PlatformException catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Couldn\'t open the certificate picker: ${e.message}')),
      );
    } on MissingPluginException {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Client certificates need Android')),
      );
    }
  }

  Future<void> _clear() async {
    await AlexClientCertPreferences.setAlias(null);
    await _load();
  }

  String get _subtitle {
    final String? alias = _alias;
    if (alias == null) {
      return 'None. Tap to choose one installed in Android, for a server '
          'that requires a client certificate (mTLS)';
    }
    final ClientCertInfo? info = _info;
    if (info == null) {
      return '$alias\nNot available: removed from Android, or access '
          'withdrawn. Tap to choose again';
    }
    final DateTime expiry = info.notAfter.toLocal();
    final String date = '${expiry.year}-${expiry.month.toString().padLeft(2, '0')}'
        '-${expiry.day.toString().padLeft(2, '0')}';
    final bool expired = expiry.isBefore(DateTime.now());
    return '${info.commonName}\nIssued by ${info.issuerName} · '
        '${expired ? 'expired' : 'expires'} $date';
  }

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final bool unavailable = _alias != null && _info == null && !_loading;
    return ListTile(
      contentPadding: widget.contentPadding,
      leading: Icon(
        unavailable ? Icons.error_outline : Icons.badge_outlined,
        color: unavailable ? theme.colorScheme.error : theme.colorScheme.primary,
      ),
      title: const Text('Client certificate'),
      subtitle: _loading ? null : Text(_subtitle),
      isThreeLine: !_loading && _alias != null,
      onTap: _loading ? null : _choose,
      trailing: _alias == null
          ? null
          : IconButton(
              tooltip: 'Don\'t use a client certificate',
              icon: const Icon(Icons.clear),
              onPressed: _clear,
            ),
    );
  }
}
