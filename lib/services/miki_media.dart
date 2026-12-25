// Stickers and GIFs of Miki Miki (`media` of the backend): the admins upload sets; everybody picks from them.
// The list is kept for a few minutes (it changes seldom); the admin's changes clear it.

import 'dart:convert';
import 'dart:typed_data';

import '../models/comment_models.dart';
import 'backend_client.dart';
import 'miki_account.dart';

class MikiMediaApi {
  static MikiMediaApi instance = MikiMediaApi();

  final BackendClient Function() _backend;
  final DateTime Function() _now;

  MikiMediaApi({BackendClient Function()? backend, DateTime Function()? now})
      : _backend = backend ?? (() => BackendClient.instance),
        _now = now ?? DateTime.now;

  /// How long the list is kept
  static const Duration keep = Duration(minutes: 5);

  List<MikiMediaPack>? _packs;
  DateTime? _at;

  Future<Map<String, dynamic>> _call(String action, [Map<String, Object?> fields = const {}]) async {
    final (status, j) = await _backend().media(action, fields);
    if (status != 200) {
      final e = j['error'];
      throw MikiError(e is String && e.isNotEmpty ? e : (status == 404 ? 'not_deployed' : 'failed'), status);
    }
    return j;
  }

  List<MikiMediaPack> _parse(Map<String, dynamic> j) => [for (final p in (j['packs'] as List? ?? const [])) if (p is Map) MikiMediaPack.fromJson(p)];

  /// The active sets for the picker
  Future<List<MikiMediaPack>> packs({bool fresh = false}) async {
    final at = _at;
    if (!fresh && _packs != null && at != null && _now().difference(at) < keep) return _packs!;
    final list = _parse(await _call('list'));
    _packs = list;
    _at = _now();
    return list;
  }

  void _forget() {
    _packs = null;
    _at = null;
  }

  // ── The admin's ──

  Future<List<MikiMediaPack>> adminPacks() async => _parse(await _call('admin.list'));

  MikiMediaPack _pack(Map<String, dynamic> j) {
    _forget();
    if (j['pack'] is! Map) throw const MikiError('failed', 500);
    return MikiMediaPack.fromJson(j['pack'] as Map);
  }

  /// A new set ([id] null; [kind] `sticker` | `gif`) or its changes
  Future<MikiMediaPack> savePack({String? id, required String title, String? kind, bool? active}) async =>
      _pack(await _call('pack.save', {if (id != null) 'id': id, 'title': title, if (kind != null) 'kind': kind, if (active != null) 'active': active}));

  Future<void> removePack(String id) async {
    await _call('pack.remove', {'id': id});
    _forget();
  }

  /// A picture into a set (PNG, JPEG, WebP, GIF; up to 8 MB — the server makes a WebP of it, animation kept)
  Future<MikiMediaPack> addItem(String pack, Uint8List bytes, {List<String> tags = const []}) async {
    if (bytes.length > 8 * 1024 * 1024) throw const MikiError('bad_image', 413);
    return _pack(await _call('item.add', {'pack': pack, 'data': base64Encode(bytes), 'tags': tags}));
  }

  Future<MikiMediaPack> setTags(String pack, String id, List<String> tags) async => _pack(await _call('item.tags', {'pack': pack, 'id': id, 'tags': tags}));

  Future<MikiMediaPack> removeItem(String pack, String id) async => _pack(await _call('item.remove', {'pack': pack, 'id': id}));
}

/// «привіт, Фрірен  плаче» → [привіт, фрірен, плаче] (as the server keeps them)
List<String> mikiTagsOf(String text) {
  final out = <String>[];
  for (final t in text.split(RegExp(r'[,;#\n]+'))) {
    final w = t.toLowerCase().replaceAll(RegExp(r'\s+'), ' ').trim();
    if (w.isNotEmpty && !out.contains(w)) out.add(w);
  }
  return out;
}
