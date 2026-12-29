
final class SlimApiPointDTO {

  /// alex-hack: Dawarich's point id, so the timeline can delete it.
  int? id;
  int? timestamp;
  String? longitude;
  String? latitude;


  SlimApiPointDTO({
    this.id,
    required this.timestamp,
    required this.longitude,
    required this.latitude,
  });

  factory SlimApiPointDTO.fromJson(Map<String, dynamic> point) {

    return SlimApiPointDTO(
      id: point['id'] as int?,
      timestamp: point['timestamp'] as int?,
      longitude: point['longitude'] as String?,
      latitude: point['latitude'] as String?,
    );
  }
}
