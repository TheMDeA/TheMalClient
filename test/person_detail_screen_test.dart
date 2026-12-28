import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:malclient/src/core/providers.dart';
import 'package:malclient/src/data/models/media.dart';
import 'package:malclient/src/features/detail/person_detail_screen.dart';

void main() {
  testWidgets('CharacterDetailScreen renders works lazily via SliverGrid',
      (tester) async {
    final works = [
      for (var i = 1; i <= 60; i++)
        CharacterAnime(malId: i, title: 'Anime $i', role: 'Main'),
    ];

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          characterDetailProvider(1).overrideWith(
            (_) async => const CharacterDetail(
              malId: 1,
              name: 'Frieren',
              favorites: 12345,
              about: 'An elven mage.',
            ),
          ),
          characterAnimeProvider(1).overrideWith((_) async => works),
        ],
        child: const MaterialApp(
          home: CharacterDetailScreen(id: 1),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Frieren'), findsOneWidget);
    expect(find.text('Animeography'), findsOneWidget);
    expect(find.byType(CustomScrollView), findsOneWidget);
    expect(find.byType(SliverGrid), findsOneWidget);
    // Lazy sliver grid should not build far off-screen items upfront.
    expect(find.text('Anime 60'), findsNothing);
  });

  testWidgets('StaffDetailScreen shows Retry button when works fail to load',
      (tester) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          staffDetailProvider(2).overrideWith(
            (_) async => const StaffDetail(
              malId: 2,
              name: 'Atsumi Tanezaki',
              favorites: 5000,
            ),
          ),
          staffAnimeProvider(2).overrideWith(
            (_) async => throw Exception('network error'),
          ),
        ],
        child: const MaterialApp(
          home: StaffDetailScreen(id: 2),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Atsumi Tanezaki'), findsOneWidget);
    expect(find.text('Could not load works.'), findsOneWidget);
    expect(find.text('Retry'), findsOneWidget);
  });
}
