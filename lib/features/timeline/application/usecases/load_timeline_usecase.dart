

import 'package:dawarich/core/domain/models/point/api/slim_api_point.dart';
import 'package:dawarich/core/network/repositories/api_point_repository_interfaces.dart';
import 'package:dawarich/features/settings/application/usecases/get_timeline_distance_threshold_usecase.dart';
import 'package:dawarich/features/timeline/application/converters/slim_point_converter.dart';
import 'package:dawarich/features/timeline/application/helpers/timeline_points_processor.dart';
import 'package:dawarich/features/timeline/data/data_transfer_objects/slim_api_point_dto.dart';
import 'package:dawarich/features/timeline/domain/models/alex_map_point.dart';
import 'package:dawarich/features/timeline/domain/models/day_map_data.dart';
import 'package:latlong2/latlong.dart';
import 'package:option_result/option.dart';

final class LoadTimelineUseCase {

  final IApiPointRepository _apiPointRepository;
  final TimelinePointsProcessor _pointsProcessor;
  final GetTimelineDistanceThresholdUseCase _getDistanceThreshold;

  LoadTimelineUseCase(
    this._apiPointRepository,
    this._pointsProcessor,
    this._getDistanceThreshold,
  );

  Future<DayMapData> call(DateTime date, int userId) async {

    final start = DateTime.utc(date.year, date.month, date.day, 0, 0, 0);
    final end = DateTime.utc(date.year, date.month, date.day, 23, 59, 59);

    final distanceThreshold = await _getDistanceThreshold(userId);

    Option<List<SlimApiPointDTO>> result =
    await _apiPointRepository.getSlimPoints(
        startDate: start,
        endDate:  end,
        perPage:  1750
    );

    if (result case Some(value: final List<SlimApiPointDTO> pointDtos)) {
      List<SlimApiPoint> slimPoints = pointDtos
          .map((dto) => dto.toDomain())
          .toList();

      final lastDayTimestamp = slimPoints.fold<int?>(
        null,
        (max, p) {
          final ts = p.timestamp;
          if (ts == null) {
            return max;
          }
          if (max == null) {
            return ts;
          }
          return ts > max ? ts : max;
        },
      );
      // alex-hack: the same points processPoints draws, kept with their ids
      // so one can be deleted from the map.
      final List<SlimApiPoint> kept = _pointsProcessor.alexKeptPoints(
        slimPoints,
        distanceThresholdMeters: distanceThreshold,
      );
      final List<LatLng> dayPoints = [
        for (final p in kept) LatLng(double.parse(p.latitude!), double.parse(p.longitude!)),
      ];
      final List<AlexMapPoint> alexPoints = [
        for (int i = 0; i < kept.length; i++)
          if (kept[i].id != null)
            AlexMapPoint(
              id: kept[i].id!,
              position: dayPoints[i],
              time: kept[i].timestamp == null
                  ? null
                  : DateTime.fromMillisecondsSinceEpoch(kept[i].timestamp! * 1000),
            ),
      ];

      return DayMapData(
        points: dayPoints,
        alexPoints: alexPoints,
        // lastTimestampMs must be in milliseconds so it can be compared with
        // DateTime.millisecondsSinceEpoch in _rebuildLocalPoints.
        // SlimApiPoint.timestamp is Unix seconds → multiply by 1000.
        lastTimestampMs:
            lastDayTimestamp != null ? lastDayTimestamp * 1000 : null,
      );
    }

    return DayMapData();
  }

}