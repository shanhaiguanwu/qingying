import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'app_updater.dart';
import 'data/catalog.dart';
import 'data/direct_catalog.dart';
import 'data/hybrid_catalog.dart';
import 'data/original_catalog.dart';
import 'data/original_update.dart';
import 'data/library_store.dart';
import 'data/media_probe.dart';
import 'data/hls_ads.dart';
import 'data/ad_source_rules.dart';
export 'data/ad_source_rules.dart';
import 'data/source_config_transfer.dart';
import 'domain/models.dart';
import 'domain/social.dart';
import 'data/social_api.dart';
import 'platform/native_bridge.dart';
import 'platform/video_quality.dart';

// Keep the existing opt-in build for users who supply all sources themselves.
const enableOriginalSource = !bool.fromEnvironment('PUBLIC_BUILD');
const hasPrimaryConfig =
    enableOriginalSource &&
    String.fromEnvironment('ORIGINAL_SIGN_MD5') != '' &&
    String.fromEnvironment('ORIGINAL_APK_LENGTH') != '' &&
    String.fromEnvironment('ORIGINAL_RSA_KEY_B64') != '';

class AppState extends ChangeNotifier {
  final SharedPreferences prefs;
  final LibraryStore library;
  final String localCatalogHost;
  final AppUpdater updater;
  late final AdSourceMarkStore adSourceMarks;
  late CatalogProvider provider;
  SourceConfig? source;
  bool dark = false;
  bool autoNext = true;
  bool get autoUpdateSource => prefs.getBool('autoUpdateSource') ?? true;
  bool get filterAds => prefs.getBool('filterAds') ?? true;
  VideoRenderProfile get renderProfile =>
      videoRenderProfileFromKey(prefs.getString('videoRenderProfile'));
  Future<void> setRenderProfile(VideoRenderProfile profile) async {
    await prefs.setString('videoRenderProfile', profile.key);
    notifyListeners();
  }
  SourceAdMark adSourceMark(String sourceKey) {
    return adSourceMarks.mark(sourceKey);
  }

  String adSourceLabel(String sourceKey) => adSourceMarks.label(sourceKey);

  Future<void> setAdSourceMark(String sourceKey, SourceAdMark mark) async {
    await adSourceMarks.setManual(sourceKey, mark);
    notifyListeners();
  }

  Future<void> recordAdSourceVerdict(
    String sourceKey,
    AdFilterVerdict verdict,
  ) async {
    await adSourceMarks.recordAutomatic(sourceKey, verdict);
    notifyListeners();
  }
  bool get usePrimary =>
      hasPrimaryConfig && (prefs.getBool('usePrimary') ?? true);
  OriginalProvider? get original => switch (provider) {
    HybridCatalog p => p.primary,
    OriginalProvider p => p,
    _ => null,
  };
  AccountSession? session;
  bool get hasAccount =>
      provider is OriginalProvider && session?.sourceId == sourceId;
  SocialApi? get social => provider is OriginalProvider
      ? SocialApi(provider as OriginalProvider)
      : null;
  int skipIntro = 0, skipOutro = 0;
  AppState(
    this.prefs,
    this.library, {
    AppUpdater? updateService,
    this.localCatalogHost = OriginalRoute.localCatalogHost,
  })
    : updater = updateService ?? AppUpdater(prefs) {
    adSourceMarks = AdSourceMarkStore(prefs);
    dark = prefs.getBool('dark') ?? false;
    autoNext = prefs.getBool('autoNext') ?? true;
    skipIntro = prefs.getInt('skipIntro') ?? 0;
    skipOutro = prefs.getInt('skipOutro') ?? 0;
    final saved = prefs.getString('source');
    if (saved != null) {
      try {
        source = SourceConfig.fromJson(jsonDecode(saved));
      } catch (_) {}
    }
    if (!enableOriginalSource && source?.kind != 'maccms') {
      source = null;
      provider = EmptyProvider();
      return;
    }
    if (source == null ||
        source!.kind == 'direct' ||
        source!.identity == originalSource.identity ||
        (source!.kind == 'original' &&
            source!.endpoint == legacyOriginalSourceEndpoint)) {
      source = directSource;
    }
    provider = createProvider(source!);
  }

  CatalogProvider createProvider(SourceConfig value) {
    if (!enableOriginalSource && value.kind != 'maccms') {
      throw const FormatException('此构建仅支持自定义片源');
    }
    if (value.kind == 'direct') {
      final disabled =
          prefs.getStringList('disabledSites')?.toSet() ?? <String>{};
      if (resourceSites.every((site) => disabled.contains(site.code))) {
        disabled.clear();
      }
      if (usePrimary) {
        return HybridCatalog(
          _original(originalSource, anonymous: true),
          filterAds: () => filterAds,
          disabled: disabled,
        );
      }
      return DirectCatalog(filterAds: () => filterAds, disabled: disabled);
    }
    if (value.kind != 'original') return MacCmsProvider(value);
    return _original(value);
  }

  OriginalProvider _original(SourceConfig value, {bool anonymous = false}) {
    final original = OriginalProvider(
      value,
      null,
      anonymous
          ? null
          : () => session?.sourceId == value.identity ? session!.token : '',
      (episode) => MediaProbe.check(episode, filterAds: filterAds),
    );
    if (autoUpdateSource) {
      original.enableUpdates(
        prefs.getString(OriginalRoute.cacheKey),
        (route) {
          if (!identical(this.original, original)) return;
          if (route == null) {
            prefs.remove(OriginalRoute.cacheKey);
          } else {
            prefs.setString(OriginalRoute.cacheKey, route);
          }
          notifyListeners();
        },
        localCandidate: OriginalRoute.fromLocalHost(localCatalogHost),
      );
    }
    return original;
  }

  Future<void> setAutoUpdateSource(bool enabled) async {
    await prefs.setBool('autoUpdateSource', enabled);
    if (!enabled) await prefs.remove(OriginalRoute.cacheKey);
    provider = createProvider(source!);
    notifyListeners();
  }

  String get sourceId => provider.config.identity;
  Future<void> setPrimary(bool enabled) async {
    await prefs.setBool('usePrimary', enabled);
    await setSource(directSource);
  }

  Future<void> setEnabledSites(Set<String> enabled) async {
    final disabled = resourceSites
        .where((s) => !enabled.contains(s.code))
        .map((s) => s.code)
        .toList();
    if (disabled.length == resourceSites.length) {
      throw const FormatException('请至少启用一个资源站');
    }
    await prefs.setStringList('disabledSites', disabled);
    await setSource(directSource);
  }

  bool allowsFilm(Film film) =>
      film.genre != '直播' &&
      !film.lines.any((line) => line.metadata['code'] == 'dsxzb') &&
      (provider is! OriginalProvider || film.typeId != '58');
  Future<void> setSource(SourceConfig value) async {
    provider = createProvider(value);
    source = value;
    await prefs.setString('source', jsonEncode(value.toJson()));
    notifyListeners();
  }

  /// 导出当前片源以及片源相关的开关，返回可复制的 JSON 文本。
  String exportSourceConfig() {
    final current = source;
    if (current == null || current.kind == 'empty') {
      throw const FormatException('还没有可导出的片源配置');
    }
    return encodeSourceConfigBundle(
      SourceConfigBundle(
        source: current,
        disabledSites:
            prefs.getStringList('disabledSites')?.toSet() ?? const {},
        usePrimary: prefs.getBool('usePrimary') ?? true,
        autoUpdateSource: autoUpdateSource,
      ),
    );
  }

  /// 导入并应用 [exportSourceConfig] 生成的片源配置。
  Future<void> importSourceConfig(String text) async {
    final bundle = decodeSourceConfigBundle(text);
    if (!enableOriginalSource && bundle.source.kind != 'maccms') {
      throw const FormatException('此构建仅支持自定义片源');
    }
    final validCodes = resourceSites.map((site) => site.code).toSet();
    final disabled = bundle.disabledSites.where(validCodes.contains).toList();
    await prefs.setStringList('disabledSites', disabled);
    await prefs.setBool('usePrimary', bundle.usePrimary);
    await prefs.setBool('autoUpdateSource', bundle.autoUpdateSource);
    if (!bundle.autoUpdateSource) await prefs.remove(OriginalRoute.cacheKey);
    await setSource(bundle.source);
  }

  Future<void> restoreSession() async {
    if (provider is! OriginalProvider) return;
    final saved = await NativeBridge.readSession();
    if (saved != null) {
      try {
        session = AccountSession.fromJson(jsonDecode(saved));
      } catch (_) {
        await NativeBridge.clearSession();
      }
    }
  }

  Future<void> signIn(
    String account,
    String password, {
    bool register = false,
  }) async {
    final api = social;
    if (api == null) throw const FormatException('当前片源不支持账号');
    final identity = sourceId;
    final profile = await api.login(account, password, register: register);
    if (identity != sourceId) throw const FormatException('片源已切换，请重新登录');
    final value = AccountSession(
      identity,
      profile['token'].toString(),
      profile,
    );
    await NativeBridge.saveSession(value.encode());
    session = value;
    notifyListeners();
  }

  Future<void> refreshProfile() async {
    if (!hasAccount) throw const FormatException('请先登录');
    final current = session!;
    final profile = await social!.profile();
    if (!identical(current, session) || current.sourceId != sourceId) return;
    final value = AccountSession(current.sourceId, current.token, profile);
    await NativeBridge.saveSession(value.encode());
    session = value;
    notifyListeners();
  }

  Future<void> signOut() async {
    await NativeBridge.clearSession();
    session = null;
    notifyListeners();
  }

  Future<void> settings({
    bool? darkMode,
    bool? next,
    bool? adFilter,
    int? intro,
    int? outro,
  }) async {
    dark = darkMode ?? dark;
    autoNext = next ?? autoNext;
    if (adFilter != null) await prefs.setBool('filterAds', adFilter);
    skipIntro = intro ?? skipIntro;
    skipOutro = outro ?? skipOutro;
    await prefs.setBool('dark', dark);
    await prefs.setBool('autoNext', autoNext);
    await prefs.setInt('skipIntro', skipIntro);
    await prefs.setInt('skipOutro', skipOutro);
    notifyListeners();
  }

  @override
  void dispose() {
    updater.dispose();
    library.dispose();
    super.dispose();
  }
}

class AppScope extends InheritedNotifier<AppState> {
  const AppScope({super.key, required AppState state, required super.child})
    : super(notifier: state);
  static AppState of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<AppScope>()!.notifier!;
}
