import 'package:flutter_test/flutter_test.dart';
import 'package:malclient/src/features/mylist/list_filter.dart';

void main() {
  group('ListFilterState', () {
    test('value equality and hashCode ignore set order', () {
      const a = ListFilterState(
        sortBy: 'score',
        sortDesc: false,
        genresInclude: {'Action', 'Drama'},
      );
      const b = ListFilterState(
        sortBy: 'score',
        sortDesc: false,
        genresInclude: {'Drama', 'Action'},
      );
      expect(a, equals(b));
      expect(a.hashCode, equals(b.hashCode));
    });

    test('hasActiveFiltersFor scopes to active media kind', () {
      const state = ListFilterState(animeTypes: {'tv'});
      expect(state.hasActiveFiltersFor(isAnime: true), isTrue);
      expect(state.hasActiveFiltersFor(isAnime: false), isFalse);
    });

    test('resetFor clears only the active tab and preserves compactRows', () {
      const state = ListFilterState(
        sortBy: 'score',
        sortDesc: false,
        animeTypes: {'tv'},
        mangaTypes: {'manga'},
        compactRows: true,
      );
      final resetAnime = state.resetFor(isAnime: true);
      expect(resetAnime.animeTypes, isEmpty);
      expect(resetAnime.mangaTypes, {'manga'});
      expect(resetAnime.compactRows, isTrue);
      expect(resetAnime.isDefaultSort, isTrue);
    });

    test('toJson / fromJson roundtrip preserves all fields', () {
      const original = ListFilterState(
        sortBy: 'popularity',
        sortDesc: false,
        animeTypes: {'tv', 'movie'},
        animeStatuses: {'currently_airing'},
        ratings: {'pg_13'},
        genresInclude: {'Action'},
        genresExclude: {'Horror'},
        mangaTypes: {'manga'},
        mangaStatuses: {'finished'},
        compactRows: true,
      );
      final restored = ListFilterState.fromJson(original.toJson());
      expect(restored, equals(original));
    });
  });
}
