import 'package:dawarich/features/timeline/domain/models/alex_map_point.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';

/// alex-hack: a point tapped on the timeline map, with a button to delete it:
/// from Dawarich, or from the phone if it hasn't uploaded yet. [delete] does
/// the deleting. Returns true once deleted.
Future<bool> showAlexPointActions(
  BuildContext context, {
  required AlexMapPoint point,
  required Future<void> Function() delete,
}) async {
  final bool? deleted = await showModalBottomSheet<bool>(
    context: context,
    showDragHandle: true,
    builder: (context) => _PointSheet(point: point, delete: delete),
  );
  return deleted == true;
}

class _PointSheet extends StatefulWidget {
  final AlexMapPoint point;
  final Future<void> Function() delete;

  const _PointSheet({required this.point, required this.delete});

  @override
  State<_PointSheet> createState() => _PointSheetState();
}

class _PointSheetState extends State<_PointSheet> {
  bool _busy = false;
  String? _error;

  Future<void> _delete() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.delete();
      if (mounted) Navigator.of(context).pop(true);
    } catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = 'Couldn\'t delete it: ${_describe(e)}';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final AlexMapPoint p = widget.point;
    final DateTime? t = p.time;
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(24, 0, 24, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(t == null ? 'Point' : 'Point at ${_hhmmss(t)}', style: theme.textTheme.titleMedium),
            if (p.local)
              Text(
                'Not uploaded yet',
                style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.tertiary),
              ),
            const SizedBox(height: 4),
            Text(
              '${p.position.latitude.toStringAsFixed(5)}, ${p.position.longitude.toStringAsFixed(5)}',
              style: theme.textTheme.bodySmall,
            ),
            const SizedBox(height: 12),
            Text(
              p.local
                  ? 'Deleting removes it from the phone, so it never reaches Dawarich.'
                  : 'Deleting removes it from Dawarich for good. Dawarich rebuilds the journey around it '
                      'within a few minutes.',
              style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
            ),
            if (_error != null) ...[
              const SizedBox(height: 8),
              Text(_error!, style: TextStyle(color: theme.colorScheme.error)),
            ],
            const SizedBox(height: 16),
            FilledButton.icon(
              style: FilledButton.styleFrom(
                backgroundColor: theme.colorScheme.error,
                foregroundColor: theme.colorScheme.onError,
              ),
              onPressed: _busy ? null : _delete,
              icon: _busy
                  ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                  : const Icon(Icons.delete_outline),
              label: const Text('Delete point'),
            ),
          ],
        ),
      ),
    );
  }
}

String _hhmmss(DateTime t) => [t.hour, t.minute, t.second].map((v) => v.toString().padLeft(2, '0')).join(':');

String _describe(Object e) {
  if (e is DioException) {
    final Object? data = e.response?.data;
    if (data is Map && data['error'] is String) return data['error'] as String;
    if (e.response?.statusCode != null) return 'HTTP ${e.response!.statusCode}';
    return e.message ?? e.type.name;
  }
  return e.toString();
}
