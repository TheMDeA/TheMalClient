/// Shared JST-aware anime broadcast & upcoming episode countdown utilities.
///
/// MAL API v2 reports `broadcast.day_of_the_week` and `broadcast.start_time`
/// in JST (UTC+9), and `start_date` as `YYYY-MM-DD` (also Japan air date).
/// All three screens (Schedule, Detail, My List) share this logic so episode
/// numbers, local broadcast days, and countdowns stay consistent.
class AiringEstimate {
  /// Number of episodes that have already aired (0 before premiere), or null
  /// when `airedFrom` is unknown/incomplete.
  final int? airedEpisodes;

  /// Upcoming episode number (1 before premiere, `aired + 1` while airing),
  /// or null when unknown or after the finale has aired.
  final int? nextEpisode;

  /// Exact local [DateTime] of the next airing episode, or null when unknown
  /// or after the finale has aired.
  final DateTime? nextAirDate;

  /// Whether the finale has already aired (when `totalEpisodes` is known).
  final bool finaleAired;

  const AiringEstimate({
    this.airedEpisodes,
    this.nextEpisode,
    this.nextAirDate,
    this.finaleAired = false,
  });

  /// Time remaining until [nextAirDate], or null if unavailable / already past.
  Duration? remainingFrom(DateTime now) {
    final next = nextAirDate;
    if (next == null) return null;
    final diff = next.difference(now);
    return diff.isNegative ? null : diff;
  }
}

class AiringCountdown {
  static const weekdays = [
    'monday',
    'tuesday',
    'wednesday',
    'thursday',
    'friday',
    'saturday',
    'sunday',
  ];

  static const _shortWeekdays = [
    'Mon',
    'Tue',
    'Wed',
    'Thu',
    'Fri',
    'Sat',
    'Sun',
  ];

  /// Parses MAL/Jikan weekday strings (`"monday"`, `"Mondays"`, etc.) to
  /// `DateTime.monday` (1) .. `DateTime.sunday` (7).
  static int? parseWeekday(String? day) {
    if (day == null || day.isEmpty) return null;
    return switch (day.trim().toLowerCase()) {
      'monday' || 'mondays' => DateTime.monday,
      'tuesday' || 'tuesdays' => DateTime.tuesday,
      'wednesday' || 'wednesdays' => DateTime.wednesday,
      'thursday' || 'thursdays' => DateTime.thursday,
      'friday' || 'fridays' => DateTime.friday,
      'saturday' || 'saturdays' => DateTime.saturday,
      'sunday' || 'sundays' => DateTime.sunday,
      _ => null,
    };
  }

  /// Parses `HH:mm` (or `HH:mm:ss`) into `(hour, minute)`.
  static (int, int)? parseTime(String? time) {
    if (time == null || time.isEmpty) return null;
    final parts = time.trim().split(':');
    if (parts.length < 2) return null;
    final h = int.tryParse(parts[0]);
    final m = int.tryParse(parts[1]);
    if (h == null || m == null || h < 0 || h > 23 || m < 0 || m > 59) {
      return null;
    }
    return (h, m);
  }

  /// Converts an anime's JST (UTC+9) broadcast day & time to the corresponding
  /// local weekday string (`"monday"`..`"sunday"`) using the current JST week
  /// so DST offsets are always accurate.
  static String? localBroadcastDay({
    required String? broadcastDay,
    String? broadcastTime,
    DateTime? now,
  }) {
    final targetWeekday = parseWeekday(broadcastDay);
    if (targetWeekday == null) return broadcastDay?.toLowerCase();
    final hm = parseTime(broadcastTime);
    if (hm == null) return weekdays[targetWeekday - 1];
    final (h, m) = hm;
    final nowJst = (now ?? DateTime.now()).toUtc().add(const Duration(hours: 9));
    final dayDelta = (targetWeekday - nowJst.weekday) % 7;
    final jstAsUtc =
        DateTime.utc(nowJst.year, nowJst.month, nowJst.day + dayDelta, h, m);
    final local = jstAsUtc.subtract(const Duration(hours: 9)).toLocal();
    return weekdays[local.weekday - 1];
  }

  /// Computes the aired episode count, upcoming episode number, and exact
  /// local [DateTime] for the next episode.
  static AiringEstimate estimate({
    required String? broadcastDay,
    String? broadcastTime,
    String? airedFrom,
    int? totalEpisodes,
    DateTime? now,
  }) {
    final refNow = now ?? DateTime.now();
    final nowUtc = refNow.toUtc();
    final jstNow = nowUtc.add(const Duration(hours: 9));
    final hm = parseTime(broadcastTime);
    final hour = hm?.$1 ?? 0;
    final minute = hm?.$2 ?? 0;
    final hasKnownTotal = totalEpisodes != null && totalEpisodes > 0;

    // 1. Try exact premiere-anchored calculation when `airedFrom` is YYYY-MM-DD.
    DateTime? premiereUtc;
    if (airedFrom != null && airedFrom.length >= 10) {
      final parsed = DateTime.tryParse(airedFrom.substring(0, 10));
      if (parsed != null) {
        premiereUtc = DateTime.utc(
          parsed.year,
          parsed.month,
          parsed.day,
          hour,
          minute,
        ).subtract(const Duration(hours: 9));
      }
    }

    if (premiereUtc != null) {
      if (nowUtc.isBefore(premiereUtc)) {
        // Upcoming premiere: Episode 1 hasn't aired yet.
        return AiringEstimate(
          airedEpisodes: 0,
          nextEpisode: 1,
          nextAirDate: premiereUtc.toLocal(),
        );
      }

      final elapsedWeeks = nowUtc.difference(premiereUtc).inDays ~/ 7;
      final aired = elapsedWeeks + 1;
      if (hasKnownTotal && aired >= totalEpisodes) {
        return AiringEstimate(
          airedEpisodes: totalEpisodes,
          nextEpisode: null,
          nextAirDate: null,
          finaleAired: true,
        );
      }

      // Compute the next broadcast datetime from the weekly broadcast day if
      // available (keeps weekday accurate even after a 1-week delay), falling
      // back to premiere + (elapsedWeeks + 1) weeks.
      final nextUtc = _nextWeeklyAirUtc(
            jstNow: jstNow,
            broadcastDay: broadcastDay,
            hour: hour,
            minute: minute,
          ) ??
          premiereUtc.add(Duration(days: (elapsedWeeks + 1) * 7));

      return AiringEstimate(
        airedEpisodes: aired,
        nextEpisode: aired + 1,
        nextAirDate: nextUtc.toLocal(),
      );
    }

    // 2. No full `airedFrom` date: fall back to weekly `broadcastDay` + time.
    final nextUtc = _nextWeeklyAirUtc(
      jstNow: jstNow,
      broadcastDay: broadcastDay,
      hour: hour,
      minute: minute,
    );
    return AiringEstimate(nextAirDate: nextUtc?.toLocal());
  }

  static DateTime? _nextWeeklyAirUtc({
    required DateTime jstNow,
    required String? broadcastDay,
    required int hour,
    required int minute,
  }) {
    final targetWeekday = parseWeekday(broadcastDay);
    if (targetWeekday == null) return null;
    var candidateJst = DateTime.utc(
      jstNow.year,
      jstNow.month,
      jstNow.day,
      hour,
      minute,
    );
    var daysAhead = (targetWeekday - candidateJst.weekday) % 7;
    if (daysAhead == 0 && !candidateJst.isAfter(jstNow)) {
      daysAhead = 7;
    }
    candidateJst = candidateJst.add(Duration(days: daysAhead));
    return candidateJst.subtract(const Duration(hours: 9));
  }

  /// Formats a duration as `"3d 4h 12m"`, `"4h 12m"`, `"12m"` (or `"12m 34s"`
  /// when [includeSeconds] is true and under 1 hour).
  static String formatDuration(Duration d, {bool includeSeconds = false}) {
    if (d.isNegative || d.inSeconds <= 0) return 'Now';
    final days = d.inDays;
    final hours = d.inHours % 24;
    final mins = d.inMinutes % 60;
    final secs = d.inSeconds % 60;
    if (days > 0) return '${days}d ${hours}h ${mins}m';
    if (hours > 0) return '${hours}h ${mins}m';
    if (includeSeconds) {
      return mins > 0 ? '${mins}m ${secs}s' : '${secs}s';
    }
    return mins > 0 ? '${mins}m' : '< 1m';
  }

  static const _shortMonths = [
    'Jan',
    'Feb',
    'Mar',
    'Apr',
    'May',
    'Jun',
    'Jul',
    'Aug',
    'Sep',
    'Oct',
    'Nov',
    'Dec',
  ];

  /// Formats a local [DateTime] as `"Fri 22:00"`.
  static String formatShortAirTime(DateTime local) {
    final day = _shortWeekdays[local.weekday - 1];
    final hh = local.hour.toString().padLeft(2, '0');
    final mm = local.minute.toString().padLeft(2, '0');
    return '$day $hh:$mm';
  }

  /// Formats a date as `"Mar 26, 2027"` (used for date-only premieres where
  /// MAL does not provide a `broadcast.start_time`).
  static String formatShortDate(DateTime date) {
    final mon = _shortMonths[date.month - 1];
    return '$mon ${date.day}, ${date.year}';
  }
}
