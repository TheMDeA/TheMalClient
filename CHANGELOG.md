# Changelog

All notable changes to MALClient (Flutter rewrite) are documented here.

## [1.3.7] - 2026-12-28
- Detail: tapping the anime/manga title copies the currently displayed title (`TI`/`EN`/`JA`) to the clipboard with haptic feedback and a SnackBar confirmation
- Detail: tapping the cover banner opens a full-screen zoomable image viewer (`InteractiveViewer` with pinch-to-zoom and tap/button close)
- UI/UX: fixed 2-line poster titles colliding with the row below on Discover (`childAspectRatio: 0.54` on poster & skeleton grids, tighter genre strip height)
- UI/UX: improved Detail banner framing (`Alignment(0, -0.35)`) and bottom gradient scrim fading smoothly into the surface color for crisp title contrast over bright artwork
- UI/UX: fixed `Episodes: 0` → `—`, `TV (0 eps)` → `TV`, and `Movie (1 eps)` → `Movie (1 ep)`; removed the 52dp left offset on Detail's scrollable `TabBar` (`TabAlignment.start`); widened `Statistics` percentage column to `102dp` single-line; showed premiere dates (`Premieres Mar 26, 2027`) when `broadcastTime` is missing; styled empty synopses cleanly

## [1.3.6] - 2026-12-28
- Fixed upcoming episode countdowns across Airing Schedule, Detail, and My List via a shared JST-aware `AiringCountdown` utility
- Fixed `TickerMode.valuesOf(context)` being called inside `Timer.periodic` callbacks in `ScheduleScreen` and `MyListScreen` (now tracked in `didChangeDependencies()`), restoring live countdown updates
- Fixed airing-day off-by-one episode estimates and premature finale hiding before the broadcast time, fixed My List showing the already-aired episode instead of the upcoming one, and enabled countdowns for `not_yet_aired` anime premieres on Detail
- Fixed Airing Schedule showing `finished_airing` seasonal anime with blank `"Ep in ..."` labels (finished shows are now filtered out, and missing episode numbers fall back to `"Next ep in ..."`)
- Updated Detail countdown chip to tick every second (showing live seconds under 1 hour) and added unit tests in `test/airing_countdown_test.dart` (21 / 21 tests passing)

## [1.3.5] - 2026-12-28
- Offline List Cache: anime and manga lists are persisted atomically to local JSON (encoded/decoded off the UI isolate via `Isolate.run`), automatically served when offline with an "Offline — showing cached list" banner + Retry action, kept in sync on edits/deletes, and cleared on logout
- Seasonal Archive & Season Picker: added `<` / `>` season steppers, a tappable "Select Season" bottom sheet (`1970`–next year, responsive grid), and a quick "Current" reset button on Discover's Seasonal tab with a 12-season in-memory cache
- Performance: converted `PersonDetailScreen` works grids to lazy `CustomScrollView` + `SliverGrid.builder` (with Retry on error + scrollable error body), made `DiscoverScreen` poster grids lazy, gated 1-minute countdown timers on tab visibility (`TickerMode.valuesOf`), cached OAuth tokens in memory, pre-flattened `HistoryScreen` rows for O(1) indexing, shared a single `SkeletonPulseHost` on My List loading, bounded profile & review avatar decode sizes, and added kind-scoped list invalidation
- Reliability & Bug Fixes: distinguished transient network/5xx errors from definitive 400/401 OAuth rejections during token refresh (no more accidental logout/cache wipe on network hiccups), serialized per-entry `stepProgress` mutations to prevent race conditions and stale rollbacks, fixed DST broadcast day/time conversion on Schedule & Detail, added missing `start_date`/`end_date` to manga fields, supported Jikan v4 `List` score distributions in `AnimeStatistics`, made `_reviewsProvider` `autoDispose`, guarded `DetailScreen` back/search navigation, and only stamped `lastUpdateCheck` after successful update checks
- UI/UX Polish: added direct numeric progress input, editable Manga Volumes (`numReadVolumes`), Start/Finish date Clear buttons, and inline error banners in `_EditEntrySheet`; expanded `_StepButton`, `_circleButton`, and `_languagePill` touch targets with `Semantics`; hid empty `Rating: —` card on Manga More Info; added immediate `onSubmitted` search, keyboard-dismiss-on-drag, and search error Retry on Discover
- Testing: expanded automated test suite to 17 passing tests covering offline list caching, OAuth refresh handling, seasonal picker, `PersonDetailScreen` lazy grid, and Jikan v4 statistics

## [1.3.3] - 2026-12-28
- News articles on Home now open in the in-app browser (Chrome Custom Tabs), and added `CustomTabsService` + `https` `<queries>` in `AndroidManifest.xml` for reliable in-app browsing on Android 11+
- Performance: shared a single pulsing `AnimationController` across `Skeleton` placeholders using `BoxDecoration.color` instead of `Opacity` layers, and disposed `CurvedAnimation`s cleanly
- Performance: added device-pixel-ratio `memCacheWidth`/`memCacheHeight` to `PosterImage`, converted all 15 detail/character/staff/search `.family` providers to `autoDispose`, sorted search genre cache keys, and eliminated scroll lag on `Entrance` animations
- Performance: optimized `_ParallaxHeader` (`child` reuse, skip `Opacity` when opaque), hoisted `_maxScore` in `_StatisticsSection`, parsed `alternative_titles` once per item, added `ListFilterState` value equality, added a 30s inactivity timeout + throttled progress updates for APK downloads, and enabled Android release R8 minification & resource shrinking
- UI/UX: fixed layout overflows on `_MoreInfoTab` (2-column rows), `_StatisticsSection`, `showEditEntrySheet` (Dates & Priority), `PosterCard` badges (Score bottom-left, Rank top-right), `PosterRail` (font-scale aware), `_ScheduleCard`, and `LoginScreen` (scrollable + demo button busy guard)
- UI/UX: reserved bottom FAB padding across all 7 `DetailScreen` tabs, unified My List stepper order (`[-]` left, `[+]` right), improved `SetupScreen` when opened from Settings (AppBar + Done button + `canPop()` guard), and enabled tap-triggered info tooltips in the filter sheet
- Maintenance & Testing: removed unused `crypto` dependency and added unit/widget tests for `DiscoverScreen`, `ListFilterState`, and media models

## [1.3.2] - 2026-12-28
- Reliability: opening the app offline no longer logs you out or wipes stored OAuth tokens (only explicit 401/403 auth failures trigger logout)
- Fixed Tenrai repository returning fake demo reviews/news on network errors in production, deduplicated news by URL, and batched news fetches to avoid rate-limit bursts
- Android security & stability: disabled `android:allowBackup` (prevents `flutter_secure_storage` Keystore crashes after reinstall), scoped `FileProvider` and APK downloads to `cache/updates/`, validated canonical `.apk` paths, and handled missing unknown-sources settings activity
- Fixed `Detail` screen: stopped showing next-episode countdown after the finale has aired, showed both Related and Recommendations sections, added expandable "Read more" reviews with cached avatars + error retry, and restored `numScoringUsers`
- Fixed `PersonDetail` screen: removed duplicate Hero tags on works grids and made "About" truncation safe for emoji/surrogate characters
- Fixed `My List`: scoped filter badge and Reset to the active tab, sorted missing popularity/start dates to the end, awaited pull-to-refresh + made empty states refreshable, dismissed keyboard on scroll, fixed manga status badges (`CR`/`PTR`), and fixed broken editor labels (`Episodes Watched`/`Chapters Read`, `Rewatching`/`Rereading`, `Times Rewatched`/`Times Reread`)
- Fixed `Schedule` screen: fixed off-by-one episode numbers on airing days and made empty days pull-to-refreshable
- Fixed `Discover` screen: applied genre chips to the Top Manga tab and made empty grids pull-to-refreshable
- Fixed `History` screen: fixed DST day-grouping bug, fixed `"1 hour ago"` grammar, awaited pull-to-refresh, and made empty state refreshable
- Fixed `News` screen: awaited pull-to-refresh, made empty state refreshable, and added URL validation + error SnackBar
- Fixed `Profile` & `Welcome` screens: switched avatars to cached images with error fallbacks, added logout confirmation + error retry on Profile, and made Welcome scrollable
- Fixed `About` & `UpdateSheet`: cached installed version instead of flashing `1.2.3`, displayed update errors inline inside the sheet, and prevented dismissing mid-download
- Fixed `GoRouter` / listenable disposal and rejected non-positive IDs (`<= 0`) in deep links

## [1.3.1] - 2026-12-28
- Security: moved MAL OAuth client credentials out of source control to build-time `--dart-define` secrets and added OAuth2 `state` CSRF verification
- Fixed `Discover` screen crash caused by using `SingleTickerProviderStateMixin` with two `TabController`s, fixed deep links on revisit (`?tab=...`, `?focusSearch=true`), and fixed the Seasonal tab retry button
- Fixed poster dominant-color tint extraction on detail pages (decoding now runs on the root isolate with pure-Dart histogram calculation in `compute()`)
- Fixed My List truncation at 200 entries by paginating MAL anime and manga lists up to 1,000 items per page
- Fixed My List editor: disposed `TextEditingController` properly, fixed the off-by-one that hid the final episode/chapter pill, closed the missing parenthesis on list rows, hid Remove on new entries, added delete confirmation and in-flight loading guards, and refreshed detail pages after save/delete
- Fixed My List stepper race conditions, anime/manga ID collisions, negative progress clamping, and per-entry rollback on failure
- Fixed concurrent OAuth token refresh races with single-flight deduplication and automatic session expiry handling on failed 401 refreshes
- Fixed OAuth cancellation SnackBar crash and cancelled the deep-link stream subscription on dispose
- Fixed in-app updater: preserved active `.apk.part` files for resumable downloads, verified download completeness before caching, enforced HTTPS GitHub release hosts, sanitized version filenames, and added a missing `mounted` check
- Fixed JST-to-local weekday rollover on Airing Schedule and Detail More Info, and guarded short date strings against `RangeError` crashes
- Fixed Home screen: made news cards tappable, fixed Suggested Anime retry, and awaited refresh futures
- Fixed Setup font picker calling `ref.watch` inside a bottom sheet builder, and removed dead `jikan_repository.dart`

## [1.3.0] - 2026-10-14
- List Preferences: choose default tabs for the My List screen (anime/manga section, anime status, manga status); 'None' falls back to the last opened tab
- Fixed the detail-page airing countdown not showing aired/next episode info when MAL reports an unknown episode total
- The stepper's status flips now also apply the date auto-setters (start date on Watching, finish date on Completed)
- The stepper now asks for confirmation before auto-completing an entry at its final episode/chapter
- Fixed manga detail pages (they fetched the anime endpoint and showed the wrong title): dedicated manga detail with authors, chapters/volumes, manga characters/reviews/statistics
- Reaching the final episode/chapter now flips the entry to Completed automatically; progress can no longer exceed the known total (also capped in the edit sheet)
- Fixed pull-to-refresh on the detail page (it never triggered: NestedScrollView only overscrolls its inner tab lists, which the default indicator predicate ignores)
- My List stepper now also refreshes the detail page cache, so the status pill is never stale when opening an entry
- Stepping an episode/chapter up on a "Plan to Watch" / "Plan to Read" entry now flips it to "Watching" / "Reading" automatically

## [1.2.8] - 2026-10-14
- Removed the countdown bounce animation in My List (the airing countdown now updates silently)
- Material You dynamic colors: optional system wallpaper colors (Android 12+) in Theme Settings, replacing the accent presets when on
- Performance batch: News screen loads ~5x faster (parallel requests instead of 12 sequential with delays)
- My List no longer runs a timer per row — one shared ticker, countdowns now minute-precision
- Search waits until you stop typing (400ms debounce) and only queries the visible Anime/Manga tab
- My List status chips filter instantly (list fetched once, filtered locally)
- Episode/chapter stepper updates instantly with no reload flash, rolls back if the update fails
- Malformed deep links redirect home instead of crashing
- Detail gallery, fullscreen viewer, and banner now use the disk image cache (less data, less memory)
- Poster color extraction moved off the UI thread

## [1.2.7] - 2026-10-14

- Detail banner now glows with the poster's dominant color
- Detail pages have a full-width banner header again (poster cover with title overlay), keeping all info: score, rank, popularity, episodes, format, aired date, studios, members
- Fixed the accent picker checkmark being invisible on light accent colors
- List status colors (Watching, Completed…) now adapt to light/dark theme
- Removed the duplicate theme-mode picker from the theme setup screen
- System navigation bar now matches the app theme
- App background now takes a subtle tint of the chosen accent color

## [1.2.6] - 2026-10-13

- Fixed score badges on Discover posters being unreadable (dark text on dark background)
- Detail list-entry button now shows your status and episode progress ("Watching • 12/64")
- Detail page refreshes itself right after you save a list entry (no more stale status pill)

## [1.2.5] - 2026-10-13

- New character pages: photo, about bio, favorites, and a tappable animeography grid
- New staff pages: photo, biography, birthday, and a works grid with their positions
- Character and staff cards are now tappable (they did nothing before)
- Removed dead "coming soon" buttons on Home (notifications bell, Categories/Genres chips)
- Media tab gallery now works for manga too
- Fixed About dialog crediting Jikan instead of Tenrai
- Settings → Storage now actually clears the cached posters (it showed a fake confirmation before)
- Character/staff photos now fly into their detail pages (Hero transition)
- Bottom-nav tabs fade in softly when switching
- Detail bookmark button now shows the correct 'Edit list entry' state
- About screen uses the kitsune logo and shows the real version
- Profile supports pull-to-refresh
- Schedule marks today's weekday and its countdowns tick every minute
- Fixed the fullscreen picture viewer leaking memory on every open
- Removed the duplicate About entry from Profile (About now lives only in Settings)
- About → What's new now shows the real release notes from GitHub (cached 24h)

## [1.2.4] - 2026-10-13

- App renamed to MyAL (new name, same fox)
- Detail airing countdown now shows the latest aired and upcoming episode ("Ep 2 aired • Ep 3 Fri 22:00 • in 3d 1h 14m")
- Schedule rows now show the upcoming episode number ("Ep 3 in 5d 2h 35m")
- "Open in MyAnimeList" and "Share" buttons in the detail menu now work
- Media tab is now a real picture gallery (fullscreen viewer with pinch-to-zoom)
- Pull-to-refresh on Discover, Schedule, and Detail
- Fixed schedule countdowns drifting by the timezone gap (MAL broadcast times are JST)
- Fixed episode numbers never appearing on the detail page (start date was dropped from the detail data)

## [1.2.3] - 2026-10-13

- Detail header redesigned: poster with title language switcher (TI/EN/JA), bookmark and info buttons, plus an info panel (rank, score, format, aired, popularity, studios, members)
- My List search: filter your list by title as you type
- Posters now animate into the detail page (Hero transition)
- Haptic feedback on episode steppers, filter chips, and the Anime/Manga toggle
- Skeleton loading placeholders in My List and Discover
- Staggered entrance animations on lists, grids, and rails
- New page transitions (fade + slide) for detail, settings, news, and history
- Parallax collapsing header on the detail page
- Airing countdowns pulse gently each second
- Fixed profile statistics showing 0 entries/days and manga stats always empty
- Fixed profile picture not loading from MyAnimeList
- Fixed TI/EN/JA title switcher not changing the title (alt titles were dropped)
- Fixed countdown chip overlapping the tab bar
- Characters, Staff, Reviews, News, and Statistics now use the Tenrai API (Jikan's public API was discontinued)

## [1.2.2] - 2026-10-13

- New More Info tab: detailed metadata cards (media, episodes, status, premiered, aired dates, source, broadcast in your timezone, duration, rating, synonyms, alternative titles, studios, genres)
- My List rows redesigned: MAL score with list users, color-coded status badge, your score, live airing countdown, media info with genres
- Airing chip shows current episode and live countdown to the next episode, in your phone's timezone
- Synopsis tab cleaned up — detailed info moved to the More Info tab
- Fixed broadcast times showing wrong hours (timezone conversion) and countdowns not appearing
- Characters/Staff tabs: added User-Agent for Jikan requests and clearer error messages with retry
- Fixed Characters/Staff tabs showing empty lists on network errors — errors now surface with a retry button, plus automatic retry on rate limits

## [1.2.1] - 2026-10-13

- Settings restructured into a DailyAL-style menu with sub-screens (Theme Settings, List Preferences, About)
- In-app updater: check for updates manually or auto-check daily, download and install new versions without leaving the app
- Related tab now shows relation type badges (Sequel, Prequel, Side Story, etc.)

## [1.1.0] - 2026-10-13

**My List**
- Full list entry editor: status/progress/score pills, rewatch & reread controls, start/end dates, priority, tags, and comments
- Sort / Filter / Display panel: sort by title, list score, start date, updated date, popularity, list users, scoring users, or MAL score; filter by type, airing status, age rating, and include/exclude genres; compact row display option
- Automatic date setters: auto-fill start date when adding or starting an entry, end date when completing or dropping (configurable in Settings → List dates)

**Details**
- Characters tab with voice actors, Staff tab (anime)
- Statistics section: status distribution and score breakdown charts
- Related anime/manga and reviews

**Discover & Search**
- Advanced search filters: type, status, age rating, and genres
- Full official MAL genre/theme/demographic taxonomy (70 items)

**More**
- News browser with full article list
- History view: recently updated entries grouped by date
- Fixed blank posters in grids

## [1.0.3] - 2026-10-13

- Fixed MyAnimeList login: PKCE code challenge now uses `plain` instead of S256, matching MAL's API specification

## [1.0.2] - 2026-10-13

- Fixed MyAnimeList login: token exchange now handles MAL's strict redirect-URI check and client authentication (client secret, with automatic fallback)
- New kitsune launcher icon, also shown on the login screen
- Login errors now show MAL's actual reason instead of a generic message

## [1.0.1] - 2026-10-13

- Log in with MyAnimeList (OAuth2 PKCE) in an in-app browser — no more external browser jump
- "Logged in as" confirmation page after signing in
- New "Select a Theme" setup page: 12 accent colors, auto/light/dark/black (AMOLED) theme modes, font picker
- Theme setup also available anytime from Settings
- Fixed: OAuth redirect no longer lands on an error page; login reliably reaches Home
- Vector launcher icon (no missing-image build issues)

## [1.0.0] - 2026-10-13

A from-scratch rewrite of MALClient in Flutter.

- New warm dark theme (tan/peach accent) with light mode, 3 accent options
- Bottom navigation: Home, Discover, Schedule, My List, Profile
- Home: news rail, seasonal anime rail with score badges, suggested rail
- Discover: search with live results, genre filters, Top Anime / Top Manga / Seasonal
- Schedule: weekly airing calendar with episode countdowns
- My List: anime/manga lists, status filters, episode steppers, full edit sheet
- Title details: synopsis, media, related, reviews, add-to-list
- Profile stats and settings
- Log in with MyAnimeList (OAuth2); demo mode included for trying the UI
