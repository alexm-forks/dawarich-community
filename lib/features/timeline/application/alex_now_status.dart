import 'package:dawarich/features/timeline/data/alex_day_timeline.dart';
import 'package:flutter/foundation.dart';

/// alex-hack: what the timeline panel says about right now, which
/// Dawarich's timeline can't (it trails uploads by a few minutes).
enum AlexNowKind { atPlace, moving, still }

@immutable
final class AlexNowStatus {
  final AlexNowKind kind;

  /// E.g. "At Home", "Walking", "In a vehicle".
  final String label;

  /// When it started, if known.
  final DateTime? since;

  /// E.g. "from Wi-Fi", "last fix 15:42".
  final String? detail;

  const AlexNowStatus({required this.kind, required this.label, this.since, this.detail});
}

/// The latest fix not uploaded yet, with Android's activity for it.
typedef AlexLatestFix = ({DateTime time, double speedMps, String? activity});

final class AlexNowStatusRules {
  const AlexNowStatusRules._();

  /// A visit that ended this recently, with no journey after it, is taken to
  /// be still going: Dawarich saves a stay in progress with its end at the
  /// latest point, and extends it on each run (every 5-10 min after uploads).
  static const Duration ongoingWithin = Duration(minutes: 20);

  /// A fix older than this says nothing about now.
  static const Duration freshFix = Duration(minutes: 15);

  /// The last entry, if it's a visit that's still going.
  static AlexVisitEntry? ongoingVisit(List<AlexTimelineEntry> entries, DateTime now) {
    if (entries.isEmpty) return null;
    final AlexTimelineEntry last = entries.reduce(
      (a, b) => b.endedAt.isAfter(a.endedAt) ? b : a,
    );
    if (last is! AlexVisitEntry) return null;
    return now.difference(last.endedAt) <= ongoingWithin ? last : null;
  }

  /// Right now, from (in order of trust) the linked Wi-Fi place the phone is
  /// on, the latest fix not uploaded yet, and the server's stay in progress.
  /// Null when none says anything.
  static AlexNowStatus? status({
    required DateTime now,
    required List<AlexTimelineEntry> entries,
    String? wifiPlaceName,
    AlexLatestFix? latestFix,
  }) {
    final AlexVisitEntry? ongoing = ongoingVisit(entries, now);

    if (wifiPlaceName != null) {
      return AlexNowStatus(
        kind: AlexNowKind.atPlace,
        label: 'At $wifiPlaceName',
        since: ongoing?.startedAt,
        detail: 'from Wi-Fi',
      );
    }

    if (latestFix != null && now.difference(latestFix.time) <= freshFix) {
      final (AlexNowKind kind, String label) = describeFix(latestFix);
      // Still at a fix after a stay Dawarich already knows: say where.
      if (kind == AlexNowKind.still && ongoing != null) {
        return AlexNowStatus(kind: AlexNowKind.atPlace, label: 'At ${ongoing.name}', since: ongoing.startedAt);
      }
      return AlexNowStatus(kind: kind, label: label, detail: 'last fix ${_hhmm(latestFix.time)}');
    }

    if (ongoing != null) {
      return AlexNowStatus(kind: AlexNowKind.atPlace, label: 'At ${ongoing.name}', since: ongoing.startedAt);
    }
    return null;
  }

  /// Moving or still, from Android's activity (when it had medium or high
  /// confidence), else from the fix's speed.
  static (AlexNowKind, String) describeFix(AlexLatestFix fix) {
    switch (fix.activity) {
      case 'IN_VEHICLE':
        return (AlexNowKind.moving, 'In a vehicle');
      case 'ON_BICYCLE':
        return (AlexNowKind.moving, 'Cycling');
      case 'RUNNING':
        return (AlexNowKind.moving, 'Running');
      case 'WALKING':
      case 'ON_FOOT':
        return (AlexNowKind.moving, 'Walking');
      case 'STILL':
        return (AlexNowKind.still, 'Still');
    }
    if (fix.speedMps >= 7) return (AlexNowKind.moving, 'Travelling');
    if (fix.speedMps >= 0.8) return (AlexNowKind.moving, 'On the move');
    return (AlexNowKind.still, 'Still');
  }

  static String _hhmm(DateTime time) {
    final DateTime t = time.toLocal();
    return '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';
  }
}
