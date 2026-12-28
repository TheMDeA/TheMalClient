import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:malclient/src/core/api/mal_api_client.dart';
import 'package:malclient/src/core/config.dart';
import 'package:malclient/src/core/demo/demo_data.dart';
import 'package:malclient/src/data/models/media.dart';
import 'package:path_provider/path_provider.dart';

/// The user's own anime/manga lists: read + update.
///
/// Source: MAL API v2 when authenticated (with local JSON cache fallback when
/// offline), otherwise an in-memory copy of the demo data (edits apply to the
/// session only).
class ListRepository {
  final MalApiClient _client;
  final bool _demo;
  final bool _ignoreMissingClientId;
  final Future<Directory> Function() _cacheDirProvider;
  final void Function(bool offline)? _onOfflineModeChanged;

  static const _kAnimeCache = 'offline_animelist_v1.json';
  static const _kMangaCache = 'offline_mangalist_v1.json';

  /// In-memory demo lists (so the stepper / edit sheet work in demo mode).
  final List<AnimeListEntry> _demoAnime = List.of(DemoData.myAnimeList);
  final List<MangaListEntry> _demoManga = List.of(DemoData.myMangaList);

  ListRepository(
    this._client, {
    required bool demo,
    Future<Directory> Function()? cacheDirProvider,
    void Function(bool offline)? onOfflineModeChanged,
    @visibleForTesting bool ignoreMissingClientId = false,
  })  : _demo = demo,
        _ignoreMissingClientId = ignoreMissingClientId,
        _onOfflineModeChanged = onOfflineModeChanged,
        _cacheDirProvider = cacheDirProvider ?? getApplicationSupportDirectory;

  bool get isDemo => _demo || (!_ignoreMissingClientId && !hasRealClientId);

  Future<File> _cacheFile(String fileName) async {
    final dir = await _cacheDirProvider();
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    return File('${dir.path}/$fileName');
  }

  Future<void> _writeCache(
    String fileName,
    List<Map<String, dynamic>> rawEntries,
  ) async {
    try {
      final file = await _cacheFile(fileName);
      final encoded = await Isolate.run(() => jsonEncode(rawEntries));
      final tmp = File(
        '${file.path}.${DateTime.now().microsecondsSinceEpoch}.tmp',
      );
      await tmp.writeAsString(encoded);
      await tmp.rename(file.path);
    } catch (_) {
      // Caching is best-effort; never fail a live fetch due to disk I/O.
    }
  }

  Future<void> _patchCachedEntry(
    String fileName,
    int id,
    Map<String, dynamic> statusPatch,
  ) async {
    final entries = await _readCache(fileName);
    if (entries == null) return;
    var changed = false;
    for (var i = 0; i < entries.length; i++) {
      final node = entries[i]['node'];
      if (node is Map && (node['id'] as num?)?.toInt() == id) {
        final existing = entries[i]['list_status'];
        final merged = <String, dynamic>{
          if (existing is Map<String, dynamic>) ...existing,
          ...statusPatch,
          'updated_at': DateTime.now().toUtc().toIso8601String(),
        };
        entries[i] = {...entries[i], 'list_status': merged};
        changed = true;
        break;
      }
    }
    if (changed) {
      await _writeCache(fileName, entries);
    }
  }

  Future<void> _removeCachedEntry(String fileName, int id) async {
    final entries = await _readCache(fileName);
    if (entries == null) return;
    final before = entries.length;
    entries.removeWhere((e) {
      final node = e['node'];
      return node is Map && (node['id'] as num?)?.toInt() == id;
    });
    if (entries.length != before) {
      await _writeCache(fileName, entries);
    }
  }

  Future<List<Map<String, dynamic>>?> _readCache(String fileName) async {
    try {
      final file = await _cacheFile(fileName);
      if (!await file.exists()) return null;
      final raw = await file.readAsString();
      final decoded = await Isolate.run(() => jsonDecode(raw));
      if (decoded is! List) return null;
      return [
        for (final e in decoded)
          if (e is Map<String, dynamic>) e,
      ];
    } catch (_) {
      return null;
    }
  }

  /// Removes locally cached offline anime & manga lists (called on logout).
  Future<void> clearOfflineCache() async {
    _onOfflineModeChanged?.call(false);
    for (final name in const [_kAnimeCache, _kMangaCache]) {
      try {
        final file = await _cacheFile(name);
        if (await file.exists()) await file.delete();
      } catch (_) {}
    }
  }

  static bool _isAuthError(Object e) =>
      e is DioException &&
      (e.response?.statusCode == 401 || e.response?.statusCode == 403);

  Future<List<AnimeListEntry>> animeList({String? status}) async {
    if (isDemo) {
      if (status == null) return List.of(_demoAnime);
      return _demoAnime.where((e) => e.listStatus.status == status).toList();
    }
    try {
      final rawEntries = <Map<String, dynamic>>[];
      final entries = <AnimeListEntry>[];
      String? nextUrl;
      var first = true;
      while (first || (nextUrl != null && nextUrl.isNotEmpty)) {
        final res = first
            ? await _client.dio.get(
                '/users/@me/animelist',
                queryParameters: {
                  'fields':
                      'list_status,media_type,status,genres,mean,rank,popularity,num_list_users,num_scoring_users,rating,num_episodes,start_date,broadcast',
                  'limit': 1000,
                  'status': ?status,
                  'sort': 'list_updated_at',
                },
              )
            : await _client.dio.getUri(Uri.parse(nextUrl!));
        first = false;
        final data = res.data;
        if (data is! Map<String, dynamic> || data['data'] is! List) break;
        for (final e in data['data'] as List) {
          if (e is Map<String, dynamic>) {
            rawEntries.add(e);
            entries.add(AnimeListEntry.fromMal(e));
          }
        }
        final paging = data['paging'];
        nextUrl = paging is Map ? paging['next'] as String? : null;
      }
      _onOfflineModeChanged?.call(false);
      if (status == null) {
        await _writeCache(_kAnimeCache, rawEntries);
      }
      return entries;
    } catch (e) {
      if (_isAuthError(e)) rethrow;
      final cached = await _readCache(_kAnimeCache);
      if (cached != null) {
        _onOfflineModeChanged?.call(true);
        final entries = [for (final m in cached) AnimeListEntry.fromMal(m)];
        if (status == null) return entries;
        return entries.where((x) => x.listStatus.status == status).toList();
      }
      rethrow;
    }
  }

  Future<List<MangaListEntry>> mangaList({String? status}) async {
    if (isDemo) {
      if (status == null) return List.of(_demoManga);
      return _demoManga.where((e) => e.listStatus.status == status).toList();
    }
    try {
      final rawEntries = <Map<String, dynamic>>[];
      final entries = <MangaListEntry>[];
      String? nextUrl;
      var first = true;
      while (first || (nextUrl != null && nextUrl.isNotEmpty)) {
        final res = first
            ? await _client.dio.get(
                '/users/@me/mangalist',
                queryParameters: {
                  'fields':
                      'list_status,media_type,status,genres,mean,rank,popularity,num_list_users,num_scoring_users,num_chapters,num_volumes,start_date',
                  'limit': 1000,
                  'status': ?status,
                  'sort': 'list_updated_at',
                },
              )
            : await _client.dio.getUri(Uri.parse(nextUrl!));
        first = false;
        final data = res.data;
        if (data is! Map<String, dynamic> || data['data'] is! List) break;
        for (final e in data['data'] as List) {
          if (e is Map<String, dynamic>) {
            rawEntries.add(e);
            entries.add(MangaListEntry.fromMal(e));
          }
        }
        final paging = data['paging'];
        nextUrl = paging is Map ? paging['next'] as String? : null;
      }
      _onOfflineModeChanged?.call(false);
      if (status == null) {
        await _writeCache(_kMangaCache, rawEntries);
      }
      return entries;
    } catch (e) {
      if (_isAuthError(e)) rethrow;
      final cached = await _readCache(_kMangaCache);
      if (cached != null) {
        _onOfflineModeChanged?.call(true);
        final entries = [for (final m in cached) MangaListEntry.fromMal(m)];
        if (status == null) return entries;
        return entries.where((x) => x.listStatus.status == status).toList();
      }
      rethrow;
    }
  }

  /// Creates or updates the user's status for an anime entry.
  Future<void> updateAnimeEntry(
    int id, {
    String? status,
    int? score,
    int? numWatchedEpisodes,
    bool? isRewatching,
    int? numTimesRewatched,
    int? rewatchValue,
    int? priority,
    String? comments,
    String? startDate,
    String? finishDate,
  }) async {
    if (isDemo) {
      final i = _demoAnime.indexWhere((e) => e.anime.id == id);
      if (i == -1) return;
      final cur = _demoAnime[i].listStatus;
      _demoAnime[i] = AnimeListEntry(
        anime: _demoAnime[i].anime,
        listStatus: cur.copyWith(
          status: status,
          score: score,
          progress: numWatchedEpisodes,
          isRewatching: isRewatching,
          timesRewatched: numTimesRewatched,
          rewatchValue: rewatchValue,
          priority: priority,
          comments: comments,
          startDate: startDate,
          finishDate: finishDate,
        ),
      );
      return;
    }
    final data = <String, dynamic>{};
    if (status != null) data['status'] = status;
    if (score != null) data['score'] = score;
    if (numWatchedEpisodes != null) {
      data['num_watched_episodes'] = numWatchedEpisodes;
    }
    if (isRewatching != null) data['is_rewatching'] = isRewatching;
    if (numTimesRewatched != null) {
      data['num_times_rewatched'] = numTimesRewatched;
    }
    if (rewatchValue != null) data['rewatch_value'] = rewatchValue;
    if (priority != null) data['priority'] = priority;
    if (comments != null) data['comments'] = comments;
    if (startDate != null) data['start_date'] = startDate;
    if (finishDate != null) data['finish_date'] = finishDate;
    final res = await _client.dio.patch(
      '/anime/$id/my_list_status',
      data: data,
      options: Options(contentType: Headers.formUrlEncodedContentType),
    );
    final patch = res.data is Map<String, dynamic>
        ? Map<String, dynamic>.from(res.data as Map<String, dynamic>)
        : <String, dynamic>{
            ...data,
            if (numWatchedEpisodes != null)
              'num_episodes_watched': numWatchedEpisodes,
          };
    await _patchCachedEntry(_kAnimeCache, id, patch);
  }

  /// Creates or updates the user's status for a manga entry.
  Future<void> updateMangaEntry(
    int id, {
    String? status,
    int? score,
    int? numReadChapters,
    int? numReadVolumes,
    bool? isRereading,
    int? numTimesReread,
    int? rereadValue,
    int? priority,
    String? comments,
    String? startDate,
    String? finishDate,
  }) async {
    if (isDemo) {
      final i = _demoManga.indexWhere((e) => e.manga.id == id);
      if (i == -1) return;
      final cur = _demoManga[i].listStatus;
      _demoManga[i] = MangaListEntry(
        manga: _demoManga[i].manga,
        listStatus: cur.copyWith(
          status: status,
          score: score,
          progress: numReadChapters,
          progressVolumes: numReadVolumes,
          isRewatching: isRereading,
          timesRewatched: numTimesReread,
          rewatchValue: rereadValue,
          priority: priority,
          comments: comments,
          startDate: startDate,
          finishDate: finishDate,
        ),
      );
      return;
    }
    final data = <String, dynamic>{};
    if (status != null) data['status'] = status;
    if (score != null) data['score'] = score;
    if (numReadChapters != null) data['num_chapters_read'] = numReadChapters;
    if (numReadVolumes != null) data['num_volumes_read'] = numReadVolumes;
    if (isRereading != null) data['is_rereading'] = isRereading;
    if (numTimesReread != null) data['num_times_reread'] = numTimesReread;
    if (rereadValue != null) data['reread_value'] = rereadValue;
    if (priority != null) data['priority'] = priority;
    if (comments != null) data['comments'] = comments;
    if (startDate != null) data['start_date'] = startDate;
    if (finishDate != null) data['finish_date'] = finishDate;
    final res = await _client.dio.patch(
      '/manga/$id/my_list_status',
      data: data,
      options: Options(contentType: Headers.formUrlEncodedContentType),
    );
    final patch = res.data is Map<String, dynamic>
        ? Map<String, dynamic>.from(res.data as Map<String, dynamic>)
        : data;
    await _patchCachedEntry(_kMangaCache, id, patch);
  }

  Future<void> deleteAnimeEntry(int id) async {
    if (isDemo) {
      _demoAnime.removeWhere((e) => e.anime.id == id);
      return;
    }
    await _client.dio.delete('/anime/$id/my_list_status');
    await _removeCachedEntry(_kAnimeCache, id);
  }

  Future<void> deleteMangaEntry(int id) async {
    if (isDemo) {
      _demoManga.removeWhere((e) => e.manga.id == id);
      return;
    }
    await _client.dio.delete('/manga/$id/my_list_status');
    await _removeCachedEntry(_kMangaCache, id);
  }
}
