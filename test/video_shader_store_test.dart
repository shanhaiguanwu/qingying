import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:qingying/platform/video_quality.dart';
import 'package:qingying/platform/video_shader_store.dart';

void main() {
  test('bundled CAS-scaled and FSR shader assets match pinned SHA-256, keep MIT headers, and stay vo_gpu GLES3 compatible', () async {
    for (final spec in [casScaledShaderSpec, fsrUpscaleShaderSpec]) {
      final file = File(spec.assetPath);
      expect(await file.exists(), isTrue, reason: 'missing ${spec.assetPath}');
      final bytes = await file.readAsBytes();
      final actualSha = sha256.convert(bytes).toString();
      expect(actualSha, spec.sha256, reason: 'hash mismatch for ${spec.fileName}');
      final text = utf8.decode(bytes);
      expect(text, contains('Advanced Micro Devices, Inc.'));
      expect(text, contains('Permission is hereby granted, free of charge'));
      // Must remain pure vo_gpu / OpenGL ES 3.0 Fragment Shaders hooking MAIN.
      expect(text, contains('//!HOOK MAIN'));
      expect(text, contains('//!BIND HOOKED'));
      expect(text, isNot(contains('//!PARAM')));
      expect(text, isNot(contains('//!COMPUTE')));
      final code = text
          .split('\n')
          .where((line) => !line.trimLeft().startsWith('//'))
          .join('\n');
      expect(code, isNot(contains('linearize(')));
      expect(code, isNot(contains('delinearize(')));
      expect(code, isNot(contains('imageStore(')));
      expect(code, isNot(contains('texelFetch(')));
      expect(code, isNot(contains('textureGather(')));
    }
    // CAS must not be gated behind an upscale-only //!WHEN so 1:1 playback sharpens.
    final casText = await File(casScaledShaderSpec.assetPath).readAsString();
    expect(casText, isNot(contains('//!WHEN')));
  });

  test('VideoShaderStore copies once, reuses matching hash, and replaces corrupted file', () async {
    final temp = await Directory.systemTemp.createTemp('qingying-shader-store-');
    addTearDown(() => temp.delete(recursive: true));
    final payload = Uint8List.fromList(utf8.encode('// shader fixture v1\n'));
    final digest = sha256.convert(payload).toString();
    var loads = 0;

    final store = VideoShaderStore(
      directoryProvider: () async => temp,
      loadAssetBytes: (_) async {
        loads++;
        return payload;
      },
    );
    final spec = VideoShaderSpec(
      id: 'fixture',
      fileName: 'fixture.glsl',
      assetPath: 'assets/shaders/fixture.glsl',
      licenseId: 'MIT',
      sourceUrl: 'https://example.test/fixture.glsl',
      sha256: digest,
    );

    final first = (await store.resolvePaths([spec])).single;
    expect(loads, 1);
    expect(p.basename(first), 'fixture.glsl');
    expect(await File(first).readAsBytes(), payload);

    // Existing file with matching pinned SHA-256 is reused without reloading asset.
    final second = (await store.resolvePaths([spec])).single;
    expect(second, first);
    expect(loads, 1);

    // Corrupted local file is replaced atomically.
    await File(first).writeAsString('corrupted');
    final third = (await store.resolvePaths([spec])).single;
    expect(third, first);
    expect(loads, 2);
    expect(await File(third).readAsBytes(), payload);
  });

  test('VideoShaderStore rejects asset whose SHA-256 mismatches expected digest', () async {
    final temp = await Directory.systemTemp.createTemp('qingying-shader-bad-');
    addTearDown(() => temp.delete(recursive: true));
    final store = VideoShaderStore(
      directoryProvider: () async => temp,
      loadAssetBytes: (_) async => Uint8List.fromList(utf8.encode('tampered')),
    );
    const spec = VideoShaderSpec(
      id: 'bad',
      fileName: 'bad.glsl',
      assetPath: 'assets/shaders/bad.glsl',
      licenseId: 'MIT',
      sourceUrl: 'https://example.test/bad.glsl',
      sha256: '0000000000000000000000000000000000000000000000000000000000000000',
    );
    await expectLater(store.resolvePaths([spec]), throwsStateError);
    expect(await store.hasAssets([spec]), isFalse);
  });
}
