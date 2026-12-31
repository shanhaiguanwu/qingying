import 'dart:async';

import 'package:dio/dio.dart';

import '../domain/models.dart';
import 'catalog.dart';
import 'catalog_diagnostics.dart';
import 'media_probe.dart';
import 'source_recovery.dart';

const directSource = SourceConfig(
  name: '多源直连',
  kind: 'direct',
  endpoint: 'catalog-v1',
);

class ResourceSite {
  final String code, name;

  /// 可以是主机名（补全为 `https://<host>/api.php/provide/vod/`），也可以是
  /// 完整 API 地址（例如带 `/from/<code>/` 的轻量入口或 HTTP 源）。
  final List<String> hosts;
  const ResourceSite(this.code, this.name, this.hosts);
}

const resourceSites = [
  ResourceSite('lzm3u8', '量子资源', ['lzzyapi.com']),
  ResourceSite('bfzym3u8', '暴风资源', ['apibfzy.com']),
  ResourceSite('jinyingm3u8', '金鹰资源', [
    'http://jyzyapi.com/provide/vod/from/jinyingm3u8',
    'https://jyzyapi.com/provide/vod/from/jinyingm3u8',
  ]),
  ResourceSite('slm3u8', '森林资源', [
    'http://slapibf.com/api.php/provide/vod',
    'https://slapibf.com/api.php/provide/vod',
  ]),
  ResourceSite('sdm3u8', '闪电资源', [
    'http://sdzyapi.com/api.php/provide/vod',
    'https://sdzyapi.com/api.php/provide/vod',
  ]),
  ResourceSite('zuidam3u8', '最大资源', [
    'http://zuidazy.me/api.php/provide/vod/',
    'https://api.zuidapi.com/api.php/provide/vod',
  ]),
];

String _siteEndpoint(String host) {
  final value = host.trim();
  if (value.startsWith('http://') || value.startsWith('https://')) {
    return value.endsWith('/') ? value : '$value/';
  }
  return 'https://$value/api.php/provide/vod/';
}

String directId(Film film) {
  final year = film.year.trim();
  if (!RegExp(r'^\d{4}$').hasMatch(year) ||
      normalizedTitle(film.title).isEmpty) {
    return film.id;
  }
  return 'vod:${normalizedTitle(film.title)}:$year';
}

class DirectCatalog extends CatalogProvider {
  @override
  SourceConfig get config => directSource;
  final bool Function() filterAds;
  final Map<ResourceSite, List<MacCmsProvider>> _providers = {};
  final Map<String, DateTime> _failed = {};
  final Map<String, int> _failures = {};
  final Map<String, String> status = {};
  final Map<String, ClassifiedError> siteErrors = {};
  final Map<String, Object> _lastRawErrors = {};
  int lastDirectSucceededSites = 0;
  int lastDirectTotalSites = 0;
  int lastDirectItems = 0;
  CatalogLoadSummary? lastLoad;
  Set<String> get enabledSites => _providers.keys.map((s) => s.code).toSet();
  Future<void> probeSite(ResourceSite site) async {
    if (!_providers.containsKey(site)) throw const FormatException('未启用');
    _lastRawErrors.remove(site.code);
    final page = await _load(site, force: true);
    if (page == null) {
      final raw = _lastRawErrors[site.code];
      if (raw != null) throw raw;
      throw const FormatException('无有效目录');
    }
    if (page.items.isEmpty) {
      throw const FormatException('无有效目录');
    }
  }

  final Map<String, Map<String, String>> _categoryIds = {};
  // Only trust the exact in-memory result of a recent browse, never saved URLs.
  final _fresh = Expando<Stopwatch>();
  bool _isFresh(Film film) {
    final age = _fresh[film];
    return age != null && age.elapsed < const Duration(minutes: 2);
  }

  static const _timeout = Duration(seconds: 12);
  static const _failBackoffSeconds = [5, 10, 20, 40];
  static const _groups = [
    '电影',
    '剧集',
    '综艺',
    '动漫',
    '短剧',
    '纪录片',
    '国产剧',
    '韩国剧',
    '日本剧',
    '欧美剧',
    '动作片',
    '喜剧片',
    '科幻片',
    '悬疑片',
    '剧情片',
  ];
  static const _aliases = {
    '电影片': '电影',
    '连续剧': '剧集',
    '电视剧': '剧集',
    '综艺片': '综艺',
    '动漫片': '动漫',
    '记录片': '纪录片',
    '短剧大全': '短剧',
    '国产剧集': '国产剧',
  };
  DirectCatalog({
    required this.filterAds,
    Set<String> disabled = const {},
    Dio? client,
  }) {
    final http =
        client ??
        Dio(
          BaseOptions(
            connectTimeout: const Duration(seconds: 5),
            receiveTimeout: const Duration(seconds: 12),
            sendTimeout: const Duration(seconds: 5),
            followRedirects: false,
          ),
        );
    for (final site in resourceSites) {
      if (disabled.contains(site.code)) continue;
      _providers[site] = [
        for (final host in site.hosts)
          MacCmsProvider(
            SourceConfig(name: site.name, endpoint: _siteEndpoint(host)),
            client: http,
          ),
      ];
    }
  }

  @override
  Future<List<Category>> categories() async => [
    for (final group in _groups) Category(group, group),
  ];

  static bool _media(String url) {
    final u = Uri.tryParse(url);
    return u != null &&
        ['http', 'https'].contains(u.scheme) &&
        u.host.isNotEmpty &&
        u.userInfo.isEmpty &&
        RegExp(r'\.(m3u8|mp4)$', caseSensitive: false).hasMatch(u.path);
  }

  static final _promo = RegExp(
    r'添加微信|扫码下载|广告招商|最新网址|博彩推广|点击下载|永久域名|关注公众号|防走失|备用网址|广告合作|下载APP|https?://|www\.',
    caseSensitive: false,
  );
  static String _clean(String s) =>
      cleanHtml(s)
          .split(RegExp(r'[\r\n]+'))
          .where((line) => !_promo.hasMatch(line))
          .join(' ')
          .trim();

  static Film? _map(ResourceSite site, Film f) {
    if (f.id.isEmpty ||
        f.title.trim().isEmpty ||
        _promo.hasMatch(f.title) ||
        RegExp('直播|广告|解说|预告片|伦理片').hasMatch(f.genre)) {
      return null;
    }
    final episodes = <Episode>[];
    for (final line in f.lines) {
      if (line.name.toLowerCase() != site.code) continue;
      for (final ep in line.episodes) {
        if (!_media(ep.url) ||
            _promo.hasMatch(ep.name) ||
            RegExp(r'^(广告|推广|赞助|福利|下载|广告位)').hasMatch(ep.name)) {
          continue;
        }
        episodes.add(Episode(ep.name.trim(), ep.url));
      }
    }
    if (episodes.isEmpty) return null;
    final id = directId(f);
    return Film(
      id: id == f.id ? '${site.code}:${f.id}' : id,
      title: f.title.trim(),
      year: f.year.trim(),
      area: _clean(f.area),
      genre: _clean(f.genre),
      poster: f.poster,
      director: _clean(f.director),
      actors: _clean(f.actors),
      score: _clean(f.score),
      description: _clean(f.description),
      remarks: _clean(f.remarks),
      lines: [
        PlayLine(site.name, episodes, {'code': site.code, 'siteId': f.id}),
      ],
    );
  }

  void _markFailed(String url) {
    final failures = (_failures[url] ?? 0) + 1;
    _failures[url] = failures;
    final index = failures > _failBackoffSeconds.length
        ? _failBackoffSeconds.length - 1
        : failures - 1;
    _failed[url] = DateTime.now().add(
      Duration(seconds: _failBackoffSeconds[index]),
    );
  }

  Future<({MacCmsProvider provider, CatalogPage page})?> _tryProvider(
    ResourceSite site,
    MacCmsProvider p, {
    String category = '',
    String query = '',
    int page = 1,
    Film? target,
  }) async {
    try {
      final url = p.config.endpoint;
      String type = '';
      if (category.isNotEmpty) {
        final map = _categoryIds[url] ??= {
          for (final c in await p.categories())
            _aliases[c.name] ?? c.name: c.id,
        };
        if (!map.containsKey(category)) {
          return (provider: p, page: const CatalogPage([], 1, 1));
        }
        type = map[category]!;
      }
      final known = target?.lines
          .where((l) => l.metadata['code'] == site.code)
          .firstOrNull
          ?.metadata['siteId'];
      CatalogPage result;
      if (target != null && known is String && known.isNotEmpty) {
        if (_isFresh(target)) {
          final line = target.lines.firstWhere(
            (l) => l.metadata['code'] == site.code,
          );
          return (
            provider: p,
            page: CatalogPage(
              [
                target.withLines([line]),
              ],
              1,
              1,
            ),
          );
        }
        Film? item;
        try {
          item = await p.detail(Film(id: known, title: target.title));
        } on FormatException {
          // A site can renumber or remove a listing without going offline.
        }
        final mappedItem = item == null ? null : _map(site, item);
        if (mappedItem == null || !sameRecoveryFilm(target, mappedItem)) {
          result = await p.browse(query: query);
        } else {
          result = CatalogPage([item!], 1, 1);
        }
      } else {
        result = await p.browse(category: type, query: query, page: page);
      }
      final mapped = result.items
          .map((item) => _map(site, item))
          .whereType<Film>()
          .toList();
      _failed.remove(url);
      _failures.remove(url);
      siteErrors.remove(site.code);
      _lastRawErrors.remove(site.code);
      return (provider: p, page: CatalogPage(mapped, page, result.pages));
    } on TypeError catch (e) {
      _markFailed(p.config.endpoint);
      _lastRawErrors[site.code] = e;
      siteErrors[site.code] = classifyNetworkError(e);
      return null;
    } on Exception catch (e) {
      _markFailed(p.config.endpoint);
      _lastRawErrors[site.code] = e;
      siteErrors[site.code] = classifyNetworkError(e);
      return null;
    }
  }

  Future<CatalogPage?> _load(
    ResourceSite site, {
    bool force = false,
    String category = '',
    String query = '',
    int page = 1,
    Film? target,
  }) async {
    final providers = _providers[site]!;
    final now = DateTime.now();
    final available = providers
        .where((p) => !(_failed[p.config.endpoint]?.isAfter(now) ?? false))
        .toList();
    if (available.isEmpty &&
        !force &&
        target == null &&
        _providers.values
            .expand((v) => v)
            .any((p) => !(_failed[p.config.endpoint]?.isAfter(now) ?? false))) {
      return null;
    }
    final choices = force || available.isEmpty ? providers : available;
    if (choices.isEmpty) return null;

    final winner = Completer<({MacCmsProvider provider, CatalogPage page})?>();
    var pending = choices.length;
    for (final p in choices) {
      unawaited(
        _tryProvider(
              site,
              p,
              category: category,
              query: query,
              page: page,
              target: target,
            )
            .then((result) {
              if (result != null && !winner.isCompleted) {
                winner.complete(result);
              }
            })
            .whenComplete(() {
              pending--;
              if (pending == 0 && !winner.isCompleted) winner.complete(null);
            }),
      );
    }
    final result = await winner.future;
    if (result == null) {
      status[site.code] = '暂不可用';
      return null;
    }
    status[site.code] = result.provider == providers.first ? '主站可用' : '备用站可用';
    return result.page;
  }

  Future<List<CatalogPage>> _collect({
    bool waitForAll = false,
    Duration? deadline,
    String category = '',
    String query = '',
    int page = 1,
    Film? target,
  }) async {
    final pages = <ResourceSite, CatalogPage>{};
    final done = Completer<void>();
    var pending = _providers.length;
    Timer? grace;
    void finish() {
      if (!done.isCompleted) done.complete();
    }

    if (pending == 0) throw const FormatException('请至少启用一个资源站');
    for (final site in _providers.keys) {
      _load(site, category: category, query: query, page: page, target: target)
          .then((result) {
            if (done.isCompleted) return;
            if (result != null) {
              pages[site] = result;
              if (!waitForAll &&
                  result.items.any(
                    (f) => target == null || sameRecoveryFilm(target, f),
                  )) {
                final fresh = target != null && _isFresh(target);
                grace ??= Timer(
                  Duration(
                    milliseconds: fresh
                        ? 350
                        : (query.isEmpty && category.isEmpty ? 2200 : 2600),
                  ),
                  finish,
                );
              }
            }
          })
          .onError((Object error, StackTrace trace) {
            status[site.code] = '响应格式异常';
          })
          .whenComplete(() {
            if (--pending == 0) finish();
          });
    }
    final timer = Timer(
      deadline ?? (waitForAll ? const Duration(seconds: 14) : _timeout),
      finish,
    );
    await done.future;
    timer.cancel();
    grace?.cancel();
    lastDirectSucceededSites = pages.length;
    lastDirectTotalSites = _providers.length;
    if (pages.isEmpty) {
      throw const FormatException('资源站暂时无法连接，请检查网络或到“我的”调整资源站');
    }
    return [
      for (final s in _providers.keys)
        if (pages[s] != null) pages[s]!,
    ];
  }

  @override
  Future<CatalogPage> browse({
    String category = '',
    String query = '',
    int page = 1,
    Map<String, String> filters = const {},
  }) async {
    final results = await _collect(
      category: category,
      query: query,
      page: page,
    );
    final films = <String, Film>{};
    var pages = page;
    for (final result in results) {
      if (result.pages > pages) pages = result.pages;
      for (final film in result.items) {
        final existing = films[film.id];
        if (existing == null) {
          films[film.id] = film;
          continue;
        }
        if (!sameRecoveryFilm(existing, film)) {
          final meta = film.lines.first.metadata;
          final id = "${meta['code']}:${meta['siteId']}";
          films[id] = Film.fromJson({...film.toJson(), 'id': id});
          continue;
        }
        if (existing.lines.any(
          (l) => l.metadata['code'] == film.lines.first.metadata['code'],
        )) {
          continue;
        }
        films[film.id] = existing.withLines([...existing.lines, ...film.lines]);
      }
    }
    final stamp = Stopwatch()..start();
    for (final film in films.values) {
      _fresh[film] = stamp;
    }
    lastDirectItems = films.length;
    lastLoad = CatalogLoadSummary(
      isSearch: query.isNotEmpty,
      primaryAttempted: false,
      primarySucceeded: false,
      primaryItems: 0,
      primaryError: null,
      directSucceededSites: lastDirectSucceededSites,
      directTotalSites: lastDirectTotalSites,
      directItems: films.length,
      usingBackup: false,
      at: DateTime.now(),
    );
    return CatalogPage(films.values.toList(), page, pages);
  }

  @override
  Future<Film> refreshForRecovery(Film film) {
    _fresh[film] = null;
    return detail(film, waitForAll: true);
  }

  @override
  Future<Film> detail(Film film, {bool waitForAll = false}) =>
      directDetail(film, waitForAll: waitForAll);

  Future<Film> directDetail(
    Film film, {
    required bool waitForAll,
    Duration? deadline,
  }) async {
    final matches = <Film>[];
    final current = film.lines
        .where(
          (l) =>
              l.metadata['siteId'] != null &&
              _providers.keys.any((s) => s.code == l.metadata['code']) &&
              l.episodes.every((e) => _media(e.url)),
        )
        .toList();
    try {
      final results = await _collect(
        query: film.title,
        target: film,
        waitForAll: waitForAll,
        deadline: deadline,
      );
      for (final result in results) {
        final match = result.items
            .where((v) => sameRecoveryFilm(film, v))
            .firstOrNull;
        if (match != null) matches.add(match);
      }
    } on FormatException {
      if (current.isEmpty) rethrow;
    }
    final lines = <String, PlayLine>{};
    for (final l in [...matches.expand((f) => f.lines), ...current]) {
      lines.putIfAbsent(l.metadata['code'] as String, () => l);
    }
    if (lines.isEmpty) {
      throw const FormatException('已启用的资源站没有匹配的同名同年影片，请搜索其他片名或调整片源');
    }
    return Film.fromJson({
      ...((matches.firstOrNull ?? film).toJson()),
      'id': film.id,
      'lines': lines.values.map((l) => l.toJson()).toList(),
    });
  }

  @override
  Future<Episode> resolveEpisode(
    Film film,
    PlayLine line,
    Episode episode,
  ) async {
    if (line.metadata['siteId'] == null ||
        !enabledSites.contains(line.metadata['code']) ||
        !_media(episode.url)) {
      throw const FormatException('此线路不支持直连播放');
    }
    return MediaProbe.check(episode, filterAds: filterAds());
  }
}
