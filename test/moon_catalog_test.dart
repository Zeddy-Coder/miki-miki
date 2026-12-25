import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:miki_miki/models/hikka_models.dart';
import 'package:miki_miki/services/hikka_api.dart';
import 'package:miki_miki/services/moon_catalog.dart';
import 'package:miki_miki/services/source_registry.dart';
import 'package:miki_miki/services/sources/extractors.dart';
import 'package:miki_miki/services/storage_service.dart';
import 'package:miki_miki/services/watch_service.dart';

/// The backend's `moon` answering from test/data/moon (the title — MoonAnime's real answer, as the server passes it on)
MoonCatalog fakeMoon({List<String>? calls}) => MoonCatalog(call: (action, fields) async {
      calls?.add(action);
      if (action == 'extras') return (200, jsonDecode(File('test/data/moon/extras.json').readAsStringSync()) as Map<String, dynamic>);
      if (action == 'title' && fields['id'] == 2982) return (200, jsonDecode(File('test/data/moon/title_2982.json').readAsStringSync()) as Map<String, dynamic>);
      return (404, <String, dynamic>{'error': 'not_found'});
    });

void main() {
  setUp(() => StorageService.saveSection('moon_catalog', {}));

  test('the list: titles, search by either name, kept on the device', () async {
    final calls = <String>[];
    final c = fakeMoon(calls: calls);
    final list = await c.extras();
    expect([for (final x in list) x.title], ['Аватар: Останній захисник', 'Євобуд']);
    expect(c.search('аватар').single.id, 2982);
    expect(c.search('LAST airbender').single.id, 2982, reason: 'the original name too');
    expect(c.search('а'), isEmpty, reason: 'one letter finds nothing');
    await c.extras();
    expect(calls, ['extras'], reason: 'kept for an hour');
    // A new start: shown at once from the device
    expect(MoonCatalog(call: (a, f) async => (500, <String, dynamic>{})).cached.map((x) => x.id), [2982, 2850]);
  });

  test('a title is an anime of its own slug, with what MoonAnime says of it', () async {
    final t = await fakeMoon().title(2982);
    final a = t.toAnime();
    expect(a.slug, 'moon-2982');
    expect(a.isMoon, isTrue);
    expect(moonIdOf(a.slug), 2982);
    expect(moonIdOf('frieren-1234'), isNull);
    expect((a.titleUa, a.titleEn, a.year, a.episodesReleased, a.episodesTotal), ('Аватар: Останній захисник', 'Avatar: The Last Airbender', 2005, 6, 20));
    expect(a.synopsisUa, startsWith('Світ поділений'));
    expect(a.genres.map((g) => g.name), contains('Фентезі'));
    expect(a.studios.single.name, 'Nickelodeon Animation Studios');
    expect(WatchService.keyOf(a), 'moon:2982');
  });

  test('HikkaApi gives the MoonAnime title for its slug', () async {
    final was = MoonCatalog.instance;
    MoonCatalog.instance = fakeMoon();
    addTearDown(() => MoonCatalog.instance = was);
    final a = await HikkaApi.instance.anime('moon-2982');
    expect(a.titleUa, 'Аватар: Останній захисник');
  });

  test('watching: MoonAnime alone, a dub per studio, each episode through MoonAnime\'s player', () async {
    final was = MoonCatalog.instance;
    MoonCatalog.instance = fakeMoon();
    addTearDown(() => MoonCatalog.instance = was);
    final registry = SourceRegistry.standard();
    final service = WatchService(registry: registry);
    final a = (await MoonCatalog.instance.title(2982)).toAnime();
    final load = service.start(a);
    while (load.busy) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    final groups = load.title.groups;
    expect(groups.map((g) => (g.sourceId, g.label, g.episodes.length)), [('moonanime', 'QTV AI Remaster', 3)]);
    final ep = groups.single.episodes.first;
    expect(ep.name, 'Серія 1');
    expect(embedsOf(ep).single.url, 'https://moonanime.art/iframe/vt4bx1f63s2whj/');
    expect(hostersFor(ep).single.name, 'Moon');
    expect(registry.byId('moonanime'), same(registry.moon), reason: 'the player finds the source');
    expect(registry.enabled.any((s) => s.id == 'moonanime'), isFalse, reason: 'not searched for Hikka\'s titles');
  });

  test('a title MoonAnime does not have', () async {
    await expectLater(fakeMoon().title(1), throwsA(anything));
  });

  test('HikkaAnime of Hikka is not MoonAnime\'s', () {
    expect(const HikkaAnime(slug: 'frieren-1234').isMoon, isFalse);
  });
}
