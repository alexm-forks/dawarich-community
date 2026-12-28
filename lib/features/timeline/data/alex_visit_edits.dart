import 'package:dawarich/core/network/dio_client.dart';
import 'package:flutter/foundation.dart';
import 'package:latlong2/latlong.dart';

/// One of the user's own Dawarich places, near a visit.
@immutable
final class AlexNearbyPlace {
  final int id;
  final String name;
  final LatLng position;

  /// Metres from the visit.
  final double distanceMeters;

  const AlexNearbyPlace({
    required this.id,
    required this.name,
    required this.position,
    required this.distanceMeters,
  });
}

/// alex-hack: changes to a Dawarich visit from the timeline panel (Dawarich
/// 1.23.0 API). Changing a suggested visit also confirms it, as Dawarich's
/// own web page does, so the change isn't undone by the next detection run.
class AlexVisitEdits {
  final DioClient _client;

  const AlexVisitEdits(this._client);

  /// How far around the visit to look for places, in km.
  static const double nearbyRadiusKm = 1.0;

  /// The user's own places near [position], nearest first; with [query]
  /// (2+ characters), all their places whose name contains it.
  /// `GET /api/v1/places/search` also returns geocoder results, which have
  /// no id: those are left out.
  Future<List<AlexNearbyPlace>> nearbyPlaces(LatLng position, {String query = ''}) async {
    final response = await _client.get<Map<String, dynamic>>(
      '/api/v1/places/search',
      queryParameters: {
        'lat': position.latitude,
        'lon': position.longitude,
        'radius': nearbyRadiusKm,
        'limit': 50,
        if (query.trim().length >= 2) 'q': query.trim(),
      },
    );
    return placesFromSearch(response.data, position);
  }

  static List<AlexNearbyPlace> placesFromSearch(Object? json, LatLng from) {
    final Object? places = json is Map ? json['places'] : null;
    if (places is! List) return const [];
    const Distance distance = Distance();
    final List<AlexNearbyPlace> result = [];
    for (final Object? item in places) {
      if (item is! Map) continue;
      final Object? id = item['id'];
      final double? lat = (item['latitude'] as num?)?.toDouble();
      final double? lon = (item['longitude'] as num?)?.toDouble();
      if (id is! int || lat == null || lon == null) continue;
      final LatLng position = LatLng(lat, lon);
      final String name = (item['name'] as String?)?.trim() ?? '';
      result.add(AlexNearbyPlace(
        id: id,
        name: name.isEmpty ? 'Place $id' : name,
        position: position,
        distanceMeters: distance.as(LengthUnit.Meter, from, position),
      ));
    }
    result.sort((a, b) => a.distanceMeters.compareTo(b.distanceMeters));
    return result;
  }

  /// Puts visit [visitId] at place [placeId]. The visit then shows the
  /// place's name, unless it has a name of its own.
  Future<void> moveToPlace(int visitId, int placeId) => _client.patch<Map<String, dynamic>>(
        '/api/v1/visits/$visitId',
        data: {
          'visit': {'place_id': placeId},
        },
      );

  /// Names visit [visitId]. An empty [name] removes its own name, so it shows
  /// its place's name (or address) again.
  Future<void> rename(int visitId, String name) => _client.patch<Map<String, dynamic>>(
        '/api/v1/visits/$visitId',
        data: {
          'visit': {'name': name.trim()},
        },
      );

  /// Renames place [placeId], for all its visits. Dawarich then keeps the
  /// name: its geocoder no longer renames the place.
  Future<void> renamePlace(int placeId, String name) => _client.patch<Map<String, dynamic>>(
        '/api/v1/places/$placeId',
        data: {
          'place': {'name': name.trim()},
        },
      );

  /// Saves a new place called [name] at [position], and returns its id.
  Future<int> createPlace(String name, LatLng position) async {
    final response = await _client.post<Map<String, dynamic>>(
      '/api/v1/places',
      data: {
        'place': {'name': name.trim(), 'latitude': position.latitude, 'longitude': position.longitude},
      },
    );
    final Object? id = response.data?['id'];
    if (id is! int) throw StateError('Dawarich didn\'t return the new place\'s id');
    return id;
  }

  /// Confirms visit [visitId]: detection runs then leave it as it is.
  Future<void> confirm(int visitId) => _setStatus(visitId, 'confirmed');

  /// Declines visit [visitId] (not a real visit): it leaves the timeline, and
  /// Dawarich doesn't suggest it again.
  Future<void> decline(int visitId) => _setStatus(visitId, 'declined');

  Future<void> _setStatus(int visitId, String status) => _client.patch<Map<String, dynamic>>(
        '/api/v1/visits/$visitId',
        data: {
          'visit': {'status': status},
        },
      );
}
