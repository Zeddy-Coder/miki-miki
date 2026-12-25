// An in-memory stand-in of tools/backend/account.ts + social.ts for the app's tests: the same answers and errors
// (the real functions are checked on the Firebase emulators: tools/backend/emulator/accounts_e2e.mjs).
import 'dart:convert';

import 'package:miki_miki/services/backend_client.dart';

class FakeMikiServer {
  final Map<String, String?> sessions = {}; // sid → uid
  final Map<String, ({String uid, String password, bool verified})> byEmail = {};
  final Map<String, Map<String, Object?>> users = {}; // uid → profile
  final Map<String, ({String uid, int? until})> handles = {};
  final List<({String from, String to, int at})> follows = [];
  final List<String> calls = [];

  /// presence.ping's activities (null — pinged without one) and presence.off calls
  final List<Map<String, Object?>?> pings = [];
  int offs = 0;

  /// Comments: id → the item as the server answers (without the viewer's fields)
  final Map<String, Map<String, Object?>> comments = {};
  final Map<String, Map<String, String>> reactionsBy = {}; // id → uid → key
  final Map<String, Map<String, int>> votesBy = {}; // id → uid → ±1

  /// Sets of stickers and GIFs: id → {id, title, kind, active, items: [{id, url, w, h, animated, tags}]}
  final Map<String, Map<String, Object?>> mediaPacks = {};
  int _mid = 0;
  int _cid = 0;

  /// Sessions waiting for Google (google.start) → which account Google will sign in
  final Map<String, String> googlePending = {};

  /// false — an older server without `google.config` / `google.idToken`
  bool googleOnDevice = true;
  int _uid = 0;
  int _sid = 0;
  int _clock = 1000;

  /// Answer every request with this status (e.g. 404: functions not deployed yet)
  int? forceStatus;
  String? hikkaToken;
  int imageCalls = 0;

  BackendClient client({Map<String, dynamic>? store}) {
    final data = store ?? <String, dynamic>{};
    return BackendClient(
      load: () => data,
      save: (d) {
        if (!identical(d, data)) {
          data
            ..clear()
            ..addAll(d);
        }
      },
      base: 'https://fake',
      fallbackBase: null,
      transport: (method, url, headers, body) async => handle(Uri.parse(url).path.split('/').last, headers, body),
    );
  }

  /// Adds somebody (another person) right away; returns the id
  String addUser(String handle, {String name = '', String? avatar}) {
    final uid = 'uid-${++_uid}-xxxxxx';
    users[uid] = _profile(uid, handle)..addAll({'name': name, 'avatar': avatar});
    handles[handle] = (uid: uid, until: null);
    return uid;
  }

  void follow(String from, String to) {
    follows.add((from: from, to: to, at: ++_clock));
    users[to]!['followers'] = (users[to]!['followers'] as int) + 1;
    users[from]!['following'] = (users[from]!['following'] as int) + 1;
  }

  Map<String, Object?> _profile(String uid, String handle) => {
        'uid': uid, 'handle': handle, 'name': '', 'bio': '', 'links': <Object>[], 'avatar': null, 'cover': null,
        'followers': 0, 'following': 0, 'hikka': null, 'createdAt': 1700000000000,
      };

  (int, String) _ok(Object o) => (200, jsonEncode(o));
  (int, String) _err(int status, String code) => (status, jsonEncode({'error': code}));

  Future<(int, String)> handle(String fn, Map<String, String> headers, String? body) async {
    if (forceStatus != null) return (forceStatus!, '{}');
    if (fn == 'session') {
      final sid = (++_sid).toRadixString(16).padLeft(48, 'a');
      sessions[sid] = null;
      return _ok({'session': sid, 'expires': DateTime.now().add(const Duration(days: 30)).millisecondsSinceEpoch});
    }
    final sid = headers['x-session'] ?? '';
    if (!sessions.containsKey(sid)) return _err(401, 'bad_session');
    final b = (jsonDecode(body ?? '{}') as Map).cast<String, Object?>();
    final action = '${b['action']}';
    calls.add('$fn $action');
    final me = sessions[sid];
    Map<String, Object?> meAnswer(String uid) {
      final email = byEmail.entries.firstWhere((e) => e.value.uid == uid).key;
      return {'user': users[uid], 'email': email, 'verified': byEmail[email]!.verified, 'sessionExpires': DateTime.now().add(const Duration(days: 30)).millisecondsSinceEpoch};
    }

    if (fn == 'account') {
      switch (action) {
        case 'me':
          return _ok(me == null ? {'user': null} : meAnswer(me));
        case 'signUp':
          final email = '${b['email']}'.toLowerCase();
          if (!email.contains('@')) return _err(400, 'bad_email');
          if ('${b['password']}'.length < 8) return _err(400, 'weak_password');
          if (byEmail.containsKey(email)) return _err(409, 'email_taken');
          final uid = 'uid-${++_uid}-xxxxxx';
          final handle = email.split('@').first;
          byEmail[email] = (uid: uid, password: '${b['password']}', verified: false);
          users[uid] = _profile(uid, handle);
          handles[handle] = (uid: uid, until: null);
          sessions[sid] = uid;
          return _ok(meAnswer(uid));
        case 'signIn':
          final a = byEmail['${b['email']}'.toLowerCase()];
          if (a == null || a.password != b['password']) return _err(401, 'bad_credentials');
          sessions[sid] = a.uid;
          return _ok(meAnswer(a.uid));
        case 'resetPassword':
          return _ok({'ok': true});
        case 'google.config':
          if (!googleOnDevice) return _err(400, 'bad_action');
          return _ok({'clientId': 'web-client.apps.googleusercontent.com'});
        case 'google.idToken':
          // The fake "token": «<client>|<email>»; Google's check is the client it was given for
          final t = '${b['idToken']}'.split('|');
          if (t.length != 2 || t[0] != 'web-client.apps.googleusercontent.com') return _err(401, 'bad_google');
          sessions[sid] = _googleAccount(t[1]);
          return _ok(meAnswer(sessions[sid]!));
        case 'google.start':
          googlePending[sid] = '';
          return _ok({'url': 'https://accounts.google.com/o/oauth2/v2/auth?state=$sid'});
        case 'signOut':
          sessions[sid] = null;
          return _ok({'ok': true});
      }
      return _err(400, 'bad_action');
    }

    if (fn == 'social') {
      String? uidOf(String h) => handles[h.toLowerCase()]?.uid;
      switch (action) {
        case 'profile.get':
          final uid = b['uid'] as String? ?? uidOf('${b['handle']}');
          if (uid == null || !users.containsKey(uid)) return _err(404, 'not_found');
          return _ok({
            'user': users[uid],
            'youFollow': follows.any((f) => f.from == me && f.to == uid),
            'followsYou': follows.any((f) => f.from == uid && f.to == me),
          });
        case 'followers':
        case 'following':
          final uid = '${b['uid']}';
          final list = follows.where((f) => action == 'followers' ? f.to == uid : f.from == uid).toList()..sort((a, b) => b.at - a.at);
          final after = (b['after'] as num?)?.toInt();
          final rest = after == null ? list : list.where((f) => f.at < after).toList();
          final page = rest.take(30).toList();
          return _ok({
            'items': [
              for (final f in page)
                {
                  ...{for (final k in ['uid', 'handle', 'name', 'avatar', 'role', 'presence']) k: users[action == 'followers' ? f.from : f.to]![k]},
                  'youFollow': follows.any((x) => x.from == me && x.to == (action == 'followers' ? f.from : f.to)),
                }
            ],
            'next': rest.length > 30 ? page.last.at : null,
          });
        case 'search':
          final q = '${b['q']}'.toLowerCase();
          return _ok({
            'items': [
              for (final u in users.values)
                if ((u['handle'] as String).startsWith(q) || '${u['name']}'.toLowerCase().startsWith(q))
                  {for (final k in ['uid', 'handle', 'name', 'avatar', 'role', 'presence']) k: u[k], 'youFollow': follows.any((x) => x.from == me && x.to == u['uid'])}
            ]
          });
      }
      if (me == null) return _err(401, 'signed_out');
      final mine = users[me]!;
      switch (action) {
        case 'profile.update':
          if (b['handle'] != null && b['handle'] != mine['handle']) {
            final h = '${b['handle']}';
            if (!RegExp(r'^[a-z0-9_.]{3,20}$').hasMatch(h)) return _err(409, 'handle_bad');
            final t = handles[h];
            if (t != null && t.uid != me) return _err(409, 'handle_taken');
            handles[mine['handle'] as String] = (uid: me, until: 30);
            handles[h] = (uid: me, until: null);
            mine['handle'] = h;
          }
          for (final k in ['name', 'bio', 'links', 'presenceVisibility']) {
            if (b[k] != null) mine[k] = b[k];
          }
          if (b['links'] is List && (b['links'] as List).any((l) => !'${(l as Map)['url']}'.startsWith('http'))) return _err(400, 'bad_links');
          return _ok({'user': mine});
        case 'presence.ping':
          pings.add((b['activity'] as Map?)?.cast<String, Object?>());
          return _ok({'ok': true});
        case 'presence.off':
          offs++;
          return _ok({'ok': true});
        case 'profile.image':
          imageCalls++;
          final kind = '${b['kind']}';
          if (b['remove'] == true) {
            mine[kind] = null;
          } else {
            if (base64Decode('${b['data']}').length < 4) return _err(400, 'bad_image');
            mine[kind] = 'https://firebasestorage.googleapis.com/v0/b/x/o/profiles%2F$me%2F$kind-$imageCalls.webp?alt=media&token=t';
          }
          return _ok({'user': mine});
        case 'profile.importHikka':
          if (headers['x-hikka-auth'] == null) return _err(401, 'no_hikka_token');
          mine['hikka'] = 'ZEDDY';
          mine['bio'] = 'з Hikka';
          return _ok({'user': mine});
        case 'follow':
        case 'unfollow':
          final other = '${b['uid']}';
          if (other == me) return _err(400, 'bad_request');
          if (!users.containsKey(other)) return _err(404, 'not_found');
          final has = follows.any((f) => f.from == me && f.to == other);
          if (action == 'follow' && !has) follow(me, other);
          if (action == 'unfollow' && has) {
            follows.removeWhere((f) => f.from == me && f.to == other);
            users[other]!['followers'] = (users[other]!['followers'] as int) - 1;
            mine['following'] = (mine['following'] as int) - 1;
          }
          return _ok({'user': users[other], 'youFollow': action == 'follow'});
      }
      return _err(400, 'bad_action');
    }
    if (fn == 'comments') return _comments(action, b, me);
    if (fn == 'media') return _media(action, b, me);
    return _err(404, 'no_function');
  }

  /// Adds a set with pictures straight away; returns its id
  String addPack(String title, {String kind = 'sticker', List<List<String>> items = const [], bool active = true}) {
    final id = 'pack${(++_mid).toString().padLeft(4, '0')}';
    mediaPacks[id] = {
      'id': id, 'title': title, 'kind': kind, 'active': active,
      'items': [
        for (var i = 0; i < items.length; i++)
          {'id': '${id}i$i', 'url': 'https://firebasestorage.googleapis.com/v0/b/x/o/media%2F$id%2F$i.webp', 'w': 512, 'h': 512, 'animated': kind == 'gif', 'tags': items[i]},
      ],
    };
    return id;
  }

  (int, String) _media(String action, Map<String, Object?> b, String? me) {
    if (action == 'list') return _ok({'packs': [for (final p in mediaPacks.values) if (p['active'] == true && (p['items'] as List).isNotEmpty) p]});
    if (me == null) return _err(401, 'signed_out');
    if (users[me]!['role'] != 'admin') return _err(403, 'not_admin');
    switch (action) {
      case 'admin.list':
        return _ok({'packs': mediaPacks.values.toList()});
      case 'pack.save':
        final id = b['id'] as String?;
        if (id == null) {
          final nid = addPack('${b['title']}', kind: '${b['kind']}');
          return _ok({'pack': mediaPacks[nid]});
        }
        final p = mediaPacks[id]!;
        p['title'] = b['title'];
        if (b['active'] != null) p['active'] = b['active'];
        return _ok({'pack': p});
      case 'pack.remove':
        mediaPacks.remove(b['id']);
        return _ok({'ok': true});
      case 'item.add':
        final p = mediaPacks['${b['pack']}']!;
        final items = p['items'] as List;
        items.add({'id': '${p['id']}i${items.length}', 'url': 'https://firebasestorage.googleapis.com/v0/b/x/o/x.webp', 'w': 512, 'h': 300, 'animated': false, 'tags': b['tags'] ?? const []});
        return _ok({'pack': p});
      case 'item.tags':
        final p = mediaPacks['${b['pack']}']!;
        for (final it in (p['items'] as List).cast<Map>()) {
          if (it['id'] == b['id']) it['tags'] = b['tags'];
        }
        return _ok({'pack': p});
      case 'item.remove':
        final p = mediaPacks['${b['pack']}']!;
        (p['items'] as List).removeWhere((it) => (it as Map)['id'] == b['id']);
        return _ok({'pack': p});
    }
    return _err(400, 'bad_action');
  }

  /// Adds a comment straight away (somebody else's); returns its id
  String addComment(String thread, String author, String text, {String? parent, int? at, String? replyTo}) {
    final id = 'c${(++_cid).toString().padLeft(12, '0')}';
    comments[id] = {
      'id': id, 'thread': thread, 'parent': parent, 'replyTo': replyTo, 'author': author, 'text': text, 'spoiler': false,
      'replies': 0, 'createdAt': at ?? 1765800000000 + _cid * 60000, 'editedAt': null, 'deleted': false,
    };
    if (parent != null && comments[parent] != null) comments[parent]!['replies'] = (comments[parent]!['replies'] as int) + 1;
    return id;
  }

  Map<String, Object?> _commentView(String id, String? me) {
    final c = comments[id]!;
    final a = users[c['author']];
    final rx = reactionsBy[id] ?? const {};
    final counts = <String, int>{};
    for (final k in rx.values) {
      counts[k] = (counts[k] ?? 0) + 1;
    }
    final q = c['replyTo'] == null ? null : comments[c['replyTo']];
    final mentions = <String, Object?>{};
    for (final m in RegExp(r'<@([\w-]{6,128})>').allMatches('${c['text']}')) {
      final u = users[m[1]];
      if (u != null) mentions[m[1]!] = {'handle': u['handle'], 'name': u['name']};
    }
    return {
      ...c,
      'quote': q == null ? null : {'id': q['id'], 'deleted': q['deleted'], 'text': q['deleted'] == true ? '' : q['text'], 'author': {'uid': q['author'], 'handle': users[q['author']]?['handle'], 'name': users[q['author']]?['name']}},
      'author': {'uid': c['author'], 'handle': a?['handle'], 'name': a?['name'], 'avatar': a?['avatar'], 'role': a?['role'], 'badges': a?['badges'] ?? const []},
      'mentions': mentions,
      'reactions': [for (final e in counts.entries) {'key': e.key, 'count': e.value}],
      'myReaction': me == null ? null : rx[me],
      'score': (votesBy[id] ?? const {}).values.fold<int>(0, (x, y) => x + y),
      'myVote': me == null ? 0 : (votesBy[id]?[me] ?? 0),
      'mine': c['author'] == me,
      'canEdit': c['author'] == me && c['deleted'] != true,
      'canDelete': c['author'] == me && c['deleted'] != true,
    };
  }

  (int, String) _comments(String action, Map<String, Object?> b, String? me) {
    switch (action) {
      case 'list':
        final t = '${b['thread']}';
        final all = comments.values.where((c) => c['thread'] == t && c['parent'] == null).toList()..sort((x, y) => (y['createdAt'] as int) - (x['createdAt'] as int));
        final after = (b['after'] as num?)?.toInt();
        final rest = after == null ? all : all.where((c) => (c['createdAt'] as int) < after).toList();
        final page = rest.take(20).toList();
        return _ok({
          'items': [for (final c in page) _commentView('${c['id']}', me)],
          'next': rest.length > 20 ? page.last['createdAt'] : null,
          'count': comments.values.where((c) => c['thread'] == t && c['deleted'] != true).length,
        });
      case 'replies':
        final ps = (b['parents'] as List).map((x) => '$x').toSet();
        final rs = comments.values.where((c) => ps.contains(c['parent'])).toList()..sort((x, y) => (x['createdAt'] as int) - (y['createdAt'] as int));
        return _ok({'items': [for (final c in rs) _commentView('${c['id']}', me)]});
    }
    if (me == null) return _err(401, 'signed_out');
    switch (action) {
      case 'post':
        final text = '${b['text']}'.trim();
        Map? media;
        if (b['media'] is Map) {
          final m = b['media'] as Map;
          final p = mediaPacks[m['pack']];
          final it = p == null ? null : (p['items'] as List).cast<Map>().where((x) => x['id'] == m['id']).firstOrNull;
          if (it == null) return _err(400, 'bad_media');
          media = {
            'kind': p!['kind'], 'url': it['url'], 'w': it['w'], 'h': it['h'], 'animated': it['animated'],
            if (m['hide'] == 'spoiler' || m['hide'] == 'block') 'hide': m['hide'],
            if (m['hide'] == 'block' && '${m['label'] ?? ''}'.trim().isNotEmpty) 'label': '${m['label']}'.trim(),
          };
        }
        if (text.isEmpty && media == null) return _err(400, 'empty');
        var parent = b['parent'] as String?;
        String? replyTo;
        if (parent != null && !parent.startsWith('hk:')) {
          final p = comments[parent];
          if (p == null) return _err(404, 'not_found');
          if (p['parent'] != null) {
            replyTo = parent;
            parent = p['parent'] as String;
          }
        }
        final shown = text.replaceAllMapped(RegExp(r'@([a-z0-9_.]{3,20})'), (m) {
          final u = handles[m[1]]?.uid;
          return u == null ? m[0]! : '<@$u>';
        });
        final id = addComment('${b['thread']}', me, shown, parent: parent, replyTo: replyTo, at: 1765900000000 + _cid * 1000);
        comments[id]!['media'] = media;
        return _ok({'item': _commentView(id, me)});
    }
    final id = '${b['id']}';
    final c = comments[id];
    if (c == null) return _err(404, 'not_found');
    switch (action) {
      case 'edit':
        if (c['author'] != me) return _err(403, 'forbidden');
        // As the server: the mark only when the words changed
        final text = '${b['text']}'.trim();
        if (text != c['text']) {
          c['text'] = text;
          c['editedAt'] = 1765990000000;
        }
      case 'delete':
        if (c['author'] != me) return _err(403, 'forbidden');
        c['deleted'] = true;
        c['text'] = '';
      case 'react':
        final key = b['key'] as String?;
        final r = reactionsBy.putIfAbsent(id, () => {});
        if (key == null) {
          r.remove(me);
        } else {
          r[me] = key;
        }
      case 'vote':
        final v = (b['value'] as num).toInt();
        final r = votesBy.putIfAbsent(id, () => {});
        if (v == 0) {
          r.remove(me);
        } else {
          r[me] = v;
        }
      default:
        return _err(400, 'bad_action');
    }
    return _ok({'item': _commentView(id, me)});
  }

  /// Google finished in the browser for the session that started it: [email]'s account (made when new)
  void completeGoogle(String email) {
    for (final sid in googlePending.keys) {
      sessions[sid] = _googleAccount(email);
    }
    googlePending.clear();
  }

  String _googleAccount(String email) {
    var a = byEmail[email];
    if (a == null) {
      final uid = 'uid-${++_uid}-xxxxxx';
      byEmail[email] = a = (uid: uid, password: '', verified: true);
      users[uid] = _profile(uid, email.split('@').first);
    }
    return a.uid;
  }
}
