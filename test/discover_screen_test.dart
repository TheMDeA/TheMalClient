import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:malclient/src/core/providers.dart';
import 'package:malclient/src/data/models/media.dart';
import 'package:malclient/src/features/discover/discover_screen.dart';

void main() {
  testWidgets('DiscoverScreen builds with multiple TabControllers without crashing',
      (tester) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          topAnimeProvider.overrideWith((_) async => const <AnimeSummary>[]),
          topMangaProvider.overrideWith((_) async => const <MangaSummary>[]),
          seasonalAnimeProvider
              .overrideWith((_) async => const <AnimeSummary>[]),
        ],
        child: const MaterialApp(
          home: DiscoverScreen(initialTab: 'top'),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Top Anime'), findsOneWidget);
    expect(find.text('Top Manga'), findsOneWidget);
    expect(find.text('Seasonal'), findsOneWidget);
  });

  testWidgets('DiscoverScreen Seasonal tab supports stepping and season picker',
      (tester) async {
    final now = DateTime.now();
    final currentSeason = switch (now.month) {
      <= 3 => 'winter',
      <= 6 => 'spring',
      <= 9 => 'summer',
      _ => 'fall',
    };
    String labelOf(String s) => switch (s) {
          'winter' => 'Winter',
          'spring' => 'Spring',
          'summer' => 'Summer',
          'fall' => 'Fall',
          _ => s,
        };
    final currentLabel = '${labelOf(currentSeason)} ${now.year}';

    final archiveCalls = <({int year, String season})>[];

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          topAnimeProvider.overrideWith((_) async => const <AnimeSummary>[]),
          topMangaProvider.overrideWith((_) async => const <MangaSummary>[]),
          seasonalAnimeProvider.overrideWith(
            (_) async => const [
              AnimeSummary(id: 1, title: 'Current Season Show'),
            ],
          ),
          seasonalArchiveProvider.overrideWith((ref, arg) async {
            archiveCalls.add(arg);
            return [
              AnimeSummary(
                id: 2,
                title: 'Archive ${arg.season} ${arg.year}',
              ),
            ];
          }),
        ],
        child: const MaterialApp(
          home: DiscoverScreen(initialTab: 'seasonal'),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Current season chip is shown and uses seasonalAnimeProvider.
    expect(find.text(currentLabel), findsOneWidget);
    expect(find.text('Current Season Show'), findsOneWidget);
    expect(archiveCalls, isEmpty);

    // Step back one season -> triggers seasonalArchiveProvider and shows "Current" reset button.
    await tester.tap(find.byTooltip('Previous season'));
    await tester.pumpAndSettle();
    expect(archiveCalls.length, 1);
    expect(find.text('Current'), findsOneWidget);

    // Tapping the season chip opens the "Select Season" bottom sheet.
    await tester.tap(find.byType(ActionChip));
    await tester.pumpAndSettle();
    expect(find.text('Select Season'), findsOneWidget);
    expect(find.text('Spring'), findsOneWidget);
  });
}
