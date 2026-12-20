import 'dart:convert';

import '../domain/models.dart';

const sourceConfigTransferFormat = 'qingying-source-config';
const sourceConfigTransferVersion = 1;

/// 可分享的片源配置：当前片源加上直连资源站与片源更新相关的开关。
class SourceConfigBundle {
  final SourceConfig source;
  final Set<String> disabledSites;
  final bool usePrimary;
  final bool autoUpdateSource;

  const SourceConfigBundle({
    required this.source,
    this.disabledSites = const {},
    this.usePrimary = true,
    this.autoUpdateSource = true,
  });

  Map<String, dynamic> toJson() => {
    'format': sourceConfigTransferFormat,
    'version': sourceConfigTransferVersion,
    'source': source.toJson(),
    'disabledSites': [...disabledSites]..sort(),
    'usePrimary': usePrimary,
    'autoUpdateSource': autoUpdateSource,
  };
}

String encodeSourceConfigBundle(SourceConfigBundle bundle) =>
    const JsonEncoder.withIndent('  ').convert(bundle.toJson());

/// 解析「导出片源配置」生成的 JSON。格式不对时抛出可读的 [FormatException]。
SourceConfigBundle decodeSourceConfigBundle(String text) {
  final trimmed = text.trim();
  if (trimmed.isEmpty) throw const FormatException('片源配置为空');
  if (trimmed.length > 100000) throw const FormatException('片源配置过大');
  final Object? decoded;
  try {
    decoded = jsonDecode(trimmed);
  } catch (_) {
    throw const FormatException('片源配置不是有效的 JSON');
  }
  if (decoded is! Map) throw const FormatException('片源配置格式不正确');
  final map = Map<String, dynamic>.from(decoded);
  if (map['format'] != sourceConfigTransferFormat) {
    throw const FormatException('不是清影的片源配置');
  }
  if (map['version'] is! int || map['version'] != sourceConfigTransferVersion) {
    throw const FormatException('不支持的片源配置版本');
  }
  final rawSource = map['source'];
  if (rawSource is! Map) throw const FormatException('片源配置缺少 source');
  final source = _decodeSource(Map<String, dynamic>.from(rawSource));

  final rawDisabled = map['disabledSites'];
  final disabled = <String>{};
  if (rawDisabled != null) {
    if (rawDisabled is! List) {
      throw const FormatException('disabledSites 格式不正确');
    }
    for (final value in rawDisabled) {
      if (value is! String) {
        throw const FormatException('disabledSites 格式不正确');
      }
      disabled.add(value);
    }
  }
  final usePrimary = map['usePrimary'];
  if (usePrimary != null && usePrimary is! bool) {
    throw const FormatException('usePrimary 格式不正确');
  }
  final autoUpdateSource = map['autoUpdateSource'];
  if (autoUpdateSource != null && autoUpdateSource is! bool) {
    throw const FormatException('autoUpdateSource 格式不正确');
  }
  return SourceConfigBundle(
    source: source,
    disabledSites: disabled,
    usePrimary: usePrimary is bool ? usePrimary : true,
    autoUpdateSource: autoUpdateSource is bool ? autoUpdateSource : true,
  );
}

SourceConfig _decodeSource(Map<String, dynamic> map) {
  final rawName = map['name'];
  final rawEndpoint = map['endpoint'];
  final rawKind = map['kind'];
  if (rawName != null && rawName is! String) {
    throw const FormatException('片源名称格式不正确');
  }
  if (rawEndpoint is! String || rawEndpoint.trim().isEmpty) {
    throw const FormatException('片源配置缺少接口地址');
  }
  if (rawKind != null && rawKind is! String) {
    throw const FormatException('片源类型格式不正确');
  }
  final name = (rawName as String?)?.trim() ?? '';
  final endpoint = rawEndpoint.trim();
  final kind = (rawKind as String?)?.trim() ?? 'maccms';
  if (!const ['maccms', 'direct', 'original'].contains(kind)) {
    throw const FormatException('不支持的片源类型');
  }
  if (kind == 'maccms' || kind == 'original') {
    final uri = Uri.tryParse(endpoint);
    if (uri == null ||
        !['http', 'https'].contains(uri.scheme) ||
        uri.host.isEmpty) {
      throw const FormatException('片源地址需要是完整 HTTP(S) 接口地址');
    }
  }
  if (kind == 'direct' && endpoint != 'catalog-v1') {
    throw const FormatException('多源直连片源地址不正确');
  }
  final headers = <String, String>{};
  final rawHeaders = map['headers'];
  if (rawHeaders != null) {
    if (rawHeaders is! Map) throw const FormatException('请求头格式不正确');
    if (rawHeaders.length > 100) throw const FormatException('请求头过多');
    for (final entry in rawHeaders.entries) {
      if (entry.key is! String || entry.value is! String) {
        throw const FormatException('请求头格式不正确');
      }
      headers[entry.key as String] = entry.value as String;
    }
  }
  return SourceConfig(
    name: name.isEmpty ? '我的片源' : name,
    endpoint: endpoint,
    kind: kind,
    headers: headers,
  );
}
