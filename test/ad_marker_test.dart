import 'package:flutter_test/flutter_test.dart';
import 'package:qingying/data/library_store.dart';
import 'package:qingying/domain/models.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart' show inMemoryDatabasePath;

void main() {
  test('ad markers persist the current playback position', () async {
    final store = await LibraryStore.open(databasePath: inMemoryDatabasePath);
    addTearDown(store.db.close);
    const film = Film(id: 'marker-film', title: '广告样本');

    await store.markAd('source-a', film, 1, 2, 12345, 600000);
    await store.markAd('source-a', film, 1, 2, 45678, 600000);
    await store.markAd('source-b', film, 0, 0, 999, 600000);

    final markers = await store.adMarkers('source-a');
    expect(markers, hasLength(2));
    expect(markers.map((m) => m.positionMs), containsAll([12345, 45678]));
    expect((await store.adMarkers('source-b')).single.positionMs, 999);
  });
}
