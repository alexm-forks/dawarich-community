import 'package:dawarich/core/network/dio_client.dart';
import 'package:flutter/foundation.dart';
import 'package:intl/intl.dart';
import 'package:latlong2/latlong.dart';

/// alex-hack: one day of Dawarich's own timeline (`GET /api/v1/timeline`,
/// `Timeline::DayAssembler` on the server): visits to places interleaved with
/// journeys, each journey with its transport mode.
///
/// Dawarich builds journeys about a minute after points arrive and detects
/// visits 5-10 minutes after (1.23.0), so today's entries trail the phone by
/// that much; the panel adds a "now" line from the phone itself.
@immutable
final class AlexTimelineDay {
  final DateTime date;
  final double totalDistance;
  final String distanceUnit;

  /// Distance per transport mode, largest first (Dawarich leaves out short
  /// and uncertain ones).
  final Map<String, double> modeDistances;
  final int timeMovingMinutes;
  final int timeStationaryMinutes;
  final List<AlexTimelineEntry> entries;

  const AlexTimelineDay({
    required this.date,
    this.totalDistance = 0,
    this.distanceUnit = 'km',
    this.modeDistances = const {},
    this.timeMovingMinutes = 0,
    this.timeStationaryMinutes = 0,
    this.entries = const [],
  });

  bool get isEmpty => entries.isEmpty;

  /// The day [date] from a `/api/v1/timeline` response, or an empty day if
  /// the response has nothing for it.
  static AlexTimelineDay fromResponse(Object? json, DateTime date) {
    final String key = DateFormat('yyyy-MM-dd').format(date);
    final Object? days = json is Map ? json['days'] : null;
    if (days is List) {
      for (final Object? day in days) {
        if (day is Map && day['date'] == key) return fromJson(day, date);
      }
    }
    return AlexTimelineDay(date: date);
  }

  static AlexTimelineDay fromJson(Map<Object?, Object?> day, DateTime date) {
    final Object? summary = day['summary'];
    final Map<Object?, Object?> s = summary is Map ? summary : const {};
    final Map<String, double> modes = {};
    final Object? rawModes = s['mode_distances'];
    if (rawModes is Map) {
      rawModes.forEach((mode, value) {
        final double? distance = _double(value);
        if (distance != null) modes['$mode'] = distance;
      });
    }

    final List<AlexTimelineEntry> entries = [];
    final Object? rawEntries = day['entries'];
    if (rawEntries is List) {
      for (final Object? item in rawEntries) {
        final AlexTimelineEntry? entry = item is Map ? AlexTimelineEntry.fromJson(item) : null;
        if (entry != null) entries.add(entry);
      }
    }

    return AlexTimelineDay(
      date: date,
      totalDistance: _double(s['total_distance']) ?? 0,
      distanceUnit: s['distance_unit'] as String? ?? 'km',
      modeDistances: modes,
      timeMovingMinutes: _int(s['time_moving_minutes']) ?? 0,
      timeStationaryMinutes: _int(s['time_stationary_minutes']) ?? 0,
      entries: entries,
    );
  }
}

/// A visit or a journey, with its start and end.
@immutable
sealed class AlexTimelineEntry {
  final DateTime startedAt;
  final DateTime endedAt;

  const AlexTimelineEntry({required this.startedAt, required this.endedAt});

  Duration get duration => endedAt.difference(startedAt);

  static AlexTimelineEntry? fromJson(Map<Object?, Object?> json) {
    final DateTime? started = _time(json['started_at']);
    final DateTime? ended = _time(json['ended_at']);
    if (started == null || ended == null) return null;

    switch (json['type']) {
      case 'visit':
        // Declined visits are the user saying "I wasn't there".
        if (json['status'] == 'declined') return null;
        final Object? center = json['center'];
        final Object? place = json['place'];
        LatLng? position;
        if (place is Map) {
          // Null inside a privacy zone.
          position = _latLng(place['lat'], place['lng']);
        }
        if (position == null && center is Map) {
          position = _latLng(center['lat'], center['lng']);
        }
        final String name = (json['name'] as String?)?.trim() ?? '';
        return AlexVisitEntry(
          startedAt: started,
          endedAt: ended,
          visitId: _int(json['visit_id']),
          name: name.isEmpty ? 'Unknown place' : name,
          customName: (json['editable_name'] as String?)?.trim(),
          suggested: json['status'] == 'suggested',
          placeId: _int(json['place_id']),
          placeName: place is Map ? (place['name'] as String?)?.trim() : null,
          position: position,
        );
      case 'journey':
        return AlexJourneyEntry(
          startedAt: started,
          endedAt: ended,
          mode: json['dominant_mode'] as String? ?? 'unknown',
          distance: _double(json['day_distance']) ?? _double(json['distance']) ?? 0,
          distanceUnit: json['distance_unit'] as String? ?? 'km',
          continuesFromEarlierDay: json['continuation_of_date'] != null,
        );
      default:
        return null;
    }
  }
}

/// Time at a place (Dawarich's visit).
final class AlexVisitEntry extends AlexTimelineEntry {
  /// Dawarich's visit id, for editing it.
  final int? visitId;
  final String name;

  /// The name given to this visit itself, if any (else it shows its place's
  /// name or address).
  final String? customName;

  /// Detected by Dawarich and not yet confirmed. Today's visits are suggested
  /// until confirmed in Dawarich.
  final bool suggested;
  final int? placeId;
  final LatLng? position;

  /// The name of the visit's place, if it has one.
  final String? placeName;

  const AlexVisitEntry({
    required super.startedAt,
    required super.endedAt,
    this.visitId,
    required this.name,
    this.customName,
    this.suggested = false,
    this.placeId,
    this.position,
    this.placeName,
  });
}

/// Travel between places (Dawarich's track), with its main transport mode.
final class AlexJourneyEntry extends AlexTimelineEntry {
  /// Dawarich's mode: walking, running, cycling, driving, bus, train,
  /// flying, boat, motorcycle, stationary (stayed put) or unknown.
  final String mode;
  final double distance;
  final String distanceUnit;
  final bool continuesFromEarlierDay;

  const AlexJourneyEntry({
    required super.startedAt,
    required super.endedAt,
    required this.mode,
    required this.distance,
    this.distanceUnit = 'km',
    this.continuesFromEarlierDay = false,
  });
}

/// Fetches days from Dawarich's timeline API.
class AlexDayTimelineSource {
  final DioClient _client;

  const AlexDayTimelineSource(this._client);

  /// The phone's calendar day [date], from local midnight to midnight.
  Future<AlexTimelineDay> day(DateTime date) async {
    final DateTime start = DateTime(date.year, date.month, date.day);
    final DateTime end = DateTime(date.year, date.month, date.day, 23, 59, 59);
    final response = await _client.get<Map<String, dynamic>>(
      '/api/v1/timeline',
      queryParameters: {'start_at': isoWithOffset(start), 'end_at': isoWithOffset(end)},
    );
    return AlexTimelineDay.fromResponse(response.data, start);
  }

  /// [time] (local) as ISO 8601 with its UTC offset, e.g.
  /// 2026-12-27T00:00:00+01:00, so the server reads the phone's day.
  static String isoWithOffset(DateTime time) {
    final Duration offset = time.timeZoneOffset;
    final String sign = offset.isNegative ? '-' : '+';
    final Duration abs = offset.abs();
    final String hh = abs.inHours.toString().padLeft(2, '0');
    final String mm = (abs.inMinutes % 60).toString().padLeft(2, '0');
    return '${DateFormat("yyyy-MM-dd'T'HH:mm:ss").format(time)}$sign$hh:$mm';
  }
}

DateTime? _time(Object? value) => value is String ? DateTime.tryParse(value) : null;

double? _double(Object? value) =>
    value is num ? value.toDouble() : (value == null ? null : double.tryParse('$value'));

int? _int(Object? value) =>
    value is num ? value.toInt() : (value == null ? null : int.tryParse('$value'));

LatLng? _latLng(Object? lat, Object? lng) {
  final double? la = _double(lat);
  final double? lo = _double(lng);
  if (la == null || lo == null) return null;
  return LatLng(la, lo);
}
