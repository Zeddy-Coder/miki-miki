// Comments under a title: Miki Miki's own (tools/backend/comments.ts) and Hikka's (`/comments/anime/{slug}`), shown in
// one feed. Miki Miki's mentions are stored as `<@uid>` and shown with the nickname the person has now.

import 'hikka_profile_models.dart';
import 'miki_profile_models.dart';

String _s(Object? v) => v is String ? v : '';
String? _sn(Object? v) => v is String && v.isNotEmpty ? v : null;
int _i(Object? v) => v is num ? v.toInt() : 0;

/// A tag by a nickname («Засновник», «Перекладач»…): given by the admins, at most three show
class MikiBadge {
  final String id;
  final String label;

  /// `#RRGGBB`, null — the app's own colour
  final String? color;

  /// A Material Symbols name (null — none)
  final String? icon;

  const MikiBadge({required this.id, required this.label, this.color, this.icon});

  static MikiBadge? fromJson(Object? v) {
    if (v is! Map) return null;
    final label = _s(v['label']);
    if (label.isEmpty) return null;
    return MikiBadge(id: _s(v['id']), label: label, color: _sn(v['color']), icon: _sn(v['icon']));
  }
}

/// Who wrote a Miki Miki comment
class MikiCommentAuthor {
  final String uid;

  /// null — the account is gone
  final String? handle;
  final String name;
  final String? avatar;
  final MikiRole? role;
  final List<MikiBadge> badges;

  const MikiCommentAuthor({required this.uid, this.handle, this.name = '', this.avatar, this.role, this.badges = const []});

  factory MikiCommentAuthor.fromJson(Map j) => MikiCommentAuthor(
        uid: _s(j['uid']),
        handle: _sn(j['handle']),
        name: _s(j['name']),
        avatar: _sn(j['avatar']),
        role: MikiRole.of(j['role']),
        badges: [for (final b in (j['badges'] is List ? j['badges'] as List : const [])) if (MikiBadge.fromJson(b) case final MikiBadge x) x],
      );

  String get displayName => name.trim().isNotEmpty ? name.trim() : (handle ?? 'Видалений акаунт');
}

/// What a reply answers: a short quote of it above the text (as Telegram does)
class MikiQuote {
  final String id;
  final String authorName;
  final String text;
  final bool deleted;

  const MikiQuote({required this.id, required this.authorName, this.text = '', this.deleted = false});

  static MikiQuote? fromJson(Object? v) {
    if (v is! Map) return null;
    final a = v['author'] is Map ? v['author'] as Map : const {};
    final name = _s(a['name']).trim();
    return MikiQuote(id: _s(v['id']), authorName: name.isNotEmpty ? name : (_sn(a['handle']) ?? 'Видалений акаунт'), text: _s(v['text']), deleted: v['deleted'] == true);
  }
}

/// A reaction and how many put it
class MikiReaction {
  final String key;
  final int count;

  const MikiReaction(this.key, this.count);
}

/// A Miki Miki comment
class MikiComment {
  final String id;
  final String thread;

  /// null — top level; a comment id; `hk:<reference>` — under a Hikka comment
  final String? parent;
  final MikiQuote? quote;
  final MikiCommentAuthor author;

  /// Markdown; mentions as `<@uid>` ([mentions] has their nicknames)
  final String text;
  final Map<String, ({String handle, String name})> mentions;

  /// A sticker or a GIF (the text may then be empty)
  final MikiMedia? media;
  final bool spoiler;
  final List<MikiReaction> reactions;
  final String? myReaction;
  final int score;

  /// 1 / −1 / 0
  final int myVote;
  final int replies;
  final int createdAt;
  final int? editedAt;
  final bool deleted;
  final bool mine;
  final bool canEdit;
  final bool canDelete;

  const MikiComment({
    required this.id,
    required this.thread,
    required this.author,
    required this.text,
    required this.createdAt,
    this.parent,
    this.quote,
    this.mentions = const {},
    this.media,
    this.spoiler = false,
    this.reactions = const [],
    this.myReaction,
    this.score = 0,
    this.myVote = 0,
    this.replies = 0,
    this.editedAt,
    this.deleted = false,
    this.mine = false,
    this.canEdit = false,
    this.canDelete = false,
  });

  factory MikiComment.fromJson(Map j) {
    final m = j['mentions'] is Map ? j['mentions'] as Map : const {};
    return MikiComment(
      id: _s(j['id']),
      thread: _s(j['thread']),
      parent: _sn(j['parent']),
      quote: MikiQuote.fromJson(j['quote']),
      author: MikiCommentAuthor.fromJson(j['author'] is Map ? j['author'] as Map : const {}),
      text: _s(j['text']),
      mentions: {
        for (final e in m.entries)
          if (e.value is Map) '${e.key}': (handle: _s((e.value as Map)['handle']), name: _s((e.value as Map)['name'])),
      },
      media: MikiMedia.fromJson(j['media']),
      spoiler: j['spoiler'] == true,
      reactions: [
        for (final r in (j['reactions'] is List ? j['reactions'] as List : const []))
          if (r is Map && _s(r['key']).isNotEmpty && _i(r['count']) > 0) MikiReaction(_s(r['key']), _i(r['count'])),
      ],
      myReaction: _sn(j['myReaction']),
      score: _i(j['score']),
      myVote: _i(j['myVote']).clamp(-1, 1),
      replies: _i(j['replies']),
      createdAt: _i(j['createdAt']),
      editedAt: (j['editedAt'] as num?)?.toInt(),
      deleted: j['deleted'] == true,
      mine: j['mine'] == true,
      canEdit: j['canEdit'] == true,
      canDelete: j['canDelete'] == true,
    );
  }

  /// The text to show: mentions as «@nickname» (a link `miki-user:<uid>`), unknown ones dropped
  String get shownText => showMentions(mikiSafeMarkdown(text), mentions);

  static String showMentions(String text, Map<String, ({String handle, String name})> mentions) =>
      text.replaceAllMapped(RegExp(r'<@([\w-]{6,128})>'), (m) {
        final p = mentions[m[1]];
        return p == null ? '@…' : '[@${p.handle}](miki-user:${m[1]})';
      });

  /// The quote's text, mentions as plain «@…» (the quote has no names)
  static String plainQuote(String text) => text.replaceAll(RegExp(r'<@[\w-]{6,128}>'), '@…').replaceAll(RegExp(r'\s+'), ' ').trim();
}

/// A Hikka comment (`CommentResponse`): read here, answered on Hikka (or by a Miki Miki reply under it)
class HikkaComment {
  final String reference;
  final HikkaUser author;
  final String text;

  /// Seconds
  final int created;
  final int updated;
  final int score;

  /// The signed-in person's vote: 1, −1 or 0 (Hikka sends it only with a token)
  final int myScore;
  final int totalReplies;
  final int depth;
  final String? parent;
  final bool hidden;
  final List<HikkaComment> replies;

  const HikkaComment({
    required this.reference,
    required this.author,
    required this.text,
    required this.created,
    this.updated = 0,
    this.score = 0,
    this.myScore = 0,
    this.totalReplies = 0,
    this.depth = 1,
    this.parent,
    this.hidden = false,
    this.replies = const [],
  });

  factory HikkaComment.fromJson(Map j) => HikkaComment(
        reference: _s(j['reference']),
        author: HikkaUser.fromJson((j['author'] is Map ? j['author'] as Map : const {}).cast<String, dynamic>()),
        text: _s(j['text']),
        created: _i(j['created']),
        updated: _i(j['updated']),
        score: _i(j['vote_score']),
        myScore: _i(j['my_score']).clamp(-1, 1),
        totalReplies: _i(j['total_replies']),
        depth: _i(j['depth']) == 0 ? 1 : _i(j['depth']),
        parent: _sn(j['parent']),
        hidden: j['hidden'] == true,
        replies: [for (final r in (j['replies'] is List ? j['replies'] as List : const [])) if (r is Map) HikkaComment.fromJson(r)],
      );

  /// The same comment after the signed-in person voted [value] (1, −1, 0): the total moves by the difference
  HikkaComment withMyScore(int value) => HikkaComment(
        reference: reference,
        author: author,
        text: text,
        created: created,
        updated: updated,
        score: score - myScore + value,
        myScore: value,
        totalReplies: totalReplies,
        depth: depth,
        parent: parent,
        hidden: hidden,
        replies: replies,
      );

  /// This comment's replies at any depth, oldest first (Hikka nests them; here they lie in one branch)
  List<HikkaComment> get flatReplies {
    final out = <HikkaComment>[];
    void walk(HikkaComment c) {
      for (final r in c.replies) {
        out.add(r);
        walk(r);
      }
    }

    walk(this);
    out.sort((a, b) => a.created.compareTo(b.created));
    return out;
  }
}

/// A sticker or a GIF in a comment (a copy of a set's picture)
class MikiMedia {
  /// `sticker` | `gif`
  final String kind;
  final String url;
  final int w;
  final int h;
  final bool animated;

  /// Hidden: `spoiler` — blurred until a tap; `block` — in a block that opens by its [label]
  final MikiMediaHide? hide;
  final String? label;

  const MikiMedia({required this.kind, required this.url, this.w = 0, this.h = 0, this.animated = false, this.hide, this.label});

  static MikiMedia? fromJson(Object? v) {
    if (v is! Map) return null;
    final url = _s(v['url']);
    if (!url.startsWith('https://')) return null;
    final label = _s(v['label']).trim();
    return MikiMedia(
      kind: v['kind'] == 'gif' ? 'gif' : 'sticker',
      url: url,
      w: _i(v['w']),
      h: _i(v['h']),
      animated: v['animated'] == true,
      hide: MikiMediaHide.of(v['hide']),
      label: label.isEmpty ? null : label,
    );
  }

  bool get isGif => kind == 'gif';

  /// Width ÷ height (1 when not known)
  double get aspect => w > 0 && h > 0 ? w / h : 1;
}

/// How a sticker or a GIF of a comment is hidden
enum MikiMediaHide {
  /// Blurred until a tap
  spoiler,

  /// In a block that opens by its label
  block;

  static MikiMediaHide? of(Object? v) => switch (v) {
        'spoiler' => spoiler,
        'block' => block,
        _ => null,
      };
}

/// A picture of a set: what the picker shows; [tags] — the words it is found by
class MikiMediaItem {
  final String id;
  final String url;
  final int w;
  final int h;
  final bool animated;
  final List<String> tags;

  const MikiMediaItem({required this.id, required this.url, this.w = 0, this.h = 0, this.animated = false, this.tags = const []});

  factory MikiMediaItem.fromJson(Map j) => MikiMediaItem(
        id: _s(j['id']),
        url: _s(j['url']),
        w: _i(j['w']),
        h: _i(j['h']),
        animated: j['animated'] == true,
        tags: [for (final t in (j['tags'] is List ? j['tags'] as List : const [])) if (t is String && t.isNotEmpty) t],
      );

  double get aspect => w > 0 && h > 0 ? w / h : 1;
}

/// A set of stickers or GIFs (the admins upload them; everybody picks)
class MikiMediaPack {
  final String id;
  final String title;

  /// `sticker` | `gif`
  final String kind;
  final bool active;
  final List<MikiMediaItem> items;

  const MikiMediaPack({required this.id, required this.title, required this.kind, this.active = true, this.items = const []});

  factory MikiMediaPack.fromJson(Map j) => MikiMediaPack(
        id: _s(j['id']),
        title: _s(j['title']),
        kind: j['kind'] == 'gif' ? 'gif' : 'sticker',
        active: j['active'] != false,
        items: [for (final x in (j['items'] is List ? j['items'] as List : const [])) if (x is Map) MikiMediaItem.fromJson(x)],
      );

  bool get isGif => kind == 'gif';
}

/// The pictures of [packs] whose words match [query]: every word of it starts one of the tags (or the set's title).
/// An empty query — all
List<(MikiMediaPack, MikiMediaItem)> mikiMediaSearch(List<MikiMediaPack> packs, String query) {
  final words = query.toLowerCase().split(RegExp(r'[\s,]+')).where((w) => w.isNotEmpty).toList();
  return [
    for (final p in packs)
      for (final it in p.items)
        if (words.every((w) => it.tags.any((t) => t.startsWith(w) || t.contains(' $w')) || p.title.toLowerCase().startsWith(w))) (p, it),
  ];
}

/// A comment's markdown made safe to show (Miki Miki's and Hikka's alike): no direction overrides (they turn words and
/// addresses around), and no `miki-user:` links typed by hand — only the server's mentions name a person, a typed
/// `[@admin](miki-user:…)` stays plain text
String mikiSafeMarkdown(String text) => text
    .replaceAll(RegExp('[\u202A-\u202E\u2066-\u2069]'), '')
    .replaceAllMapped(RegExp(r'\]\(\s*<?\s*miki-user:', caseSensitive: false), (m) => m[0]!.replaceFirst('(', r'\('));
