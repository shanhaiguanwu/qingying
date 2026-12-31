import 'dart:async';
import 'dart:convert';

import '../domain/models.dart';
import 'catalog_diagnostics.dart';
import 'direct_catalog.dart';
import 'media_probe.dart';
import 'original_catalog.dart';
import 'source_recovery.dart';

/// Share the direct catalogue's library keys, but route opaque IDs only to
/// the provider that supplied them. No account/session is used for discovery.
class HybridCatalog extends DirectCatalog {
  final OriginalProvider primary;
  final _categories = <String, String>{};
  bool usingBackup = false;
  // When the recommendation page wins the race, direct page 1 belongs to
  // the next screen. Keep its in-flight request and offset later page numbers.
  Future<CatalogPage?>? _deferredHome;
  int _homeRevision = 0;
  bool _homeOffset = false;

  final Duration readyTtl;
  final Duration failedCooldown;

  HybridCatalog(
    this.primary, {
    required super.filterAds,
    super.disabled,
    super.client,
    this.readyTtl = const Duration(seconds: 45),
    this.failedCooldown = const Duration(seconds: 5),
  });

  @override
  SourceConfig get config => SourceConfig(
    name: usingBackup ? '直连补充' : '大师兄 · 多源补充',
    kind: directSource.kind,
    endpoint: directSource.endpoint,
  );

  static Future<T?> _optional<T>(Future<T> request, int seconds) async {
    try {
      return await request.timeout(Duration(seconds: seconds));
    } on Exception {
      return null;
    } on TypeError {
      return null;
    }
  }

  static Future<({T? value, ClassifiedError? error})> _optionalClassified<T>(
    Future<T> request,
    int seconds,
  ) async {
    try {
      return (
        value: await request.timeout(Duration(seconds: seconds)),
        error: null,
      );
    } on Exception catch (e) {
      return (value: null, error: classifyNetworkError(e));
    } on TypeError catch (e) {
      return (value: null, error: classifyNetworkError(e));
    }
  }

  @override
  Future<List<Category>> categories() async {
    final groups = await _optional(primary.categories(), 6) ?? [];
    final result = <Category>[];
    final names = <String>{};
    for (final c in groups) {
      if (names.add(c.name)) {
        _categories[c.id] = c.name;
        result.add(c);
      }
    }
    for (final c in await super.categories()) {
      if (names.add(c.name)) result.add(c);
    }
    return result;
  }

  Film _primaryFilm(Film f, {String? id}) {
    final key = directId(f);
    return Film.fromJson({
      ...f.toJson(),
      'id': id ?? (key == f.id ? 'dsx:${f.id}' : key),
      'metadata': {'primaryId': f.id},
      'lines': [
        for (final line in f.lines)
          if (line.episodes.isNotEmpty)
            PlayLine(
              line.name == '大师兄' ? line.name : '大师兄 · ${line.name}',
              line.episodes,
              {
                ...line.metadata,
                'primaryId': f.id,
                'code': 'dsx:${line.metadata['code'] ?? line.name}',
                'originalCode': line.metadata['code'],
              },
            ).toJson(),
      ],
    });
  }

  @override
  Future<CatalogPage> browse({
    void Function(CatalogPage)? onPreview,
    String category = '',
    String query = '',
    int page = 1,
    Map<String, String> filters = const {},
  }) async {
    final home = category.isEmpty && query.isEmpty;
    if (home && page == 1) {
      _homeRevision++;
      _deferredHome = null;
      _homeOffset = false;
    }
    final revision = _homeRevision;
    final offset = home && _homeOffset ? 1 : 0;
    final rank = category.startsWith('@rank:');
    final usePrimary =
        (category.isEmpty || _categories.containsKey(category)) &&
        !(page > 1 && (home || rank));
    final main = usePrimary
        ? _optionalClassified(
            primary.browse(
              category: category,
              query: query,
              page: page,
              filters: filters,
            ),
            home ? 8 : 9,
          )
        : null;
    final extra = rank || filters.values.any((v) => v.isNotEmpty)
        ? null
        : offset == 1 && page == 2 && _deferredHome != null
        ? _deferredHome
        : _optional(
            super.browse(
              category: _categories[category] ?? category,
              query: query,
              page: page - offset,
            ),
            10,
          );
    var previewEmitted = false;
    void emitPreview(CatalogPage? firstPart, CatalogPage? secondPart) {
      if (previewEmitted || onPreview == null) return;
      final preview = _merge(firstPart, secondPart, page, offset, home);
      if (preview.items.isNotEmpty) {
        previewEmitted = true;
        onPreview(preview);
      }
    }

    if (onPreview != null && main != null && extra != null) {
      unawaited(
        main.then((res) {
          if (res.value != null && res.value!.items.isNotEmpty) {
            emitPreview(res.value, null);
          }
        }),
      );
      unawaited(
        extra.then((sec) {
          if (sec != null && sec.items.isNotEmpty) {
            emitPreview(null, sec);
          }
        }),
      );
    }
    final mainResult = main == null ? null : await main;
    final first = mainResult?.value;
    if (onPreview != null &&
        first != null &&
        first.items.isNotEmpty &&
        extra != null) {
      emitPreview(first, null);
    }
    final second =
        onPreview == null &&
            home &&
            first != null &&
            first.items.isNotEmpty &&
            extra != null
        ? await extra.timeout(
            const Duration(milliseconds: 1400),
            onTimeout: () {
              if (revision == _homeRevision) {
                _deferredHome = extra;
                _homeOffset = true;
              }
              return null;
            },
          )
        : await extra;
    if (offset == 1 && page == 2 && revision == _homeRevision) {
      _deferredHome = null;
    }
    final nextUsingBackup =
        page == 1 && query.isEmpty ? usePrimary && first == null : usingBackup;
    lastLoad = CatalogLoadSummary(
      isSearch: query.isNotEmpty,
      primaryAttempted: usePrimary,
      primarySucceeded: first != null,
      primaryItems: first?.items.length ?? 0,
      primaryError: mainResult?.error,
      directSucceededSites: second == null ? 0 : lastDirectSucceededSites,
      directTotalSites: enabledSites.length,
      directItems: second?.items.length ?? 0,
      usingBackup: nextUsingBackup,
      at: DateTime.now(),
    );
    if (first == null && second == null) {
      final hint = mainResult?.error?.hint;
      throw FormatException(
        hint == null
            ? '片源暂时无法连接，请在“我的 → 片源测速”查看诊断或重新加载'
            : '片源暂时无法连接（${mainResult!.error!.shortText}），请在“我的 → 片源测速”查看诊断',
      );
    }
    if (page == 1 && query.isEmpty) usingBackup = usePrimary && first == null;
    return _merge(first, second, page, offset, home);
  }

  CatalogPage _merge(
    CatalogPage? first,
    CatalogPage? second,
    int page,
    int offset,
    bool home,
  ) {
    final films = <String, Film>{};
    for (final f in first?.items ?? const <Film>[]) {
      if (f.title.trim().isEmpty || int.tryParse(f.id) == null) continue;
      var item = _primaryFilm(f);
      final previous = films[item.id];
      if (previous != null) {
        if (sameRecoveryFilm(previous, item)) continue;
        item = _primaryFilm(f, id: 'dsx:${f.id}');
      }
      films[item.id] = item;
    }
    for (final f in second?.items ?? const <Film>[]) {
      final prior = films[f.id];
      if (prior == null) {
        films[f.id] = f;
      } else if (sameRecoveryFilm(prior, f)) {
        final merged = prior.withLines([...prior.lines, ...f.lines]);
        films[f.id] = prior.poster.isEmpty && f.poster.isNotEmpty
            ? Film.fromJson({...merged.toJson(), 'poster': f.poster})
            : merged;
      } else {
        final meta = f.lines.first.metadata;
        final id = "${meta['code']}:${meta['siteId']}";
        films[id] = Film.fromJson({...f.toJson(), 'id': id});
      }
    }
    final pages = [
      page,
      first?.pages ?? 1,
      if (home && page == 1 && _deferredHome != null) 2,
      (second?.pages ?? 1) + offset,
    ].reduce((a, b) => a > b ? a : b);
    return CatalogPage(films.values.toList(), page, pages);
  }

  Future<Film?> _primaryDetail(Film film) async {
    String? id = film.metadata['primaryId'] as String?;
    if (id == null) {
      final results = await primary.browse(query: film.title);
      final matches = results.items
          .where((f) => sameRecoveryFilm(film, f))
          .toList();
      if (matches.length != 1) return null;
      id = matches.single.id;
    }
    if (int.tryParse(id) == null) return null;
    final raw = await primary.detail(Film(id: id, title: film.title));
    if (raw.id != id ||
        normalizedTitle(raw.title) != normalizedTitle(film.title)) {
      return null;
    }
    if (film.year.isNotEmpty && raw.year.isNotEmpty && raw.year != film.year) {
      return null;
    }
    if (film.metadata['primaryId'] == null && !sameRecoveryFilm(film, raw)) {
      return null;
    }
    return _primaryFilm(
      raw,
      id: film.id.startsWith('dsx:') && film.year.isEmpty ? null : film.id,
    );
  }

  /// Start the main route immediately. The player can attach slower matches
  /// later without changing the index of the episode already playing.
  Future<(Film, Future<Film?>?)> open(Film film, {bool refresh = false}) async {
    final main = _optional(_primaryDetail(film), refresh ? 10 : 5);
    // End collection before the outer timeout so a stalled site cannot
    // discard the matches already returned by the other sites.
    Future<Film?> direct(Film target) => _optional(
      directDetail(
        target,
        waitForAll: true,
        deadline: Duration(seconds: refresh ? 14 : 7),
      ),
      refresh ? 15 : 8,
    );
    final early = film.year.isNotEmpty || film.metadata['primaryId'] == null
        ? direct(film)
        : null;
    final first = await main;
    final second = early ?? direct(first ?? film);
    if (first == null || !first.playable) {
      final backup = await second;
      if (backup != null && backup.playable) return (backup, null);
      if (first != null) return (first, null);
      throw const FormatException('大师兄和已启用的直连站均未找到匹配影片');
    }
    return (first, second);
  }

  @override
  Future<Film> detail(Film film, {bool waitForAll = false}) async {
    final (first, extra) = await open(film, refresh: waitForAll);
    return supplement(first, await extra);
  }

  @override
  Future<Film> refreshForRecovery(Film film) => detail(film, waitForAll: true);

  // Keep validated media only in this provider, never in history or on disk.
  final _ready = <String, (Stopwatch, Episode)>{};
  final _pending = <String, _PendingResolve>{};
  final _failedRecently = <String, Stopwatch>{};
  // Per-key invalidation version. Every task captures the version at start and
  // may only write/delete caches while it still owns both the version and the
  // current _pending entry for that key.
  final _keyVersions = <String, int>{};
  String _key(Film f, PlayLine l, Episode e, bool ads) =>
      jsonEncode([f.id, l.metadata, e.toJson(), ads]);

  bool _owns(String key, _PendingResolve task) =>
      identical(_pending[key], task) &&
      (_keyVersions[key] ?? 0) == task.version;

  void _invalidateKey(String key) {
    _keyVersions[key] = (_keyVersions[key] ?? 0) + 1;
    _ready.remove(key);
    _failedRecently.remove(key);
    _pending.remove(key);
  }

  void invalidate(Film film, PlayLine line, Episode episode) {
    _invalidateKey(_key(film, line, episode, filterAds()));
  }

  void _purgeExpired() {
    _failedRecently.removeWhere((_, v) => v.elapsed >= failedCooldown);
    _ready.removeWhere((_, v) => v.$1.elapsed >= readyTtl);
  }

  static bool _isDirectMedia(String url) {
    final uri = Uri.tryParse(url);
    return uri != null &&
        ['http', 'https'].contains(uri.scheme) &&
        uri.host.isNotEmpty &&
        uri.userInfo.isEmpty &&
        RegExp(r'\.(m3u8|mp4)$', caseSensitive: false).hasMatch(uri.path);
  }

  Episode _validateResolved(
    Episode resolved,
    PlayLine line,
    Episode requested,
  ) {
    if (resolved.url.trim().isEmpty) {
      throw const FormatException('线路解析未返回有效媒体地址');
    }
    final parserDriven =
        (line.metadata['parse_api']?.toString().trim().isNotEmpty ?? false) ||
        line.metadata['parse_secret'] == true;
    if (!_isDirectMedia(requested.url) &&
        parserDriven &&
        resolved.url == requested.url) {
      // Never let a failed/unrefreshed parser silently hand back the opaque
      // original identifier as if it had been refreshed.
      throw const FormatException('线路解析未刷新媒体地址，请稍后重试');
    }
    return resolved;
  }

  Future<(int, int, Episode)?> fastest(
    Film film,
    List<(int, int, bool)> choices,
  ) async {
    final best = Completer<(int, int, Episode)?>();
    final candidates = choices.take(2).toList();
    var remaining = candidates.length;
    if (remaining == 0) return null;
    for (final (l, e, _) in candidates) {
      final line = film.lines[l];
      unawaited(
        resolveEpisode(
          recoveryFilmForLine(film, line),
          line,
          line.episodes[e],
        ).then<void>(
          (media) {
            if (!best.isCompleted) best.complete((l, e, media));
          },
          onError: (Object error) {
            if (--remaining == 0 && !best.isCompleted) best.complete(null);
          },
        ),
      );
    }
    return best.future;
  }

  @override
  Future<Episode> resolveEpisode(Film film, PlayLine line, Episode episode) =>
      _resolveEpisode(film, line, episode, refresh: false);

  /// Manual retry / expired revalidation: atomically invalidate this exact
  /// candidate key and start a fresh resolve with the same ad-filter snapshot.
  Future<Episode> resolveEpisodeFresh(
    Film film,
    PlayLine line,
    Episode episode,
  ) => _resolveEpisode(film, line, episode, refresh: true);

  Future<Episode> _resolveEpisode(
    Film film,
    PlayLine line,
    Episode episode, {
    required bool refresh,
  }) {
    // Snapshot the ad option with the request: a later settings change uses a
    // different key and the old task must not write into the new cache.
    final ads = filterAds();
    final key = _key(film, line, episode, ads);
    if (refresh) _invalidateKey(key);
    _purgeExpired();
    if (!refresh) {
      if (_failedRecently.containsKey(key)) {
        return Future.error(const FormatException('线路刚刚解析失败，请稍后重试'));
      }
      final cached = _ready[key];
      if (cached != null) return Future.value(cached.$2);
      final existing = _pending[key];
      if (existing != null) return existing.future;
    }
    final pending = _PendingResolve(_keyVersions[key] ?? 0);
    final future = _resolve(film, line, episode, ads)
        .timeout(const Duration(seconds: 8))
        .then(
          (media) {
            // Only the task still owning this key/version may write its result.
            if (!_owns(key, pending)) return media;
            if (_ready.length >= 12) _ready.remove(_ready.keys.first);
            _ready[key] = (Stopwatch()..start(), media);
            return media;
          },
          onError: (Object error, StackTrace trace) {
            if (_owns(key, pending)) {
              if (_failedRecently.length >= 12) {
                _failedRecently.remove(_failedRecently.keys.first);
              }
              _failedRecently[key] = Stopwatch()..start();
            }
            Error.throwWithStackTrace(error, trace);
          },
        )
        .whenComplete(() {
          if (_owns(key, pending)) _pending.remove(key);
        });
    pending.future = future;
    _pending[key] = pending;
    return future;
  }

  Future<Episode> _resolve(
    Film film,
    PlayLine line,
    Episode episode,
    bool ads,
  ) async {
    if (line.metadata.containsKey('primaryId')) {
      final id = line.metadata['primaryId'];
      if (id is! String || id.isEmpty) {
        // A primary line with corrupted metadata must fail locally instead of
        // silently falling back to a direct/raw episode path.
        throw const FormatException('此线路缺少有效的原始标识，请切换线路');
      }
      final original = PlayLine(line.name, line.episodes, {
        ...line.metadata,
        'code': line.metadata['originalCode'],
      });
      final resolved = await primary.resolveEpisode(
        Film(id: id, title: film.title),
        original,
        episode,
      );
      return _validateResolved(resolved, line, episode);
    }
    // Direct lines validate the enabled site and media URL locally and always
    // run a fresh MediaProbe check with the captured ad-filter snapshot.
    if (line.metadata['siteId'] == null ||
        !enabledSites.contains(line.metadata['code']) ||
        !_isDirectMedia(episode.url)) {
      throw const FormatException('此线路不支持直连播放');
    }
    return MediaProbe.check(
      Episode(episode.name, episode.url, episode.headers),
      filterAds: ads,
    );
  }
}

class _PendingResolve {
  final int version;
  late final Future<Episode> future;
  _PendingResolve(this.version);
}

Film supplement(Film first, Film? extra) {
  if (extra == null || !sameRecoveryFilm(first, extra)) return first;
  final codes = first.lines.map((l) => l.metadata['code']).toSet();
  final added = extra.lines
      .where(
        (l) =>
            l.metadata['siteId'] != null &&
            l.episodes.isNotEmpty &&
            codes.add(l.metadata['code']),
      )
      .toList();
  return added.isEmpty ? first : first.withLines([...first.lines, ...added]);
}
