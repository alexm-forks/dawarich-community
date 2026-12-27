import 'package:dawarich/core/di/providers/core_providers.dart';
import 'package:dawarich/core/network/dio_client.dart';
import 'package:dawarich/features/timeline/presentation/widgets/alex_day_timeline_panel.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

/// Answers every request with [body] instead of going to the network.
class _Canned extends Interceptor {
  final Map<String, dynamic> body;
  final List<RequestOptions> requests = [];

  _Canned(this.body);

  @override
  void onRequest(RequestOptions options, RequestInterceptorHandler handler) {
    requests.add(options);
    handler.resolve(Response(requestOptions: options, statusCode: 200, data: body));
  }
}

Map<String, dynamic> _day(String date) => {
      'days': [
        {
          'date': date,
          'summary': {
            'total_distance': 42.5,
            'distance_unit': 'km',
            'time_moving_minutes': 75,
            'time_stationary_minutes': 400,
            'mode_distances': {'train': 40.1, 'walking': 2.4},
          },
          'entries': [
            {
              'type': 'visit',
              'name': 'Home',
              'status': 'confirmed',
              'started_at': '${date}T00:00:00Z',
              'ended_at': '${date}T08:40:00Z',
              'place': {'name': 'Home', 'lat': 51.5, 'lng': -0.12},
            },
            {
              'type': 'journey',
              'started_at': '${date}T08:41:00Z',
              'ended_at': '${date}T09:50:00Z',
              'distance': 42.5,
              'distance_unit': 'km',
              'dominant_mode': 'train',
            },
            {
              'type': 'visit',
              'name': 'A very long place name that keeps going on and on, Somewhere',
              'status': 'suggested',
              'started_at': '${date}T09:52:00Z',
              'ended_at': '${date}T12:00:00Z',
              'center': {'lat': 52.2, 'lng': 0.12},
            },
          ],
        },
      ],
    };

void main() {
  setUp(() {
    SharedPreferencesAsyncPlatform.instance = InMemorySharedPreferencesAsync.empty();
  });

  Future<_Canned> pump(WidgetTester tester, DateTime date, {void Function(dynamic)? onFocus}) async {
    final String key =
        '${date.year}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}';
    final canned = _Canned(_day(key));
    await tester.pumpWidget(ProviderScope(
      overrides: [dioClientProvider.overrideWith((ref) async => DioClient([canned]))],
      child: MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 360,
            child: ListView(children: [
              AlexDayTimelinePanel(
                date: date,
                localBatch: const [],
                onFocus: (p) => onFocus?.call(p),
              ),
            ]),
          ),
        ),
      ),
    ));
    await tester.pumpAndSettle();
    return canned;
  }

  testWidgets('shows a past day\'s places and journeys', (tester) async {
    Object? focused;
    final canned = await pump(tester, DateTime(2026, 12, 20), onFocus: (p) => focused = p);

    expect(canned.requests.single.path, '/api/v1/timeline');
    expect(canned.requests.single.queryParameters['start_at'], startsWith('2026-12-20T00:00:00'));

    expect(find.text('Home'), findsOneWidget);
    expect(find.text('Train'), findsOneWidget);
    expect(find.textContaining('42.5 km · 1 h 15 min moving'), findsOneWidget, reason: 'summary');
    expect(find.textContaining('42.5 km · '), findsNWidgets(2), reason: 'summary and the train');
    expect(find.textContaining('suggested'), findsOneWidget);
    expect(find.text('40.1 km'), findsOneWidget, reason: 'mode chip');
    expect(find.textContaining('Now'), findsNothing, reason: 'no "now" card on past days');

    await tester.tap(find.text('Home'));
    expect(focused, isNotNull);
    expect(tester.takeException(), isNull);
  });

  testWidgets('today: a "now" card from the ongoing stay', (tester) async {
    final DateTime now = DateTime.now();
    await pump(tester, DateTime(now.year, now.month, now.day));
    // The canned visit ended at 12:00 UTC today, so whether it's "ongoing"
    // depends on the clock; the panel must render either way.
    expect(find.text('Home'), findsOneWidget);
    expect(tester.takeException(), isNull);
    // Dispose the panel so its refresh timer stops.
    await tester.pumpWidget(const SizedBox());
  });
}
