import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:malclient/src/core/providers.dart';
import 'package:malclient/src/data/models/media.dart';
import 'package:malclient/src/widgets/poster_card.dart';
import 'package:malclient/src/widgets/section_widgets.dart';

const _weekdays = [
  'monday',
  'tuesday',
  'wednesday',
  'thursday',
  'friday',
  'saturday',
  'sunday',
];

String _shortDay(String day) => switch (day) {
      'monday' => 'Mon',
      'tuesday' => 'Tue',
      'wednesday' => 'Wed',
      'thursday' => 'Thu',
      'friday' => 'Fri',
      'saturday' => 'Sat',
      'sunday' => 'Sun',
      _ => day,
    };

/// Schedule tab: weekday selector + airing timeline cards with countdowns.
class ScheduleScreen extends ConsumerStatefulWidget {
  const ScheduleScreen({super.key});

  @override
  ConsumerState<ScheduleScreen> createState() => _ScheduleScreenState();
}

class _ScheduleScreenState extends ConsumerState<ScheduleScreen> {
  late String _day;
  Timer? _ticker;

  @override
  void initState() {
    super.initState();
    _day = _weekdays[DateTime.now().weekday - 1];
    // Keep the "Ep X in ..." countdowns fresh without refetching.
    _ticker = Timer.periodic(const Duration(minutes: 1), (_) {
      if (mounted && TickerMode.valuesOf(context).enabled) setState(() {});
    });
  }

  @override
  void dispose() {
    _ticker?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final seasonal = ref.watch(seasonalAnimeProvider);
    return Scaffold(
      body: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
              child: Text(
                'Airing Schedule',
                style: Theme.of(context)
                    .textTheme
                    .headlineMedium
                    ?.copyWith(fontWeight: FontWeight.bold),
              ),
            ),
            SizedBox(
              height: 60,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 16),
                itemCount: _weekdays.length,
                separatorBuilder: (_, _) => const SizedBox(width: 8),
                itemBuilder: (_, i) {
                  final d = _weekdays[i];
                  final selected = d == _day;
                  final isToday =
                      d == _weekdays[DateTime.now().weekday - 1];
                  return Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        ChoiceChip(
                          label: Text(_shortDay(d)),
                          selected: selected,
                          onSelected: (_) => setState(() => _day = d),
                        ),
                        const SizedBox(height: 3),
                        Container(
                          width: 4,
                          height: 4,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: isToday
                                ? Theme.of(context).colorScheme.primary
                                : Colors.transparent,
                          ),
                        ),
                      ],
                    ),
                  );
                },
              ),
            ),
            const SizedBox(height: 8),
            Expanded(
              child: seasonal.when(
                data: (items) {
                  final dayItems = items
                      .where((a) => _localBroadcastDay(a) == _day)
                      .toList();
                  return RefreshIndicator(
                    onRefresh: () async {
                      ref.invalidate(seasonalAnimeProvider);
                      try {
                        await ref.read(seasonalAnimeProvider.future);
                      } catch (_) {}
                    },
                    child: dayItems.isEmpty
                        ? CustomScrollView(
                            physics: const AlwaysScrollableScrollPhysics(),
                            slivers: [
                              SliverFillRemaining(
                                hasScrollBody: false,
                                child: Center(
                                  child: Text(
                                    'Nothing scheduled for ${_shortDay(_day)}.',
                                    style:
                                        Theme.of(context).textTheme.bodyLarge,
                                  ),
                                ),
                              ),
                            ],
                          )
                        : ListView.separated(
                            padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
                            itemCount: dayItems.length,
                            separatorBuilder: (_, _) =>
                                const SizedBox(height: 12),
                            itemBuilder: (_, i) =>
                                _ScheduleCard(anime: dayItems[i]),
                          ),
                  );
                },
                loading: () =>
                    const Center(child: CircularProgressIndicator()),
                error: (e, _) => AsyncSection.error(
                  error: e,
                  onRetry: () => ref.invalidate(seasonalAnimeProvider),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// Converts an anime's JST (UTC+9) broadcast day & time to the corresponding
  /// local weekday string (`monday`..`sunday`) so shows appear on the day tab
  /// matching their local countdown.
  String? _localBroadcastDay(AnimeSummary a) {
    final day = a.broadcastDay;
    if (day == null) return null;
    final targetWeekday = _weekdays.indexOf(day) + 1;
    if (targetWeekday < 1) return day;
    final time = a.broadcastTime;
    if (time == null || time.isEmpty) return day;
    final parts = time.split(':');
    final h = int.tryParse(parts[0]);
    final m = parts.length > 1 ? int.tryParse(parts[1]) : 0;
    if (h == null || m == null) return day;
    final nowJst = DateTime.now().toUtc().add(const Duration(hours: 9));
    final dayDelta = (targetWeekday - nowJst.weekday) % 7;
    final jstAsUtc =
        DateTime.utc(nowJst.year, nowJst.month, nowJst.day + dayDelta, h, m);
    final local = jstAsUtc.subtract(const Duration(hours: 9)).toLocal();
    return _weekdays[local.weekday - 1];
  }
}

class _ScheduleCard extends StatelessWidget {
  final AnimeSummary anime;

  const _ScheduleCard({required this.anime});

  /// Time until the next episode. Broadcast times are JST (UTC+9);
  /// converted to the phone's local timezone. Null when missing.
  Duration? _countdown() {
    if (anime.broadcastDay == null) return null;
    final targetWeekday = _weekdays.indexOf(anime.broadcastDay!) + 1; // Mon=1
    if (targetWeekday < 1) return null;
    final parts = (anime.broadcastTime ?? '00:00').split(':');
    final h = int.tryParse(parts[0]) ?? 0;
    final m = parts.length > 1 ? int.tryParse(parts[1]) ?? 0 : 0;

    // Work in JST, then convert to local.
    final jstNow = DateTime.now().toUtc().add(const Duration(hours: 9));
    var day = DateTime.utc(jstNow.year, jstNow.month, jstNow.day);
    final delta = (targetWeekday - jstNow.weekday) % 7;
    day = day.add(Duration(days: delta));
    var airingJst = DateTime.utc(day.year, day.month, day.day, h, m);
    if (!airingJst.isAfter(jstNow)) {
      airingJst = airingJst.add(const Duration(days: 7));
    }
    final airing = airingJst.subtract(const Duration(hours: 9)).toLocal();
    return airing.difference(DateTime.now());
  }

  /// Next episode number, estimated from start date + weekly broadcast.
  /// Null when the start date is unknown or the finale already aired.
  int? _nextEpisode() {
    final start = anime.airedFrom;
    if (start == null || start.length < 10) return null;
    try {
      final d = DateTime.parse(start.substring(0, 10));
      final parts = (anime.broadcastTime ?? '00:00').split(':');
      final h = int.tryParse(parts[0]) ?? 0;
      final m = parts.length > 1 ? int.tryParse(parts[1]) ?? 0 : 0;
      final premiereUtc = DateTime.utc(d.year, d.month, d.day, h, m)
          .subtract(const Duration(hours: 9));
      final nowUtc = DateTime.now().toUtc();
      // Before premiere airs, next episode is 1; otherwise aired = elapsed weeks + 1.
      final next = nowUtc.isBefore(premiereUtc)
          ? 1
          : nowUtc.difference(premiereUtc).inDays ~/ 7 + 2;
      final total = anime.numEpisodes;
      if (total != null && total > 0 && next > total) return null;
      return next > 0 ? next : null;
    } catch (_) {
      return null;
    }
  }

  static String _fmt(Duration d) {
    final days = d.inDays;
    final hours = d.inHours % 24;
    final mins = d.inMinutes % 60;
    if (days > 0) return '${days}d ${hours}h ${mins}m';
    if (hours > 0) return '${hours}h ${mins}m';
    return '${mins}m';
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final countdown = _countdown();
    final nextEp = _nextEpisode();

    return Card.filled(
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: () => context.push('/detail/anime/${anime.id}'),
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Row(
            children: [
              PosterImage(
                url: anime.imageUrl,
                title: anime.title,
                width: 64,
                height: 92,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      anime.title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: textTheme.titleSmall
                          ?.copyWith(fontWeight: FontWeight.w600),
                    ),
                    const SizedBox(height: 4),
                    if (anime.studio != null)
                      Text(
                        anime.studio!,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: textTheme.bodySmall?.copyWith(
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        Icon(Icons.schedule,
                            size: 14, color: scheme.primary),
                        const SizedBox(width: 4),
                        Expanded(
                          child: Text(
                            countdown != null
                                ? (nextEp != null
                                    ? 'Ep $nextEp in ${_fmt(countdown)}'
                                    : 'Ep in ${_fmt(countdown)}')
                                : (anime.broadcastTime ?? 'Time TBA'),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: textTheme.labelMedium?.copyWith(
                              color: scheme.primary,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        ScoreBadge(
                          mean: anime.mean,
                          members: anime.numListUsers,
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
