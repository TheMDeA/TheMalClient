import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:malclient/src/core/providers.dart';
import 'package:malclient/src/core/utils/airing_countdown.dart';
import 'package:malclient/src/data/models/media.dart';
import 'package:malclient/src/widgets/poster_card.dart';
import 'package:malclient/src/widgets/section_widgets.dart';

const _weekdays = AiringCountdown.weekdays;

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
  bool _tickersEnabled = true;

  @override
  void initState() {
    super.initState();
    _day = _weekdays[DateTime.now().weekday - 1];
    // Keep the "Ep X in ..." countdowns fresh without refetching.
    _ticker = Timer.periodic(const Duration(seconds: 30), (_) {
      if (mounted && _tickersEnabled) setState(() {});
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _tickersEnabled = TickerMode.valuesOf(context).enabled;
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
                      .where((a) =>
                          a.status != 'finished_airing' &&
                          _localBroadcastDay(a) == _day)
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

  String? _localBroadcastDay(AnimeSummary a) =>
      AiringCountdown.localBroadcastDay(
        broadcastDay: a.broadcastDay,
        broadcastTime: a.broadcastTime,
      );
}

class _ScheduleCard extends StatelessWidget {
  final AnimeSummary anime;

  const _ScheduleCard({required this.anime});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final est = AiringCountdown.estimate(
      broadcastDay: anime.broadcastDay,
      broadcastTime: anime.broadcastTime,
      airedFrom: anime.airedFrom,
      totalEpisodes: anime.numEpisodes,
    );
    final countdown = est.remainingFrom(DateTime.now());
    final nextEp = est.nextEpisode;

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
                                    ? 'Ep $nextEp in ${AiringCountdown.formatDuration(countdown)}'
                                    : 'Next ep in ${AiringCountdown.formatDuration(countdown)}')
                                : (est.finaleAired && est.airedEpisodes != null
                                    ? 'Ep ${est.airedEpisodes} aired'
                                    : (anime.broadcastTime ?? 'Time TBA')),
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
