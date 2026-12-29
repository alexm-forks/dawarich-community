final class SlimApiPoint {
  /// alex-hack: Dawarich's point id, so the timeline can delete it.
  int? id;
  String? latitude;
  String? longitude;
  int? timestamp;

  SlimApiPoint({
    this.id,
    this.latitude,
    this.longitude,
    this.timestamp,
  });
}
