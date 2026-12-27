import 'package:dawarich/features/timeline/application/alex_now_status.dart';
import 'package:dawarich/features/timeline/data/alex_day_timeline.dart';
import 'package:flutter_test/flutter_test.dart';

/// Shaped like Dawarich 1.23.0's `GET /api/v1/timeline` (Timeline::DayAssembler).
Map<String, dynamic> response() => {
      'days': [
        {
          'date': '2026-12-26',
          'summary': {'total_distance': 1.0, 'distance_unit': 'km', 'mode_distances': {}},
          'entries': [],
        },
        {
          'date': '2026-12-27',
          'summary': {
            'total_distance': 42.5,
            'distance_unit': 'km',
            'places_visited': 2,
            'time_moving_minutes': 75,
            'time_stationary_minutes': 400,
            'mode_distances': {'train': 40.1, 'walking': 2.4},
          },
          'bounds': null,
          'entries': [
            {
              'type': 'visit',
              'visit_id': 1,
              'name': 'Home',
              'status': 'confirmed',
              'place_id': 7,
              'center': null,
              'started_at': '2026-12-27T00:00:00Z',
              'ended_at': '2026-12-27T08:40:00Z',
              'place': {'name': 'Home', 'lat': 51.5, 'lng': -0.12, 'visit_radius': 50},
            },
            {
              'type': 'journey',
              'track_id': 3,
              'started_at': '2026-12-27T08:41:00Z',
              'ended_at': '2026-12-27T09:50:00Z',
              'distance': 42.5,
              'distance_unit': 'km',
              'dominant_mode': 'train',
              'continuation_of_date': null,
            },
            {
              'type': 'visit',
              'visit_id': 2,
              'name': 'Some Street 5',
              'status': 'suggested',
              'place_id': null,
              'center': {'lat': 52.2, 'lng': 0.12},
              'started_at': '2026-12-27T09:52:00Z',
              'ended_at': '2026-12-27T12:00:00Z',
              'place': null,
            },
            {
              'type': 'visit',
              'name': 'Nope',
              'status': 'declined',
              'started_at': '2026-12-27T12:10:00Z',
              'ended_at': '2026-12-27T12:20:00Z',
            },
            {'type': 'note', 'started_at': '2026-12-27T12:00:00Z', 'ended_at': '2026-12-27T12:00:00Z'},
          ],
          'notes': [],
        },
      ],
    };

void main() {
  group('AlexTimelineDay', () {
    test('picks the requested day and reads its summary and entries', () {
      final day = AlexTimelineDay.fromResponse(response(), DateTime(2026, 12, 27));

      expect(day.totalDistance, 42.5);
      expect(day.modeDistances, {'train': 40.1, 'walking': 2.4});
      expect(day.timeMovingMinutes, 75);
      expect(day.entries, hasLength(3), reason: 'declined visits and notes are left out');

      final home = day.entries[0] as AlexVisitEntry;
      expect(home.name, 'Home');
      expect(home.suggested, isFalse);
      expect(home.position?.latitude, 51.5);

      final train = day.entries[1] as AlexJourneyEntry;
      expect(train.mode, 'train');
      expect(train.distance, 42.5);
      expect(train.duration, const Duration(minutes: 69));

      final street = day.entries[2] as AlexVisitEntry;
      expect(street.suggested, isTrue);
      expect(street.position?.latitude, 52.2, reason: 'no place: the visit centre');
    });

    test('a day missing from the response is empty', () {
      final day = AlexTimelineDay.fromResponse(response(), DateTime(2026, 12, 28));
      expect(day.isEmpty, isTrue);
      expect(AlexTimelineDay.fromResponse({'days': []}, DateTime(2026)).isEmpty, isTrue);
      expect(AlexTimelineDay.fromResponse(null, DateTime(2026)).isEmpty, isTrue);
    });

    test('a journey continuing from the day before uses its share of the day', () {
      final entry = AlexTimelineEntry.fromJson({
        'type': 'journey',
        'started_at': '2026-12-26T23:00:00Z',
        'ended_at': '2026-12-27T01:00:00Z',
        'distance': 100.0,
        'day_distance': 50.0,
        'dominant_mode': 'driving',
        'continuation_of_date': '2026-12-26',
      }) as AlexJourneyEntry;
      expect(entry.distance, 50.0);
      expect(entry.continuesFromEarlierDay, isTrue);
    });

    test('dates are sent with the phone\'s UTC offset', () {
      final String iso = AlexDayTimelineSource.isoWithOffset(DateTime(2026, 12, 27));
      expect(iso, startsWith('2026-12-27T00:00:00'));
      expect(RegExp(r'[+-]\d\d:\d\d$').hasMatch(iso), isTrue);
      expect(DateTime.parse(iso).isAtSameMomentAs(DateTime(2026, 12, 27)), isTrue);
    });
  });

  group('AlexNowStatusRules', () {
    final DateTime now = DateTime.utc(2026, 12, 27, 12, 10);
    final day = AlexTimelineDay.fromResponse(response(), DateTime(2026, 12, 27));

    test('the last visit is ongoing if it ended recently with no journey after', () {
      expect(AlexNowStatusRules.ongoingVisit(day.entries, now)?.name, 'Some Street 5');
      expect(AlexNowStatusRules.ongoingVisit(day.entries, now.add(const Duration(minutes: 30))), isNull);
      expect(AlexNowStatusRules.ongoingVisit(day.entries.sublist(0, 2), now), isNull, reason: 'ends in a journey');
    });

    test('Wi-Fi place wins, with the stay\'s start if Dawarich has it', () {
      final status = AlexNowStatusRules.status(
        now: now,
        entries: day.entries,
        wifiPlaceName: 'Work',
        latestFix: (time: now, speedMps: 20, activity: 'IN_VEHICLE'),
      )!;
      expect(status.kind, AlexNowKind.atPlace);
      expect(status.label, 'At Work');
      expect(status.since, DateTime.utc(2026, 12, 27, 9, 52));
    });

    test('a fresh fix says how you\'re moving', () {
      final status = AlexNowStatusRules.status(
        now: now,
        entries: day.entries.sublist(0, 2),
        latestFix: (time: now.subtract(const Duration(minutes: 2)), speedMps: 1.4, activity: 'WALKING'),
      )!;
      expect(status.kind, AlexNowKind.moving);
      expect(status.label, 'Walking');
      expect(status.detail, startsWith('last fix '));
    });

    test('still after a known stay: at that place', () {
      final status = AlexNowStatusRules.status(
        now: now,
        entries: day.entries,
        latestFix: (time: now, speedMps: 0, activity: 'STILL'),
      )!;
      expect(status.label, 'At Some Street 5');
    });

    test('no fresh fix: the ongoing visit, else nothing', () {
      final old = (time: now.subtract(const Duration(hours: 1)), speedMps: 10.0, activity: null);
      expect(
        AlexNowStatusRules.status(now: now, entries: day.entries, latestFix: old)?.label,
        'At Some Street 5',
      );
      expect(AlexNowStatusRules.status(now: now, entries: const [], latestFix: old), isNull);
    });

    test('speed stands in when Android gave no activity', () {
      AlexLatestFix fix(double speed) => (time: now, speedMps: speed, activity: null);
      expect(AlexNowStatusRules.describeFix(fix(15)).$2, 'Travelling');
      expect(AlexNowStatusRules.describeFix(fix(1)).$2, 'On the move');
      expect(AlexNowStatusRules.describeFix(fix(0)).$1, AlexNowKind.still);
    });
  });
}
