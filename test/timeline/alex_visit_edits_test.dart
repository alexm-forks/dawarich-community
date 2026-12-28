import 'package:dawarich/core/network/dio_client.dart';
import 'package:dawarich/features/timeline/data/alex_day_timeline.dart';
import 'package:dawarich/features/timeline/data/alex_visit_edits.dart';
import 'package:dawarich/features/timeline/presentation/widgets/alex_day_timeline_panel.dart';
import 'package:dawarich/core/di/providers/core_providers.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

/// Answers requests like a Dawarich 1.23.0 server would, and records them.
class _FakeServer extends Interceptor {
  final List<RequestOptions> requests = [];
  String visitName = 'High Street 12, Town';
  String? ownName;
  int? placeId;
  String status = 'suggested';
  final Map<int, String> places = {2: 'Cafe', 3: 'Office'};

  /// Starts the visit at place [id], with an optional name of its own.
  _FakeServer({int? at, this.ownName}) : placeId = at {
    if (at != null) visitName = places[at]!;
  }

  @override
  void onRequest(RequestOptions options, RequestInterceptorHandler handler) {
    requests.add(options);
    Object? data;
    if (options.path == '/api/v1/timeline') {
      data = {
        'days': [
          {
            'date': options.queryParameters['start_at'].toString().substring(0, 10),
            'summary': {'total_distance': 0, 'distance_unit': 'km'},
            'entries': [
              if (status != 'declined') {
                'type': 'visit',
                'visit_id': 7,
                'name': ownName ?? visitName,
                'editable_name': ownName,
                'status': status,
                'place_id': placeId,
                'place': placeId == null ? null : {'name': places[placeId], 'lat': 51.5005, 'lng': -0.12},
                'started_at': '2026-12-20T09:00:00Z',
                'ended_at': '2026-12-20T10:00:00Z',
                'center': {'lat': 51.5, 'lng': -0.12},
              },
            ],
          },
        ],
      };
    } else if (options.path == '/api/v1/places/search') {
      data = {
        'places': [
          {'id': null, 'name': 'A geocoder result', 'latitude': 51.5001, 'longitude': -0.12, 'source': 'photon'},
          {'id': 3, 'name': 'Office', 'latitude': 51.503, 'longitude': -0.12, 'source': 'manual'},
          {'id': 2, 'name': 'Cafe', 'latitude': 51.5005, 'longitude': -0.12, 'source': 'manual'},
        ],
        'areas': [],
      };
    } else if (options.path == '/api/v1/visits/7' && options.method == 'PATCH') {
      final Map visit = (options.data as Map)['visit'] as Map;
      // Like Dawarich: editing a suggested visit confirms it, unless the
      // request sets a status itself.
      if (visit.containsKey('status')) {
        status = visit['status'] as String;
      } else if (status == 'suggested') {
        status = 'confirmed';
      }
      if (visit.containsKey('place_id')) {
        placeId = visit['place_id'] as int;
        visitName = places[placeId]!;
      }
      if (visit.containsKey('name')) {
        final String name = visit['name'] as String;
        ownName = name.isEmpty ? null : name;
      }
      data = {'id': 7};
    } else if (options.path.startsWith('/api/v1/places/') && options.method == 'PATCH') {
      final int id = int.parse(options.path.split('/').last);
      places[id] = ((options.data as Map)['place'] as Map)['name'] as String;
      if (placeId == id) visitName = places[id]!;
      data = {'id': id};
    } else if (options.path == '/api/v1/places' && options.method == 'POST') {
      final Map place = (options.data as Map)['place'] as Map;
      expect(place['latitude'], 51.5);
      places[9] = place['name'] as String;
      data = {'id': 9};
    } else {
      return handler.reject(DioException(requestOptions: options, message: 'unexpected ${options.path}'));
    }
    handler.resolve(Response(requestOptions: options, statusCode: 200, data: data));
  }
}

void main() {
  group('AlexVisitEdits', () {
    test('keeps only the user\'s own places, nearest first', () {
      final places = AlexVisitEdits.placesFromSearch({
        'places': [
          {'id': null, 'name': 'Photon', 'latitude': 51.5, 'longitude': -0.12},
          {'id': 3, 'name': 'Far', 'latitude': 51.51, 'longitude': -0.12},
          {'id': 2, 'name': '', 'latitude': 51.5005, 'longitude': -0.12},
          {'id': 4, 'name': 'No location', 'latitude': null, 'longitude': null},
        ],
      }, const LatLng(51.5, -0.12));
      expect(places.map((p) => p.id), [2, 3]);
      expect(places.first.name, 'Place 2');
      expect(places.first.distanceMeters, closeTo(55.6, 1));
      expect(AlexVisitEdits.placesFromSearch({'error': 'x'}, const LatLng(0, 0)), isEmpty);
    });

    test('sends what Dawarich 1.23.0 expects', () async {
      final server = _FakeServer();
      final edits = AlexVisitEdits(DioClient([server]));

      await edits.nearbyPlaces(const LatLng(51.5, -0.12));
      await edits.nearbyPlaces(const LatLng(51.5, -0.12), query: ' caf ');
      await edits.moveToPlace(7, 2);
      await edits.rename(7, '  Lunch  ');
      await edits.renamePlace(2, ' Corner Cafe ');
      final int created = await edits.createPlace('Gym', const LatLng(51.5, -0.12));
      await edits.confirm(7);
      await edits.decline(7);

      final r = server.requests;
      expect(r[0].queryParameters, {'lat': 51.5, 'lon': -0.12, 'radius': 1.0, 'limit': 50});
      expect(r[1].queryParameters['q'], 'caf');
      expect((r[2].method, r[2].path), ('PATCH', '/api/v1/visits/7'));
      expect(r[2].data, {'visit': {'place_id': 2}});
      expect(r[3].data, {'visit': {'name': 'Lunch'}});
      expect((r[4].method, r[4].path), ('PATCH', '/api/v1/places/2'));
      expect(r[4].data, {'place': {'name': 'Corner Cafe'}});
      expect((r[5].method, r[5].path), ('POST', '/api/v1/places'));
      expect(r[5].data, {'place': {'name': 'Gym', 'latitude': 51.5, 'longitude': -0.12}});
      expect(created, 9);
      expect(r[6].data, {'visit': {'status': 'confirmed'}});
      expect(r[7].data, {'visit': {'status': 'declined'}});
    });

    test('reads the visit id and its own name from the timeline', () {
      final AlexVisitEntry visit = AlexTimelineEntry.fromJson({
        'type': 'visit',
        'visit_id': 7,
        'name': 'Cafe',
        'editable_name': null,
        'status': 'confirmed',
        'started_at': '2026-12-20T09:00:00Z',
        'ended_at': '2026-12-20T10:00:00Z',
      }) as AlexVisitEntry;
      expect(visit.visitId, 7);
      expect(visit.customName, isNull);
    });
  });

  group('timeline panel', () {
    setUp(() {
      SharedPreferencesAsyncPlatform.instance = InMemorySharedPreferencesAsync.empty();
    });

    Future<_FakeServer> pump(WidgetTester tester, [_FakeServer? fake]) async {
      final server = fake ?? _FakeServer();
      await tester.pumpWidget(ProviderScope(
        overrides: [dioClientProvider.overrideWith((ref) async => DioClient([server]))],
        child: MaterialApp(
          home: Scaffold(
            body: ListView(children: [
              AlexDayTimelinePanel(date: DateTime(2026, 12, 20), localBatch: const [], onFocus: (_) {}),
            ]),
          ),
        ),
      ));
      await tester.pumpAndSettle();
      return server;
    }

    testWidgets('move a visit to a nearby place', (tester) async {
      final server = await pump(tester);
      await tester.tap(find.text('High Street 12, Town'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Move to a nearby place'));
      await tester.pumpAndSettle();

      expect(find.text('A geocoder result'), findsNothing);
      final cafe = tester.getTopLeft(find.text('Cafe'));
      final office = tester.getTopLeft(find.text('Office'));
      expect(cafe.dy, lessThan(office.dy), reason: 'nearest first');
      expect(find.text('56 m away'), findsOneWidget);

      await tester.tap(find.text('Cafe'));
      await tester.pumpAndSettle();

      expect(server.placeId, 2);
      expect(find.text('Moved to Cafe'), findsOneWidget);
      expect(find.text('Cafe'), findsWidgets, reason: 'the panel refreshed');
      expect(find.text('High Street 12, Town'), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('rename the place, clearing the visit\'s own name', (tester) async {
      final server = await pump(tester, _FakeServer(at: 2, ownName: 'Lunch with Sam'));
      await tester.tap(find.text('Lunch with Sam'));
      await tester.pumpAndSettle();
      expect(find.text('For every visit there'), findsOneWidget);
      await tester.tap(find.text('Rename place'));
      await tester.pumpAndSettle();

      expect(find.widgetWithText(TextField, 'Cafe'), findsOneWidget, reason: 'starts with the place\'s name');
      await tester.enterText(find.byType(TextField), '');
      await tester.pump();
      expect(tester.widget<FilledButton>(find.widgetWithText(FilledButton, 'Save')).onPressed, isNull,
          reason: 'a place needs a name');
      await tester.enterText(find.byType(TextField), 'Corner Cafe');
      await tester.pump();
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();

      expect(server.places[2], 'Corner Cafe');
      expect(server.ownName, isNull);
      expect(find.text('Place renamed to Corner Cafe'), findsOneWidget);
      expect(find.text('Corner Cafe'), findsOneWidget, reason: 'the panel refreshed');
      expect(tester.takeException(), isNull);
    });

    testWidgets('name an address: saves a new place and moves the visit there', (tester) async {
      final server = await pump(tester);
      await tester.tap(find.text('High Street 12, Town'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Name this place'));
      await tester.pumpAndSettle();

      await tester.enterText(find.byType(TextField), 'Gym');
      await tester.pump();
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();

      expect(server.places[9], 'Gym');
      expect(server.placeId, 9);
      expect(find.text('Saved as a new place: Gym'), findsOneWidget);
      expect(find.text('Gym'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('confirm a suggested visit', (tester) async {
      final server = await pump(tester, _FakeServer(at: 2));
      expect(find.textContaining('suggested'), findsOneWidget);
      await tester.tap(find.text('Cafe'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Confirm'));
      await tester.pumpAndSettle();

      expect(server.status, 'confirmed');
      expect(find.text('Visit confirmed'), findsOneWidget);
      expect(find.textContaining('suggested'), findsNothing);

      await tester.tap(find.text('Cafe'));
      await tester.pumpAndSettle();
      expect(find.text('Confirm'), findsNothing, reason: 'only for suggested visits');
      expect(find.text('Not a visit'), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('not a visit: asks first, then removes it', (tester) async {
      final server = await pump(tester);
      await tester.tap(find.text('High Street 12, Town'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Not a visit'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(server.status, 'suggested');

      await tester.tap(find.text('Not a visit'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Remove'));
      await tester.pumpAndSettle();

      expect(server.status, 'declined');
      expect(find.text('Removed from the timeline'), findsOneWidget);
      expect(find.text('High Street 12, Town'), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('renaming the place also confirms the visit', (tester) async {
      final server = await pump(tester, _FakeServer(at: 2));
      await tester.tap(find.text('Cafe'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Rename place'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'Corner Cafe');
      await tester.pump();
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();

      expect(server.places[2], 'Corner Cafe');
      expect(server.status, 'confirmed');
      expect(tester.takeException(), isNull);
    });
  });
}
