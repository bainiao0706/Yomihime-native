import 'rating_title.dart';

// Public metadata only. The authenticated tracker in embedded/sync.dart
// has no role in these requests.
typedef AniJson = Map<String, dynamic>;

class AniListRatings {
  const AniListRatings(this.post, this.adult);
  final bool adult;
  final Future<AniJson> Function(AniJson body) post;

  static const fields = '''
 id format isAdult title { native romaji english } synonyms startDate { year }
 averageScore genres stats { scoreDistribution { score amount } }
 ''';

  Future<List<AniJson>> _books({String? query, int? id}) async {
    final filter = id == null ? r'search:$q' : r'id:$id';
    final variable = id == null ? r'$q:String!' : r'$id:Int!';
    final restriction = adult ? '' : ',isAdult:false';
    final response = await post({
      'query':
          'query ($variable) {Page(perPage:15){media(type:MANGA,format_in:[MANGA,ONE_SHOT],$filter$restriction){$fields}}}',
      'variables': id == null ? {'q': query} : {'id': id}
    });
    if (response['errors'] != null) throw const FormatException();
    return (response['data']['Page']['media'] as List)
        .whereType<AniJson>()
        .where((item) =>
            item['id'] is int &&
            (adult || item['isAdult'] == false) &&
            names(item).isNotEmpty)
        .toList();
  }

  Iterable<String> names(AniJson item) => [
        ...(item['title'] as Map).values,
        ...?item['synonyms'] as List?,
      ].whereType<String>().where((s) => s.trim().isNotEmpty);

  Future<List<AniJson>> _ranked(RatingTitle title) async {
    if (title.key.isEmpty) return [];
    final books = <int, AniJson>{};
    final scores = <int, double>{};
    for (final query
        in {title.original, title.query, title.keyword}.whereType<String>()) {
      List<AniJson> response;
      try {
        response = await _books(query: query);
      } catch (_) {
        if (books.isEmpty) rethrow;
        break;
      }
      for (final item in response) {
        final id = item['id'] as int;
        books[id] = item;
        scores[id] = title.best(names(item));
      }
      if (scores.containsValue(1)) break;
    }
    return books.values.toList()
      ..sort((a, b) => scores[b['id']]!.compareTo(scores[a['id']]!));
  }

  Future<String?> nativeTitle(String query) async {
    final title = RatingTitle(query);
    final matches =
        (await _ranked(title)).where((b) => title.exact(names(b))).toList();
    return matches.length == 1
        ? matches.single['title']['native'] as String?
        : null;
  }

  Map<String, String> _labels(Iterable<AniJson> results) => {
        for (final book in results)
          '${book['id']}': [
            if (book['isAdult'] == true) '18+',
            ...names(book).toSet().take(2),
            if (book['startDate']?['year'] != null)
              '${book['startDate']['year']}',
            if (book['format'] == 'ONE_SHOT') '短篇',
            '#${book['id']}'
          ].join(' · ')
      };
  Future<Map<String, String>> search(String query) async =>
      _labels((await _ranked(RatingTitle(query))).take(20));

  Future<AniJson?> find(String title,
      {int? id, Map<String, String>? choices}) async {
    if (id == null && title.isEmpty) return null;
    final match = RatingTitle(title);
    final results = id == null ? await _ranked(match) : await _books(id: id);
    if (id == null) {
      choices?.addAll(
          _labels(results.where((b) => match.best(names(b)) >= .36).take(5)));
    }
    final exact = results
        .where(
            (item) => id != null ? item['id'] == id : match.exact(names(item)))
        .toList();
    if (exact.length != 1) {
      if (id != null) throw const FormatException();
      return null;
    }
    final item = exact.single;
    final counts = List.filled(10, 0);
    for (final bucket in item['stats']['scoreDistribution'] as List) {
      final score = bucket['score'] as int;
      if (score >= 10 && score <= 100) {
        counts[score ~/ 10 - 1] = bucket['amount'];
      }
    }
    return {
      'id': item['id'],
      'platform': 'AniList',
      'name': names(item).first,
      'adult': item['isAdult'] == true,
      'genres': (item['genres'] as List).take(5).toList(),
      'score': (item['averageScore'] as num?)?.toDouble(),
      'counts': counts
    };
  }
}
