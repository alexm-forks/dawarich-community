import 'package:dawarich/core/domain/models/point/alex_point_motion.dart';
import 'package:dawarich/core/domain/models/point/local/local_point.dart';
import 'package:dawarich/features/tracking/domain/models/last_point.dart';
import 'package:option_result/option_result.dart';

abstract interface class IPointLocalRepository {
  Future<int> storePoint(LocalPoint point);
  Future<List<LocalPoint>> getFullBatch(int userId);
  Future<List<LocalPoint>> getCurrentBatch(int userId);
  Stream<List<LocalPoint>> watchCurrentBatch(int userId);
  Future<Option<LastPoint>> getLastPoint(int userId);
  Stream<Option<LastPoint>> watchLastPoint(int userId);
  Future<int> getBatchPointCount(int userId);
  Stream<int> watchBatchPointCount(int userId);
  Future<int> markBatchAsUploaded(int userId, List<int> pointIds);
  Future<int> deletePoints(int userId, List<int> pointIds);

  /// alex-hack: deletes point [pointId] only if it hasn't uploaded yet.
  /// Returns how many were deleted (0 if it had uploaded or was gone).
  Future<int> alexDeleteIfNotUploaded(int userId, int pointId);
  Future<int> clearBatch(int userId);

  /// Deletes all uploaded points except the most recent one.
  /// The last point is kept (marked as uploaded) for validation reference.
  Future<int> deleteUploadedPointsExceptLast(int userId);

  /// Returns the timestamp of the oldest un-uploaded point for a user,
  /// or null if there are no pending points.
  Future<DateTime?> getOldestUnUploadedPointTimestamp(int userId);

  /// alex-hack: motion data for these points (by point id), for upload.
  Future<Map<int, AlexPointMotion>> alexMotionFor(List<int> pointIds);
}
