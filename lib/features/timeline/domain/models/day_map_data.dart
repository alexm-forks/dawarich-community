import 'package:dawarich/features/timeline/domain/models/alex_map_point.dart';


import 'package:latlong2/latlong.dart';

final class DayMapData {

  final List<LatLng> points;
  final int? lastTimestampMs;

  /// alex-hack: [points] with their Dawarich ids, for deleting one.
  final List<AlexMapPoint> alexPoints;

  DayMapData({
    this.points = const [],
    this.lastTimestampMs,
    this.alexPoints = const [],
  });
}