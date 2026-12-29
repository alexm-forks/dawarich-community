import 'dart:ui' show Offset;

import 'package:flutter/foundation.dart';
import 'package:latlong2/latlong.dart';

/// alex-hack: a point drawn on the timeline map that's on the Dawarich
/// server, with its id so it can be deleted.
@immutable
final class AlexMapPoint {
  final int id;
  final LatLng position;

  /// When it was recorded, in local time.
  final DateTime? time;

  const AlexMapPoint({required this.id, required this.position, this.time});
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
