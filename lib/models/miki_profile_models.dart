// Miki Miki's own profiles (tools/backend/social.ts). Everything points at the user's id ([MikiUser.uid]); the nickname
// ([MikiUser.handle]) is only a name for it and may change.
import 'hikka_profile_models.dart';

String _s(Object? v) => v is String ? v : '';
String? _sn(Object? v) => v is String && v.isNotEmpty ? v : null;
int _i(Object? v) => v is num ? v.toInt() : 0;

/// A link in a profile: title and address (http/https only — the server checks)
class MikiLink {
  final String title;
  final String url;

  const MikiLink({required this.url, this.title = ''});

  factory MikiLink.fromJson(Map j) => MikiLink(title: _s(j['title']), url: _s(j['url']));

  Map<String, Object> toJson() => {'title': title, 'url': url};

  @override
  bool operator ==(Object other) => other is MikiLink && other.title == title && other.url == url;

  @override
  int get hashCode => Object.hash(title, url);
}

/// Miki Miki's own role (nothing to do with Hikka's): set in the console or the admin panel
enum MikiRole {
  admin,
  moderator;

  static MikiRole? of(Object? v) => switch (v) {
        'admin' => MikiRole.admin,
        'moderator' => MikiRole.moderator,
        _ => null,
      };

  String get label => this == MikiRole.admin ? 'Адмін' : 'Модератор';
  String get tooltip => this == MikiRole.admin ? 'Адміністратор Miki Miki' : 'Модератор Miki Miki';
}

/// Who sees that somebody is online and what they watch
enum MikiPresenceVisibility {
  all('Усі'),
  followers('За ким стежу'),
  nobody('Ніхто');

  final String label;
  const MikiPresenceVisibility(this.label);

  static MikiPresenceVisibility of(Object? v) => values.firstWhere((x) => x.name == v, orElse: () => all);
}

/// What somebody watches now: the player sends it about once a minute
class MikiActivity {
  final int? mal;

  /// Hikka's slug of the title (opens its page)
  final String? slug;
  final String title;
  final int? episode;

  /// Where the episode was and how long it is (seconds), when [at] (ms)
  final int pos;
  final int dur;
  final bool playing;
  final int at;

  const MikiActivity({required this.title, required this.pos, required this.dur, required this.at, this.mal, this.slug, this.episode, this.playing = false});

  static MikiActivity? fromJson(Object? v) {
    if (v is! Map) return null;
    final title = _s(v['title']);
    if (title.isEmpty) return null;
    return MikiActivity(
      mal: (v['mal'] as num?)?.toInt(),
      slug: _sn(v['slug']),
      title: title,
      episode: (v['ep'] as num?)?.toInt(),
      pos: _i(v['pos']),
      dur: _i(v['dur']),
      playing: v['playing'] == true,
      at: _i(v['at']),
    );
  }

  /// What the app sends (`presence.ping`)
  Map<String, Object?> toPing() => {'mal': mal, 'slug': slug, 'title': title, 'ep': episode, 'pos': pos, 'dur': dur, 'playing': playing};

  /// The place in the episode at [now]: while it plays, it moves on by the time since [at] (not past the end)
  int positionAt(DateTime now) {
    if (!playing || at <= 0) return pos;
    final moved = pos + (now.millisecondsSinceEpoch - at) ~/ 1000;
    return dur > 0 ? moved.clamp(0, dur) : moved;
  }

  /// «04:37 / 23:57» (hours when the episode is longer)
  String timeAt(DateTime now) => '${clock(positionAt(now), long: dur >= 3600)} / ${clock(dur, long: dur >= 3600)}';

  static String clock(int seconds, {bool long = false}) {
    final s = seconds < 0 ? 0 : seconds;
    String two(int v) => v.toString().padLeft(2, '0');
    return long ? '${s ~/ 3600}:${two(s ~/ 60 % 60)}:${two(s % 60)}' : '${two(s ~/ 60)}:${two(s % 60)}';
  }

  @override
  bool operator ==(Object other) =>
      other is MikiActivity && other.mal == mal && other.slug == slug && other.title == title && other.episode == episode && other.pos == pos && other.dur == dur && other.playing == playing;

  @override
  int get hashCode => Object.hash(mal, slug, title, episode, pos, dur, playing);
}

/// Whether somebody is online and what they watch; null in [MikiUser.presence] — they hide it from you
class MikiPresence {
  final bool online;
  final MikiActivity? activity;

  const MikiPresence({this.online = false, this.activity});

  static MikiPresence? fromJson(Object? v) => v is Map ? MikiPresence(online: v['online'] == true, activity: v['online'] == true ? MikiActivity.fromJson(v['activity']) : null) : null;

  Map<String, Object?> toJson() => {'online': online, if (activity != null) 'activity': {...activity!.toPing(), 'at': activity!.at}};
}

/// A Miki Miki profile
class MikiUser {
  /// The id: never changes (follows, mentions, messages point at it)
  final String uid;

  /// The nickname now (`@zeddy`): lower-case Latin letters, digits, «_», «.»
  final String handle;
  final String name;
  final String bio;
  final List<MikiLink> links;
  final String? avatar;
  final String? cover;
  final int followers;
  final int following;

  /// The Hikka account linked to it (its lists and activity are shown with the profile)
  final String? hikka;

  /// Since when (ms), 0 — not known
  final int createdAt;
  final MikiRole? role;

  /// Online and what they watch; null — hidden from the one who looks (or not known)
  final MikiPresence? presence;

  /// Who sees [presence] (one's own setting)
  final MikiPresenceVisibility presenceVisibility;

  const MikiUser({
    required this.uid,
    required this.handle,
    this.name = '',
    this.bio = '',
    this.links = const [],
    this.avatar,
    this.cover,
    this.followers = 0,
    this.following = 0,
    this.hikka,
    this.createdAt = 0,
    this.role,
    this.presence,
    this.presenceVisibility = MikiPresenceVisibility.all,
  });

  factory MikiUser.fromJson(Map j) => MikiUser(
        uid: _s(j['uid']),
        handle: _s(j['handle']),
        name: _s(j['name']),
        bio: _s(j['bio']),
        links: [for (final l in (j['links'] is List ? j['links'] as List : const [])) if (l is Map) MikiLink.fromJson(l)],
        avatar: _sn(j['avatar']),
        cover: _sn(j['cover']),
        followers: _i(j['followers']),
        following: _i(j['following']),
        hikka: _sn(j['hikka']),
        createdAt: _i(j['createdAt']),
        role: MikiRole.of(j['role']),
        presence: MikiPresence.fromJson(j['presence']),
        presenceVisibility: MikiPresenceVisibility.of(j['presenceVisibility']),
      );

  Map<String, Object?> toJson() => {
        'uid': uid,
        'handle': handle,
        'name': name,
        'bio': bio,
        'links': [for (final l in links) l.toJson()],
        'avatar': avatar,
        'cover': cover,
        'followers': followers,
        'following': following,
        'hikka': hikka,
        'createdAt': createdAt,
        'role': role?.name,
        'presenceVisibility': presenceVisibility.name,
      };

  /// What to call them: the name, else the nickname
  String get displayName => name.trim().isNotEmpty ? name.trim() : handle;

  MikiUser copyWith({int? followers, int? following}) => MikiUser(
        uid: uid,
        handle: handle,
        name: name,
        bio: bio,
        links: links,
        avatar: avatar,
        cover: cover,
        followers: followers ?? this.followers,
        following: following ?? this.following,
        hikka: hikka,
        createdAt: createdAt,
        role: role,
        presence: presence,
        presenceVisibility: presenceVisibility,
      );

  /// The same in the shape the profile card draws (`HikkaProfileCard`)
  HikkaUser toCardUser() => HikkaUser(
        username: displayName,
        reference: uid,
        avatar: avatar ?? '',
        cover: cover,
        description: bio.isEmpty ? null : bio,
        links: [for (final l in links) HikkaUserLink(url: l.url, text: l.title)],
        created: createdAt ~/ 1000,
        role: role?.name,
      );
}

/// A row of a list (followers, following, search)
class MikiUserCard {
  final String uid;
  final String handle;
  final String name;
  final String? avatar;

  /// Whether the one who looks follows them
  final bool youFollow;
  final MikiRole? role;
  final MikiPresence? presence;

  const MikiUserCard({required this.uid, required this.handle, this.name = '', this.avatar, this.youFollow = false, this.role, this.presence});

  factory MikiUserCard.fromJson(Map j) => MikiUserCard(
        uid: _s(j['uid']),
        handle: _s(j['handle']),
        name: _s(j['name']),
        avatar: _sn(j['avatar']),
        youFollow: j['youFollow'] == true,
        role: MikiRole.of(j['role']),
        presence: MikiPresence.fromJson(j['presence']),
      );

  String get displayName => name.trim().isNotEmpty ? name.trim() : handle;

  MikiUserCard withFollow(bool v) => MikiUserCard(uid: uid, handle: handle, name: name, avatar: avatar, youFollow: v, role: role, presence: presence);
}

/// Somebody's profile as the one who looks sees it
class MikiProfileView {
  final MikiUser user;
  final bool youFollow;
  final bool followsYou;

  const MikiProfileView(this.user, {this.youFollow = false, this.followsYou = false});
}

/// A page of a list; [next] — where the next starts (null: that was the last)
class MikiPage {
  final List<MikiUserCard> items;
  final int? next;

  const MikiPage(this.items, this.next);
}
