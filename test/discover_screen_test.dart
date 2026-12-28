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
}
