import 'dart:async';
import 'dart:ui' as ui;

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_cache_manager/flutter_cache_manager.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:share_plus/share_plus.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:malclient/src/core/providers.dart';
import 'package:malclient/src/core/theme/app_theme.dart';
import 'package:malclient/src/core/utils/airing_countdown.dart';
import 'package:malclient/src/data/models/media.dart';
import 'package:malclient/src/features/detail/title_detail.dart';
import 'package:malclient/src/features/mylist/mylist_screen.dart';
import 'package:malclient/src/widgets/poster_card.dart';
import 'package:malclient/src/widgets/entrance.dart';

/// Title detail screen: banner header, score row, countdown chip,
/// M3 TabBar (Synopsis | Media | Related | Reviews), add-to-list FAB.
class DetailScreen extends ConsumerStatefulWidget {
  final ListKind kind;
  final int id;

  const DetailScreen({super.key, required this.kind, required this.id});

  @override
  ConsumerState<DetailScreen> createState() => _DetailScreenState();
}

class _DetailScreenState extends ConsumerState<DetailScreen> {
  @override
  Widget build(BuildContext context) {
    final detail =
        ref.watch(titleDetailProvider((id: widget.id, kind: widget.kind)));
    return detail.when(
      data: (d) => _DetailBody(detail: d, kind: widget.kind),
      loading: () => Scaffold(
        appBar: AppBar(),
        body: const Center(child: CircularProgressIndicator()),
      ),
      error: (e, _) => Scaffold(
        appBar: AppBar(),
        body: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.cloud_off_outlined, size: 40),
              const SizedBox(height: 8),
              Text('Could not load details.\n$e', textAlign: TextAlign.center),
              const SizedBox(height: 12),
              FilledButton(
                onPressed: () => ref.invalidate(
                    titleDetailProvider((id: widget.id, kind: widget.kind))),
                child: const Text('Retry'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Dominant poster color used to tint the detail banner scrim. Null when
/// the poster is missing or the palette can't be extracted. Keyed by image
/// URL so it never re-runs on rebuilds. Reads through the shared disk
/// cache (populated by the banner's [CachedNetworkImage]) and does the
/// decode + quantization on a background isolate, so opening a detail page
/// never drops frames on the UI thread.
final _posterTintProvider =
    FutureProvider.family<Color?, String>((ref, url) async {
  try {
    final file = await DefaultCacheManager()
        .getSingleFile(url)
        .timeout(const Duration(seconds: 10));
    final bytes = await file.readAsBytes();
    final codec = await ui.instantiateImageCodec(bytes, targetWidth: 120);
    ByteData? byteData;
    try {
      final frame = await codec.getNextFrame();
      try {
        byteData = await frame.image.toByteData(
          format: ui.ImageByteFormat.rawRgba,
        );
      } finally {
        frame.image.dispose();
      }
    } finally {
      codec.dispose();
    }
    if (byteData == null) return null;
    final rgba = byteData.buffer.asUint8List(
      byteData.offsetInBytes,
      byteData.lengthInBytes,
    );
    final bestKey = await compute(_dominantBucketOfRgba, rgba);
    if (bestKey == null) return null;
    final hsl = HSLColor.fromColor(
      Color.fromARGB(
        255,
        ((bestKey >> 12) & 0x3F) << 2,
        ((bestKey >> 6) & 0x3F) << 2,
        (bestKey & 0x3F) << 2,
      ),
    );
    // Deepen the color so the scrim stays rich, never neon.
    return hsl.withLightness((hsl.lightness * 0.6).clamp(0.15, 0.6)).toColor();
  } catch (_) {
    return null;
  }
});

/// Background-isolate entry point: pure-Dart 6-bit-per-channel bucket
/// histogram over raw RGBA pixels, returning the dominant bucket key (or null).
int? _dominantBucketOfRgba(Uint8List rgba) {
  final buckets = <int, int>{};
  for (var i = 0; i + 3 < rgba.length; i += 4) {
    if (rgba[i + 3] < 128) continue; // skip transparent pixels
    final key =
        ((rgba[i] >> 2) << 12) | ((rgba[i + 1] >> 2) << 6) | (rgba[i + 2] >> 2);
    buckets[key] = (buckets[key] ?? 0) + 1;
  }
  if (buckets.isEmpty) return null;
  var bestKey = 0;
  var bestCount = 0;
  buckets.forEach((key, count) {
    if (count > bestCount) {
      bestCount = count;
      bestKey = key;
    }
  });
  return bestKey;
}

class _DetailBody extends ConsumerStatefulWidget {
  final TitleDetail detail;
  final ListKind kind;

  const _DetailBody({required this.detail, required this.kind});

  @override
  ConsumerState<_DetailBody> createState() => _DetailBodyState();
}

class _DetailBodyState extends ConsumerState<_DetailBody>
    with SingleTickerProviderStateMixin {
  late final TabController _tabs;
  late final ScrollController _outerScroll;

  /// Title language: 0 = default, 1 = English, 2 = Japanese.
  int _titleLang = 0;

  bool get _isAnime => widget.kind == ListKind.anime;

  @override
  void initState() {
    super.initState();
    // Anime: 7 tabs (Synopsis, Characters, Staff, Media, Related, Reviews, More Info).
    // Manga: 6 tabs (no Staff — Jikan has no manga staff endpoint).
    _tabs = TabController(length: _isAnime ? 7 : 6, vsync: this);
    _outerScroll = ScrollController();
  }

  @override
  void dispose() {
    _tabs.dispose();
    _outerScroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final d = widget.detail;

    // No AppBar: the banner carries its own back/actions/title overlays.
    // Light status-bar icons for the dark banner top.
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.light,
      child: Scaffold(
        body: RefreshIndicator(
          // NestedScrollView funnels every drag through its coordinator, which
          // only ever overscrolls the inner (tab) scrollables — the outer is
          // only clamped and can never overscroll. The default depth-0
          // predicate therefore never sees the overscroll, so the pull never
          // fired. Listen to the nested vertical scrollables instead (they
          // arrive at depth 2, through the PageView's and outer's viewports).
          notificationPredicate: (notification) =>
              notification.depth != 0 &&
              (notification.metrics.axisDirection == AxisDirection.down ||
                  notification.metrics.axisDirection == AxisDirection.up),
          onRefresh: () async {
            final id = widget.detail.id;
            final args = (id: id, kind: widget.kind);
            ref.invalidate(titleDetailProvider(args));
            ref.invalidate(animePicturesProvider((id: id, isAnime: _isAnime)));
            if (_isAnime) {
              ref.invalidate(animeDetailProvider(id));
              ref.invalidate(animeCharactersProvider(id));
              ref.invalidate(animeStatisticsProvider(id));
              ref.invalidate(_reviewsProvider(id));
              ref.invalidate(animeStaffProvider(id));
            } else {
              ref.invalidate(mangaDetailProvider(id));
              ref.invalidate(mangaCharactersProvider(id));
              ref.invalidate(mangaStatisticsProvider(id));
              ref.invalidate(mangaReviewsProvider(id));
            }
            try {
              await ref.read(titleDetailProvider(args).future);
            } catch (_) {}
          },
          // The nested overscroll only happens on the refresh pull: hide the
          // inner top-edge glow so only the refresh spinner shows. (Depth 1
          // is the tab PageView itself — its swipe glow is left alone.)
          child: NotificationListener<OverscrollIndicatorNotification>(
            onNotification: (notification) {
              if (notification.depth > 1 && notification.leading) {
                notification.disallowIndicator();
              }
              return false;
            },
            child: NestedScrollView(
            controller: _outerScroll,
            headerSliverBuilder: (context, innerScrolled) => [
              // Auto-sizes to its content: no hardcoded height, so the
              // countdown chip can never overlap the tab bar.
              SliverToBoxAdapter(
                child: _ParallaxHeader(
                  controller: _outerScroll,
                  child: Column(
                    children: [
                      _DetailHeader(
                        detail: d,
                        kind: _isAnime ? 'anime' : 'manga',
                        titleLang: _titleLang,
                        onTitleLangChanged: (v) =>
                            setState(() => _titleLang = v),
                        onBack: () {
                          if (context.canPop()) {
                            context.pop();
                          } else {
                            context.go('/home');
                          }
                        },
                        onSearchTap: () =>
                            context.go('/discover?focusSearch=true'),
                        onMoreTap: () => _showMoreSheet(context, d, _isAnime),
                      ),
                      if (_isAnime &&
                          ((d.status == 'currently_airing' &&
                                  (d.broadcastDay != null ||
                                      (d.airedFrom != null &&
                                          d.airedFrom!.length >= 10))) ||
                              (d.status == 'not_yet_aired' &&
                                  d.airedFrom != null &&
                                  d.airedFrom!.length >= 10)))
                        Padding(
                          padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                          child: _CountdownChip(detail: d),
                        ),
                    ],
                  ),
                ),
              ),
              SliverPersistentHeader(
                pinned: true,
                delegate: _TabBarHeaderDelegate(_tabs, _isAnime),
              ),
            ],
            body: TabBarView(
              controller: _tabs,
              children: [
                _SynopsisTab(detail: d, isAnime: _isAnime),
                _CharactersTab(id: d.id, isAnime: _isAnime),
                if (_isAnime) _StaffTab(animeId: d.id),
                _MediaTab(detail: d, isAnime: _isAnime),
                _RelatedTab(detail: d),
                _ReviewsTab(id: d.id, isAnime: _isAnime),
                _MoreInfoTab(detail: d, isAnime: _isAnime),
              ],
            ),
          ),
        ),
        ),
        floatingActionButton: FloatingActionButton.extended(
          onPressed: () => _openEditSheet(context),
          icon: Icon(
              widget.detail.myListStatus == null ? Icons.add : Icons.edit),
          label: Text(_fabLabel()),
        ),
      ),
    );
  }

  /// FAB label: "Add to list" for new entries, otherwise the current list
  /// status — with episode progress for in-progress entries
  /// ("Watching • 12/64").
  String _fabLabel() {
    final mls = widget.detail.myListStatus;
    if (mls == null) return 'Add to list';
    final label = _isAnime
        ? AnimeListStatuses.label(mls.status)
        : MangaListStatuses.label(mls.status);
    final inProgress = mls.status == AnimeListStatuses.watching ||
        mls.status == MangaListStatuses.reading;
    if (!inProgress) return label;
    final total = widget.detail.totalCount;
    final progress = total != null && total > 0
        ? '${mls.progress}/$total'
        : '${mls.progress}';
    return '$label • $progress';
  }

  void _openEditSheet(BuildContext context) {
    final mls = widget.detail.myListStatus ??
        MyListStatus(
            status: _isAnime
                ? AnimeListStatuses.planToWatch
                : MangaListStatuses.planToRead);
    showEditEntrySheet(
      context,
      ref,
      kind: widget.kind,
      id: widget.detail.id,
      title: widget.detail.title,
      status: mls,
      total: widget.detail.totalCount,
      isNew: widget.detail.myListStatus == null,
      // Refresh the header pill (and everything else) right after saving.
      onSaved: () {
        if (widget.kind == ListKind.anime) {
          ref.invalidate(animeDetailProvider(widget.detail.id));
        } else {
          ref.invalidate(mangaDetailProvider(widget.detail.id));
        }
      },
    );
  }

  void _showMoreSheet(BuildContext context, TitleDetail d, bool isAnime) {
    final malPath = isAnime ? 'anime' : 'manga';
    showModalBottomSheet(
      context: context,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.open_in_browser),
              title: const Text('Open in MyAnimeList'),
              onTap: () {
                Navigator.pop(ctx);
                launchUrl(
                  Uri.parse('https://myanimelist.net/$malPath/${d.id}'),
                  mode: LaunchMode.externalApplication,
                );
              },
            ),
            ListTile(
              leading: const Icon(Icons.share),
              title: const Text('Share'),
              onTap: () {
                Navigator.pop(ctx);
                SharePlus.instance.share(
                  ShareParams(
                    text:
                        '${d.title}\nhttps://myanimelist.net/$malPath/${d.id}',
                  ),
                );
              },
            ),
          ],
        ),
      ),
    );
  }
}


/// Wraps the detail header and applies a parallax drift + fade as the
/// outer scroll view collapses it. Lives in a [SliverToBoxAdapter] so it
/// always sizes to its content — no hardcoded heights, no overlap.
class _ParallaxHeader extends StatelessWidget {
  final ScrollController controller;
  final Widget child;

  const _ParallaxHeader({required this.controller, required this.child});

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: controller,
      child: child,
      builder: (context, cachedChild) {
        final offset = controller.hasClients ? controller.offset : 0.0;
        final opacity = (1 - offset / 320).clamp(0.0, 1.0);
        // Drift slower than the scroll (parallax) and fade out.
        final content = opacity >= 0.99
            ? cachedChild!
            : Opacity(opacity: opacity, child: cachedChild);
        return Transform.translate(
          offset: Offset(0, offset * 0.35),
          child: content,
        );
      },
    );
  }
}

/// Pinned tab bar below the collapsing header.
class _TabBarHeaderDelegate extends SliverPersistentHeaderDelegate {
  final TabController controller;
  final bool isAnime;

  _TabBarHeaderDelegate(this.controller, this.isAnime);

  @override
  double get minExtent => 48;

  @override
  double get maxExtent => 48;

  @override
  Widget build(
      BuildContext context, double shrinkOffset, bool overlapsContent) {
    return Container(
      color: Theme.of(context).scaffoldBackgroundColor,
      child: TabBar(
        controller: controller,
        isScrollable: true,
        tabAlignment: TabAlignment.start,
        tabs: [
          const Tab(text: 'Synopsis'),
          const Tab(text: 'Characters'),
          if (isAnime) const Tab(text: 'Staff'),
          const Tab(text: 'Media'),
          const Tab(text: 'Related'),
          const Tab(text: 'Reviews'),
          const Tab(text: 'More Info'),
        ],
      ),
    );
  }

  @override
  bool shouldRebuild(covariant _TabBarHeaderDelegate oldDelegate) =>
      oldDelegate.controller != controller ||
      oldDelegate.isAnime != isAnime;
}

/// Detail header: poster on the left, info panel on the right (DailyAL style).
/// Detail header: full-bleed banner (poster cover-cropped) with gradient,
/// overlaid navigation/actions, title and language switcher — then the
/// stats row and info grid below.
class _DetailHeader extends ConsumerWidget {
  final TitleDetail detail;
  final String kind;
  final int titleLang;
  final ValueChanged<int> onTitleLangChanged;
  final VoidCallback onBack;
  final VoidCallback onSearchTap;
  final VoidCallback onMoreTap;

  const _DetailHeader({
    required this.detail,
    required this.kind,
    required this.titleLang,
    required this.onTitleLangChanged,
    required this.onBack,
    required this.onSearchTap,
    required this.onMoreTap,
  });

  bool get _isAnime => kind == 'anime';

  String _title(TitleDetail d) => switch (titleLang) {
        1 => d.titleEn ?? d.title,
        2 => d.titleJa ?? d.title,
        _ => d.title,
      };

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final d = detail;
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    // Poster tint for the banner scrim; falls back to plain black.
    final url = d.imageUrl;
    final tintAsync = (url != null && url.isNotEmpty)
        ? ref.watch(_posterTintProvider(url))
        : const AsyncValue<Color?>.data(null);
    final tint = tintAsync.maybeWhen(data: (c) => c, orElse: () => null);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // Banner.
        SizedBox(
          height: 260,
          child: Stack(
            fit: StackFit.expand,
            children: [
              GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: (url != null && url.isNotEmpty)
                    ? () => _openCoverViewer(context, url, _title(d))
                    : null,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    _bannerImage(context, d),
                    // Legibility gradients: top for the buttons, bottom for
                    // title fading smoothly into the page background.
                    DecoratedBox(
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.topCenter,
                          end: Alignment.bottomCenter,
                          colors: [
                            Colors.black54,
                            Colors.transparent,
                            Colors.black.withValues(alpha: 0.25),
                            if (tint != null)
                              tint.withValues(alpha: 0.65)
                            else
                              Colors.black54,
                            Theme.of(context).scaffoldBackgroundColor,
                          ],
                          stops: const [0.0, 0.28, 0.55, 0.8, 1.0],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              Positioned(
                top: MediaQuery.of(context).padding.top + 4,
                left: 8,
                right: 8,
                child: Row(
                  children: [
                    _circleButton(
                      context,
                      Icons.arrow_back,
                      'Back',
                      onBack,
                    ),
                    const Spacer(),
                    _circleButton(
                      context,
                      Icons.search,
                      'Search',
                      onSearchTap,
                    ),
                    const SizedBox(width: 8),
                    _circleButton(
                      context,
                      Icons.more_vert,
                      'More',
                      onMoreTap,
                    ),
                  ],
                ),
              ),
              Positioned(
                left: 16,
                right: 16,
                bottom: 12,
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Expanded(
                      child: Tooltip(
                        message: 'Tap to copy title',
                        child: GestureDetector(
                          onTap: () {
                            final title = _title(d);
                            Clipboard.setData(ClipboardData(text: title));
                            HapticFeedback.selectionClick();
                            ScaffoldMessenger.of(context)
                              ..hideCurrentSnackBar()
                              ..showSnackBar(
                                SnackBar(
                                  content: Text('Copied "$title"'),
                                  duration: const Duration(seconds: 2),
                                ),
                              );
                          },
                          child: Text(
                            _title(d),
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: textTheme.headlineSmall?.copyWith(
                              color: Colors.white,
                              fontWeight: FontWeight.bold,
                              shadows: const [
                                Shadow(
                                  color: Colors.black87,
                                  blurRadius: 10,
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    _languagePill(context, scheme),
                  ],
                ),
              ),
            ],
          ),
        ),
        // Stats row: Score / Rank / Popularity / Episodes.
        Padding(
          padding: const EdgeInsets.fromLTRB(8, 16, 8, 0),
          child: Row(
            children: [
              _stat(
                context,
                'Score',
                d.mean?.toStringAsFixed(2) ?? '—',
              ),
              _stat(
                context,
                'Rank',
                d.rank != null ? '#${d.rank}' : '—',
              ),
              _stat(
                context,
                'Popularity',
                d.popularity != null ? '#${d.popularity}' : '—',
              ),
              _stat(
                context,
                _isAnime ? 'Episodes' : 'Chapters',
                (d.totalCount != null && d.totalCount! > 0)
                    ? '${d.totalCount}'
                    : '—',
              ),
            ],
          ),
        ),
        // Info grid.
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
          child: Column(
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(child: _infoRow(context, 'Format', _formatLine(d))),
                  const SizedBox(width: 12),
                  Expanded(
                      child: _infoRow(context, _isAnime ? 'Aired' : 'Published',
                          _airedLine(d))),
                ],
              ),
              const SizedBox(height: 12),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                      child: _infoRow(
                          context,
                          _isAnime ? 'Studios' : 'Authors',
                          _isAnime
                              ? d.studio ?? '—'
                              : (d.authors.isNotEmpty
                                  ? d.authors.join(', ')
                                  : '—'))),
                  const SizedBox(width: 12),
                  Expanded(
                    child: _infoRow(
                      context,
                      'Members',
                      d.numListUsers != null ? _number(d.numListUsers!) : '—',
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
      ],
    );
  }

  void _openCoverViewer(BuildContext context, String url, String title) {
    showDialog<void>(
      context: context,
      barrierColor: Colors.black.withValues(alpha: 0.92),
      builder: (ctx) => Dialog.fullscreen(
        backgroundColor: Colors.transparent,
        child: Stack(
          fit: StackFit.expand,
          children: [
            GestureDetector(
              onTap: () => Navigator.of(ctx).pop(),
              child: InteractiveViewer(
                minScale: 0.8,
                maxScale: 4.0,
                child: Center(
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(12),
                      child: CachedNetworkImage(
                        imageUrl: url,
                        fit: BoxFit.contain,
                        placeholder: (_, _) =>
                            const CircularProgressIndicator(),
                        errorWidget: (_, _, _) => const Icon(
                          Icons.broken_image_outlined,
                          color: Colors.white54,
                          size: 48,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
            Positioned(
              top: MediaQuery.of(ctx).padding.top + 8,
              right: 12,
              child: IconButton.filledTonal(
                icon: const Icon(Icons.close),
                tooltip: 'Close',
                onPressed: () => Navigator.of(ctx).pop(),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _bannerImage(BuildContext context, TitleDetail d) {
    final url = d.imageUrl;
    Widget fallback() => Container(
          color: Theme.of(context).colorScheme.surfaceContainerHighest,
          child: const Center(
            child:
                Icon(Icons.image_outlined, size: 48, color: Colors.white24),
          ),
        );
    final img = url == null || url.isEmpty
        ? fallback()
        // Disk-cached + decode-capped so the banner doesn't re-download or
        // hold a full-res bitmap on every visit.
        : CachedNetworkImage(
            imageUrl: url,
            fit: BoxFit.cover,
            alignment: const Alignment(0, -0.35),
            memCacheWidth: 1200,
            errorWidget: (_, _, _) => fallback(),
          );
    // Keep the shared-element flight from the poster grids.
    return Hero(tag: 'poster-$kind-${d.id}', child: img);
  }

  Widget _circleButton(
    BuildContext context,
    IconData icon,
    String tooltip,
    VoidCallback onTap,
  ) {
    return Tooltip(
      message: tooltip,
      child: Material(
        color: Colors.black.withValues(alpha: 0.45),
        shape: const CircleBorder(),
        child: InkWell(
          customBorder: const CircleBorder(),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.all(10),
            child: Icon(icon, color: Colors.white, size: 22),
          ),
        ),
      ),
    );
  }

  Widget _languagePill(BuildContext context, ColorScheme scheme) {
    const labels = ['TI', 'EN', 'JA'];
    const semanticsLabels = [
      'Default title',
      'English title',
      'Japanese title',
    ];
    return Container(
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.55),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (int i = 0; i < 3; i++)
            Semantics(
              button: true,
              selected: titleLang == i,
              label: semanticsLabels[i],
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () => onTitleLangChanged(i),
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 11,
                    vertical: 8,
                  ),
                  decoration: BoxDecoration(
                    color: titleLang == i ? scheme.primary : Colors.transparent,
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: Text(
                    labels[i],
                    style: TextStyle(
                      color:
                          titleLang == i ? scheme.onPrimary : Colors.white70,
                      fontSize: 11,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _stat(BuildContext context, String label, String value) {
    final textTheme = Theme.of(context).textTheme;
    final scheme = Theme.of(context).colorScheme;
    return Expanded(
      child: Column(
        children: [
          Text(
            value,
            style: textTheme.titleMedium?.copyWith(
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            label,
            style: textTheme.bodySmall?.copyWith(
              color: scheme.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
  }

  Widget _infoRow(BuildContext context, String label, String value) {
    final textTheme = Theme.of(context).textTheme;
    final scheme = Theme.of(context).colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: textTheme.labelSmall?.copyWith(
            color: scheme.onSurfaceVariant,
          ),
        ),
        const SizedBox(height: 2),
        Text(
          value,
          style: textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w600),
        ),
      ],
    );
  }

  String _formatLine(TitleDetail d) {
    final type = switch (d.mediaType) {
      'tv' => 'TV',
      'movie' => 'Movie',
      'ova' => 'OVA',
      'ona' => 'ONA',
      'special' => 'Special',
      'manga' => 'Manga',
      'novel' => 'Novel',
      'light_novel' => 'Light Novel',
      'one_shot' => 'One Shot',
      'doujinshi' => 'Doujinshi',
      'manhwa' => 'Manhwa',
      'manhua' => 'Manhua',
      _ => d.mediaType ?? '',
    };
    final n = d.totalCount;
    if (n == null || n <= 0) return type;
    final unit = d.isAnime ? (n == 1 ? 'ep' : 'eps') : (n == 1 ? 'ch' : 'chs');
    return '$type ($n $unit)';
  }

  String _airedLine(TitleDetail d) {
    if (d.isAnime) {
      if (d.seasonYear != null) {
        final s = d.season ?? '';
        final cap = s.isEmpty ? '' : s[0].toUpperCase() + s.substring(1);
        return '$cap ${d.seasonYear}';
      }
      final from = d.airedFrom;
      return from != null && from.length >= 4 ? from.substring(0, 4) : '—';
    }
    final from = d.publishedFrom;
    return from != null && from.length >= 4 ? from.substring(0, 4) : '—';
  }

  String _number(int n) {
    return n.toString().replaceAllMapped(
      RegExp(r'(\d{1,3})(?=(\d{3})+(?!\d))'),
      (m) => '${m[1]},',
    );
  }
}


class _CountdownChip extends StatefulWidget {
  final TitleDetail detail;

  const _CountdownChip({required this.detail});

  @override
  State<_CountdownChip> createState() => _CountdownChipState();
}

class _CountdownChipState extends State<_CountdownChip> {
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    // Tick every second so the countdown updates live on minute boundaries
    // and shows live seconds when under an hour remains.
    _timer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final d = widget.detail;
    final label = _buildLabel(d);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
      decoration: BoxDecoration(
        color: scheme.primaryContainer,
        borderRadius: BorderRadius.circular(20),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.schedule, size: 16, color: scheme.onPrimaryContainer),
          const SizedBox(width: 6),
          Flexible(
            child: AnimatedSwitcher(
              duration: const Duration(milliseconds: 300),
              transitionBuilder: (child, animation) => ScaleTransition(
                scale: Tween<double>(begin: 0.92, end: 1.0).animate(animation),
                child: FadeTransition(opacity: animation, child: child),
              ),
              child: Text(
                label,
                key: ValueKey(label),
                style: TextStyle(
                  color: scheme.onPrimaryContainer,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// "Ep 2 aired • Ep 3 Fri 22:00 • in 3d 1h 14m"
  String _buildLabel(TitleDetail d) {
    final now = DateTime.now();
    final est = AiringCountdown.estimate(
      broadcastDay: d.broadcastDay,
      broadcastTime: d.broadcastTime,
      airedFrom: d.airedFrom,
      totalEpisodes: d.numEpisodes,
      now: now,
    );

    if (est.finaleAired && est.airedEpisodes != null) {
      return 'Ep ${est.airedEpisodes} aired';
    }

    final aired = est.airedEpisodes;
    final next = est.nextEpisode;
    final nextAir = est.nextAirDate;
    final remaining = est.remainingFrom(now);
    final hasBroadcastTime =
        d.broadcastTime != null && d.broadcastTime!.trim().isNotEmpty;
    String? airTime;
    if (aired == 0 && next == 1 && !hasBroadcastTime && d.airedFrom != null) {
      final parsedDate = DateTime.tryParse(d.airedFrom!.substring(0, 10));
      if (parsedDate != null) {
        airTime = AiringCountdown.formatShortDate(parsedDate);
      }
    }
    airTime ??=
        nextAir != null ? AiringCountdown.formatShortAirTime(nextAir) : null;

    String epPart;
    if (aired == 0 && next == 1) {
      epPart = 'Premieres';
    } else if (aired != null && aired > 0 && next != null) {
      epPart = 'Ep $aired aired • Ep $next';
    } else if (next != null) {
      epPart = 'Ep $next';
    } else {
      epPart = '';
    }

    final parts = <String>[];
    if (epPart.isNotEmpty && airTime != null) {
      parts.add('$epPart $airTime');
    } else if (epPart.isNotEmpty) {
      parts.add(epPart);
    } else if (airTime != null) {
      parts.add('Airs $airTime');
    } else {
      parts.add(d.status == 'not_yet_aired' ? 'Upcoming' : 'Currently airing');
    }
    if (remaining != null) {
      parts.add(
        'in ${AiringCountdown.formatDuration(remaining, includeSeconds: true)}',
      );
    }
    return parts.join(' • ');
  }
}

class _SynopsisTab extends StatelessWidget {
  final TitleDetail detail;
  final bool isAnime;

  const _SynopsisTab({required this.detail, required this.isAnime});

  @override
  Widget build(BuildContext context) {
    final cleanedSynopsis = (detail.synopsis ?? '')
        .replaceAll('<br>', '\n')
        .replaceAll(RegExp(r'<[^>]*>'), '')
        .trim();
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 88),
      children: [
        if (detail.genres.isNotEmpty)
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final g in detail.genres)
                Chip(label: Text(g), visualDensity: VisualDensity.compact),
            ],
          ),
        if (detail.genres.isNotEmpty) const SizedBox(height: 16),
        Text(
          cleanedSynopsis.isEmpty
              ? 'No synopsis available yet.'
              : cleanedSynopsis,
          style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                height: 1.5,
                color: cleanedSynopsis.isEmpty
                    ? Theme.of(context).colorScheme.onSurfaceVariant
                    : null,
                fontStyle: cleanedSynopsis.isEmpty ? FontStyle.italic : null,
              ),
        ),
        const SizedBox(height: 16),
        _StatisticsSection(id: detail.id, isAnime: isAnime),
      ],
    );
  }
}

/// Aggregate user statistics: status distribution + score distribution.
/// Source: Jikan `/anime/{id}/statistics`.
class _StatisticsSection extends ConsumerWidget {
  final int id;
  final bool isAnime;

  const _StatisticsSection({required this.id, required this.isAnime});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final stats = ref.watch(
        isAnime ? animeStatisticsProvider(id) : mangaStatisticsProvider(id));
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    return stats.when(
      data: (s) {
        if (s == null || s.total == 0) {
          return const SizedBox.shrink();
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Divider(height: 24),
            Text(
              'Statistics',
              style: textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.bold,
              ),
            ),
            const SizedBox(height: 12),
            _statBar(context, isAnime ? 'Watching' : 'Reading', s.watching,
                s.total, scheme.primary),
            _statBar(
                context,
                'Completed',
                s.completed,
                s.total,
                statusColorFor(scheme.brightness, 'completed')),
            _statBar(
                context,
                'On Hold',
                s.onHold,
                s.total,
                statusColorFor(scheme.brightness, 'on_hold')),
            _statBar(context, 'Dropped', s.dropped, s.total, scheme.error),
            _statBar(
              context,
              isAnime ? 'Plan to Watch' : 'Plan to Read',
              s.planToWatch,
              s.total,
              scheme.tertiary,
            ),
            if (s.scorePercent.isNotEmpty) ...[
              const SizedBox(height: 16),
              Text(
                'Score distribution',
                style: textTheme.titleSmall?.copyWith(
                  fontWeight: FontWeight.bold,
                ),
              ),
              const SizedBox(height: 8),
              Builder(
                builder: (_) {
                  final maxPct = _maxScore(s.scorePercent);
                  return Row(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      for (int score = 10; score >= 1; score--)
                        Expanded(
                          child: Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 2),
                            child: Column(
                              mainAxisAlignment: MainAxisAlignment.end,
                              children: [
                                Text(
                                  '${(s.scorePercent[score] ?? 0).toStringAsFixed(0)}%',
                                  maxLines: 1,
                                  style: textTheme.labelSmall?.copyWith(
                                    fontSize: 9,
                                    color: scheme.onSurfaceVariant,
                                  ),
                                ),
                                const SizedBox(height: 2),
                                Container(
                                  height: 60 *
                                      (s.scorePercent[score] ?? 0) /
                                      maxPct,
                                  decoration: BoxDecoration(
                                    color: scheme.primaryContainer,
                                    borderRadius: const BorderRadius.vertical(
                                      top: Radius.circular(3),
                                    ),
                                  ),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  '$score',
                                  style: textTheme.labelSmall?.copyWith(
                                    fontSize: 10,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                    ],
                  );
                },
              ),
            ],
          ],
        );
      },
      loading: () => const SizedBox.shrink(),
      error: (_, _) => const SizedBox.shrink(),
    );
  }

  double _maxScore(Map<int, double> m) {
    double max = 1;
    for (final v in m.values) {
      if (v > max) max = v;
    }
    return max;
  }

  Widget _statBar(
    BuildContext context,
    String label,
    int count,
    int total,
    Color color,
  ) {
    final textTheme = Theme.of(context).textTheme;
    final pct = total > 0 ? count / total : 0.0;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        children: [
          SizedBox(width: 100, child: Text(label, style: textTheme.bodySmall)),
          Expanded(
            child: ClipRRect(
              borderRadius: BorderRadius.circular(4),
              child: LinearProgressIndicator(
                value: pct,
                minHeight: 8,
                backgroundColor: Theme.of(context)
                    .colorScheme
                    .surfaceContainerHighest,
                valueColor: AlwaysStoppedAnimation<Color>(color),
              ),
            ),
          ),
          const SizedBox(width: 8),
          SizedBox(
            width: 102,
            child: Text(
              '${_fmt(count)} (${(pct * 100).toStringAsFixed(1)}%)',
              maxLines: 1,
              softWrap: false,
              style: textTheme.bodySmall?.copyWith(
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
              textAlign: TextAlign.end,
            ),
          ),
        ],
      ),
    );
  }

  String _fmt(int n) {
    if (n >= 1000000) return '${(n / 1000000).toStringAsFixed(1)}M';
    if (n >= 1000) return '${(n / 1000).toStringAsFixed(1)}K';
    return '$n';
  }
}

/// Characters tab: grid of characters with voice actors (Jikan).
class _CharactersTab extends ConsumerWidget {
  final int id;
  final bool isAnime;

  const _CharactersTab({required this.id, required this.isAnime});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final chars = ref.watch(
      isAnime ? animeCharactersProvider(id) : mangaCharactersProvider(id),
    );
    final textTheme = Theme.of(context).textTheme;

    return chars.when(
      data: (items) {
        if (items.isEmpty) {
          return const Center(child: Text('No characters found.'));
        }
        return GridView.builder(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 88),
          gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: 3,
            childAspectRatio: 0.62,
            crossAxisSpacing: 12,
            mainAxisSpacing: 12,
          ),
          itemCount: items.length,
          itemBuilder: (_, i) {
            final c = items[i];
            return InkWell(
              borderRadius: BorderRadius.circular(12),
              onTap: () => context.push('/detail/character/${c.malId}'),
              child: Column(
                children: [
                  Expanded(
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(12),
                      child: PosterImage(
                        url: c.imageUrl,
                        title: c.name,
                        heroTag: 'character-${c.malId}',
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    c.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: textTheme.bodySmall?.copyWith(
                      fontWeight: FontWeight.bold,
                    ),
                    textAlign: TextAlign.center,
                  ),
                  Text(
                    c.role.isNotEmpty
                        ? c.role
                        : (c.voiceActors.isNotEmpty ? c.voiceActors.first : ''),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: textTheme.labelSmall?.copyWith(
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
                    textAlign: TextAlign.center,
                  ),
                ],
              ),
            );
          },
        );
      },
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (e, _) => _ErrorRetry(
        message: 'Could not load characters.',
        details: _errorDetails(e),
        onRetry: () => ref.invalidate(
          isAnime ? animeCharactersProvider(id) : mangaCharactersProvider(id),
        ),
      ),
    );
  }
}

/// Error state with a retry button for Jikan-powered tabs.
class _ErrorRetry extends StatelessWidget {
  final String message;
  final String? details;
  final VoidCallback onRetry;

  const _ErrorRetry({
    required this.message,
    this.details,
    required this.onRetry,
  });

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.cloud_off_outlined, size: 40),
            const SizedBox(height: 8),
            Text(message, textAlign: TextAlign.center),
            if (details != null) ...[
              const SizedBox(height: 4),
              Text(
                details!,
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
                textAlign: TextAlign.center,
              ),
            ],
            const SizedBox(height: 12),
            FilledButton(onPressed: onRetry, child: const Text('Retry')),
          ],
        ),
      ),
    );
  }
}

/// Human-readable error details for debugging Jikan failures.
String _errorDetails(Object e) {
  final s = e.toString();
  // DioException message is verbose; extract the key part.
  if (s.contains('DioException')) {
    if (s.contains('status code of 429')) {
      return 'Rate limited (429). Try again in a moment.';
    }
    if (s.contains('status code of 404')) return 'Not found (404).';
    final match = RegExp(r'status code of (\d+)').firstMatch(s);
    if (match != null) return 'HTTP ${match.group(1)}.';
    if (s.contains('SocketException') || s.contains('Connection')) {
      return 'No connection.';
    }
    if (s.contains('timeout')) return 'Request timed out.';
  }
  return s.length > 120 ? '${s.substring(0, 120)}…' : s;
}

/// Staff tab (anime only): list of staff with positions (Jikan).
class _StaffTab extends ConsumerWidget {
  final int animeId;

  const _StaffTab({required this.animeId});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final staff = ref.watch(animeStaffProvider(animeId));
    final textTheme = Theme.of(context).textTheme;
    final scheme = Theme.of(context).colorScheme;

    return staff.when(
      data: (items) {
        if (items.isEmpty) {
          return const Center(child: Text('No staff found.'));
        }
        return ListView.separated(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 88),
          itemCount: items.length,
          separatorBuilder: (_, _) => const SizedBox(height: 8),
          itemBuilder: (_, i) {
            final s = items[i];
            return Card.filled(
              child: InkWell(
                borderRadius: BorderRadius.circular(16),
                onTap: () => context.push('/detail/staff/${s.malId}'),
                child: Padding(
                  padding: const EdgeInsets.all(10),
                  child: Row(
                    children: [
                      ClipRRect(
                        borderRadius: BorderRadius.circular(8),
                        child: PosterImage(
                          url: s.imageUrl,
                          title: s.name,
                          heroTag: 'staff-${s.malId}',
                          width: 48,
                          height: 68,
                          borderRadius: BorderRadius.circular(8),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              s.name,
                              style: textTheme.bodyMedium?.copyWith(
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                            if (s.positions.isNotEmpty)
                              Text(
                                s.positions.take(3).join(', '),
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: textTheme.bodySmall?.copyWith(
                                  color: scheme.onSurfaceVariant,
                                ),
                              ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            );
          },
        );
      },
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (e, _) => _ErrorRetry(
        message: 'Could not load staff.',
        details: _errorDetails(e),
        onRetry: () => ref.invalidate(animeStaffProvider(animeId)),
      ),
    );
  }
}

class _MediaTab extends ConsumerWidget {
  final TitleDetail detail;
  final bool isAnime;

  const _MediaTab({required this.detail, required this.isAnime});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final pictures =
        ref.watch(animePicturesProvider((id: detail.id, isAnime: isAnime)));
    return pictures.when(
      data: (urls) {
        if (urls.isEmpty) {
          return const Center(child: Text('No pictures available.'));
        }
        return GridView.builder(
          padding: const EdgeInsets.fromLTRB(12, 12, 12, 88),
          gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: 2,
            childAspectRatio: 0.7,
            crossAxisSpacing: 12,
            mainAxisSpacing: 12,
          ),
          itemCount: urls.length,
          itemBuilder: (_, i) => Entrance(
            index: i,
            child: GestureDetector(
              onTap: () => _openViewer(context, urls, i),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(12),
                // Disk-cached + decode-capped: swiping a 20-picture gallery
                // no longer re-downloads full-res photos every visit.
                child: CachedNetworkImage(
                  imageUrl: urls[i],
                  fit: BoxFit.cover,
                  memCacheWidth: 600,
                  placeholder: (ctx, _) => Container(
                    color:
                        Theme.of(ctx).colorScheme.surfaceContainerHighest,
                    child: const Center(
                      child: SizedBox(
                        width: 24,
                        height: 24,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      ),
                    ),
                  ),
                  errorWidget: (_, _, _) => Container(
                    color:
                        Theme.of(context).colorScheme.surfaceContainerHighest,
                    child: const Icon(Icons.broken_image_outlined),
                  ),
                ),
              ),
            ),
          ),
        );
      },
      loading: () => GridView.builder(
        padding: const EdgeInsets.all(12),
        gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: 2,
          childAspectRatio: 0.7,
          crossAxisSpacing: 12,
          mainAxisSpacing: 12,
        ),
        itemCount: 6,
        itemBuilder: (_, _) => Container(
          decoration: BoxDecoration(
            color: Theme.of(context).colorScheme.surfaceContainerHighest,
            borderRadius: BorderRadius.circular(12),
          ),
        ),
      ),
      error: (e, _) => Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.cloud_off_outlined, size: 32),
            const SizedBox(height: 8),
            const Text('Could not load pictures.'),
            TextButton(
              onPressed: () =>
                  ref.invalidate(
                      animePicturesProvider((id: detail.id, isAnime: isAnime))),
              child: const Text('Retry'),
            ),
          ],
        ),
      ),
    );
  }

  void _openViewer(BuildContext context, List<String> urls, int index) {
    showDialog(
      context: context,
      builder: (ctx) => _PictureViewer(urls: urls, initialIndex: index),
    );
  }
}

/// Fullscreen swipeable picture viewer. Owns its [PageController] so it
/// is disposed when the dialog closes.
class _PictureViewer extends StatefulWidget {
  final List<String> urls;
  final int initialIndex;

  const _PictureViewer({required this.urls, required this.initialIndex});

  @override
  State<_PictureViewer> createState() => _PictureViewerState();
}

class _PictureViewerState extends State<_PictureViewer> {
  late final PageController _controller;

  @override
  void initState() {
    super.initState();
    _controller = PageController(initialPage: widget.initialIndex);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Dialog.fullscreen(
      backgroundColor: Colors.black,
      child: Stack(
        children: [
          PageView.builder(
            controller: _controller,
            itemCount: widget.urls.length,
            itemBuilder: (_, i) => InteractiveViewer(
              child: Center(
                // Disk-cached + decode-capped for fullscreen viewing.
                child: CachedNetworkImage(
                  imageUrl: widget.urls[i],
                  fit: BoxFit.contain,
                  memCacheWidth: 1600,
                  errorWidget: (_, _, _) => const Icon(
                    Icons.broken_image_outlined,
                    color: Colors.white54,
                    size: 48,
                  ),
                ),
              ),
            ),
          ),
          Positioned(
            top: MediaQuery.of(context).padding.top + 8,
            right: 8,
            child: IconButton(
              icon: const Icon(Icons.close, color: Colors.white),
              onPressed: () => Navigator.pop(context),
            ),
          ),
        ],
      ),
    );
  }
}

class _RelatedTab extends StatelessWidget {
  final TitleDetail detail;

  const _RelatedTab({required this.detail});

  Widget _buildCard(BuildContext context, RelatedTitle a) {
    final label = a.label;
    return Stack(
      children: [
        PosterCard(
          imageUrl: a.imageUrl,
          title: a.title,
          mean: a.mean,
          width: double.infinity,
          onTap: () => context.push(
              '/detail/${a.kind == ListKind.anime ? 'anime' : 'manga'}/${a.id}'),
        ),
        if (label != null)
          Positioned(
            top: 6,
            left: 6,
            child: Container(
              padding: const EdgeInsets.symmetric(
                horizontal: 8,
                vertical: 4,
              ),
              decoration: BoxDecoration(
                color: Colors.black.withValues(alpha: 0.72),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Text(
                label,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 10,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final related = detail.related;
    final recs = detail.recommendations;
    if (related.isEmpty && recs.isEmpty) {
      return const Center(child: Text('No related titles.'));
    }
    const gridDelegate = SliverGridDelegateWithFixedCrossAxisCount(
      crossAxisCount: 3,
      childAspectRatio: 0.62,
      crossAxisSpacing: 12,
      mainAxisSpacing: 16,
    );
    final headerStyle = Theme.of(context)
        .textTheme
        .titleMedium
        ?.copyWith(fontWeight: FontWeight.bold);
    return CustomScrollView(
      slivers: [
        if (related.isNotEmpty) ...[
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
            sliver: SliverToBoxAdapter(
              child: Text('Related', style: headerStyle),
            ),
          ),
          SliverPadding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            sliver: SliverGrid.builder(
              gridDelegate: gridDelegate,
              itemCount: related.length,
              itemBuilder: (ctx, i) => _buildCard(ctx, related[i]),
            ),
          ),
        ],
        if (recs.isNotEmpty) ...[
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(16, 20, 16, 8),
            sliver: SliverToBoxAdapter(
              child: Text('Recommendations', style: headerStyle),
            ),
          ),
          SliverPadding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            sliver: SliverGrid.builder(
              gridDelegate: gridDelegate,
              itemCount: recs.length,
              itemBuilder: (ctx, i) => _buildCard(ctx, recs[i]),
            ),
          ),
        ],
        const SliverToBoxAdapter(child: SizedBox(height: 88)),
      ],
    );
  }
}

class _ReviewsTab extends ConsumerWidget {
  final int id;
  final bool isAnime;

  const _ReviewsTab({required this.id, required this.isAnime});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final provider = isAnime ? _reviewsProvider(id) : mangaReviewsProvider(id);
    final reviews = ref.watch(provider);
    return reviews.when(
      data: (items) {
        if (items.isEmpty) return const Center(child: Text('No reviews yet.'));
        return ListView.separated(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 88),
          itemCount: items.length,
          separatorBuilder: (_, _) => const SizedBox(height: 12),
          itemBuilder: (_, i) => _ReviewCard(review: items[i]),
        );
      },
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (_, _) => _ErrorRetry(
        message: 'Could not load reviews.',
        onRetry: () => ref.invalidate(provider),
      ),
    );
  }
}

class _ReviewCard extends StatefulWidget {
  final Review review;

  const _ReviewCard({required this.review});

  @override
  State<_ReviewCard> createState() => _ReviewCardState();
}

class _ReviewCardState extends State<_ReviewCard> {
  bool _expanded = false;
  bool _avatarFailed = false;

  @override
  Widget build(BuildContext context) {
    final r = widget.review;
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final hasAvatar =
        !_avatarFailed && r.authorImageUrl != null && r.authorImageUrl!.isNotEmpty;
    final isLong = r.text.length > 320 || '\n'.allMatches(r.text).length >= 6;
    return Card.filled(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                CircleAvatar(
                  radius: 16,
                  backgroundImage: hasAvatar
                      ? CachedNetworkImageProvider(
                          r.authorImageUrl!,
                          maxWidth:
                              (32 * MediaQuery.devicePixelRatioOf(context))
                                  .round(),
                          maxHeight:
                              (32 * MediaQuery.devicePixelRatioOf(context))
                                  .round(),
                        )
                      : null,
                  onBackgroundImageError: hasAvatar
                      ? (_, _) {
                          if (mounted) setState(() => _avatarFailed = true);
                        }
                      : null,
                  child: !hasAvatar
                      ? Text(
                          r.author.isEmpty
                              ? '?'
                              : r.author.characters.first.toUpperCase(),
                        )
                      : null,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        r.author,
                        style: textTheme.titleSmall?.copyWith(
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      Text(
                        r.date.length >= 10
                            ? r.date.substring(0, 10)
                            : r.date,
                        style: textTheme.labelSmall?.copyWith(
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 4,
                  ),
                  decoration: BoxDecoration(
                    color: scheme.primaryContainer,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Text(
                    '${r.score}',
                    style: TextStyle(
                      fontWeight: FontWeight.bold,
                      color: scheme.onPrimaryContainer,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            Text(
              r.text,
              maxLines: _expanded ? null : 8,
              overflow:
                  _expanded ? TextOverflow.visible : TextOverflow.ellipsis,
              style: textTheme.bodyMedium?.copyWith(height: 1.45),
            ),
            if (isLong)
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton(
                  style: TextButton.styleFrom(
                    padding: EdgeInsets.zero,
                    minimumSize: const Size(48, 36),
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                  onPressed: () => setState(() => _expanded = !_expanded),
                  child: Text(_expanded ? 'Show less' : 'Read more'),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

final _reviewsProvider =
    FutureProvider.autoDispose.family<List<Review>, int>((ref, id) {
  return ref.watch(tenraiRepositoryProvider).animeReviews(id);
});

/// More Info tab: card-based detailed metadata like the classic app.
class _MoreInfoTab extends StatelessWidget {
  final TitleDetail detail;
  final bool isAnime;

  const _MoreInfoTab({required this.detail, required this.isAnime});

  @override
  Widget build(BuildContext context) {
    final d = detail;
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    Widget card(String label, String value, {int flex = 1}) {
      return Expanded(
        flex: flex,
        child: Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: scheme.surfaceContainerHighest,
            borderRadius: BorderRadius.circular(12),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                label,
                style: textTheme.bodySmall?.copyWith(
                  color: scheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                value,
                style: textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
        ),
      );
    }

    Widget wideCard(String label, String value) {
      return Container(
        width: double.infinity,
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: scheme.surfaceContainerHighest,
          borderRadius: BorderRadius.circular(12),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              label,
              style: textTheme.bodySmall?.copyWith(
                color: scheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 4),
            Text(value, style: textTheme.bodyMedium),
          ],
        ),
      );
    }

    Widget chipSection(String label, List<String> items) {
      if (items.isEmpty) return const SizedBox.shrink();
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(left: 4, bottom: 8),
            child: Text(label, style: textTheme.titleSmall),
          ),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final item in items)
                Chip(label: Text(item), visualDensity: VisualDensity.compact),
            ],
          ),
        ],
      );
    }

    final aired = isAnime ? _airedRange(d) : _publishedRange(d);
    final broadcast = isAnime ? _broadcastLocal(d) : null;
    final duration = d.avgEpisodeDuration != null
        ? '${(d.avgEpisodeDuration! / 60).round()}mins'
        : null;

    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Text(
          'More Info',
          style: textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w600),
        ),
        const SizedBox(height: 16),
        if (isAnime) ...[
          Row(
            children: [
              card('Media', _mediaType(d.mediaType) ?? '—'),
              const SizedBox(width: 8),
              card('Episodes', '${d.numEpisodes ?? '—'}'),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              card('Status', _prettyStatus(d.status)),
              const SizedBox(width: 8),
              card('Premiered', _premiered(d)),
            ],
          ),
        ] else ...[
          Row(
            children: [
              card('Media', _mediaType(d.mediaType) ?? '—'),
              const SizedBox(width: 8),
              card('Status', _prettyStatus(d.status)),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              card('Chapters', '${d.numChapters ?? '—'}'),
              const SizedBox(width: 8),
              card('Volumes', '${d.numVolumes ?? '—'}'),
            ],
          ),
        ],
        const SizedBox(height: 8),
        Row(
          children: [
            if (aired != null) card(isAnime ? 'Aired' : 'Published', aired, flex: 3),
            if (aired != null) const SizedBox(width: 8),
            if (isAnime)
              card(
                'Source',
                d.source?.isNotEmpty == true ? _cap(d.source) : '—',
                flex: 2,
              ),
          ],
        ),
        if (broadcast != null ||
            duration != null ||
            isAnime ||
            d.rating != null) ...[
          const SizedBox(height: 8),
          Row(
            children: [
              if (broadcast != null) card('Broadcast', broadcast, flex: 3),
              if (broadcast != null &&
                  (duration != null || isAnime || d.rating != null))
                const SizedBox(width: 8),
              if (duration != null) card('Duration', duration, flex: 2),
              if (duration != null && (isAnime || d.rating != null))
                const SizedBox(width: 8),
              if (isAnime || d.rating != null)
                card('Rating', _prettyRating(d.rating) ?? '—', flex: 2),
            ],
          ),
        ],
        if (d.synonyms.isNotEmpty) ...[
          const SizedBox(height: 8),
          wideCard('Synonyms', d.synonyms.join(', ')),
        ],
        if (_allTitles(d).isNotEmpty) ...[
          const SizedBox(height: 8),
          wideCard('Title', _allTitles(d)),
        ],
        const SizedBox(height: 16),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (isAnime && d.studio != null) ...[
              Expanded(child: chipSection('Studios', [d.studio!])),
              const SizedBox(width: 12),
            ],
            if (!isAnime && d.authors.isNotEmpty) ...[
              Expanded(child: chipSection('Authors', d.authors)),
              const SizedBox(width: 12),
            ],
            Expanded(child: chipSection('Genres', d.genres)),
          ],
        ),
        const SizedBox(height: 80), // Space for FAB
      ],
    );
  }

  String? _mediaType(String? t) => switch (t) {
    'tv' => 'TV',
    'ova' => 'OVA',
    'movie' => 'Movie',
    'special' => 'Special',
    'ona' => 'ONA',
    'music' => 'Music',
    'manga' => 'Manga',
    'novel' => 'Novel',
    'light_novel' => 'Light Novel',
    'one_shot' => 'One Shot',
    'doujinshi' => 'Doujinshi',
    'manhwa' => 'Manhwa',
    'manhua' => 'Manhua',
    _ => t == null ? null : _cap(t),
  };

  String _cap(String? s) =>
      s == null || s.isEmpty ? '' : s[0].toUpperCase() + s.substring(1);

  String _prettyStatus(String? s) => switch (s) {
    'currently_airing' => 'Currently airing',
    'finished_airing' => 'Finished airing',
    'not_yet_aired' => 'Not yet aired',
    'currently_publishing' => 'Currently publishing',
    'finished' => 'Finished',
    'not_yet_published' => 'Not yet published',
    'on_hiatus' => 'On hiatus',
    'discontinued' => 'Discontinued',
    _ => s ?? '—',
  };

  String _premiered(TitleDetail d) {
    if (d.seasonYear != null) {
      return '${_cap(d.season)} ${d.seasonYear}';
    }
    final from = d.airedFrom;
    return from != null && from.length >= 4 ? from.substring(0, 4) : '—';
  }

  /// "2026-04-01 to 2026-06-24"
  String? _airedRange(TitleDetail d) {
    final from = d.airedFrom;
    if (from == null) return null;
    final to = d.airedTo;
    return to != null ? '$from to $to' : from;
  }

  /// "2026-04-01 to 2026-06-24"
  String? _publishedRange(TitleDetail d) {
    final from = d.publishedFrom;
    if (from == null) return null;
    final to = d.publishedTo;
    return to != null ? '$from to $to' : from;
  }

  /// Broadcast time converted to local timezone, e.g. "8:30 PM Wed (WITA)".
  String? _broadcastLocal(TitleDetail d) {
    final day = d.broadcastDay;
    final time = d.broadcastTime;
    if (day == null || time == null) return null;
    try {
      final parts = time.split(':');
      final hour = int.parse(parts[0]);
      final minute = int.parse(parts[1]);
      final targetWeekday = _weekdayNumber(day);
      final nowJst = DateTime.now().toUtc().add(const Duration(hours: 9));
      final desiredWeekday = targetWeekday ?? DateTime.monday;
      final dayDelta = (desiredWeekday - nowJst.weekday) % 7;
      final jstAsUtc = DateTime.utc(
        nowJst.year,
        nowJst.month,
        nowJst.day + dayDelta,
        hour,
        minute,
      );
      final local = jstAsUtc.subtract(const Duration(hours: 9)).toLocal();
      final h = local.hour;
      final period = h >= 12 ? 'PM' : 'AM';
      final h12 = h % 12 == 0 ? 12 : h % 12;
      final m = local.minute.toString().padLeft(2, '0');
      const shortDays = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
      final weekday =
          targetWeekday != null ? shortDays[local.weekday - 1] : day;
      final tz = local.timeZoneName;
      return '$h12:$m $period $weekday ($tz)';
    } catch (_) {
      return null;
    }
  }

  int? _weekdayNumber(String day) => switch (day.toLowerCase()) {
    'monday' || 'mondays' => DateTime.monday,
    'tuesday' || 'tuesdays' => DateTime.tuesday,
    'wednesday' || 'wednesdays' => DateTime.wednesday,
    'thursday' || 'thursdays' => DateTime.thursday,
    'friday' || 'fridays' => DateTime.friday,
    'saturday' || 'saturdays' => DateTime.saturday,
    'sunday' || 'sundays' => DateTime.sunday,
    _ => null,
  };

  String? _prettyRating(String? r) => switch (r) {
    'g' => 'G',
    'pg' => 'PG',
    'pg_13' => 'PG 13',
    'r' => 'R',
    'r_plus' => 'R+',
    'rx' => 'Rx',
    _ => r,
  };

  /// All alternative titles combined.
  String _allTitles(TitleDetail d) {
    final titles = <String>[d.title];
    if (d.titleEn != null && d.titleEn != d.title) {
      titles.add(d.titleEn!);
    }
    if (d.titleJa != null) titles.add(d.titleJa!);
    return titles.join(', ');
  }
}
