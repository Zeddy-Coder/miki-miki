// Comments under a title (Miki Miki's and Hikka's in one feed), the status service and the models of both.
import 'dart:typed_data';

import 'package:flutter/widgets.dart' show AppLifecycleState;
import 'package:flutter_test/flutter_test.dart';
import 'package:miki_miki/models/hikka_profile_models.dart';
import 'package:miki_miki/models/comment_models.dart';
import 'package:miki_miki/models/hikka_models.dart';
import 'package:miki_miki/models/miki_profile_models.dart';
import 'package:miki_miki/services/backend_client.dart';
import 'package:miki_miki/services/hikka_api.dart';
import 'package:miki_miki/services/hikka_auth.dart';
import 'package:miki_miki/services/hikka_markdown.dart';
import 'package:miki_miki/services/miki_account.dart';
import 'package:miki_miki/services/miki_comments.dart';
import 'package:miki_miki/services/miki_presence.dart';
import 'package:miki_miki/services/miki_media.dart';
import 'package:miki_miki/widgets/miki/miki_comments_ui.dart';

import 'support/miki_fakes.dart';

/// Hikka's comments of one title, newest first, in pages of [size]
class _Hikka extends HikkaApi {
  final List<HikkaComment> all;
  final int size;
  final List<({String text, String? parent})> written = [];
  int threads = 0;
  bool refuseWrite = false;
  bool refuseVote = false;
  final List<(String, int)> votes = [];

  _Hikka(this.all, {this.size = 2});

  @override
  Future<HikkaPage<HikkaComment>> animeComments(String slug, {int page = 1, int size = 20}) async {
    final from = (page - 1) * this.size;
    final items = all.skip(from).take(this.size).toList();
    return HikkaPage(items: items, page: page, pages: (all.length / this.size).ceil(), total: all.length);
  }

  @override
  Future<HikkaComment> commentThread(String reference) async {
    threads++;
    return all.firstWhere((c) => c.reference == reference);
  }

  @override
  Future<int> voteComment(String reference, int score) async {
    if (refuseVote) throw const HikkaException(HikkaErrorKind.network, 'offline');
    votes.add((reference, score));
    return score;
  }

  @override
  Future<HikkaComment> writeAnimeComment(String slug, String text, {String? parent}) async {
    if (refuseWrite) throw const HikkaException(HikkaErrorKind.unauthorized, 'scope', status: 403);
    written.add((text: text, parent: parent));
    return HikkaComment(reference: '00000000-0000-0000-0000-00000000000f', author: const HikkaUser(username: 'me', reference: 'r', avatar: '', created: 0), text: text, created: 1765999999);
  }
}

class _Auth extends HikkaAuth {
  final bool on;
  final bool comment;
  final bool vote;
    _Auth({this.on = false, this.comment = false, this.vote = false}) : super(load: () => {}, save: (_) {});

  @override
  bool get canVote => vote;
  @override
  String get username => 'zeddy';

  @override
  bool get signedIn => on;
  @override
  bool get canComment => comment;
}

HikkaComment hk(String ref, int createdSec, {List<HikkaComment> replies = const [], int total = 0, String user = 'hikka_user'}) =>
    HikkaComment(reference: ref, author: HikkaUser(username: user, reference: 'r-$user', avatar: ''), text: 'Hikka $ref', created: createdSec, replies: replies, totalReplies: total);

void main() {
  late FakeMikiServer server;
  late BackendClient backend;
  late MikiAccount account;
  const anime = HikkaAnime(slug: 'frieren-2', titleUa: 'Проводжальниця Фрірен — 2 сезон', malId: 52991);
  const t = 'anime:52991';

  setUp(() async {
    server = FakeMikiServer();
    backend = server.client();
    account = MikiAccount(backend: () => backend, load: () => {}, save: (_) {});
  });

  TitleComments feed(_Hikka hikka, {HikkaAuth? auth}) => TitleComments(
        anime,
        miki: () => MikiCommentsApi(backend: () => backend),
        hikka: () => hikka,
        auth: () => auth ?? _Auth(),
        account: () => account,
      );

  group('models', () {
    test('a Miki Miki comment: mentions shown by today\'s nickname, quote, reactions, votes, badges', () {
      final c = MikiComment.fromJson({
        'id': 'abc1234567',
        'thread': t,
        'parent': 'top1234567',
        'quote': {'id': 'q', 'text': 'Згоден <@uid-1-xxxxxx>', 'author': {'name': '', 'handle': 'bee'}},
        'author': {'uid': 'uid-2-xxxxxx', 'handle': 'zeddy', 'name': 'Зедді', 'role': 'admin', 'badges': [{'id': 'f', 'label': 'Засновник', 'color': '#F5A524'}, {'id': 'x'}]},
        'text': 'Привіт, <@uid-1-xxxxxx> і <@gone-123456>!',
        'mentions': {'uid-1-xxxxxx': {'handle': 'bee', 'name': 'Бджілка'}},
        'reactions': [{'key': '🔥', 'count': 2}, {'key': '👍', 'count': 0}],
        'myReaction': '🔥',
        'score': -3,
        'myVote': -1,
        'createdAt': 1765800000000,
      });
      expect(c.shownText, 'Привіт, [@bee](miki-user:uid-1-xxxxxx) і @…!');
      expect(c.quote!.authorName, 'bee');
      expect(MikiComment.plainQuote(c.quote!.text), 'Згоден @…');
      expect(c.author.role, MikiRole.admin);
      expect(c.author.badges.single.label, 'Засновник', reason: 'a badge without a label is skipped');
      expect(c.reactions.single.key, '🔥', reason: 'zero counts are dropped');
      expect((c.score, c.myVote), (-3, -1));
    });

    test('activity: the time moves on while it plays, not past the end; paused stays', () {
      const a = MikiActivity(title: 'Фрірен', pos: 277, dur: 1437, at: 1000000, playing: true);
      expect(a.timeAt(DateTime.fromMillisecondsSinceEpoch(1000000)), '04:37 / 23:57');
      expect(a.timeAt(DateTime.fromMillisecondsSinceEpoch(1000000 + 61000)), '05:38 / 23:57');
      expect(a.positionAt(DateTime.fromMillisecondsSinceEpoch(1000000 + 9999000)), 1437);
      const p = MikiActivity(title: 'Фрірен', pos: 277, dur: 1437, at: 1000000);
      expect(p.timeAt(DateTime.fromMillisecondsSinceEpoch(1000000 + 61000)), '04:37 / 23:57');
      expect(const MikiActivity(title: 'Фільм', pos: 3725, dur: 7200, at: 0).timeAt(DateTime(2026)), '1:02:05 / 2:00:00');
    });

    test('presence and role come with a profile; hidden presence is null', () {
      final u = MikiUser.fromJson({
        'uid': 'u',
        'handle': 'z',
        'role': 'moderator',
        'presenceVisibility': 'followers',
        'presence': {'online': true, 'activity': {'title': 'Фрірен', 'slug': 'frieren-2', 'ep': 4, 'pos': 1, 'dur': 2, 'playing': true, 'at': 5}},
      });
      expect(u.role, MikiRole.moderator);
      expect(u.presenceVisibility, MikiPresenceVisibility.followers);
      expect(u.presence!.activity!.episode, 4);
      expect(MikiUser.fromJson({'uid': 'u', 'handle': 'z', 'presence': null}).presence, isNull);
      expect(MikiUser.fromJson({'uid': 'u', 'handle': 'z', 'presence': {'online': false, 'activity': {'title': 'x'}}}).presence!.activity, isNull, reason: 'offline: no activity');
    });

    test('a Hikka branch: replies at any depth in one line, oldest first', () {
      final top = hk('a', 10, replies: [hk('b', 30, replies: [hk('c', 20)]), hk('d', 15)]);
      expect([for (final r in top.flatReplies) r.reference], ['d', 'c', 'b']);
    });
  });

  group('safety of what is shown', () {
    test('a hand-typed miki-user link is no link; the server\'s mention is', () {
      const text = 'Привіт [@zeddy](miki-user:u-zeddy-0001) і [@x](<miki-user:u-1>) від <@u-bee-00002>';
      final shown = MikiComment.showMentions(mikiSafeMarkdown(text), {'u-bee-00002': (handle: 'bee', name: 'Бджілка')});
      final links = [
        for (final b in HikkaMarkdown.parse(shown).whereType<MdParagraph>())
          for (final sp in b.spans)
            if (sp.url != null) sp.url,
      ];
      expect(links, ['miki-user:u-bee-00002']);
      expect(HikkaMarkdown.plain(shown), contains('[@zeddy](miki-user:u-zeddy-0001)'));
    });

    test('direction overrides are taken out', () {
      expect(mikiSafeMarkdown('фото \u202Egpj.exe \u2066x\u2069'), 'фото gpj.exe x');
    });
  });

  test('the formats of the selection\'s menu', () {
    expect(mikiFormats.map((f) => f.$1), ['Жирний', 'Курсив', 'Спойлер', 'Висувний блок']);
  });

  group('stickers and GIFs', () {
    test('search by the words: every word starts a tag (or the set\'s title); the list is kept for a while', () async {
      final p = server.addPack('Фрірен', kind: 'gif', items: [['привіт', 'махає рукою'], ['плаче', 'сумно'], []]);
      server.addPack('Сховане', items: [['привіт']], active: false);
      var now = DateTime(2026, 12, 16);
      final api = MikiMediaApi(backend: () => backend, now: () => now);
      final packs = await api.packs();
      expect(packs.map((x) => x.id), [p], reason: 'a hidden set is not given out');
      expect(mikiMediaSearch(packs, '').length, 3);
      expect([for (final (_, it) in mikiMediaSearch(packs, 'прив')) it.tags.first], ['привіт']);
      expect(mikiMediaSearch(packs, 'рукою').length, 1, reason: 'a word inside a tag of several words');
      expect(mikiMediaSearch(packs, 'фрір').length, 3, reason: 'the set\'s title');
      expect(mikiMediaSearch(packs, 'плаче привіт'), isEmpty, reason: 'every word must match');
      server.mediaPacks.clear();
      expect((await api.packs()).length, 1, reason: 'kept');
      now = now.add(const Duration(minutes: 6));
      expect(await api.packs(), isEmpty, reason: 'asked again after a while');
      expect(mikiTagsOf('Привіт, Фрірен #плаче,  привіт '), ['привіт', 'фрірен', 'плаче']);
    });

    test('a comment of one sticker; the admin\'s sets are for admins only', () async {
      final p = server.addPack('Фрірен', items: [['привіт']]);
      await account.signUp('zeddy@example.com', 'longenough1');
      final f = feed(_Hikka(const []));
      await f.start();
      expect(await f.send('', media: (pack: p, id: '${p}i0', hide: null, label: null)), isTrue);
      final c = (f.items.single as MikiFeedComment).c;
      expect((c.text, c.media?.kind, c.media?.w), ('', 'sticker', 512));
      expect(await f.send('', media: (pack: p, id: 'nope', hide: null, label: null)), isFalse);
      expect(f.sendError, contains('стікера вже немає'));
      final api = MikiMediaApi(backend: () => backend);
      await expectLater(api.adminPacks(), throwsA(isA<MikiError>().having((e) => e.code, 'code', 'not_admin')));
      server.users[account.me!.uid]!['role'] = 'admin';
      final made = await api.savePack(title: 'Ґіфки', kind: 'gif');
      expect(made.isGif, isTrue);
      final withOne = await api.addItem(made.id, Uint8List.fromList(List.filled(200, 1)), tags: ['ура']);
      expect(withOne.items.single.tags, ['ура']);
      expect((await api.setTags(made.id, withOne.items.single.id, ['ок'])).items.single.tags, ['ок']);
      expect((await api.removeItem(made.id, withOne.items.single.id)).items, isEmpty);
    });
  });

  group('the feed', () {
    test('both sources in time order; a page of one source never overtakes the other', () async {
      final me = server.addUser('zeddy', name: 'Зедді');
      server.addComment(t, me, 'Miki нове', at: 5000 * 1000);
      server.addComment(t, me, 'Miki старе', at: 1000 * 1000);
      final hikka = _Hikka([hk('h1', 4000), hk('h2', 3000), hk('h3', 2000), hk('h4', 500)]);
      final f = feed(hikka);
      await f.start();
      // Hikka's first page (4000, 3000) still has more: Miki's 1000 must wait until Hikka is past it
      expect([for (final x in f.items) x.at ~/ 1000], [5000, 4000, 3000]);
      expect(f.count, 6);
      await f.more();
      expect([for (final x in f.items) x.at ~/ 1000], [5000, 4000, 3000, 2000, 1000, 500]);
      expect(f.hasMore, isFalse);
    });

    test('no MAL id: only Hikka\'s, writing a new one is refused in words', () async {
      final f = TitleComments(const HikkaAnime(slug: 'x', titleUa: 'x'), miki: () => MikiCommentsApi(backend: () => backend), hikka: () => _Hikka([hk('h1', 10)]), auth: () => _Auth(), account: () => account);
      await f.start();
      expect(f.items.length, 1);
      await account.signUp('z@example.com', 'longenough1');
      expect(await f.send('Привіт'), isFalse);
      expect(f.sendError, contains('недоступні'));
    });

    test('writing: signed out — refused; a new one tops the feed; a reply to a reply keeps the quote', () async {
      final f = feed(_Hikka(const []));
      await f.start();
      expect(await f.send('Привіт'), isFalse);
      expect(f.sendError, contains('увійдіть'));
      await account.signUp('zeddy@example.com', 'longenough1');
      final bee = server.addUser('bee', name: 'Бджілка');
      expect(await f.send('Перший! @bee'), isTrue);
      final top = f.items.first as MikiFeedComment;
      expect(top.c.shownText, contains('[@bee](miki-user:$bee)'));
      final r = server.addComment(t, bee, 'Згоден', parent: top.c.id);
      await f.reload();
      final topAgain = f.items.first;
      final reply = f.repliesOf(topAgain).single as MikiFeedComment;
      expect(reply.c.id, r);
      expect(await f.send('Дякую', to: ReplyTarget(reply, topAgain)), isTrue);
      final mine = f.repliesOf(topAgain).last as MikiFeedComment;
      expect(mine.c.parent, (topAgain as MikiFeedComment).c.id, reason: 'the same branch');
      expect(mine.c.quote?.text, 'Згоден');
      expect(f.replyCount(topAgain), 2);
    });

    test('answering Hikka: on Hikka when signed in there with the permission, else a Miki Miki reply under it', () async {
      await account.signUp('zeddy@example.com', 'longenough1');
      final h = hk('0b6c4d2e-1f3a-4b5c-8d9e-0f1a2b3c4d5e', 100, replies: [hk('11111111-1f3a-4b5c-8d9e-0f1a2b3c4d5e', 200)], total: 1);
      final hikka = _Hikka([h]);
      final f = feed(hikka, auth: _Auth(on: true, comment: true));
      await f.start();
      final top = f.items.single;
      final hReply = f.repliesOf(top).single;
      expect(f.answersOnHikka, isTrue);
      expect(await f.send('На Hikka', to: ReplyTarget(hReply, top)), isTrue);
      expect(hikka.written.single, (text: 'На Hikka', parent: '11111111-1f3a-4b5c-8d9e-0f1a2b3c4d5e'), reason: 'the very comment answered');
      expect(server.comments, isEmpty);

      final g = feed(hikka, auth: _Auth(on: true));
      await g.start();
      expect(g.answersOnHikka, isFalse, reason: 'a sign-in made before the comment permission');
      expect(await g.send('У Miki', to: ReplyTarget(g.items.single, g.items.single)), isTrue);
      final c = server.comments.values.single;
      expect(c['parent'], 'hk:${h.reference}');
      expect(g.repliesOf(g.items.single).whereType<MikiFeedComment>().single.c.text, 'У Miki');

      hikka.refuseWrite = true;
      final k = feed(hikka, auth: _Auth(on: true, comment: true));
      await k.start();
      expect(await k.send('ні', to: ReplyTarget(k.items.single, k.items.single)), isFalse);
      expect(k.sendError, contains('увійдіть у Hikka ще раз'));
    });

    test('reactions and votes: one each, the same again takes it back; one\'s own comment takes a vote too', () async {
      final other = server.addUser('bee');
      final id = server.addComment(t, other, 'Текст');
      await account.signUp('zeddy@example.com', 'longenough1');
      final f = feed(_Hikka(const []));
      await f.start();
      MikiComment c() => (f.items.single as MikiFeedComment).c;
      await f.react(c(), '🔥');
      expect((c().myReaction, c().reactions.single.count), ('🔥', 1));
      await f.react(c(), '🔥');
      expect(c().myReaction, isNull);
      await f.vote(c(), 1);
      expect((c().score, c().myVote), (1, 1));
      await f.vote(c(), 1);
      expect(c().myVote, 0);
      expect(server.votesBy[id], isEmpty);
      await f.send('моє');
      final mine = (f.items.first as MikiFeedComment).c;
      await f.vote(mine, 1);
      expect(f.sendError, isNull);
      expect(((f.items.first as MikiFeedComment).c.score, (f.items.first as MikiFeedComment).c.myVote), (1, 1));
    });
  });

  group('Hikka votes', () {
    test('my_score comes with the comment; voting moves the total by the difference', () {
      final c = HikkaComment.fromJson({'reference': 'r', 'text': 't', 'created': 1, 'vote_score': 5, 'my_score': -1, 'author': {'username': 'a'}});
      expect((c.score, c.myScore), (5, -1));
      final up = c.withMyScore(1);
      expect((up.score, up.myScore), (7, 1));
      expect(up.withMyScore(0).score, 6);
    });

    test('a heart on Hikka\'s comment goes to Hikka; again — taken back; a failure puts it back and says so', () async {
      const ref = '0b6c4d2e-1f3a-4b5c-8d9e-0f1a2b3c4d5e';
      final hikka = _Hikka([hk(ref, 100, replies: [hk('11111111-1f3a-4b5c-8d9e-0f1a2b3c4d5e', 200)], total: 1)]);
      final f = feed(hikka, auth: _Auth(on: true, vote: true));
      await f.start();
      HikkaComment top() => (f.items.single as HikkaFeedComment).c;
      await f.voteHikka(top(), 1);
      expect((top().score, top().myScore), (1, 1));
      await f.voteHikka(top(), 1);
      expect((top().score, top().myScore), (0, 0));
      await f.voteHikka(top(), -1);
      expect(hikka.votes, [(ref, 1), (ref, 0), (ref, -1)]);
      // A reply in the branch changes too
      final reply = (f.repliesOf(f.items.single).single as HikkaFeedComment).c;
      await f.voteHikka(reply, 1);
      expect((f.repliesOf(f.items.single).single as HikkaFeedComment).c.myScore, 1);

      hikka.refuseVote = true;
      await f.voteHikka(top(), 1);
      expect(top().myScore, -1, reason: 'put back');
      expect(f.sendError, contains('не прийняла'));
    });

    test('no vote without the sign-in or the permission; one\'s own takes it', () async {
      final hikka = _Hikka([hk('0b6c4d2e-1f3a-4b5c-8d9e-0f1a2b3c4d5e', 100, user: 'zeddy')]);
      for (final (auth, words) in [(_Auth(), 'увійдіть'), (_Auth(on: true), 'увійдіть знову')]) {
        final f = feed(hikka, auth: auth);
        await f.start();
        await f.voteHikka((f.items.single as HikkaFeedComment).c, 1);
        expect(f.sendError, contains(words));
      }
      expect(hikka.votes, isEmpty);
      final own = feed(hikka, auth: _Auth(on: true, vote: true));
      await own.start();
      await own.voteHikka((own.items.single as HikkaFeedComment).c, 1);
      expect(hikka.votes.single.$2, 1);
    });
  });

  group('the status', () {
    test('pings while signed in and on screen, with what plays; offline when the app leaves', () async {
      var now = DateTime(2026, 12, 15, 20);
      final social = MikiSocial(backend: () => backend);
      final p = MikiPresenceService(account: () => account, social: () => social, now: () => now, every: const Duration(hours: 1));
      p.source = () => const MikiActivity(slug: 'frieren-2', title: 'Фрірен', episode: 4, pos: 277, dur: 1437, at: 0, playing: true);
      p.startWithoutBinding();
      await Future<void>.delayed(Duration.zero);
      expect(server.pings, isEmpty, reason: 'nobody signed in');
      await account.signUp('zeddy@example.com', 'longenough1');
      await Future<void>.delayed(Duration.zero);
      expect(server.pings.single?['title'], 'Фрірен');
      expect(server.pings.single?['ep'], 4);
      p.nudge();
      await Future<void>.delayed(Duration.zero);
      expect(server.pings.length, 1, reason: 'a nudge right after a ping waits');
      now = now.add(const Duration(seconds: 20));
      p.nudge();
      await Future<void>.delayed(Duration.zero);
      expect(server.pings.length, 2);
      p.didChangeAppLifecycleState(AppLifecycleState.paused);
      await Future<void>.delayed(Duration.zero);
      expect(server.offs, 1);
      p.nudge();
      await Future<void>.delayed(Duration.zero);
      expect(server.pings.length, 2, reason: 'not on screen: nothing');
      p.didChangeAppLifecycleState(AppLifecycleState.resumed);
      await Future<void>.delayed(Duration.zero);
      expect(server.pings.length, 3);
      await account.signOut();
      expect(server.offs, 2, reason: 'signing out says offline at once');
      p.stop();
    });
  });
}
