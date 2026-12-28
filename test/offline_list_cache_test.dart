import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:malclient/src/core/api/mal_api_client.dart';
import 'package:malclient/src/data/repositories/list_repository.dart';

/// Simple mock Dio adapter for unit testing network + offline cache fallback.
class _FakeAdapter implements HttpClientAdapter {
  Future<ResponseBody> Function(RequestOptions options) handler;

  _FakeAdapter(this.handler);

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) =>
      handler(options);

  @override
  void close({bool force = false}) {}
}

ResponseBody _jsonResponse(Map<String, dynamic> body, {int statusCode = 200}) {
  return ResponseBody.fromString(
    jsonEncode(body),
    statusCode,
    headers: {
      Headers.contentTypeHeader: [Headers.jsonContentType],
    },
  );
}

void main() {
  late Directory tempDir;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('malclient_cache_test_');
  });

  tearDown(() async {
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  ListRepository makeRepo(_FakeAdapter adapter) {
    final client = MalApiClient(
      getAccessToken: () async => 'test-token',
      refreshToken: () async => TokenRefreshResult.authRejected,
    );
    client.dio.httpClientAdapter = adapter;
    return ListRepository(
      client,
      demo: false,
      cacheDirProvider: () async => tempDir,
      ignoreMissingClientId: true,
    );
  }

  test('animeList caches full list and falls back when offline', () async {
    var offline = false;
    final adapter = _FakeAdapter((options) async {
      if (offline) {
        throw DioException(
          requestOptions: options,
          type: DioExceptionType.connectionError,
          message: 'No network',
        );
      }
      return _jsonResponse({
        'data': [
          {
            'node': {'id': 1, 'title': 'Frieren', 'num_episodes': 28},
            'list_status': {'status': 'watching', 'score': 10, 'num_episodes_watched': 12},
          },
          {
            'node': {'id': 2, 'title': 'Steins;Gate', 'num_episodes': 24},
            'list_status': {'status': 'completed', 'score': 9, 'num_episodes_watched': 24},
          },
        ],
      });
    });

    final repo = makeRepo(adapter);

    // Online fetch populates the cache.
    final live = await repo.animeList();
    expect(live.length, 2);
    expect(live.first.anime.title, 'Frieren');

    // Go offline: full list and status-filtered list should serve from cache.
    offline = true;
    final cachedAll = await repo.animeList();
    expect(cachedAll.length, 2);
    expect(cachedAll.map((e) => e.anime.title), ['Frieren', 'Steins;Gate']);

    final cachedCompleted = await repo.animeList(status: 'completed');
    expect(cachedCompleted.length, 1);
    expect(cachedCompleted.single.anime.title, 'Steins;Gate');

    // Clearing cache removes stored data; subsequent offline fetch throws.
    await repo.clearOfflineCache();
    await expectLater(repo.animeList(), throwsA(isA<DioException>()));
  });

  test('animeList does not mask 401 auth errors with stale cache', () async {
    var unauthorized = false;
    final adapter = _FakeAdapter((options) async {
      if (unauthorized) {
        return _jsonResponse({'error': 'invalid_token'}, statusCode: 401);
      }
      return _jsonResponse({
        'data': [
          {
            'node': {'id': 1, 'title': 'Frieren', 'num_episodes': 28},
            'list_status': {'status': 'watching', 'score': 10, 'num_episodes_watched': 12},
          },
        ],
      });
    });

    final repo = makeRepo(adapter);
    await repo.animeList();

    unauthorized = true;
    await expectLater(repo.animeList(), throwsA(isA<DioException>()));
  });

  test('mangaList caches full list and falls back when offline', () async {
    var offline = false;
    final adapter = _FakeAdapter((options) async {
      if (offline) {
        throw DioException(
          requestOptions: options,
          type: DioExceptionType.connectionTimeout,
        );
      }
      return _jsonResponse({
        'data': [
          {
            'node': {'id': 10, 'title': 'Berserk', 'num_chapters': 375},
            'list_status': {'status': 'reading', 'score': 10, 'num_chapters_read': 200},
          },
        ],
      });
    });

    final repo = makeRepo(adapter);
    final live = await repo.mangaList();
    expect(live.single.manga.title, 'Berserk');

    offline = true;
    final cached = await repo.mangaList();
    expect(cached.single.manga.title, 'Berserk');
  });

  test('updateAnimeEntry and deleteAnimeEntry keep offline cache in sync',
      () async {
    var offline = false;
    final adapter = _FakeAdapter((options) async {
      if (offline) {
        throw DioException(
          requestOptions: options,
          type: DioExceptionType.connectionError,
        );
      }
      if (options.method == 'PATCH') {
        return _jsonResponse({
          'status': 'watching',
          'score': 10,
          'num_episodes_watched': 15,
        });
      }
      if (options.method == 'DELETE') {
        return _jsonResponse({});
      }
      return _jsonResponse({
        'data': [
          {
            'node': {'id': 1, 'title': 'Frieren', 'num_episodes': 28},
            'list_status': {
              'status': 'watching',
              'score': 10,
              'num_episodes_watched': 12,
            },
          },
          {
            'node': {'id': 2, 'title': 'Steins;Gate', 'num_episodes': 24},
            'list_status': {
              'status': 'completed',
              'score': 9,
              'num_episodes_watched': 24,
            },
          },
        ],
      });
    });

    final repo = makeRepo(adapter);
    await repo.animeList();

    // Update episode progress and delete the second entry while online.
    await repo.updateAnimeEntry(1, numWatchedEpisodes: 15);
    await repo.deleteAnimeEntry(2);

    // Going offline without re-fetching should reflect both mutations.
    offline = true;
    final cached = await repo.animeList();
    expect(cached.length, 1);
    expect(cached.single.anime.id, 1);
    expect(cached.single.listStatus.progress, 15);
  });

  test('MalApiClient only invokes onAuthExpired on authRejected, not transientError',
      () async {
    var expiredCount = 0;
    var refreshResult = TokenRefreshResult.transientError;
    final client = MalApiClient(
      getAccessToken: () async => 'stale-token',
      refreshToken: () async => refreshResult,
      onAuthExpired: () => expiredCount++,
    );
    client.dio.httpClientAdapter = _FakeAdapter(
      (_) async => _jsonResponse({'error': 'invalid_token'}, statusCode: 401),
    );

    // Transient refresh failure (e.g. offline/5xx) must NOT log the user out.
    await expectLater(
      client.dio.get('/users/@me/animelist'),
      throwsA(isA<DioException>()),
    );
    expect(expiredCount, 0);

    // Definitive auth rejection (400/401) MUST trigger onAuthExpired.
    refreshResult = TokenRefreshResult.authRejected;
    await expectLater(
      client.dio.get('/users/@me/animelist'),
      throwsA(isA<DioException>()),
    );
    expect(expiredCount, 1);
  });
}
