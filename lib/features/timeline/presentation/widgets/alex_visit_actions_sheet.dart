import 'dart:async';

import 'package:dawarich/features/timeline/data/alex_day_timeline.dart';
import 'package:dawarich/features/timeline/data/alex_visit_edits.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';

/// alex-hack: actions for one visit in the timeline panel: move it to one of
/// the user's own Dawarich places nearby, or rename it. Returns a short
/// message for a snackbar when something changed, else null.
Future<String?> showAlexVisitActions(
  BuildContext context, {
  required AlexVisitEntry visit,
  required Future<AlexVisitEdits> Function() edits,
}) {
  return showModalBottomSheet<String>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (context) => _VisitActionsSheet(visit: visit, edits: edits),
  );
}

enum _Step { menu, move }

class _VisitActionsSheet extends StatefulWidget {
  final AlexVisitEntry visit;
  final Future<AlexVisitEdits> Function() edits;

  const _VisitActionsSheet({required this.visit, required this.edits});

  @override
  State<_VisitActionsSheet> createState() => _VisitActionsSheetState();
}

class _VisitActionsSheetState extends State<_VisitActionsSheet> {
  _Step _step = _Step.menu;
  bool _busy = false;
  String? _error;

  List<AlexNearbyPlace>? _places;
  String _query = '';
  Timer? _debounce;
  int _searchId = 0;

  @override
  void dispose() {
    _debounce?.cancel();
    super.dispose();
  }

  Future<void> _search() async {
    final position = widget.visit.position;
    if (position == null) return;
    final int id = ++_searchId;
    setState(() {
      _error = null;
      _places = null;
    });
    try {
      final places = await (await widget.edits()).nearbyPlaces(position, query: _query);
      if (!mounted || id != _searchId) return;
      setState(() => _places = places);
    } catch (e) {
      if (!mounted || id != _searchId) return;
      setState(() {
        _places = const [];
        _error = 'Couldn\'t load places: ${_describe(e)}';
      });
    }
  }

  Future<void> _move(AlexNearbyPlace place) async {
    final int? visitId = widget.visit.visitId;
    if (visitId == null) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await (await widget.edits()).moveToPlace(visitId, place.id);
      if (mounted) Navigator.of(context).pop('Moved to ${place.name}');
    } catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = 'Couldn\'t move it: ${_describe(e)}';
        });
      }
    }
  }

  /// Renames the visit's place, or, for a visit at an address with no
  /// place, saves a new place there with the name and moves the visit to it.
  Future<void> _rename() async {
    final AlexVisitEntry visit = widget.visit;
    final int? visitId = visit.visitId;
    final int? placeId = visit.placeId;
    if (visitId == null) return;
    final String? name = await showDialog<String>(
      context: context,
      builder: (context) => _RenameDialog(
        initial: placeId != null ? (visit.placeName ?? visit.name) : visit.name,
        newPlace: placeId == null,
      ),
    );
    if (name == null || name.trim().isEmpty || !mounted) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final AlexVisitEdits edits = await widget.edits();
      final String message;
      if (placeId != null) {
        await edits.renamePlace(placeId, name);
        // A name of the visit's own would still hide the place's. Clearing
        // it edits the visit, which also confirms a suggested one.
        if ((visit.customName ?? '').isNotEmpty) {
          await edits.rename(visitId, '');
        } else if (visit.suggested) {
          await edits.confirm(visitId);
        }
        message = 'Place renamed to ${name.trim()}';
      } else {
        final position = visit.position;
        if (position == null) throw StateError('This visit has no location');
        final int newPlace = await edits.createPlace(name, position);
        await edits.moveToPlace(visitId, newPlace);
        message = 'Saved as a new place: ${name.trim()}';
      }
      if (mounted) Navigator.of(context).pop(message);
    } catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = 'Couldn\'t rename it: ${_describe(e)}';
        });
      }
    }
  }

  Future<void> _confirm() => _setStatus((edits, id) => edits.confirm(id), 'Visit confirmed', 'confirm');

  Future<void> _decline() async {
    final bool? sure = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Not a visit?'),
        content: const Text(
          'It leaves the timeline, and Dawarich won\'t suggest it again. '
          'Only Dawarich\'s web page can bring it back.',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.of(context).pop(false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.of(context).pop(true), child: const Text('Remove')),
        ],
      ),
    );
    if (sure != true || !mounted) return;
    await _setStatus((edits, id) => edits.decline(id), 'Removed from the timeline', 'remove');
  }

  Future<void> _setStatus(
    Future<void> Function(AlexVisitEdits edits, int visitId) action,
    String done,
    String verb,
  ) async {
    final int? visitId = widget.visit.visitId;
    if (visitId == null) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await action(await widget.edits(), visitId);
      if (mounted) Navigator.of(context).pop(done);
    } catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = 'Couldn\'t $verb it: ${_describe(e)}';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final AlexVisitEntry visit = widget.visit;
    final bool canEdit = visit.visitId != null;

    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.75),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 0, 24, 8),
              child: Text(visit.name, style: theme.textTheme.titleMedium, maxLines: 2, overflow: TextOverflow.ellipsis),
            ),
            if (_busy) const LinearProgressIndicator(),
            if (_error != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(24, 8, 24, 0),
                child: Text(_error!, style: TextStyle(color: theme.colorScheme.error)),
              ),
            if (!canEdit)
              const Padding(
                padding: EdgeInsets.all(24),
                child: Text('Dawarich didn\'t send this visit\'s id, so it can\'t be changed from here.'),
              )
            else if (_step == _Step.menu) ...[
              if (visit.suggested) ...[
                ListTile(
                  leading: const Icon(Icons.check_circle_outline),
                  title: const Text('Confirm'),
                  subtitle: const Text('The place is right'),
                  enabled: !_busy,
                  onTap: _confirm,
                ),
                ListTile(
                  leading: const Icon(Icons.do_not_disturb_on_outlined),
                  title: const Text('Not a visit'),
                  subtitle: const Text('Removes it from the timeline'),
                  enabled: !_busy,
                  onTap: _decline,
                ),
                const Divider(),
              ],
              ListTile(
                leading: const Icon(Icons.place_outlined),
                title: const Text('Move to a nearby place'),
                subtitle: Text(visit.position == null
                    ? 'This visit has no location (privacy zone)'
                    : 'One of your Dawarich places'),
                enabled: !_busy && visit.position != null,
                onTap: () {
                  setState(() => _step = _Step.move);
                  _search();
                },
              ),
              ListTile(
                leading: const Icon(Icons.edit_outlined),
                title: Text(visit.placeId != null ? 'Rename place' : 'Name this place'),
                subtitle: Text(visit.placeId != null
                    ? 'For every visit there'
                    : visit.position == null
                        ? 'This visit has no location (privacy zone)'
                        : 'Saves it as one of your places'),
                enabled: !_busy && (visit.placeId != null || visit.position != null),
                onTap: _rename,
              ),
              const SizedBox(height: 16),
            ] else ...[
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
                child: TextField(
                  autofocus: false,
                  decoration: const InputDecoration(
                    prefixIcon: Icon(Icons.search),
                    hintText: 'Search your places by name',
                    isDense: true,
                    border: OutlineInputBorder(),
                  ),
                  onChanged: (value) {
                    _query = value;
                    _debounce?.cancel();
                    _debounce = Timer(const Duration(milliseconds: 400), _search);
                  },
                ),
              ),
              Flexible(child: _placeList(theme)),
            ],
          ],
        ),
      ),
    );
  }

  Widget _placeList(ThemeData theme) {
    final places = _places;
    if (places == null) {
      return const Padding(padding: EdgeInsets.all(24), child: Center(child: CircularProgressIndicator()));
    }
    if (places.isEmpty) {
      return Padding(
        padding: const EdgeInsets.all(24),
        child: Text(
          _query.trim().length >= 2
              ? 'None of your places match "${_query.trim()}".'
              : 'None of your places are within ${AlexVisitEdits.nearbyRadiusKm.toStringAsFixed(0)} km. '
                  'Search by name to find one further away.',
          textAlign: TextAlign.center,
        ),
      );
    }
    return ListView(
      shrinkWrap: true,
      children: [
        for (final place in places)
          ListTile(
            leading: Icon(place.id == widget.visit.placeId ? Icons.check_circle : Icons.place),
            title: Text(place.name),
            subtitle: Text(place.id == widget.visit.placeId
                ? 'Current place · ${_metres(place.distanceMeters)}'
                : _metres(place.distanceMeters)),
            enabled: !_busy && place.id != widget.visit.placeId,
            onTap: () => _move(place),
          ),
        const SizedBox(height: 16),
      ],
    );
  }
}

class _RenameDialog extends StatefulWidget {
  final String initial;
  final bool newPlace;

  const _RenameDialog({required this.initial, required this.newPlace});

  @override
  State<_RenameDialog> createState() => _RenameDialogState();
}

class _RenameDialogState extends State<_RenameDialog> {
  late final TextEditingController _controller = TextEditingController(text: widget.initial)
    ..selection = TextSelection(baseOffset: 0, extentOffset: widget.initial.length);

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _save() {
    if (_controller.text.trim().isEmpty) return;
    Navigator.of(context).pop(_controller.text);
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.newPlace ? 'Name this place' : 'Rename place'),
      content: TextField(
        controller: _controller,
        autofocus: true,
        textCapitalization: TextCapitalization.sentences,
        decoration: InputDecoration(
          labelText: 'Name',
          helperText: widget.newPlace
              ? 'Saved as a new place in Dawarich, here'
              : 'Changes the place\'s name for all its visits',
          helperMaxLines: 2,
        ),
        onChanged: (_) => setState(() {}),
        onSubmitted: (_) => _save(),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Cancel')),
        FilledButton(onPressed: _controller.text.trim().isEmpty ? null : _save, child: const Text('Save')),
      ],
    );
  }
}

String _metres(double m) => m < 1000 ? '${m.round()} m away' : '${(m / 1000).toStringAsFixed(1)} km away';

String _describe(Object e) {
  if (e is DioException) {
    final Object? data = e.response?.data;
    if (data is Map && data['error'] is String) return data['error'] as String;
    if (e.response?.statusCode != null) return 'HTTP ${e.response!.statusCode}';
    return e.message ?? e.type.name;
  }
  return e.toString();
}
