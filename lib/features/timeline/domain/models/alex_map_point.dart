import 'dart:ui' show Offset;

import 'package:flutter/foundation.dart';
import 'package:latlong2/latlong.dart';

/// alex-hack: a point drawn on the timeline map, with its id so it can be
/// deleted: on the Dawarich server, or on the phone if not uploaded yet.
@immutable
final class AlexMapPoint {
  final int id;
  final LatLng position;

  /// When it was recorded, in local time.
  final DateTime? time;

  /// True for a point still on the phone, waiting to upload: [id] is then
  /// its row in the app's database, not a Dawarich id.
  final bool local;

  const AlexMapPoint({required this.id, required this.position, this.time, this.local = false});
}

/// The point drawn nearest [tap] (a screen offset on the map), if one is
/// within [radius] logical pixels. [toScreen] places a point on the screen.
AlexMapPoint? alexNearestPoint(
  Iterable<AlexMapPoint> points,
  Offset tap,
  Offset Function(LatLng) toScreen, {
  double radius = 24,
}) {
  AlexMapPoint? best;
  double bestDistance = radius;
  for (final AlexMapPoint p in points) {
    final double d = (toScreen(p.position) - tap).distance;
    if (d <= bestDistance) {
      best = p;
      bestDistance = d;
    }
  }
  return best;
}
