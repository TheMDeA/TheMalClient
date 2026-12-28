import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:malclient/src/core/api/mal_api_client.dart';
import 'package:malclient/src/core/theme/app_theme.dart';
import 'package:malclient/src/data/models/media.dart';
import 'package:malclient/src/data/repositories/auth_repository.dart';
import 'package:malclient/src/data/repositories/tenrai_repository.dart';
import 'package:malclient/src/data/repositories/list_repository.dart';
import 'package:malclient/src/data/repositories/media_repository.dart';
import 'package:malclient/src/features/detail/title_detail.dart';
import 'package:shared_preferences/shared_preferences.dart';

// ---------- platform services ----------

/// Overridden in main() with the real instance.
final sharedPrefsProvider = Provider<SharedPreferences>(
  (_) => throw UnimplementedError('sharedPrefsProvider not initialized'),
);

final secureStorageProvider = Provider<FlutterSecureStorage>(
  (_) => const FlutterSecureStorage(),
);

// ---------- auth ----------

enum AuthStatus { unknown, loggedOut, demo, authenticated }

class AuthState {
  final AuthStatus status;
  final MalUser? user;

  /// True right after a fresh OAuth login — shows the welcome confirmation
  /// page once, then cleared.
  final bool freshLogin;

  const AuthState(this.status, [this.user, this.freshLogin = false]);

  bool get isDemo => status == AuthStatus.demo;
  bool get isAuthenticated => status == AuthStatus.authenticated;
  bool get isLoggedIn => isDemo || isAuthenticated;
}

final authRepositoryProvider = Provider<AuthRepository>((ref) {
  return AuthRepository(
    ref.watch(secureStorageProvider),
    ref.watch(sharedPrefsProvider),
  );
});

final authControllerProvider =
    AsyncNotifierProvider<AuthController, AuthState>(AuthController.new);

class AuthController extends AsyncNotifier<AuthState> {
  @override
  Future<AuthState> build() async {
    final repo = ref.watch(authRepositoryProvider);
    if (await repo.isDemoMode()) {
      return const AuthState(AuthStatus.demo);
    }
    if (await repo.hasTokens()) {
      try {
        final user = await ref.read(mediaRepositoryProvider).myUser();
        return AuthState(AuthStatus.authenticated, user);
      } on DioException catch (e) {
        final code = e.response?.statusCode;
        if (code == 401 || code == 403) {
          // Tokens invalid and refresh failed -> fall through to logged out.
          await repo.logout();
        } else {
          // Transient offline/network/5xx error: keep the session alive
          // instead of wiping stored OAuth tokens.
          return const AuthState(AuthStatus.authenticated);
        }
      } catch (_) {
        // Unknown non-auth error (e.g., offline socket exception): keep tokens.
        return const AuthState(AuthStatus.authenticated);
      }
    }
    return const AuthState(AuthStatus.loggedOut);
  }

  Future<void> continueAsDemo() async {
    final repo = ref.read(authRepositoryProvider);
    await repo.setDemoMode(true);
    _invalidateRepos();
    state = const AsyncData(AuthState(AuthStatus.demo));
  }

  /// Called when the `malclient://oauth?code=...` redirect is captured.
  Future<void> completeOAuth(String code, {String? state}) async {
    this.state = const AsyncLoading();
    try {
      final repo = ref.read(authRepositoryProvider);
      await repo.exchangeCode(code, state: state);
      _invalidateRepos();
      final user = await ref.read(mediaRepositoryProvider).myUser();
      this.state = AsyncData(AuthState(AuthStatus.authenticated, user, true));
    } catch (e, st) {
      this.state = AsyncError(e, st);
    }
  }

  /// Clears the one-time welcome flag after the confirmation page is done.
  Future<void> dismissWelcome() async {
    final current = state.value;
    if (current != null && current.freshLogin) {
      state = AsyncData(AuthState(current.status, current.user));
    }
  }

  Future<void> logout() async {
    await ref.read(listRepositoryProvider).clearOfflineCache();
    await ref.read(authRepositoryProvider).logout();
    _invalidateRepos();
    state = const AsyncData(AuthState(AuthStatus.loggedOut));
  }

  void _invalidateRepos() {
    ref.invalidate(mediaRepositoryProvider);
    ref.invalidate(listRepositoryProvider);
    ref.invalidate(tenraiRepositoryProvider);
    ref.invalidate(myAnimeListProvider);
    ref.invalidate(myMangaListProvider);
  }
}

// ---------- api + repositories ----------

final malApiClientProvider = Provider<MalApiClient>((ref) {
  final repo = ref.watch(authRepositoryProvider);
  void handleExpired() => ref.read(authControllerProvider.notifier).logout();
  return MalApiClient(
    getAccessToken: () => repo.getValidAccessToken(onAuthExpired: handleExpired),
    refreshToken: repo.refresh,
    onAuthExpired: handleExpired,
  );
});

final mediaRepositoryProvider = Provider<MediaRepository>((ref) {
  // Demo mode is a plain shared-preferences flag (synchronous read);
  // AuthController invalidates this provider whenever it changes.
  final demo = ref.watch(sharedPrefsProvider).getBool('demo_mode') ?? false;
  return MediaRepository(ref.watch(malApiClientProvider), demo: demo);
});

class OfflineListMode extends Notifier<bool> {
  @override
  bool build() => false;

  void setOffline(bool value) {
    if (state != value) state = value;
  }
}

/// True when My List is currently displaying locally cached offline data.
final offlineListModeProvider =
    NotifierProvider<OfflineListMode, bool>(OfflineListMode.new);

final listRepositoryProvider = Provider<ListRepository>((ref) {
  final demo = ref.watch(sharedPrefsProvider).getBool('demo_mode') ?? false;
  return ListRepository(
    ref.watch(malApiClientProvider),
    demo: demo,
    onOfflineModeChanged: (offline) =>
        ref.read(offlineListModeProvider.notifier).setOffline(offline),
  );
});

final tenraiRepositoryProvider = Provider<TenraiRepository>((ref) {
  final demo = ref.watch(sharedPrefsProvider).getBool('demo_mode') ?? false;
  return TenraiRepository(demo: demo);
});

// ---------- theme ----------

/// Theme mode options: auto (follow system), light, dark, and black
/// (AMOLED pure-black dark).
enum AppThemeMode { auto, light, dark, black }

extension AppThemeModeX on AppThemeMode {
  String get label => switch (this) {
        AppThemeMode.auto => 'Auto',
        AppThemeMode.light => 'Light',
        AppThemeMode.dark => 'Dark',
        AppThemeMode.black => 'Black',
      };

  ThemeMode get flutterMode => switch (this) {
        AppThemeMode.light => ThemeMode.light,
        AppThemeMode.dark || AppThemeMode.black => ThemeMode.dark,
        AppThemeMode.auto => ThemeMode.system,
      };

  bool get amoled => this == AppThemeMode.black;
}

final themeModeProvider =
    NotifierProvider<ThemeModeNotifier, AppThemeMode>(ThemeModeNotifier.new);

class ThemeModeNotifier extends Notifier<AppThemeMode> {
  static const _key = 'theme_mode';

  @override
  AppThemeMode build() {
    // Migrates the old ThemeMode keys ('system' -> auto).
    final raw = ref.watch(sharedPrefsProvider).getString(_key);
    return switch (raw) {
      'light' => AppThemeMode.light,
      'dark' => AppThemeMode.dark,
      'black' => AppThemeMode.black,
      _ => AppThemeMode.auto,
    };
  }

  Future<void> set(AppThemeMode mode) async {
    state = mode;
    await ref.read(sharedPrefsProvider).setString(_key, mode.name);
  }
}

final accentProvider =
    NotifierProvider<AccentNotifier, AppAccent>(AccentNotifier.new);

class AccentNotifier extends Notifier<AppAccent> {
  static const _key = 'accent';

  @override
  AppAccent build() {
    final raw = ref.watch(sharedPrefsProvider).getString(_key);
    return AppAccent.values.asNameMap()[raw] ?? AppAccent.ember;
  }

  Future<void> set(AppAccent accent) async {
    state = accent;
    await ref.read(sharedPrefsProvider).setString(_key, accent.name);
  }
}

/// Material You dynamic colors: when on (and the device supports it),
/// the system wallpaper colors replace the accent presets entirely.
final dynamicColorProvider =
    NotifierProvider<DynamicColorNotifier, bool>(DynamicColorNotifier.new);

class DynamicColorNotifier extends Notifier<bool> {
  static const _key = 'dynamic_color';

  @override
  bool build() =>
      ref.watch(sharedPrefsProvider).getBool(_key) ?? false;

  Future<void> set(bool value) async {
    state = value;
    await ref.read(sharedPrefsProvider).setBool(_key, value);
  }
}

/// Whether the device actually provides dynamic color schemes (Android 12+).
/// Written by the [DynamicColorBuilder] in main.dart; the settings UI uses
/// it to enable/disable the toggle.
final dynamicColorAvailableProvider =
    NotifierProvider<DynamicColorAvailableNotifier, bool>(
        DynamicColorAvailableNotifier.new);

class DynamicColorAvailableNotifier extends Notifier<bool> {
  @override
  bool build() => false;

  set available(bool value) => state = value;
}

/// App font: 'system' for the default, otherwise a Google Fonts family name.
final appFontProvider =
    NotifierProvider<AppFontNotifier, String>(AppFontNotifier.new);

class AppFontNotifier extends Notifier<String> {
  static const _key = 'app_font';

  /// Fonts offered in the picker (Google Fonts family names).
  static const options = ['Inter', 'Nunito', 'Poppins', 'Rubik', 'Lora'];

  @override
  String build() =>
      ref.watch(sharedPrefsProvider).getString(_key) ?? 'system';

  Future<void> set(String font) async {
    state = font;
    await ref.read(sharedPrefsProvider).setString(_key, font);
  }
}

/// Start/end date auto-setters for list entries.
///
/// When enabled, saving an entry with a given status automatically stamps
/// the start/finish date with today. If [allowOverride] is on, a manually
/// chosen date is never overwritten — the auto-setter only fills empty dates.
class DateAutoSet {
  final bool startOnAdd;
  final bool startOnWatching;
  final bool endOnCompleted;
  final bool endOnDropped;
  final bool allowOverride;

  const DateAutoSet({
    this.startOnAdd = false,
    this.startOnWatching = false,
    this.endOnCompleted = false,
    this.endOnDropped = false,
    this.allowOverride = false,
  });

  DateAutoSet copyWith({
    bool? startOnAdd,
    bool? startOnWatching,
    bool? endOnCompleted,
    bool? endOnDropped,
    bool? allowOverride,
  }) =>
      DateAutoSet(
        startOnAdd: startOnAdd ?? this.startOnAdd,
        startOnWatching: startOnWatching ?? this.startOnWatching,
        endOnCompleted: endOnCompleted ?? this.endOnCompleted,
        endOnDropped: endOnDropped ?? this.endOnDropped,
        allowOverride: allowOverride ?? this.allowOverride,
      );
}

final dateAutoSetProvider =
    NotifierProvider<DateAutoSetNotifier, DateAutoSet>(
        DateAutoSetNotifier.new);

class DateAutoSetNotifier extends Notifier<DateAutoSet> {
  static const _p = 'date_auto_';

  @override
  DateAutoSet build() {
    final prefs = ref.watch(sharedPrefsProvider);
    return DateAutoSet(
      startOnAdd: prefs.getBool('${_p}start_on_add') ?? false,
      startOnWatching: prefs.getBool('${_p}start_on_watching') ?? false,
      endOnCompleted: prefs.getBool('${_p}end_on_completed') ?? false,
      endOnDropped: prefs.getBool('${_p}end_on_dropped') ?? false,
      allowOverride: prefs.getBool('${_p}allow_override') ?? false,
    );
  }

  Future<void> _set(String key, bool value,
      DateAutoSet Function(DateAutoSet) apply) async {
    state = apply(state);
    await ref.read(sharedPrefsProvider).setBool('$_p$key', value);
  }

  Future<void> setStartOnAdd(bool v) =>
      _set('start_on_add', v, (s) => s.copyWith(startOnAdd: v));
  Future<void> setStartOnWatching(bool v) => _set(
      'start_on_watching', v, (s) => s.copyWith(startOnWatching: v));
  Future<void> setEndOnCompleted(bool v) =>
      _set('end_on_completed', v, (s) => s.copyWith(endOnCompleted: v));
  Future<void> setEndOnDropped(bool v) =>
      _set('end_on_dropped', v, (s) => s.copyWith(endOnDropped: v));
  Future<void> setAllowOverride(bool v) =>
      _set('allow_override', v, (s) => s.copyWith(allowOverride: v));
}

// ---------- feature data ----------

/// Default tabs for the My List screen (Settings → List Preferences).
/// A null default means "last opened".
class ListTabDefaults {
  /// 'anime' | 'manga' | null (last opened section).
  final String? kind;

  /// AnimeListStatuses value, 'all', or null (last opened chip).
  final String? animeStatus;

  /// MangaListStatuses value, 'all', or null (last opened chip).
  final String? mangaStatus;

  const ListTabDefaults({
    this.kind,
    this.animeStatus,
    this.mangaStatus,
  });
}

final listTabDefaultsProvider =
    NotifierProvider<ListTabDefaultsNotifier, ListTabDefaults>(
        ListTabDefaultsNotifier.new);

class ListTabDefaultsNotifier extends Notifier<ListTabDefaults> {
  static const _p = 'list_tab_';

  @override
  ListTabDefaults build() {
    final prefs = ref.watch(sharedPrefsProvider);
    return ListTabDefaults(
      kind: prefs.getString('${_p}default_kind'),
      animeStatus: prefs.getString('${_p}default_anime'),
      mangaStatus: prefs.getString('${_p}default_manga'),
    );
  }

  Future<void> _save(String key, String? value, ListTabDefaults next) async {
    state = next;
    final prefs = ref.read(sharedPrefsProvider);
    if (value == null) {
      await prefs.remove('$_p$key');
    } else {
      await prefs.setString('$_p$key', value);
    }
  }

  Future<void> setKind(String? v) => _save(
        'default_kind',
        v,
        ListTabDefaults(
          kind: v,
          animeStatus: state.animeStatus,
          mangaStatus: state.mangaStatus,
        ),
      );

  Future<void> setAnimeStatus(String? v) => _save(
        'default_anime',
        v,
        ListTabDefaults(
          kind: state.kind,
          animeStatus: v,
          mangaStatus: state.mangaStatus,
        ),
      );

  Future<void> setMangaStatus(String? v) => _save(
        'default_manga',
        v,
        ListTabDefaults(
          kind: state.kind,
          animeStatus: state.animeStatus,
          mangaStatus: v,
        ),
      );

  /// Last-opened tracking: a "None" default falls back to these.
  String lastKind() =>
      ref.read(sharedPrefsProvider).getString('${_p}last_kind') ?? 'anime';

  String? lastAnimeStatus() =>
      ref.read(sharedPrefsProvider).getString('${_p}last_anime');

  String? lastMangaStatus() =>
      ref.read(sharedPrefsProvider).getString('${_p}last_manga');

  Future<void> recordKind(ListKind kind) => ref
      .read(sharedPrefsProvider)
      .setString('${_p}last_kind', kind.name);

  Future<void> recordStatus(ListKind kind, String? status) async {
    final prefs = ref.read(sharedPrefsProvider);
    final key = kind == ListKind.anime ? '${_p}last_anime' : '${_p}last_manga';
    if (status == null) {
      await prefs.remove(key);
    } else {
      await prefs.setString(key, status);
    }
  }
}

final seasonalAnimeProvider = FutureProvider<List<AnimeSummary>>((ref) {
  return ref.watch(mediaRepositoryProvider).seasonalAnime();
});

final topAnimeProvider = FutureProvider<List<AnimeSummary>>((ref) {
  return ref.watch(mediaRepositoryProvider).topAnime();
});

final topMangaProvider = FutureProvider<List<MangaSummary>>((ref) {
  return ref.watch(mediaRepositoryProvider).topManga();
});

/// Seasonal anime archive for any `(year, season)` pair (Discover season picker).
final seasonalArchiveProvider = FutureProvider.autoDispose
    .family<List<AnimeSummary>, ({int year, String season})>((ref, args) {
  return ref.watch(mediaRepositoryProvider).seasonalAnime(
        year: args.year,
        season: args.season,
      );
});

final homeNewsProvider = FutureProvider<List<NewsItem>>((ref) {
  return ref.watch(tenraiRepositoryProvider).homeNews();
});

/// Full news feed for the News screen.
final newsProvider = FutureProvider<List<NewsItem>>((ref) {
  return ref.watch(tenraiRepositoryProvider).allNews();
});

/// Characters for an anime (Jikan).
final animeCharactersProvider =
    FutureProvider.autoDispose.family<List<AnimeCharacter>, int>((ref, id) {
  return ref.watch(tenraiRepositoryProvider).animeCharacters(id);
});

/// Staff for an anime (Jikan).
final animeStaffProvider =
    FutureProvider.autoDispose.family<List<AnimeStaff>, int>((ref, id) {
  return ref.watch(tenraiRepositoryProvider).animeStaff(id);
});

/// Aggregate statistics for an anime (Jikan).
final animeStatisticsProvider =
    FutureProvider.autoDispose.family<AnimeStatistics?, int>((ref, id) {
  return ref.watch(tenraiRepositoryProvider).animeStatistics(id);
});

/// Aggregate statistics for a manga (Jikan).
final mangaStatisticsProvider =
    FutureProvider.autoDispose.family<AnimeStatistics?, int>((ref, id) {
  return ref.watch(tenraiRepositoryProvider).mangaStatistics(id);
});

/// Reviews for a manga (Tenrai).
final mangaReviewsProvider =
    FutureProvider.autoDispose.family<List<Review>, int>((ref, id) {
  return ref.watch(tenraiRepositoryProvider).mangaReviews(id);
});

/// Anime/manga detail by MAL id (manga reuses the anime layout).
/// Carries `my_list_status`, so the detail pill reads from here.
final animeDetailProvider =
    FutureProvider.autoDispose.family<AnimeDetail, int>((ref, id) {
  return ref.watch(mediaRepositoryProvider).animeDetail(id);
});

/// Manga detail by MAL id. Carries `my_list_status` for the detail pill.
final mangaDetailProvider =
    FutureProvider.autoDispose.family<MangaDetail, int>((ref, id) {
  return ref.watch(mediaRepositoryProvider).mangaDetail(id);
});

/// Normalized title detail for the detail page, from either endpoint.
final titleDetailProvider =
    FutureProvider.autoDispose.family<TitleDetail, ({int id, ListKind kind})>((
      ref,
      args,
    ) async {
  if (args.kind == ListKind.anime) {
    return TitleDetail.fromAnime(
      await ref.watch(animeDetailProvider(args.id).future),
    );
  }
  return TitleDetail.fromManga(
    await ref.watch(mangaDetailProvider(args.id).future),
  );
});

/// Characters for a manga (Jikan).
final mangaCharactersProvider =
    FutureProvider.autoDispose.family<List<AnimeCharacter>, int>((ref, id) {
  return ref.watch(tenraiRepositoryProvider).mangaCharacters(id);
});

/// Pictures for an anime or manga (Tenrai).
final animePicturesProvider =
    FutureProvider.autoDispose.family<List<String>, ({int id, bool isAnime})>(
        (ref, args) {
  return ref.watch(tenraiRepositoryProvider).pictures(
        args.id,
        isAnime: args.isAnime,
      );
});

/// Full character details (Tenrai).
final characterDetailProvider =
    FutureProvider.autoDispose.family<CharacterDetail?, int>((ref, id) {
  return ref.watch(tenraiRepositoryProvider).characterDetail(id);
});

/// Anime a character appears in (Tenrai).
final characterAnimeProvider =
    FutureProvider.autoDispose.family<List<CharacterAnime>, int>((ref, id) {
  return ref.watch(tenraiRepositoryProvider).characterAnime(id);
});

/// Full staff/person details (Tenrai).
final staffDetailProvider =
    FutureProvider.autoDispose.family<StaffDetail?, int>((ref, id) {
  return ref.watch(tenraiRepositoryProvider).staffDetail(id);
});

/// Anime a staff member worked on (Tenrai).
final staffAnimeProvider =
    FutureProvider.autoDispose.family<List<StaffAnime>, int>((ref, id) {
  return ref.watch(tenraiRepositoryProvider).staffAnime(id);
});

/// Date auto-setters applied when the stepper flips an entry's status,
/// mirroring the edit sheet's save path: starting to watch/read fills the
/// start date, completing fills the finish date — per Settings.
({String? startDate, String? finishDate}) _autoFlipDates(
  Ref ref, {
  required String newStatus,
  required String watchingStatus,
  String? currentStart,
  String? currentFinish,
}) {
  final autoSet = ref.read(dateAutoSetProvider);
  final now = DateTime.now();
  final today =
      '${now.year}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}';
  String? autoDate(String? existing) {
    if (autoSet.allowOverride && existing != null && existing.isNotEmpty) {
      return existing;
    }
    return today;
  }
  return (
    startDate: (newStatus == watchingStatus && autoSet.startOnWatching)
        ? autoDate(currentStart)
        : null,
    finishDate: (newStatus == 'completed' && autoSet.endOnCompleted)
        ? autoDate(currentFinish)
        : null,
  );
}

/// My anime list, fetched once (all statuses); the My List screen filters
/// by status locally so chip taps never refetch from the server.
/// Progress steppers patch entries optimistically via [stepProgress].
class MyAnimeList extends AsyncNotifier<List<AnimeListEntry>> {
  final Map<int, Future<void>> _inFlight = {};
  final Map<int, int> _opSeq = {};
  final Map<int, AnimeListEntry> _confirmedSnapshot = {};

  @override
  Future<List<AnimeListEntry>> build() {
    _inFlight.clear();
    _opSeq.clear();
    _confirmedSnapshot.clear();
    return ref.watch(listRepositoryProvider).animeList();
  }

  /// Optimistically sets one entry's progress, persists in the background,
  /// and rolls the cached list back if the request fails.
  ///
  /// Stepping an episode up while the entry is "Plan to Watch" also flips
  /// the status to "Watching" in the same request. Reaching the final
  /// episode flips it to "Completed" instead.
  Future<bool> stepProgress(int id, int next) async {
    final prev = state;
    final current = switch (prev) {
      AsyncData(:final value) =>
        value.where((e) => e.anime.id == id).firstOrNull,
      _ => null,
    };
    if (current != null) {
      _confirmedSnapshot.putIfAbsent(id, () => current);
    }
    final total = current?.anime.numEpisodes;
    final capped = (total != null && total > 0)
        ? next.clamp(0, total)
        : (next < 0 ? 0 : next);
    final isIncrement = capped > (current?.listStatus.progress ?? 0);
    final startWatching = current != null &&
        isIncrement &&
        current.listStatus.status == AnimeListStatuses.planToWatch;
    // Reaching the final episode completes the entry — this takes
    // precedence over the Plan to Watch flip.
    final finishWatching = current != null &&
        total != null &&
        total > 0 &&
        capped >= total &&
        current.listStatus.status != AnimeListStatuses.completed;
    final newStatus = finishWatching
        ? AnimeListStatuses.completed
        : (startWatching ? AnimeListStatuses.watching : null);
    // Fill start/finish dates per Settings when the status flips.
    String? autoStart, autoFinish;
    if (newStatus != null && current != null) {
      final dates = _autoFlipDates(
        ref,
        newStatus: newStatus,
        watchingStatus: AnimeListStatuses.watching,
        currentStart: current.listStatus.startDate,
        currentFinish: current.listStatus.finishDate,
      );
      autoStart = dates.startDate;
      autoFinish = dates.finishDate;
    }
    state = prev.whenData(
      (items) => [
        for (final item in items)
          if (item.anime.id == id)
            AnimeListEntry(
              anime: item.anime,
              listStatus: item.listStatus.copyWith(
                progress: capped,
                status: newStatus ?? item.listStatus.status,
                startDate: autoStart,
                finishDate: autoFinish,
              ),
            )
          else
            item,
      ],
    );

    final seq = (_opSeq[id] ?? 0) + 1;
    _opSeq[id] = seq;
    final previous = _inFlight[id] ?? Future<void>.value();
    final op = previous.catchError((_) {}).then((_) async {
      // If a newer tap superseded this queued request, skip the intermediate
      // PATCH so the latest tap sends the final progress in order.
      if (_opSeq[id] != seq) return true;
      try {
        await ref.read(listRepositoryProvider).updateAnimeEntry(
              id,
              numWatchedEpisodes: capped,
              status: newStatus,
              startDate: autoStart,
              finishDate: autoFinish,
            );
        if (_opSeq[id] == seq) {
          _confirmedSnapshot.remove(id);
          // The detail page caches my_list_status for its pill — drop it so
          // the pill is fresh when the entry is opened from My List.
          ref.invalidate(animeDetailProvider(id));
        }
        return true;
      } catch (_) {
        if (_opSeq[id] == seq) {
          final rollback = _confirmedSnapshot.remove(id) ?? current;
          if (rollback != null) {
            state = state.whenData(
              (items) => [
                for (final item in items)
                  if (item.anime.id == id) rollback else item,
              ],
            );
          }
        }
        return false;
      }
    });
    final tracked = op.then((_) {});
    _inFlight[id] = tracked;
    tracked.whenComplete(() {
      if (identical(_inFlight[id], tracked)) {
        _inFlight.remove(id);
      }
    });
    return op;
  }
}

final myAnimeListProvider =
    AsyncNotifierProvider<MyAnimeList, List<AnimeListEntry>>(MyAnimeList.new);

/// My manga list — same shape as [MyAnimeList].
class MyMangaList extends AsyncNotifier<List<MangaListEntry>> {
  final Map<int, Future<void>> _inFlight = {};
  final Map<int, int> _opSeq = {};
  final Map<int, MangaListEntry> _confirmedSnapshot = {};

  @override
  Future<List<MangaListEntry>> build() {
    _inFlight.clear();
    _opSeq.clear();
    _confirmedSnapshot.clear();
    return ref.watch(listRepositoryProvider).mangaList();
  }

  /// Same as [MyAnimeList.stepProgress], plus the "Plan to Read" →
  /// "Reading" flip on chapter increments. Reaching the final chapter flips
  /// the status to "Completed".
  Future<bool> stepProgress(int id, int next) async {
    final prev = state;
    final current = switch (prev) {
      AsyncData(:final value) =>
        value.where((e) => e.manga.id == id).firstOrNull,
      _ => null,
    };
    if (current != null) {
      _confirmedSnapshot.putIfAbsent(id, () => current);
    }
    final total = current?.manga.numChapters;
    final capped = (total != null && total > 0)
        ? next.clamp(0, total)
        : (next < 0 ? 0 : next);
    final isIncrement = capped > (current?.listStatus.progress ?? 0);
    final startReading = current != null &&
        isIncrement &&
        current.listStatus.status == MangaListStatuses.planToRead;
    // Reaching the final chapter completes the entry — this takes
    // precedence over the Plan to Read flip.
    final finishReading = current != null &&
        total != null &&
        total > 0 &&
        capped >= total &&
        current.listStatus.status != MangaListStatuses.completed;
    final newStatus = finishReading
        ? MangaListStatuses.completed
        : (startReading ? MangaListStatuses.reading : null);
    // Fill start/finish dates per Settings when the status flips.
    String? autoStart, autoFinish;
    if (newStatus != null && current != null) {
      final dates = _autoFlipDates(
        ref,
        newStatus: newStatus,
        watchingStatus: MangaListStatuses.reading,
        currentStart: current.listStatus.startDate,
        currentFinish: current.listStatus.finishDate,
      );
      autoStart = dates.startDate;
      autoFinish = dates.finishDate;
    }
    state = prev.whenData(
      (items) => [
        for (final item in items)
          if (item.manga.id == id)
            MangaListEntry(
              manga: item.manga,
              listStatus: item.listStatus.copyWith(
                progress: capped,
                status: newStatus ?? item.listStatus.status,
                startDate: autoStart,
                finishDate: autoFinish,
              ),
            )
          else
            item,
      ],
    );

    final seq = (_opSeq[id] ?? 0) + 1;
    _opSeq[id] = seq;
    final previous = _inFlight[id] ?? Future<void>.value();
    final op = previous.catchError((_) {}).then((_) async {
      if (_opSeq[id] != seq) return true;
      try {
        await ref.read(listRepositoryProvider).updateMangaEntry(
              id,
              numReadChapters: capped,
              status: newStatus,
              startDate: autoStart,
              finishDate: autoFinish,
            );
        if (_opSeq[id] == seq) {
          _confirmedSnapshot.remove(id);
          // The detail page caches my_list_status for its pill — drop it so
          // the pill is fresh when the entry is opened from My List.
          ref.invalidate(mangaDetailProvider(id));
        }
        return true;
      } catch (_) {
        if (_opSeq[id] == seq) {
          final rollback = _confirmedSnapshot.remove(id) ?? current;
          if (rollback != null) {
            state = state.whenData(
              (items) => [
                for (final item in items)
                  if (item.manga.id == id) rollback else item,
              ],
            );
          }
        }
        return false;
      }
    });
    final tracked = op.then((_) {});
    _inFlight[id] = tracked;
    tracked.whenComplete(() {
      if (identical(_inFlight[id], tracked)) {
        _inFlight.remove(id);
      }
    });
    return op;
  }
}

final myMangaListProvider =
    AsyncNotifierProvider<MyMangaList, List<MangaListEntry>>(MyMangaList.new);

/// Refreshes only the edited list provider (anime or manga).
void invalidateMyList(WidgetRef ref, ListKind kind) {
  if (kind == ListKind.anime) {
    ref.invalidate(myAnimeListProvider);
  } else {
    ref.invalidate(myMangaListProvider);
  }
}

/// Refreshes both list providers after an edit.
void invalidateMyLists(WidgetRef ref) {
  ref.invalidate(myAnimeListProvider);
  ref.invalidate(myMangaListProvider);
}
