import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';

/// Structured, sanitized categories for catalog and poster network errors.
/// Never carries raw URLs, hostnames, credentials, headers, or response bodies.
enum NetworkErrorKind {
  tlsCertificate,
  dnsLookup,
  connectTimeout,
  receiveTimeout,
  connectionBlocked,
  httpRedirect,
  httpForbidden,
  httpNotFound,
  httpServerError,
  httpOther,
  invalidResponse,
  emptyData,
  other,
}

class ClassifiedError {
  final NetworkErrorKind kind;
  final int? statusCode;
  final String label;
  final String hint;

  const ClassifiedError({
    required this.kind,
    required this.label,
    required this.hint,
    this.statusCode,
  });

  String get shortText => statusCode != null &&
          (kind == NetworkErrorKind.httpRedirect ||
              kind == NetworkErrorKind.httpServerError ||
              kind == NetworkErrorKind.httpOther)
      ? '$label ($statusCode)'
      : label;
}

/// Classifies an arbitrary network/catalog/image error into a stable, sanitized
/// category suitable for UI display and copyable diagnostics.
ClassifiedError classifyNetworkError(Object error) {
  if (error is DioException) {
    final inner = error.error;
    final status = error.response?.statusCode;
    if (status != null) {
      return _classifyHttpStatus(status);
    }
    if (error.type == DioExceptionType.connectionTimeout ||
        error.type == DioExceptionType.sendTimeout) {
      return const ClassifiedError(
        kind: NetworkErrorKind.connectTimeout,
        label: '连接超时',
        hint: '建连超时，当前网络访问该站较慢或受限',
      );
    }
    if (error.type == DioExceptionType.receiveTimeout) {
      return const ClassifiedError(
        kind: NetworkErrorKind.receiveTimeout,
        label: '响应超时',
        hint: '服务器响应超时，请稍后重试',
      );
    }
    if (error.type == DioExceptionType.badCertificate) {
      return const ClassifiedError(
        kind: NetworkErrorKind.tlsCertificate,
        label: '证书/时间异常',
        hint: 'HTTPS 证书校验失败，请检查手机系统时间或网络拦截',
      );
    }
    if (inner != null && !identical(inner, error)) {
      return classifyNetworkError(inner);
    }
    if (error.type == DioExceptionType.connectionError) {
      return _classifyMessage(error.message ?? '', fallbackBlocked: true);
    }
    return _classifyMessage(error.message ?? '');
  }

  if (error is HandshakeException || error is TlsException) {
    return const ClassifiedError(
      kind: NetworkErrorKind.tlsCertificate,
      label: '证书/时间异常',
      hint: 'HTTPS 证书校验失败，请检查手机系统时间或网络拦截',
    );
  }
  if (error is TimeoutException) {
    return const ClassifiedError(
      kind: NetworkErrorKind.receiveTimeout,
      label: '请求超时',
      hint: '请求超时，当前网络较慢或被限速',
    );
  }
  if (error is SocketException) {
    return _classifyMessage(error.message, fallbackBlocked: true);
  }
  if (error is HttpException) {
    return _classifyMessage(error.message, fallbackBlocked: true);
  }
  if (error is FormatException) {
    final msg = error.message;
    if (msg.contains('目录为空') || msg.contains('无有效目录')) {
      return const ClassifiedError(
        kind: NetworkErrorKind.emptyData,
        label: '目录为空',
        hint: '接口连通但未返回有效影片条目',
      );
    }
    final statusMatch = RegExp(r'HTTP\s*(\d{3})').firstMatch(msg);
    if (statusMatch != null) {
      final code = int.tryParse(statusMatch.group(1)!);
      if (code != null) return _classifyHttpStatus(code);
    }
    return const ClassifiedError(
      kind: NetworkErrorKind.invalidResponse,
      label: '响应格式异常',
      hint: '返回内容不是有效片源数据，可能被跳转页拦截',
    );
  }
  if (error is TypeError) {
    return const ClassifiedError(
      kind: NetworkErrorKind.invalidResponse,
      label: '响应格式异常',
      hint: '接口数据结构异常',
    );
  }

  return _classifyMessage(error.toString());
}

ClassifiedError _classifyHttpStatus(int status) {
  if (status >= 300 && status < 400) {
    return ClassifiedError(
      kind: NetworkErrorKind.httpRedirect,
      statusCode: status,
      label: 'HTTP 跳转拦截',
      hint: '返回 3xx 重定向，可能被运营商劫持或域名变更',
    );
  }
  if (status == 403 || status == 401) {
    return ClassifiedError(
      kind: NetworkErrorKind.httpForbidden,
      statusCode: status,
      label: '访问被拒绝 ($status)',
      hint: '服务端或防盗链拒绝访问',
    );
  }
  if (status == 404) {
    return ClassifiedError(
      kind: NetworkErrorKind.httpNotFound,
      statusCode: status,
      label: '资源不存在 (404)',
      hint: '接口或资源返回 404',
    );
  }
  if (status >= 500) {
    return ClassifiedError(
      kind: NetworkErrorKind.httpServerError,
      statusCode: status,
      label: '服务端异常',
      hint: '上游服务暂时故障',
    );
  }
  return ClassifiedError(
    kind: NetworkErrorKind.httpOther,
    statusCode: status,
    label: 'HTTP 状态异常',
    hint: '服务端返回非预期状态码',
  );
}

ClassifiedError _classifyMessage(String raw, {bool fallbackBlocked = false}) {
  final text = raw.toLowerCase();
  final statusMatch = RegExp(
    r'statuscode:\s*(\d{3})|http\s*(\d{3})',
    caseSensitive: false,
  ).firstMatch(raw);
  if (statusMatch != null) {
    final code = int.tryParse(statusMatch.group(1) ?? statusMatch.group(2) ?? '');
    if (code != null && code >= 300 && code < 600) {
      return _classifyHttpStatus(code);
    }
  }
  if (text.contains('certificate') ||
      text.contains('handshake') ||
      text.contains('tls') ||
      text.contains('ssl') ||
      text.contains('x509')) {
    return const ClassifiedError(
      kind: NetworkErrorKind.tlsCertificate,
      label: '证书/时间异常',
      hint: 'HTTPS 证书校验失败，请检查手机系统时间或网络拦截',
    );
  }
  if (text.contains('failed host lookup') ||
      text.contains('no address associated') ||
      text.contains('name or service not known') ||
      text.contains('dns')) {
    return const ClassifiedError(
      kind: NetworkErrorKind.dnsLookup,
      label: 'DNS 解析失败',
      hint: '无法解析域名，建议切换 Wi-Fi/流量或检查 DNS',
    );
  }
  if (text.contains('timed out') || text.contains('timeout')) {
    return const ClassifiedError(
      kind: NetworkErrorKind.connectTimeout,
      label: '连接超时',
      hint: '连接或响应超时，当前网络较慢或受限',
    );
  }
  if (fallbackBlocked ||
      text.contains('connection reset') ||
      text.contains('connection refused') ||
      text.contains('connection closed') ||
      text.contains('broken pipe') ||
      text.contains('network is unreachable') ||
      text.contains('software caused connection abort') ||
      text.contains('socketexception')) {
    return const ClassifiedError(
      kind: NetworkErrorKind.connectionBlocked,
      label: '连接被中断/阻断',
      hint: '连接被重置或拒绝，可能受运营商/防火墙拦截',
    );
  }
  if (text.contains('invalid image data') || text.contains('codec')) {
    return const ClassifiedError(
      kind: NetworkErrorKind.invalidResponse,
      label: '图片内容异常',
      hint: '返回内容不是有效图片，可能被劫持为网页',
    );
  }
  return const ClassifiedError(
    kind: NetworkErrorKind.other,
    label: '网络请求失败',
    hint: '网络请求异常，请切换网络后重试',
  );
}

/// Sanitized counters for cover/poster image loading in the current session.
/// Stores only counts and error categories—never image URLs or hosts.
class PosterDiagnostics {
  PosterDiagnostics._();
  static final PosterDiagnostics instance = PosterDiagnostics._();

  int loaded = 0;
  int failed = 0;
  int retried = 0;
  int recoveredOnRetry = 0;
  final Map<NetworkErrorKind, int> failureKinds = {};
  ClassifiedError? lastFailure;

  void recordLoaded({required bool afterRetry}) {
    loaded++;
    if (afterRetry) recoveredOnRetry++;
  }

  void recordRetry() {
    retried++;
  }

  void recordFailure(Object error) {
    final classified = classifyNetworkError(error);
    failed++;
    failureKinds[classified.kind] = (failureKinds[classified.kind] ?? 0) + 1;
    lastFailure = classified;
  }

  void reset() {
    loaded = 0;
    failed = 0;
    retried = 0;
    recoveredOnRetry = 0;
    failureKinds.clear();
    lastFailure = null;
  }

  String summaryLine() {
    if (loaded == 0 && failed == 0) return '尚无封面加载记录';
    final base = '成功 $loaded / 失败 $failed（重试 $retried，重试恢复 $recoveredOnRetry）';
    if (failureKinds.isEmpty) return base;
    final top = failureKinds.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    final breakdown = top
        .take(3)
        .map((e) => '${_kindLabel(e.key)}×${e.value}')
        .join('、');
    return '$base；主要失败：$breakdown';
  }
}

String _kindLabel(NetworkErrorKind kind) => switch (kind) {
  NetworkErrorKind.tlsCertificate => '证书/时间异常',
  NetworkErrorKind.dnsLookup => 'DNS解析失败',
  NetworkErrorKind.connectTimeout => '连接超时',
  NetworkErrorKind.receiveTimeout => '响应超时',
  NetworkErrorKind.connectionBlocked => '连接阻断',
  NetworkErrorKind.httpRedirect => 'HTTP跳转',
  NetworkErrorKind.httpForbidden => '访问拒绝',
  NetworkErrorKind.httpNotFound => '404',
  NetworkErrorKind.httpServerError => '服务端5xx',
  NetworkErrorKind.httpOther => 'HTTP异常',
  NetworkErrorKind.invalidResponse => '格式异常',
  NetworkErrorKind.emptyData => '目录为空',
  NetworkErrorKind.other => '其他错误',
};

/// Sanitized snapshot of the most recent catalog browse or search request.
class CatalogLoadSummary {
  final bool isSearch;
  final bool primaryAttempted;
  final bool primarySucceeded;
  final int primaryItems;
  final ClassifiedError? primaryError;
  final int directSucceededSites;
  final int directTotalSites;
  final int directItems;
  final bool usingBackup;
  final DateTime at;

  const CatalogLoadSummary({
    required this.isSearch,
    required this.primaryAttempted,
    required this.primarySucceeded,
    required this.primaryItems,
    required this.primaryError,
    required this.directSucceededSites,
    required this.directTotalSites,
    required this.directItems,
    required this.usingBackup,
    required this.at,
  });
}

/// Builds a sanitized, copy-ready diagnostic report for catalog/poster issues.
/// Contains zero URLs, hosts, tokens, credentials, headers, or response bodies.
String formatCatalogDiagnostics({
  required String appVersion,
  required bool hasPrimaryConfig,
  required bool usePrimary,
  required bool autoUpdateSource,
  required bool filterAds,
  required int enabledDirectSites,
  required int totalDirectSites,
  CatalogLoadSummary? lastLoad,
  Map<String, String> siteStatuses = const {},
  Map<String, ClassifiedError> siteErrors = const {},
  Map<String, double?> speedResults = const {},
  Map<String, ClassifiedError> speedErrors = const {},
  PosterDiagnostics? posters,
  DateTime? now,
}) {
  final clock = now ?? DateTime.now();
  final offset = clock.timeZoneOffset;
  final sign = offset.isNegative ? '-' : '+';
  final hours = offset.inHours.abs().toString().padLeft(2, '0');
  final mins = (offset.inMinutes.abs() % 60).toString().padLeft(2, '0');
  final lines = <String>[
    '【清影目录与封面脱敏诊断】',
    '应用版本：$appVersion',
    '本机时间：${clock.toIso8601String()} (UTC$sign$hours:$mins)',
    '主片源配置：${hasPrimaryConfig ? '已内置' : '未内置'} | 大师兄优先：${usePrimary ? '开' : '关'} | 自动更新：${autoUpdateSource ? '开' : '关'} | 广告过滤：${filterAds ? '开' : '关'}',
    '直连站点：已启用 $enabledDirectSites / $totalDirectSites',
  ];
  if (lastLoad != null) {
    final mode = lastLoad.isSearch ? '搜索' : '首页/分类';
    final primaryText = !lastLoad.primaryAttempted
        ? '未请求'
        : lastLoad.primarySucceeded
        ? '成功（${lastLoad.primaryItems} 条）'
        : '失败（${lastLoad.primaryError?.shortText ?? '超时或未连通'}）';
    lines.add(
      '最近加载($mode)：主片源 $primaryText；直连站 ${lastLoad.directSucceededSites}/${lastLoad.directTotalSites} 成功（${lastLoad.directItems} 条）${lastLoad.usingBackup ? ' [已降级为直连补充]' : ''}',
    );
  }
  if (speedResults.isNotEmpty) {
    lines.add('测速结果：');
    for (final entry in speedResults.entries) {
      final ms = entry.value;
      if (ms != null) {
        lines.add('  - ${entry.key}：可用 (${ms.round()} ms)');
      } else {
        final err = speedErrors[entry.key];
        lines.add(
          '  - ${entry.key}：未连通${err == null ? '' : ' · ${err.shortText}（${err.hint}）'}',
        );
      }
    }
  } else if (siteStatuses.isNotEmpty) {
    lines.add('站点状态：');
    for (final entry in siteStatuses.entries) {
      final err = siteErrors[entry.key];
      lines.add(
        '  - ${entry.key}：${entry.value}${err == null ? '' : ' · ${err.shortText}'}',
      );
    }
  }
  final posterStats = posters ?? PosterDiagnostics.instance;
  lines.add('封面加载：${posterStats.summaryLine()}');
  if (posterStats.lastFailure != null) {
    lines.add(
      '最近封面异常提示：${posterStats.lastFailure!.shortText} — ${posterStats.lastFailure!.hint}',
    );
  }
  return lines.join('\n');
}
