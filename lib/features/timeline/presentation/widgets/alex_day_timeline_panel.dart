import 'dart:async';

import 'package:dawarich/core/di/providers/core_providers.dart';
import 'package:dawarich/core/di/providers/usecase_providers.dart';
import 'package:dawarich/core/domain/models/point/alex_point_motion.dart';
import 'package:dawarich/core/domain/models/point/local/local_point.dart';
import 'package:dawarich/features/timeline/application/alex_now_status.dart';
import 'package:dawarich/features/timeline/data/alex_visit_edits.dart';
import 'package:dawarich/features/timeline/presentation/widgets/alex_visit_actions_sheet.dart';
import 'package:dawarich/features/timeline/data/alex_day_timeline.dart';
import 'package:dawarich/features/tracking/data/preferences/alex_wifi_places.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:latlong2/latlong.dart';

/// alex-hack: the selected day's places and journeys (with transport modes)
/// from Dawarich's timeline, in the panel under the map. For today it adds a
/// "now" card from the phone (Wi-Fi place, or the latest fix not uploaded
/// yet) and refreshes while the app is open.
class AlexDayTimelinePanel extends ConsumerStatefulWidget {
  final DateTime date;

  /// Points recorded but not uploaded yet (the current batch).
  final List<LocalPoint> localBatch;

  /// Moves the map to a place when its row is tapped.
  final void Function(LatLng position) onFocus;

  const AlexDayTimelinePanel({
    super.key,
    required this.date,
    required this.localBatch,
    required this.onFocus,
  });

  @override
  ConsumerState<AlexDayTimelinePanel> createState() => _AlexDayTimelinePanelState();
}

class _AlexDayTimelinePanelState extends ConsumerState<AlexDayTimelinePanel> {
  /// How often today's timeline is fetched again while the app is open.
  static const Duration _pollEvery = Duration(minutes: 2);

  /// After an upload, when Dawarich will have built the new journeys.
  static const Duration _afterUpload = Duration(seconds: 75);

  AlexTimelineDay? _day;
  Object? _error;
  bool _loading = false;
  DateTime? _updatedAt;
  int _request = 0;

  String? _wifiPlace;
  AlexLatestFix? _latestFix;
  int? _latestFixId;

  Timer? _poll;
  Timer? _afterUploadTimer;
  late final AppLifecycleListener _lifecycle;
  bool _foreground = true;

  bool get _isToday {
    final DateTime now = DateTime.now();
    return widget.date.year == now.year && widget.date.month == now.month && widget.date.day == now.day;
  }

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(onStateChange: (state) {
      final bool foreground = state == AppLifecycleState.resumed;
      if (foreground == _foreground) return;
      _foreground = foreground;
      _schedulePoll();
      if (foreground) _refresh();
    });
    _refresh();
    _schedulePoll();
  }

  @override
  void didUpdateWidget(AlexDayTimelinePanel old) {
    super.didUpdateWidget(old);
    if (!DateUtils.isSameDay(old.date, widget.date)) {
      _day = null;
      _error = null;
      _refresh();
      _schedulePoll();
    } else if (widget.localBatch.length < old.localBatch.length && _isToday) {
      // The batch shrank: points were uploaded.
      _afterUploadTimer?.cancel();
      _afterUploadTimer = Timer(_afterUpload, _refresh);
    }
    if (!identical(old.localBatch, widget.localBatch)) _refreshNow();
  }

  @override
  void dispose() {
    _poll?.cancel();
    _afterUploadTimer?.cancel();
    _lifecycle.dispose();
    super.dispose();
  }

  void _schedulePoll() {
    _poll?.cancel();
    if (_isToday && _foreground) {
      _poll = Timer.periodic(_pollEvery, (_) => _refresh());
    }
  }

  Future<void> _refresh() async {
    final int request = ++_request;
    final DateTime date = widget.date;
    setState(() => _loading = true);
    try {
      final AlexTimelineDay day =
          await AlexDayTimelineSource(await ref.read(dioClientProvider.future)).day(date);
      if (!mounted || request != _request) return;
      setState(() {
        _day = day;
        _error = null;
        _updatedAt = DateTime.now();
      });
    } catch (error) {
      if (!mounted || request != _request) return;
      setState(() => _error = error);
    } finally {
      if (mounted && request == _request) setState(() => _loading = false);
    }
    await _refreshNow();
  }

  /// The phone's side of "now": the linked Wi-Fi place it's on, and the
  /// latest fix not uploaded yet with its Android activity.
  /// Moves the map to the visit and offers to move or rename it.
  Future<void> _openVisit(AlexVisitEntry visit) async {
    if (visit.position != null) widget.onFocus(visit.position!);
    final String? done = await showAlexVisitActions(
      context,
      visit: visit,
      edits: () async => AlexVisitEdits(await ref.read(dioClientProvider.future)),
    );
    if (done == null || !mounted) return;
    ScaffoldMessenger.maybeOf(context)
      ?..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(done)));
    _refresh();
  }

  Future<void> _refreshNow() async {
    if (!_isToday) return;
    String? wifiPlace;
    try {
      if (await AlexWifiPlaces.enabled()) {
        final String? bssid = await AlexWifiPlaces.activeBssid();
        if (bssid != null) wifiPlace = (await AlexWifiPlaces.linkFor(bssid))?.placeName;
      }
    } catch (_) {}

    AlexLatestFix? fix = _latestFix;
    LocalPoint? latest;
    for (final LocalPoint p in widget.localBatch) {
      if (latest == null || p.properties.recordTimestamp.isAfter(latest.properties.recordTimestamp)) {
        latest = p;
      }
    }
    if (latest == null) {
      fix = null;
      _latestFixId = null;
    } else if (latest.id != _latestFixId) {
      AlexPointMotion? motion = latest.properties.alexMotion;
      try {
        motion ??= (await (await ref.read(pointLocalRepositoryProvider.future)).alexMotionFor([latest.id]))[latest.id];
      } catch (_) {}
      final bool atPlace = motion?.action == AlexPointMotion.atPlace.action;
      fix = (
        time: latest.properties.recordTimestamp,
        speedMps: atPlace ? 0 : latest.properties.speed,
        activity: atPlace ? 'STILL' : motion?.activity,
      );
      _latestFixId = latest.id;
    }
    if (!mounted) return;
    setState(() {
      _wifiPlace = wifiPlace;
      _latestFix = fix;
    });
  }

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final AlexTimelineDay? day = _day;
    final DateTime now = DateTime.now();
    final List<AlexTimelineEntry> entries = day?.entries ?? const [];
    final AlexNowStatus? nowStatus = _isToday
        ? AlexNowStatusRules.status(
            now: now,
            entries: entries,
            wifiPlaceName: _wifiPlace,
            latestFix: _latestFix,
          )
        : null;
    final AlexVisitEntry? ongoing = _isToday ? AlexNowStatusRules.ongoingVisit(entries, now) : null;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (nowStatus != null) _NowCard(status: nowStatus),
        if (day != null && !day.isEmpty) _Summary(day: day),
        if (_error != null && day == null)
          ListTile(
            leading: Icon(Icons.cloud_off, color: theme.colorScheme.error),
            title: const Text('Couldn\'t load the day from Dawarich'),
            subtitle: Text('$_error', maxLines: 3, overflow: TextOverflow.ellipsis),
            trailing: IconButton(icon: const Icon(Icons.refresh), onPressed: _refresh),
          )
        else if (day == null && _loading)
          const Padding(
            padding: EdgeInsets.all(16),
            child: Center(child: SizedBox(width: 24, height: 24, child: CircularProgressIndicator(strokeWidth: 2.5))),
          )
        else if (day != null && day.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 12),
            child: Text(
              _isToday
                  ? 'Nothing on Dawarich\'s timeline today yet. It adds journeys about a '
                      'minute after points upload, and places 5–10 minutes after.'
                  : 'Nothing on Dawarich\'s timeline for this day.',
              textAlign: TextAlign.center,
              style: theme.textTheme.bodySmall,
            ),
          ),
        for (final AlexTimelineEntry entry in entries)
          _EntryRow(
            entry: entry,
            ongoing: identical(entry, ongoing),
            onTap: entry is AlexVisitEntry ? () => _openVisit(entry) : null,
          ),
        if (day != null)
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Text(
                _updatedAt == null ? '' : 'From Dawarich, ${_hhmm(_updatedAt!)}',
                style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
              ),
              IconButton(
                tooltip: 'Refresh',
                visualDensity: VisualDensity.compact,
                iconSize: 18,
                onPressed: _loading ? null : _refresh,
                icon: _loading
                    ? const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2))
                    : const Icon(Icons.refresh),
              ),
            ],
          ),
      ],
    );
  }
}

class _NowCard extends StatelessWidget {
  final AlexNowStatus status;

  const _NowCard({required this.status});

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final IconData icon = switch (status.kind) {
      AlexNowKind.atPlace => Icons.place,
      AlexNowKind.moving => _activityIcon(status.label),
      AlexNowKind.still => Icons.accessibility_new,
    };
    final List<String> parts = [
      if (status.since != null) 'since ${_hhmm(status.since!)}',
      if (status.detail != null) status.detail!,
    ];
    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      color: theme.colorScheme.primaryContainer,
      child: ListTile(
        leading: Icon(icon, color: theme.colorScheme.onPrimaryContainer),
        title: Text(
          status.label,
          style: TextStyle(color: theme.colorScheme.onPrimaryContainer, fontWeight: FontWeight.w600),
        ),
        subtitle: Text(
          parts.isEmpty ? 'Now' : 'Now · ${parts.join(' · ')}',
          style: TextStyle(color: theme.colorScheme.onPrimaryContainer),
        ),
      ),
    );
  }

  static IconData _activityIcon(String label) => switch (label) {
        'In a vehicle' => Icons.directions_car,
        'Cycling' => Icons.directions_bike,
        'Running' => Icons.directions_run,
        'Walking' => Icons.directions_walk,
        _ => Icons.navigation,
      };
}

class _Summary extends StatelessWidget {
  final AlexTimelineDay day;

  const _Summary({required this.day});

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '${_distance(day.totalDistance, day.distanceUnit)} · '
            '${_minutes(day.timeMovingMinutes)} moving · '
            '${_minutes(day.timeStationaryMinutes)} at places',
            style: theme.textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w600),
          ),
          if (day.modeDistances.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  for (final MapEntry<String, double> mode in day.modeDistances.entries)
                    Chip(
                      visualDensity: VisualDensity.compact,
                      avatar: Icon(modeIcon(mode.key), size: 16),
                      label: Text(_distance(mode.value, day.distanceUnit)),
                    ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

class _EntryRow extends StatelessWidget {
  final AlexTimelineEntry entry;
  final bool ongoing;
  final VoidCallback? onTap;

  const _EntryRow({required this.entry, required this.ongoing, this.onTap});

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final AlexTimelineEntry e = entry;
    final String times = ongoing
        ? 'since ${_hhmm(e.startedAt)}'
        : '${_hhmm(e.startedAt)}–${_hhmm(e.endedAt)} · ${_duration(e.duration)}';

    final (IconData icon, String title, String subtitle, bool faded) = switch (e) {
      AlexVisitEntry() => (
          e.suggested ? Icons.place_outlined : Icons.place,
          e.name,
          e.suggested ? '$times · suggested' : times,
          false,
        ),
      AlexJourneyEntry() => (
          modeIcon(e.mode),
          modeLabel(e.mode),
          e.mode == 'stationary'
              ? times
              : '${_distance(e.distance, e.distanceUnit)} · $times'
                  '${e.continuesFromEarlierDay ? ' · from the day before' : ''}',
          true,
        ),
    };

    return ListTile(
      contentPadding: EdgeInsets.zero,
      dense: faded,
      onTap: onTap,
      leading: CircleAvatar(
        radius: faded ? 14 : 18,
        backgroundColor: faded ? theme.colorScheme.surfaceContainerHighest : theme.colorScheme.primaryContainer,
        child: Icon(
          icon,
          size: faded ? 16 : 20,
          color: faded ? theme.colorScheme.onSurfaceVariant : theme.colorScheme.onPrimaryContainer,
        ),
      ),
      title: Text(
        title,
        style: faded ? theme.textTheme.bodyMedium : theme.textTheme.bodyLarge?.copyWith(fontWeight: FontWeight.w600),
      ),
      subtitle: Text(subtitle),
    );
  }
}

/// Icon for one of Dawarich's transport modes.
IconData modeIcon(String mode) => switch (mode) {
      'walking' => Icons.directions_walk,
      'running' => Icons.directions_run,
      'cycling' => Icons.directions_bike,
      'driving' => Icons.directions_car,
      'bus' => Icons.directions_bus,
      'train' => Icons.train,
      'flying' => Icons.flight,
      'boat' => Icons.directions_boat,
      'motorcycle' => Icons.two_wheeler,
      'stationary' => Icons.pause_circle_outline,
      _ => Icons.route,
    };

/// Label for one of Dawarich's transport modes.
String modeLabel(String mode) => switch (mode) {
      'walking' => 'Walk',
      'running' => 'Run',
      'cycling' => 'Cycle',
      'driving' => 'Drive',
      'bus' => 'Bus',
      'train' => 'Train',
      'flying' => 'Flight',
      'boat' => 'Boat',
      'motorcycle' => 'Motorcycle',
      'stationary' => 'Stayed put',
      _ => 'Journey',
    };

String _hhmm(DateTime time) {
  final DateTime t = time.toLocal();
  return '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';
}

String _duration(Duration d) {
  if (d.inMinutes < 1) return '<1 min';
  if (d.inMinutes < 60) return '${d.inMinutes} min';
  final int m = d.inMinutes % 60;
  return m == 0 ? '${d.inHours} h' : '${d.inHours} h $m min';
}

String _minutes(int minutes) => _duration(Duration(minutes: minutes));

String _distance(double value, String unit) =>
    '${value >= 100 ? value.toStringAsFixed(0) : value.toStringAsFixed(1)} $unit';
