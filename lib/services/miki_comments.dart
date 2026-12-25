// Comments under a title: Miki Miki's own (`comments` of the backend) and Hikka's, in one feed by time.
//
// [MikiCommentsApi] is the server's comments; [TitleComments] is one title's feed (ChangeNotifier): it pages both
// sources and shows only what is sure to be in order — items not older than the oldest loaded of a source that still
// has more. Writing: a new comment is Miki Miki's; an answer to a Hikka comment goes to Hikka when the person is
// signed in there with the comment permission, else it is a Miki Miki reply under that Hikka comment (`hk:<ref>`).

import 'dart:async';

import 'package:flutter/foundation.dart';

import '../models/comment_models.dart';
import '../models/hikka_models.dart';
import 'app_log.dart';
import 'backend_client.dart';
import 'hikka_api.dart';
import 'hikka_auth.dart';
import 'miki_account.dart';

/// The server's comments; failures come as [MikiError]
class MikiCommentsApi {
  static MikiCommentsApi instance = MikiCommentsApi();

  final BackendClient Function() _backend;

  MikiCommentsApi({BackendClient Function()? backend}) : _backend = backend ?? (() => BackendClient.instance);

  Future<Map<String, dynamic>> _call(String action, Map<String, Object?> fields) async {
    final (status, j) = await _backend().comments(action, fields);
    if (status != 200) {
      final e = j['error'];
      throw MikiError(e is String && e.isNotEmpty ? e : (status == 404 ? 'not_deployed' : 'failed'), status);
    }
    return j;
  }

  MikiComment _item(Map<String, dynamic> j) {
    if (j['item'] is! Map) throw const MikiError('failed', 500);
    return MikiComment.fromJson(j['item'] as Map);
  }

  /// Top level, newest first; [after] — where the last page ended
  Future<({List<MikiComment> items, int? next, int count})> list(String thread, {int? after}) async {
    final j = await _call('list', {'thread': thread, if (after != null) 'after': after});
    return (
      items: [for (final x in (j['items'] as List? ?? const [])) if (x is Map) MikiComment.fromJson(x)],
      next: (j['next'] as num?)?.toInt(),
      count: (j['count'] as num?)?.toInt() ?? 0,
    );
  }

  /// Replies under these comments (ids or `hk:<ref>`), oldest first
  Future<List<MikiComment>> replies(List<String> parents) async {
    if (parents.isEmpty) return const [];
    final out = <MikiComment>[];
    for (var i = 0; i < parents.length; i += 30) {
      final j = await _call('replies', {'parents': parents.sublist(i, (i + 30).clamp(0, parents.length))});
      out.addAll([for (final x in (j['items'] as List? ?? const [])) if (x is Map) MikiComment.fromJson(x)]);
    }
    return out;
  }

  Future<MikiComment> post(String thread, String text, {String? parent, bool spoiler = false, MikiMediaPick? media}) async => _item(await _call('post', {
        'thread': thread,
        'text': text,
        'parent': parent,
        'spoiler': spoiler,
        if (media != null)
          'media': {
            'pack': media.pack,
            'id': media.id,
            if (media.hide != null) 'hide': media.hide!.name,
            if (media.hide == MikiMediaHide.block && (media.label ?? '').trim().isNotEmpty) 'label': media.label!.trim(),
          },
      }));

  Future<MikiComment> edit(String id, String text) async => _item(await _call('edit', {'id': id, 'text': text}));
  Future<MikiComment> delete(String id) async => _item(await _call('delete', {'id': id}));
  Future<MikiComment> react(String id, String? key) async => _item(await _call('react', {'id': id, 'key': key}));
  Future<MikiComment> vote(String id, int value) async => _item(await _call('vote', {'id': id, 'value': value}));
}

/// The reactions everybody has (as the server's REACTIONS)
const List<String> mikiReactions = ['👍', '❤️', '😂', '😮', '😢', '🔥', '🎉', '👀'];

/// One item of the feed: Miki Miki's or Hikka's
sealed class FeedComment {
  const FeedComment();

  /// When written (ms)
  int get at;
  String get key;
}

class MikiFeedComment extends FeedComment {
  final MikiComment c;
  const MikiFeedComment(this.c);

  @override
  int get at => c.createdAt;
  @override
  String get key => 'm:${c.id}';
}

class HikkaFeedComment extends FeedComment {
  final HikkaComment c;
  const HikkaFeedComment(this.c);

  @override
  int get at => c.created * 1000;
  @override
  String get key => 'h:${c.reference}';
}

/// What a new comment answers (null — a new one at the top)
class ReplyTarget {
  final FeedComment to;

  /// The branch it goes into: the top-level comment of [to]
  final FeedComment root;
  const ReplyTarget(this.to, this.root);

  String get name => switch (to) {
        MikiFeedComment(:final c) => c.author.displayName,
        HikkaFeedComment(:final c) => c.author.username,
      };
}

/// One title's comments
class TitleComments extends ChangeNotifier {
  final HikkaAnime anime;
  final MikiCommentsApi Function() _miki;
  final HikkaApi Function() _hikka;
  final HikkaAuth Function() _auth;
  final MikiAccount Function() _account;

  TitleComments(
    this.anime, {
    MikiCommentsApi Function()? miki,
    HikkaApi Function()? hikka,
    HikkaAuth Function()? auth,
    MikiAccount Function()? account,
  })  : _miki = miki ?? (() => MikiCommentsApi.instance),
        _hikka = hikka ?? (() => HikkaApi.instance),
        _auth = auth ?? (() => HikkaAuth.instance),
        _account = account ?? (() => MikiAccount.instance);

  /// Miki Miki's thread of the title (by its MAL id: it does not depend on Hikka); null — no MAL id
  String? get thread => anime.isMoon ? 'moon:${anime.slug.substring(5)}' : (anime.malId > 0 ? 'anime:${anime.malId}' : null);

  final List<MikiComment> _mikiTop = [];
  final List<HikkaComment> _hikkaTop = [];
  int? _mikiNext;
  bool _mikiMore = true;
  int _hikkaPage = 0;
  bool _hikkaMore = true;
  int _mikiCount = 0;
  int _hikkaCount = 0;

  /// Replies by the top comment's key (`m:<id>` / `h:<ref>`), oldest first: Miki Miki's and Hikka's together
  final Map<String, List<FeedComment>> _replies = {};
  final Set<String> _repliesLoaded = {};

  bool loading = false;
  bool started = false;
  Object? mikiError;
  Object? hikkaError;

  int get count => _mikiCount + _hikkaCount;

  bool get hasMore => _mikiMore || _hikkaMore;

  /// The feed in order: only what is certainly not followed by an unloaded newer one
  List<FeedComment> get items {
    final all = <FeedComment>[for (final c in _mikiTop) MikiFeedComment(c), for (final c in _hikkaTop) HikkaFeedComment(c)]
      ..sort((a, b) => b.at.compareTo(a.at));
    var floor = 0;
    if (_mikiMore && _mikiTop.isNotEmpty) floor = _mikiTop.last.createdAt;
    if (_hikkaMore && _hikkaTop.isNotEmpty) floor = floor > _hikkaTop.last.created * 1000 ? floor : _hikkaTop.last.created * 1000;
    return [for (final x in all) if (x.at >= floor) x];
  }

  List<FeedComment> repliesOf(FeedComment top) => _replies[top.key] ?? const [];

  /// How many replies a top comment has (known before they are loaded)
  int replyCount(FeedComment top) {
    final loaded = _replies[top.key];
    if (loaded != null && _repliesLoaded.contains(top.key)) return loaded.length;
    return switch (top) {
      MikiFeedComment(:final c) => c.replies,
      HikkaFeedComment(:final c) => c.totalReplies + (loaded?.whereType<MikiFeedComment>().length ?? 0),
    };
  }

  /// The first page of both
  Future<void> start() async {
    if (started) return;
    started = true;
    await more();
  }

  Future<void> reload() async {
    _mikiTop.clear();
    _hikkaTop.clear();
    _replies.clear();
    _repliesLoaded.clear();
    _mikiNext = null;
    _mikiMore = thread != null;
    _hikkaPage = 0;
    _hikkaMore = !anime.isMoon; // Hikka has no comments for a MoonAnime title
    started = true;
    await more();
  }

  /// The next page of whichever source decides the order now (both at the start)
  Future<void> more() async {
    if (loading) return;
    loading = true;
    notifyListeners();
    final t = thread;
    if (t == null) _mikiMore = false;
    final first = _mikiTop.isEmpty && _hikkaTop.isEmpty;
    final mikiOldest = _mikiTop.isEmpty ? 1 << 62 : _mikiTop.last.createdAt;
    final hikkaOldest = _hikkaTop.isEmpty ? 1 << 62 : _hikkaTop.last.created * 1000;
    final wantMiki = _mikiMore && (first || !_hikkaMore || mikiOldest >= hikkaOldest);
    final wantHikka = _hikkaMore && (first || !_mikiMore || hikkaOldest >= mikiOldest);
    final newMiki = <MikiComment>[];
    final newHikka = <HikkaComment>[];
    await Future.wait([
      if (wantMiki)
        () async {
          try {
            final p = await _miki().list(t!, after: _mikiNext);
            newMiki.addAll(p.items);
            _mikiNext = p.next;
            _mikiMore = p.next != null;
            _mikiCount = p.count;
            mikiError = null;
          } catch (e) {
            AppLog.w('коментарі', 'Miki Miki: $e');
            mikiError = e is MikiError ? e.text : e;
            _mikiMore = false;
          }
        }(),
      if (wantHikka)
        () async {
          try {
            final p = await _hikka().animeComments(anime.slug, page: _hikkaPage + 1);
            newHikka.addAll(p.items.where((c) => !c.hidden));
            _hikkaPage = p.page;
            _hikkaMore = p.page < p.pages;
            _hikkaCount = p.total;
            hikkaError = null;
          } catch (e) {
            AppLog.w('коментарі', 'Hikka: $e');
            hikkaError = e;
            _hikkaMore = false;
          }
        }(),
    ]);
    _mikiTop.addAll(newMiki);
    _hikkaTop.addAll(newHikka);
    // Hikka's first replies come with the page
    for (final h in newHikka) {
      _replies['h:${h.reference}'] = [for (final r in h.flatReplies) if (!r.hidden) HikkaFeedComment(r)];
    }
    // Miki Miki's replies of the new top comments (Miki's and those under Hikka's), in one request
    final parents = [for (final c in newMiki) if (c.replies > 0) c.id, for (final h in newHikka) 'hk:${h.reference}'];
    if (parents.isNotEmpty) {
      try {
        _addMikiReplies(await _miki().replies(parents));
        for (final c in newMiki) {
          if (c.replies > 0) _repliesLoaded.add('m:${c.id}');
        }
      } catch (e) {
        AppLog.w('коментарі', 'відповіді: $e');
      }
    }
    loading = false;
    notifyListeners();
  }

  void _addMikiReplies(List<MikiComment> rs) {
    for (final r in rs) {
      final p = r.parent;
      if (p == null) continue;
      final key = p.startsWith('hk:') ? 'h:${p.substring(3)}' : 'm:$p';
      final list = _replies.putIfAbsent(key, () => []);
      list.removeWhere((x) => x is MikiFeedComment && x.c.id == r.id);
      list.add(MikiFeedComment(r));
      list.sort((a, b) => a.at.compareTo(b.at));
    }
  }

  /// All of a Hikka branch (the page brings only its first replies)
  Future<void> loadHikkaBranch(HikkaComment top) async {
    try {
      final full = await _hikka().commentThread(top.reference);
      final own = (_replies['h:${top.reference}'] ?? const []).whereType<MikiFeedComment>();
      _replies['h:${top.reference}'] = [for (final r in full.flatReplies) if (!r.hidden) HikkaFeedComment(r), ...own]..sort((a, b) => a.at.compareTo(b.at));
      _repliesLoaded.add('h:${top.reference}');
      notifyListeners();
    } catch (e) {
      AppLog.w('коментарі', 'гілка Hikka: $e');
    }
  }

  /// Whether an answer to Hikka goes to Hikka itself (signed in there with the permission to comment)
  bool get answersOnHikka => _auth().signedIn && _auth().canComment;

  /// The last failure of [send] in words
  String? sendError;

  /// Puts [text] where a failed send shows up, under the composer
  void say(String text) {
    sendError = text;
    notifyListeners();
  }

  /// Writes a comment ([to] — what it answers). True when it went
  Future<bool> send(String text, {ReplyTarget? to, bool spoiler = false, MikiMediaPick? media}) async {
    sendError = null;
    final body = text.trim();
    if (body.isEmpty && media == null) return false;
    try {
      final target = to;
      final root = target?.root;
      // Hikka knows no stickers: a reply with one stays in Miki Miki
      if (root is HikkaFeedComment && answersOnHikka && media == null) {
        final parent = switch (target!.to) {
          HikkaFeedComment(:final c) => c.reference,
          MikiFeedComment() => root.c.reference,
        };
        await _hikka().writeAnimeComment(anime.slug, body, parent: parent);
        _hikkaCount++;
        await loadHikkaBranch(root.c);
        return true;
      }
      if (!_account().signedIn) {
        sendError = 'Щоб писати, увійдіть в акаунт Miki Miki.';
        notifyListeners();
        return false;
      }
      final t = thread;
      if (t == null) {
        sendError = 'Коментарі до цього тайтлу недоступні.';
        notifyListeners();
        return false;
      }
      final parent = switch (target?.to) {
        null => null,
        MikiFeedComment(:final c) => c.id,
        HikkaFeedComment() => 'hk:${(root as HikkaFeedComment).c.reference}',
      };
      final c = await _miki().post(t, body, parent: parent, spoiler: spoiler, media: media);
      _mikiCount++;
      if (c.parent == null) {
        _mikiTop.insert(0, c);
      } else {
        _addMikiReplies([c]);
        // The top comment's counter
        final i = _mikiTop.indexWhere((x) => x.id == c.parent);
        if (i >= 0) _mikiTop[i] = _withReplies(_mikiTop[i], _mikiTop[i].replies + 1);
      }
      notifyListeners();
      return true;
    } on MikiError catch (e) {
      sendError = switch (e.code) {
        'unverified' => 'Спершу підтвердьте пошту: лист прийшов під час реєстрації.',
        'muted' => 'Вам тимчасово заборонено писати.',
        'repeated' => 'Цей текст уже надіслано.',
        'too_long' => 'Задовгий коментар: до 2000 символів.',
        'bad_media' => 'Цього стікера вже немає. Оберіть інший.',
        _ => e.text,
      };
    } on HikkaException catch (e) {
      sendError = e.status == 401 || e.status == 403
          ? 'Hikka не дозволила відповісти: увійдіть у Hikka ще раз (потрібен дозвіл на коментарі).'
          : 'Hikka не прийняла відповідь. Спробуйте ще раз.';
    } catch (e) {
      sendError = 'Не вдалося надіслати. Спробуйте ще раз.';
    }
    AppLog.w('коментарі', 'надсилання: $sendError');
    notifyListeners();
    return false;
  }

  MikiComment _withReplies(MikiComment c, int n) => MikiComment(
        id: c.id,
        thread: c.thread,
        author: c.author,
        text: c.text,
        createdAt: c.createdAt,
        parent: c.parent,
        quote: c.quote,
        mentions: c.mentions,
        media: c.media,
        spoiler: c.spoiler,
        reactions: c.reactions,
        myReaction: c.myReaction,
        score: c.score,
        myVote: c.myVote,
        replies: n,
        editedAt: c.editedAt,
        deleted: c.deleted,
        mine: c.mine,
        canEdit: c.canEdit,
        canDelete: c.canDelete,
      );

  /// Puts the server's new state of a Miki Miki comment wherever it is shown
  void _replace(MikiComment c) {
    final i = _mikiTop.indexWhere((x) => x.id == c.id);
    if (i >= 0) _mikiTop[i] = c;
    for (final list in _replies.values) {
      final j = list.indexWhere((x) => x is MikiFeedComment && x.c.id == c.id);
      if (j >= 0) list[j] = MikiFeedComment(c);
    }
    notifyListeners();
  }

  Future<void> _change(Future<MikiComment> Function() run) async {
    try {
      final c = await run();
      sendError = null;
      _replace(c);
    } on MikiError catch (e) {
      sendError = e.text;
      notifyListeners();
    } catch (e) {
      AppLog.w('коментарі', '$e');
    }
  }

  /// One reaction per person: the same again takes it back
  Future<void> react(MikiComment c, String key) => _change(() => _miki().react(c.id, c.myReaction == key ? null : key));

  /// Up / down; the same again takes it back
  Future<void> vote(MikiComment c, int value) => _change(() => _miki().vote(c.id, c.myVote == value ? 0 : value));

  /// Whether a heart on Hikka's comments can be given here: signed into Hikka with the permission to vote
  bool get votesOnHikka => _auth().signedIn && _auth().canVote;

  /// Why a Hikka comment can't take a vote now; null — it can
  String? hikkaVoteBlock(HikkaComment c) {
    if (!_auth().signedIn) return 'Вподобайки коментарям з Hikka ставляться через акаунт Hikka: увійдіть у нього в профілі.';
    if (!_auth().canVote) return 'Щоб ставити вподобайки коментарям з Hikka, вийдіть з Hikka й увійдіть знову: потрібен новий дозвіл.';
    return null;
  }

  /// Up / down on Hikka's comment, on Hikka itself; the same again takes it back. Shown at once, put back on failure
  Future<void> voteHikka(HikkaComment c, int value) async {
    final block = hikkaVoteBlock(c);
    if (block != null) {
      sendError = block;
      notifyListeners();
      return;
    }
    final want = c.myScore == value ? 0 : value;
    sendError = null;
    _replaceHikka(c.withMyScore(want));
    try {
      final got = await _hikka().voteComment(c.reference, want);
      if (got != want) _replaceHikka(c.withMyScore(got));
    } catch (e) {
      AppLog.w('коментарі', 'голос Hikka: $e');
      _replaceHikka(c);
      sendError = 'Hikka не прийняла голос. Спробуйте пізніше.';
      notifyListeners();
    }
  }

  void _replaceHikka(HikkaComment c) {
    final i = _hikkaTop.indexWhere((x) => x.reference == c.reference);
    if (i >= 0) _hikkaTop[i] = c;
    for (final list in _replies.values) {
      final j = list.indexWhere((x) => x is HikkaFeedComment && x.c.reference == c.reference);
      if (j >= 0) list[j] = HikkaFeedComment(c);
    }
    notifyListeners();
  }

  Future<void> edit(MikiComment c, String text) => _change(() => _miki().edit(c.id, text.trim()));

  Future<void> delete(MikiComment c) => _change(() => _miki().delete(c.id));
}

/// A sticker or a GIF going with a comment: its set and id, and how it's hidden ([label] — the block's)
typedef MikiMediaPick = ({String pack, String id, MikiMediaHide? hide, String? label});
