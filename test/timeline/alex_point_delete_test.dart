import 'package:dawarich/core/domain/models/point/api/slim_api_point.dart';
import 'package:dawarich/core/network/dio_client.dart';
import 'package:dawarich/features/timeline/application/converters/slim_point_converter.dart';
import 'package:dawarich/features/timeline/application/helpers/timeline_points_processor.dart';
import 'package:dawarich/features/timeline/data/data_transfer_objects/slim_api_point_dto.dart';
import 'package:dawarich/features/timeline/domain/models/alex_map_point.dart';
import 'package:dawarich/features/timeline/presentation/widgets/alex_point_actions_sheet.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';

class _Server extends Interceptor {
  final List<RequestOptions> requests = [];
  final int status;

  _Server({this.status = 200});

  @override
  void onRequest(RequestOptions options, RequestInterceptorHandler handler) {
    requests.add(options);
    final response = Response(
      requestOptions: options,
      statusCode: status,
      data: status == 200 ? {'message': 'Point deleted'} : {'error': 'Record not found'},
    );
    if (status == 200) return handler.resolve(response);
    handler.reject(DioException.badResponse(statusCode: status, requestOptions: options, response: response));
  }
}

void main() {
  test('the slim point id survives reading', () {
    final dto = SlimApiPointDTO.fromJson({'id': 42, 'latitude': '51.5', 'longitude': '-0.12', 'timestamp': 1});
    expect(dto.toDomain().id, 42);
    expect(dto.toDomain().toDto().id, 42);
  });

  test('the kept points are exactly the ones drawn', () {
    final processor = TimelinePointsProcessor();
    List<SlimApiPoint> points() => [
          SlimApiPoint(id: 3, latitude: '51.5020', longitude: '-0.12', timestamp: 30),
          SlimApiPoint(id: 1, latitude: '51.5000', longitude: '-0.12', timestamp: 10),
          SlimApiPoint(id: 2, latitude: '51.5001', longitude: '-0.12', timestamp: 20), // 11 m: merged away
        ];
    final kept = processor.alexKeptPoints(points(), distanceThresholdMeters: 50);
    expect(kept.map((p) => p.id), [1, 3]);
    expect(
      kept.map((p) => LatLng(double.parse(p.latitude!), double.parse(p.longitude!))),
      processor.processPoints(points(), distanceThresholdMeters: 50),
    );
  });

  test('a tap picks the nearest point within reach', () {
    const a = AlexMapPoint(id: 1, position: LatLng(0, 0));
    const b = AlexMapPoint(id: 2, position: LatLng(0, 1));
    Offset toScreen(LatLng p) => Offset(p.longitude * 100, 0);
    expect(alexNearestPoint([a, b], const Offset(90, 5), toScreen)?.id, 2);
    expect(alexNearestPoint([a, b], const Offset(10, 0), toScreen)?.id, 1);
    expect(alexNearestPoint([a, b], const Offset(50, 0), toScreen), isNull, reason: 'too far from both');
  });

  Future<bool?> openSheet(WidgetTester tester, _Server server, {bool local = false}) async {
    bool? result;
    await tester.pumpWidget(MaterialApp(
      home: Builder(
        builder: (context) => Scaffold(
          body: TextButton(
            onPressed: () async {
              result = await showAlexPointActions(
                context,
                point: AlexMapPoint(
                  id: 42,
                  position: const LatLng(51.5, -0.12),
                  time: DateTime(2026, 12, 20, 9, 5, 7),
                  local: local,
                ),
                // As the timeline view does for an uploaded point.
                delete: () => DioClient([server]).delete<void>('/api/v1/points/42'),
              );
            },
            child: const Text('open'),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(find.text('Point at 09:05:07'), findsOneWidget);
    expect(find.text('Not uploaded yet'), local ? findsOneWidget : findsNothing);
    expect(find.textContaining(local ? 'never reaches Dawarich' : 'from Dawarich for good'), findsOneWidget);
    await tester.tap(find.text('Delete point'));
    await tester.pumpAndSettle();
    return result;
  }

  testWidgets('delete sends DELETE for that point and closes', (tester) async {
    final server = _Server();
    final bool? deleted = await openSheet(tester, server);
    expect((server.requests.single.method, server.requests.single.path), ('DELETE', '/api/v1/points/42'));
    expect(deleted, isTrue);
    expect(find.text('Delete point'), findsNothing);
  });

  testWidgets('a failed delete stays open with the reason', (tester) async {
    final server = _Server(status: 404);
    await openSheet(tester, server);
    expect(find.text('Couldn\'t delete it: Record not found'), findsOneWidget);
    expect(find.text('Delete point'), findsOneWidget);
  });

  testWidgets('an orange point says it isn\'t uploaded yet', (tester) async {
    await openSheet(tester, _Server(), local: true);
  });

  test('a tap can pick an orange point too', () {
    const uploaded = AlexMapPoint(id: 1, position: LatLng(0, 0));
    const orange = AlexMapPoint(id: 1, position: LatLng(0, 1), local: true);
    Offset toScreen(LatLng p) => Offset(p.longitude * 100, 0);
    final picked = alexNearestPoint([uploaded, orange], const Offset(95, 0), toScreen);
    expect(picked?.local, isTrue, reason: 'same id, but the one on the phone');
  });
}
