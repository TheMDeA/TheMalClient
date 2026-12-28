import 'package:flutter_test/flutter_test.dart';
import 'package:malclient/src/data/models/media.dart';

void main() {
  group('Media models', () {
    test('StaffDetail.fromJikan handles empty and short birthday strings', () {
      final empty = StaffDetail.fromJikan({
        'mal_id': 1,
        'name': 'Test Person',
        'birthday': '',
      });
      expect(empty.birthday, isNull);

      final short = StaffDetail.fromJikan({
        'mal_id': 2,
        'name': 'Short Date',
        'birthday': '1990',
      });
      expect(short.birthday, '1990');

      final iso = StaffDetail.fromJikan({
        'mal_id': 3,
        'name': 'Full Date',
        'birthday': '1990-05-12T00:00:00+00:00',
      });
      expect(iso.birthday, '1990-05-12');
    });

    test('AnimeDetail.fromMal preserves numScoringUsers and alt titles', () {
      final detail = AnimeDetail.fromMal({
        'id': 52991,
        'title': 'Sousou no Frieren',
        'num_list_users': 1000000,
        'num_scoring_users': 550000,
        'alternative_titles': {
          'synonyms': ['Frieren'],
          'en': "Frieren: Beyond Journey's End",
          'ja': '葬送のフリーレン',
        },
      });
      expect(detail.numScoringUsers, 550000);
      expect(detail.titleEn, "Frieren: Beyond Journey's End");
      expect(detail.titleJa, '葬送のフリーレン');
      expect(detail.synonyms, ['Frieren']);
    });
  });
}
