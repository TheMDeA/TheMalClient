import 'package:flutter_test/flutter_test.dart';
import 'package:malclient/src/core/utils/airing_countdown.dart';

void main() {
  group('AiringCountdown', () {
    test('upcoming premiere counts down to exact premiere time (Ep 1)', () {
      // Premiere: Friday 2026-10-09 23:00 JST = 2026-10-09 14:00 UTC.
      // Current time: 10 days earlier at 14:00 UTC.
      final now = DateTime.utc(2026, 9, 29, 14, 0);
      final est = AiringCountdown.estimate(
        broadcastDay: 'friday',
        broadcastTime: '23:00',
        airedFrom: '2026-10-09',
        totalEpisodes: 12,
        now: now,
      );
      expect(est.airedEpisodes, 0);
      expect(est.nextEpisode, 1);
      expect(est.finaleAired, isFalse);
      expect(est.remainingFrom(now), const Duration(days: 10));
    });

    test('airing day before broadcast time does not hide finale countdown', () {
      // 12-ep show premiered Friday 2026-10-09 23:00 JST (= 14:00 UTC).
      // Episode 12 (finale) airs 11 weeks later: Friday 2026-12-25 14:00 UTC.
      // At 2026-12-25 04:00 UTC (10 hours BEFORE Ep 12 airs):
      final beforeFinale = DateTime.utc(2026, 12, 25, 4, 0);
      final est = AiringCountdown.estimate(
        broadcastDay: 'friday',
        broadcastTime: '23:00',
        airedFrom: '2026-10-09',
        totalEpisodes: 12,
        now: beforeFinale,
      );
      expect(est.airedEpisodes, 11);
      expect(est.nextEpisode, 12);
      expect(est.finaleAired, isFalse);
      expect(est.remainingFrom(beforeFinale), const Duration(hours: 10));

      // 1 minute AFTER Ep 12 airs: finaleAired is true and countdown clears.
      final afterFinale = DateTime.utc(2026, 12, 25, 14, 1);
      final estAfter = AiringCountdown.estimate(
        broadcastDay: 'friday',
        broadcastTime: '23:00',
        airedFrom: '2026-10-09',
        totalEpisodes: 12,
        now: afterFinale,
      );
      expect(estAfter.airedEpisodes, 12);
      expect(estAfter.nextEpisode, isNull);
      expect(estAfter.finaleAired, isTrue);
      expect(estAfter.nextAirDate, isNull);
    });

    test('handles missing broadcastTime and plural/mixed-case broadcastDay', () {
      // Wednesday 2026-10-14 00:00 UTC = 09:00 JST.
      final now = DateTime.utc(2026, 10, 14, 0, 0);
      final est = AiringCountdown.estimate(
        broadcastDay: 'Fridays',
        broadcastTime: null,
        airedFrom: null,
        now: now,
      );
      expect(est.nextAirDate, isNotNull);
      // Friday 00:00 JST is 39 hours after Wednesday 09:00 JST.
      expect(est.remainingFrom(now), const Duration(hours: 39));
    });

    test('formatDuration formats days, hours, minutes, and optional seconds', () {
      expect(
        AiringCountdown.formatDuration(const Duration(days: 2, hours: 3, minutes: 5)),
        '2d 3h 5m',
      );
      expect(
        AiringCountdown.formatDuration(const Duration(hours: 4, minutes: 12)),
        '4h 12m',
      );
      expect(
        AiringCountdown.formatDuration(const Duration(minutes: 12, seconds: 34)),
        '12m',
      );
      expect(
        AiringCountdown.formatDuration(
          const Duration(minutes: 12, seconds: 34),
          includeSeconds: true,
        ),
        '12m 34s',
      );
      expect(
        AiringCountdown.formatDuration(const Duration(seconds: 40)),
        '< 1m',
      );
      expect(
        AiringCountdown.formatDuration(
          const Duration(seconds: 40),
          includeSeconds: true,
        ),
        '40s',
      );
    });
  });
}
