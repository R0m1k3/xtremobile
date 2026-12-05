import 'package:flutter_test/flutter_test.dart';
import 'package:xtremobile/core/models/iptv_models.dart';
import 'package:xtremobile/features/iptv/services/catalog_search.dart';

void main() {
  test('tv_archive gives the days of catch-up', () {
    final withArchive = Channel.fromJson({
      'stream_id': 1,
      'name': 'TF1',
      'category_id': '3',
      'tv_archive': 1,
      'tv_archive_duration': '7',
    });
    expect(withArchive.archiveDays, 7);
    expect(Channel.fromJson({'stream_id': 2, 'tv_archive': 0}).archiveDays, 0);
    expect(Channel.fromJson(withArchive.toJson()).archiveDays, 7);
  });

  test('channel rows survive the index file', () {
    const c = Channel(
      streamId: '9',
      num: '12',
      name: 'France 2',
      streamType: 'live',
      streamIcon: 'http://x/f2.png',
      epgChannelId: 'france2.fr',
      categoryId: '4',
      categoryName: '',
      archiveDays: 3,
    );
    final back = channelFromRow(channelToRow(c), (v) => v);
    expect(back.streamId, '9');
    expect(back.name, 'France 2');
    expect(back.epgChannelId, 'france2.fr');
    expect(back.categoryId, '4');
    expect(back.archiveDays, 3);
  });

  test('heading rows are not channels', () {
    expect(isSeparatorChannel('#### FRANCE ####'), isTrue);
    expect(isSeparatorChannel('TF1 HD'), isFalse);
  });

  test('channel search finds French groups first', () async {
    final items = [
      const Channel(
          streamId: '1',
          num: '',
          name: 'UK: Canal Sport',
          streamType: 'live',
          categoryId: 'uk',
          categoryName: ''),
      const Channel(
          streamId: '2',
          num: '',
          name: 'FR: Canal+ Sport',
          streamType: 'live',
          categoryId: 'fr',
          categoryName: ''),
    ];
    final index =
        CatalogIndex(items, [for (final c in items) foldForSearch(c.name)]);
    final found = await index.search('canal sport',
        preferred: (c) => c.categoryId == 'fr');
    expect(found.map((c) => c.streamId), ['2', '1']);
  });
}
