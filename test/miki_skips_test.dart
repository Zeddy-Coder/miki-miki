import 'package:flutter_test/flutter_test.dart';
import 'package:miki_miki/services/skips/aniskip.dart';
import 'package:miki_miki/services/skips/miki_skips.dart';
import 'package:miki_miki/services/storage_service.dart';

void main() {
  setUp(() => StorageService.saveSection('miki_skips', {}));

  test('reads the base\'s answer (AniSkip v2 shape) as times of «Miki Miki»; disputed ones are left out', () async {
    final asked = <String>[];
    final m = MikiSkips(call: (method, path, body, write) async {
      asked.add('$method $path $write');
      return (200, <String, dynamic>{
        'found': true,
        'results': [
          {'skipType': 'op', 'skipId': 'abc123def456', 'interval': {'startTime': 90.5, 'endTime': 180}, 'episodeLength': 1420, 'votes': 3},
          {'skipType': 'ed', 'skipId': 'zzz', 'interval': {'startTime': 1300, 'endTime': 1390}, 'episodeLength': 1420, 'votes': -5},
          {'skipType': 'prologue', 'skipId': 'p', 'interval': {'startTime': 0, 'endTime': 20}, 'episodeLength': 1420, 'votes': 1},
        ],
      });
    });
    final t = await m.times('mal:5114', 1, 1420);
    expect(asked, ['GET skips/mal%3A5114/1?duration=1420 false']);
    expect(t!.single.kind, SkipKind.op);
    expect((t.single.start, t.single.end, t.single.episodeLength, t.single.base), (90.5, 180.0, 1420.0, 'Miki Miki'));
    await m.times('mal:5114', 1, 1420);
    expect(asked, hasLength(1), reason: 'kept for 10 minutes');
  });

  test('the played dub is asked for; where it has its own segment of a kind, other dubs\' as long are left out', () async {
    final asked = <String>[];
    final m = MikiSkips(call: (method, path, body, write) async {
      asked.add(path);
      return (200, <String, dynamic>{
        'found': true,
        'results': [
          {'skipType': 'op', 'skipId': 'mine', 'interval': {'startTime': 30, 'endTime': 120}, 'episodeLength': 1420, 'votes': 1, 'team': 'Amanogawa', 'fits': true},
          {'skipType': 'op', 'skipId': 'theirs', 'interval': {'startTime': 90, 'endTime': 180}, 'episodeLength': 1421, 'votes': 5, 'team': 'Other Dub', 'fits': true},
          {'skipType': 'op', 'skipId': 'longer', 'interval': {'startTime': 95, 'endTime': 185}, 'episodeLength': 1480, 'votes': 2, 'team': 'Other Dub', 'fits': false},
          {'skipType': 'ed', 'skipId': 'theirEd', 'interval': {'startTime': 1300, 'endTime': 1390}, 'episodeLength': 1420, 'votes': 2, 'team': 'Other Dub', 'fits': true},
        ],
      });
    });
    final t = await m.times('mal:5114', 1, 1420, team: 'amanogawa ');
    expect(asked.single, 'skips/mal%3A5114/1?duration=1420&team=amanogawa');
    expect([for (final x in t!) x.id], ['mk:mine', 'mk:longer', 'mk:theirEd'], reason: 'the other dub\'s opening as long is dropped; its ending stays (the dub has none)');
  });

  test('skipped by itself only when locked or confirmed by two and undisputed; a −1 doesn\'t take the button away', () async {
    final m = MikiSkips(call: (method, path, body, write) async => (200, <String, dynamic>{
          'found': true,
          'results': [
            {'skipType': 'op', 'skipId': 'one', 'interval': {'startTime': 30, 'endTime': 120}, 'episodeLength': 1420, 'votes': 1},
            {'skipType': 'op', 'skipId': 'two', 'interval': {'startTime': 31, 'endTime': 121}, 'episodeLength': 1420, 'votes': 2},
            {'skipType': 'op', 'skipId': 'argued', 'interval': {'startTime': 60, 'endTime': 150}, 'episodeLength': 1420, 'votes': 3, 'disputed': true},
            {'skipType': 'ed', 'skipId': 'locked', 'interval': {'startTime': 1300, 'endTime': 1390}, 'episodeLength': 1420, 'votes': 1, 'locked': true},
            {'skipType': 'recap', 'skipId': 'down', 'interval': {'startTime': 0, 'endTime': 20}, 'episodeLength': 1420, 'votes': -1},
          ],
        }));
    final t = await m.times('mal:1', 1, 1420);
    expect({for (final x in t!) x.id: x.trusted}, {'mk:one': false, 'mk:two': true, 'mk:argued': false, 'mk:locked': true, 'mk:down': false});
    expect(AniSkipTime.fromJson(t.first.toJson())!.trusted, isFalse, reason: 'kept on disk as it is');
  });

  test('unreachable: null (so the other bases decide)', () async {
    final m = MikiSkips(call: (method, path, body, write) async => throw Exception('offline'));
    expect(await m.times('moon:2982', 3, 1400), isNull);
  });

  test('shares only for a person signed in, with sharing on; the segment goes as the base wants it', () async {
    final sent = <(String, Object?, bool)>[];
    var signedIn = false;
    final m = MikiSkips(
      call: (method, path, body, write) async {
        sent.add((path, body, write));
        return (201, <String, dynamic>{'merged': false});
      },
      signedIn: () => signedIn,
    );
    expect(await m.share('mal:5114', 1, SkipKind.op, 90.456, 180.4, 1420.2, team: 'Команда А'), isFalse);
    signedIn = true;
    MikiSkips.shareOn = false;
    expect(await m.share('mal:5114', 1, SkipKind.op, 90, 180, 1420), isFalse);
    MikiSkips.shareOn = true;
    expect(await m.share('mal:5114', 1, SkipKind.op, 90.456, 180.4, 1420.2, team: 'Команда А'), isTrue);
    expect((sent.single.$1, sent.single.$3), ('skips/mal%3A5114/1', true));
    expect(sent.single.$2, {'type': 'op', 'start': 90.46, 'end': 180.4, 'duration': 1420.2, 'team': 'Команда А'});
    expect(await m.share('mal:5114', 1, SkipKind.ed, 10, 10.5, 1420), isFalse, reason: 'too short');
  });

  test('the base\'s title of a store key', () {
    expect(mikiTitleOf('hikka:frieren-1234', 52991), 'mal:52991');
    expect(mikiTitleOf('moon:2982', null), 'moon:2982');
    expect(mikiTitleOf('hikka:x', null), isNull);
  });
}
