import 'package:flutter_test/flutter_test.dart';
import 'package:pica_comic/foundation/bangumi.dart';
import 'package:pica_comic/foundation/community_recommendations.dart';

BgmJson seed(int id, String title, int popularity, {bool adult = false}) => {
      'id': id,
      'title': {'native': title},
      'popularity': popularity,
      'isAdult': adult,
      'genres': ['Adventure', 'Fantasy'],
      'recommendations': {
        'nodes': [
          for (final genre in ['Drama', 'Fantasy', 'NOVEL'])
            {
              'rating': 10,
              'mediaRecommendation': {
                'id': id * 10 + genre.length + (genre == 'NOVEL' ? 10 : 0),
                'type': 'MANGA',
                'format': genre == 'NOVEL' ? 'NOVEL' : 'MANGA',
                'title': {'native': '$title-$id-$genre'},
                'genres': [genre]
              }
            }
        ]
      }
    };

void main() {
  test('same-title tie, genre overlap, format filtering and manual ID',
      () async {
    final service = CommunityRecommendations(request: (path, body) async {
      if (path != 'anilist') throw StateError('offline');
      final id = body!['variables']['id'];
      return {
        'data': {
          'Page': {
            'media': [
              if (id == null || id == 1) seed(1, '迷宫饭', 10),
              if (id == null) seed(2, '迷宫饭', 900),
              seed(3, '迷宫饭', 1000, adult: true),
              seed(4, '无关作品', 5000),
            ]
          }
        }
      };
    });
    expect((await service.fetch('迷宫饭')).map((e) => e.title),
        ['迷宫饭-2-Fantasy', '迷宫饭-2-Drama']);
    expect((await service.fetch('迷宫饭', aniListId: 1)).first.title,
        '迷宫饭-1-Fantasy');
    expect(await service.fetch('未命中'), isEmpty);
  });
  test('multiple tag queries never grant a second platform bonus', () async {
    final service = CommunityRecommendations(request: (path, body) async {
      if (path == 'subjects/1') {
        return {
          'id': 1,
          'name': '种子',
          'tags': [
            for (final t in ['冒险', '美食', '奇幻']) {'name': t}
          ]
        };
      }
      if (path == 'subjects/1/subjects') {
        return {
          'data': [
            {'id': 2, 'name': '种子 (1)', 'relation': '单行本', 'type': 1}
          ]
        };
      }
      if (path == 'search/subjects?limit=16') {
        return {
          'data': [
            {'id': 2, 'name': '种子 (1)'},
            {'id': 3, 'name': '文字', 'platform': '小说'},
            {'id': 4, 'name': '作品', 'platform': '漫画'},
            {'id': 5, 'name': '隐藏', 'nsfw': true}
          ]
        };
      }
      return {};
    });
    final rec = (await service.fetch('种子', bgmSubjectId: 1)).single;
    expect(rec.title, '作品');
    expect(rec.score, 60);
    const ani = CommunityRecommendation(
        title: '作品',
        sourcePlatform: 'AniList',
        reason: 'AniList',
        score: 70,
        aniListId: 1);
    expect(rec.mergeWith(ani).mergeWith(rec).score, 85);
  });
}
