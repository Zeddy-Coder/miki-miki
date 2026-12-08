/// Why the app's earlier runs ended, as Android remembers it (`ApplicationExitInfo`, Android 11+): a crash in Dart
/// leaves its error in the log, but a crash in native code (libmpv, the decoder, the engine), a freeze or the system
/// killing the app for memory leaves nothing — the log just stops. At start each such end not reported yet is written
/// to the log once (tag «аварія»): the reason, and for a native crash the signal, the abort message, the crashed thread
/// and its first frames read from the tombstone; for a freeze, the main thread's stack. An ordinary end (closed by the
/// person, an update) gets one plain line (tag «завершення»).
library;

import 'dart:convert';
import 'dart:typed_data';

import 'app_log.dart';
import 'storage_service.dart';
import 'system_controls.dart';

/// One earlier end of the app's process
class ExitRecord {
  final DateTime time;

  /// `ApplicationExitInfo.REASON_*`
  final int reason;

  /// The signal (a native crash, «signaled») or the exit code
  final int status;
  final String? description;

  /// `RunningAppProcessInfo.IMPORTANCE_*` at the end: 100 on the screen … 400 cached in the background
  final int importance;
  final int pssKb;
  final int rssKb;
  final Uint8List? trace;

  const ExitRecord({
    required this.time,
    required this.reason,
    this.status = 0,
    this.description,
    this.importance = 1000,
    this.pssKb = 0,
    this.rssKb = 0,
    this.trace,
  });

  static ExitRecord? fromMap(Map<String, Object?> m) {
    final t = m['time'];
    final r = m['reason'];
    if (t is! num || r is! num) return null;
    final trace = m['trace'];
    return ExitRecord(
      time: DateTime.fromMillisecondsSinceEpoch(t.toInt()),
      reason: r.toInt(),
      status: (m['status'] as num?)?.toInt() ?? 0,
      description: (m['description'] as String?)?.trim().isEmpty ?? true ? null : (m['description'] as String).trim(),
      importance: (m['importance'] as num?)?.toInt() ?? 1000,
      pssKb: (m['pssKb'] as num?)?.toInt() ?? 0,
      rssKb: (m['rssKb'] as num?)?.toInt() ?? 0,
      trace: trace is Uint8List ? trace : (trace is List ? Uint8List.fromList(trace.cast<int>()) : null),
    );
  }

  static const int exitSelf = 1, signaled = 2, lowMemory = 3, crash = 4, crashNative = 5, anr = 6, initFailure = 7;
  static const int permissionChange = 8, excessiveResources = 9, userRequested = 10, userStopped = 11;
  static const int dependencyDied = 12, other = 13, freezer = 14, packageStateChange = 15, packageUpdated = 16;

  /// The person could see it (on the screen, or playing in the background), not a cached process cleared away
  bool get seen => importance <= 230;

  /// Worth reporting: it went down by itself or by the system's hand — not closed, stopped or updated by the person.
  /// A process killed while cached in the background is how Android frees memory, not a failure
  bool get abnormal => switch (reason) {
        crash || crashNative || anr || initFailure || excessiveResources || dependencyDied => true,
        signaled || lowMemory || other || freezer => seen,
        _ => false,
      };
}

/// What a native crash's tombstone says: the signal, the abort message, the crashed thread and its first frames
class NativeCrash {
  final String? signal;
  final String? code;
  final int? faultAddress;
  final String? abort;
  final String? thread;
  final List<String> frames;

  /// How long the process had lived, s (tells a Flutter engine restarted inside an old process from a new process)
  final int? uptime;

  /// Android's own reading of the crash («null pointer dereference», a GWP-ASan or MTE report)
  final List<String> causes;

  /// The crashed thread's key registers, as named in the tombstone
  final List<(String, int)> registers;

  /// Where the fault address lies: «адреса в …» with the mapping's name, permissions, size (and start, when it has no
  /// name), or outside the process's memory; null — unknown (no map, or the tombstone was cut short before it)
  final String? faultMapping;

  const NativeCrash({
    this.signal,
    this.code,
    this.faultAddress,
    this.abort,
    this.thread,
    this.frames = const [],
    this.uptime,
    this.causes = const [],
    this.registers = const [],
    this.faultMapping,
  });
}

class ExitReports {
  ExitReports._();

  /// How many frames of the crashed thread go to the log
  static const int frameCount = 8;

  /// What a native crash's report reads; when it reads more, the crashes still kept are told once again
  static const int detailVersion = 1;

  /// The tombstone of a native crash: protobuf (Android 12+, `tombstone.proto`) or, on Android 11, text
  static NativeCrash? parseTombstone(Uint8List bytes) {
    if (bytes.isEmpty) return null;
    if (_looksText(bytes)) return _textTombstone(utf8.decode(bytes, allowMalformed: true));
    try {
      return _protoTombstone(bytes);
    } on FormatException {
      return null;
    } on RangeError {
      return null;
    }
  }

  static bool _looksText(Uint8List b) {
    final n = b.length < 256 ? b.length : 256;
    var printable = 0;
    for (var i = 0; i < n; i++) {
      final c = b[i];
      if (c == 9 || c == 10 || c == 13 || (c >= 32 && c < 127)) printable++;
    }
    return printable >= n * 0.95;
  }

  static NativeCrash _protoTombstone(Uint8List bytes) {
    final p = _Proto(bytes);
    int? tid, fault, uptime;
    String? signal, code, abort;
    final threads = <int, _Thread>{};
    final causes = <String>[];
    final maps = <_Mapping>[];
    var cut = false;
    // A tombstone cut short (the trace is read up to a limit) still tells what came before the cut
    try {
      while (p.more) {
        final (field, wire) = p.tag();
        if (field == 6 && wire == 0) {
          tid = p.varint();
        } else if (field == 10 && wire == 2) {
          final s = _Proto(bytes, p.lengthDelimited());
          while (s.more) {
            final (f, w) = s.tag();
            if (f == 2 && w == 2) {
              signal = s.string();
            } else if (f == 4 && w == 2) {
              code = s.string();
            } else if (f == 9 && w == 0) {
              fault = s.varint();
            } else {
              s.skip(w);
            }
          }
        } else if (field == 14 && wire == 2) {
          abort = p.string();
        } else if (field == 15 && wire == 2) {
          final c = _Proto(bytes, p.lengthDelimited());
          while (c.more) {
            final (f, w) = c.tag();
            if (f == 1 && w == 2) {
              final text = c.string().trim();
              if (text.isNotEmpty) causes.add(text);
            } else {
              c.skip(w);
            }
          }
        } else if (field == 16 && wire == 2) {
          // map<uint32, Thread>: an entry is {1: key, 2: Thread}
          final e = _Proto(bytes, p.lengthDelimited());
          int? key;
          _Thread? thread;
          while (e.more) {
            final (f, w) = e.tag();
            if (f == 1 && w == 0) {
              key = e.varint();
            } else if (f == 2 && w == 2) {
              thread = _thread(bytes, e.lengthDelimited());
            } else {
              e.skip(w);
            }
          }
          if (key != null && thread != null) threads[key] = thread;
        } else if (field == 17 && wire == 2) {
          final m = _mapping(bytes, p.lengthDelimited());
          if (m != null) maps.add(m);
        } else if (field == 20 && wire == 0) {
          uptime = p.varint();
        } else {
          p.skip(wire);
        }
      }
    } on FormatException {
      if (signal == null && threads.isEmpty) rethrow;
      cut = true;
    } on RangeError {
      if (signal == null && threads.isEmpty) rethrow;
      cut = true;
    }
    final crashed = threads[tid] ?? (threads.isEmpty ? null : threads.values.first);
    String? where;
    if (fault != null && maps.isNotEmpty) {
      final f = fault;
      final m = maps.where((m) => m.begin <= f && f < m.end).firstOrNull;
      // In a tombstone cut short the address may lie in the mappings not read
      where = m == null ? (cut ? null : 'адреса поза памʼяттю процесу') : 'адреса в ${m.describe()}';
    }
    return NativeCrash(
      signal: signal,
      code: code,
      faultAddress: fault,
      abort: abort,
      thread: crashed?.name,
      frames: crashed?.frames ?? const [],
      uptime: uptime,
      causes: causes,
      registers: crashed?.registers ?? const [],
      faultMapping: where,
    );
  }

  /// The registers worth a line (arm64, x86_64): the arguments, the scratch register calls go through, the
  /// callee-saved ones holding a caller's objects, the return address, the stack and the counter
  static const Set<String> keyRegisters = {'x0', 'x1', 'x2', 'x8', 'x19', 'x20', 'x21', 'x22', 'lr', 'sp', 'pc', 'rdi', 'rsi', 'rax', 'rbx', 'rsp', 'rip'};

  /// A memory mapping of the process: {1: begin, 2: end, 4: read, 5: write, 6: execute, 7: name}
  static _Mapping? _mapping(Uint8List bytes, (int, int) range) {
    final m = _Proto(bytes, range);
    int? begin, end;
    var r = false, w = false, x = false;
    var name = '';
    while (m.more) {
      final (f, wire) = m.tag();
      if (f == 1 && wire == 0) {
        begin = m.varint();
      } else if (f == 2 && wire == 0) {
        end = m.varint();
      } else if (f == 4 && wire == 0) {
        r = m.varint() != 0;
      } else if (f == 5 && wire == 0) {
        w = m.varint() != 0;
      } else if (f == 6 && wire == 0) {
        x = m.varint() != 0;
      } else if (f == 7 && wire == 2) {
        name = m.string();
      } else {
        m.skip(wire);
      }
    }
    if (begin == null || end == null || end <= begin) return null;
    return _Mapping(begin, end, '${r ? 'r' : '-'}${w ? 'w' : '-'}${x ? 'x' : '-'}', name);
  }

  /// A thread: its name, the first frames of its backtrace («libmpv.so (vo_flip+24)») and its key registers
  static _Thread _thread(Uint8List bytes, (int, int) range) {
    final t = _Proto(bytes, range);
    String? name;
    final frames = <String>[];
    final registers = <(String, int)>[];
    while (t.more) {
      final (f, w) = t.tag();
      if (f == 2 && w == 2) {
        name = t.string();
      } else if (f == 3 && w == 2) {
        final r = _Proto(bytes, t.lengthDelimited());
        String? reg;
        int? value;
        while (r.more) {
          final (rf, rw) = r.tag();
          if (rf == 1 && rw == 2) {
            reg = r.string();
          } else if (rf == 2 && rw == 0) {
            value = r.varint();
          } else {
            r.skip(rw);
          }
        }
        if (reg != null && keyRegisters.contains(reg)) registers.add((reg, value ?? 0));
      } else if (f == 4 && w == 2 && frames.length < frameCount) {
        final fr = _Proto(bytes, t.lengthDelimited());
        var relPc = 0, offset = 0;
        String? function, file;
        while (fr.more) {
          final (ff, ww) = fr.tag();
          if (ff == 1 && ww == 0) {
            relPc = fr.varint();
          } else if (ff == 4 && ww == 2) {
            function = fr.string();
          } else if (ff == 5 && ww == 0) {
            offset = fr.varint();
          } else if (ff == 6 && ww == 2) {
            file = fr.string();
          } else {
            fr.skip(ww);
          }
        }
        frames.add(_frame(file, function, offset, relPc));
      } else {
        t.skip(w);
      }
    }
    return _Thread(name, frames, registers);
  }

  static String _frame(String? file, String? function, int offset, int relPc) {
    final lib = file == null || file.isEmpty ? '?' : file.split('/').last;
    if (function != null && function.isNotEmpty) return '$lib ($function+$offset)';
    return '$lib +0x${relPc.toRadixString(16)}';
  }

  /// Android 11's text tombstone: the «signal» line, the abort message, the thread's name and the «#00 pc …» lines
  static NativeCrash _textTombstone(String text) {
    String? signal, code, abort, thread;
    int? fault;
    final frames = <String>[];
    final sig = RegExp(r'^signal \d+ \((\w+)\), code -?\d+ \((\w+)\)(?:, fault addr (0x[0-9a-f]+|--------))?', multiLine: true).firstMatch(text);
    if (sig != null) {
      signal = sig.group(1);
      code = sig.group(2);
      final f = sig.group(3);
      if (f != null && f.startsWith('0x')) fault = int.tryParse(f.substring(2), radix: 16);
    }
    abort = RegExp(r"^Abort message: '(.*)'$", multiLine: true).firstMatch(text)?.group(1);
    thread = RegExp(r'^pid: \d+, tid: \d+, name: (.+?)\s+>>>', multiLine: true).firstMatch(text)?.group(1);
    final frame = RegExp(r'^\s*#\d+ pc ([0-9a-f]+)\s+(\S+)(?: \((.+?)\))?', multiLine: true);
    for (final m in frame.allMatches(text)) {
      if (frames.length >= frameCount) break;
      final pc = int.tryParse(m.group(1)!, radix: 16) ?? 0;
      final fn = m.group(3);
      frames.add(fn == null ? _frame(m.group(2), null, 0, pc) : '${m.group(2)!.split('/').last} ($fn)');
    }
    return NativeCrash(signal: signal, code: code, faultAddress: fault, abort: abort, thread: thread, frames: frames);
  }

  /// The main thread's stack from an ANR trace (text): «at …» lines of the `"main"` thread
  static List<String> anrMain(Uint8List bytes, {int lines = 8}) {
    final text = utf8.decode(bytes, allowMalformed: true);
    final start = text.indexOf('"main"');
    if (start < 0) return const [];
    final out = <String>[];
    for (final l in const LineSplitter().convert(text.substring(start)).skip(1)) {
      if (l.trim().isEmpty) break;
      final t = l.trim();
      if (t.startsWith('at ') || t.startsWith('native:')) out.add(t);
      if (out.length >= lines) break;
    }
    return out;
  }

  /// The log line about one end
  static String describe(ExitRecord r) {
    final hh = '${r.time.hour.toString().padLeft(2, '0')}:${r.time.minute.toString().padLeft(2, '0')}:${r.time.second.toString().padLeft(2, '0')}';
    final day = '${r.time.day.toString().padLeft(2, '0')}.${r.time.month.toString().padLeft(2, '0')}';
    final where = r.seen ? (r.importance <= 100 ? 'на екрані' : 'видимий') : 'у фоні';
    final mem = r.pssKb > 0 ? '; памʼять ${(r.pssKb / 1024).round()} МБ' : '';
    final note = r.description == null ? '' : '; система: «${r.description}»';
    final parts = <String>['Запуск $day о $hh ($where) завершився: ${_reason(r)}'];
    if (r.reason == ExitRecord.crashNative && r.trace != null) {
      final c = parseTombstone(r.trace!);
      if (c != null) {
        if (c.signal != null) {
          parts.add([
            c.signal!,
            if (c.code != null) '(${c.code})',
            if (c.faultAddress != null) 'адреса 0x${c.faultAddress!.toRadixString(16)}',
          ].join(' '));
        }
        if (c.thread != null) parts.add('потік «${c.thread}»');
        if (c.abort != null) parts.add('повідомлення: «${c.abort}»');
        if (c.causes.isNotEmpty) parts.add('за Android: ${c.causes.join(' / ')}');
        if (c.frames.isNotEmpty) parts.add('стек: ${c.frames.join(' ← ')}');
        if (c.faultMapping != null) parts.add(c.faultMapping!);
        if (c.registers.isNotEmpty) parts.add('регістри: ${[for (final (n, v) in c.registers) '$n 0x${v.toRadixString(16)}'].join(', ')}');
        if (c.uptime != null) parts.add('процес жив ${_lived(c.uptime!)}');
      }
    }
    if (r.reason == ExitRecord.anr && r.trace != null) {
      final main = anrMain(r.trace!);
      if (main.isNotEmpty) parts.add('головний потік: ${main.join(' ← ')}');
    }
    return '${parts.join('; ')}$note$mem';
  }

  /// «2 год 19 хв», «4 хв 05 с», «12 с»
  static String _lived(int s) {
    if (s >= 3600) return '${s ~/ 3600} год ${(s % 3600) ~/ 60} хв';
    if (s >= 60) return '${s ~/ 60} хв ${(s % 60).toString().padLeft(2, '0')} с';
    return '$s с';
  }

  static String _reason(ExitRecord r) => switch (r.reason) {
        ExitRecord.crash => 'аварія в коді Java/Kotlin',
        ExitRecord.crashNative => 'аварія в нативному коді (сигнал ${r.status})',
        ExitRecord.anr => 'застосунок не відповідав (ANR)',
        ExitRecord.lowMemory => 'системі забракло памʼяті',
        ExitRecord.signaled => 'систему зупинила процес сигналом ${r.status}',
        ExitRecord.initFailure => 'не вдалося запуститися',
        ExitRecord.excessiveResources => 'забагато ресурсів (процесор чи памʼять)',
        ExitRecord.dependencyDied => 'зупинився процес, від якого він залежав',
        ExitRecord.freezer => 'система заморозила й зупинила процес',
        ExitRecord.exitSelf => 'застосунок закрився сам',
        ExitRecord.userRequested => 'закрито людиною (з «Недавніх» чи «Зупинити»)',
        ExitRecord.userStopped => 'зупинено людиною в диспетчері завдань',
        ExitRecord.permissionChange => 'змінилися дозволи',
        ExitRecord.packageStateChange || ExitRecord.packageUpdated => 'оновлення чи зміна застосунку',
        _ => 'причина ${r.reason}',
      };

  /// At start: the ends after the last one reported, the abnormal ones to the log (oldest first); [exits] — for tests
  static Future<int> logRecent({Future<List<Map<String, Object?>>> Function(int since)? exits, DateTime? now}) async {
    final read = exits ?? SystemControls.exits;
    var section = StorageService.getSection('diagnostics');
    final since = (section['exits_seen'] as num?)?.toInt() ?? 0;
    // Once: the native crashes Android still keeps from the last week, told again with what a report reads now
    // (where the address points, the registers, how long the process had lived) — a crash already in the log is
    // worth reading anew
    if (section['exits_detail'] != detailVersion) {
      final week = (now ?? DateTime.now()).subtract(const Duration(days: 7));
      final kept = [for (final m in await read(0)) if (ExitRecord.fromMap(m) case final r?) r]..sort((a, b) => a.time.compareTo(b.time));
      for (final r in kept) {
        if (r.reason != ExitRecord.crashNative || r.trace == null || r.time.isBefore(week)) continue;
        if (r.time.millisecondsSinceEpoch > since) continue; // a new one is told below anyway
        AppLog.w('аварія', 'докладніше про давнішу: ${describe(r)}');
      }
      section = {...section, 'exits_detail': detailVersion};
      StorageService.saveSection('diagnostics', section);
    }
    final raw = await read(since);
    final records = [for (final m in raw) if (ExitRecord.fromMap(m) case final r?) r]..sort((a, b) => a.time.compareTo(b.time));
    if (records.isEmpty) return 0;
    var logged = 0;
    for (final r in records) {
      if (!r.abnormal) {
        // An ordinary end is still worth a line: "it froze, so I closed it" and a freeze the system ended look alike
        // in the log, which just stops
        AppLog.i('завершення', describe(r));
        continue;
      }
      AppLog.w('аварія', describe(r));
      logged++;
    }
    StorageService.saveSection('diagnostics', {...section, 'exits_seen': records.last.time.millisecondsSinceEpoch});
    return logged;
  }
}

class _Thread {
  final String? name;
  final List<String> frames;
  final List<(String, int)> registers;

  const _Thread(this.name, this.frames, this.registers);
}

class _Mapping {
  final int begin;
  final int end;
  final String perms;
  final String name;

  const _Mapping(this.begin, this.end, this.perms, this.name);

  /// «libmpv.so r-x» or, without a name, «анонімній памʼяті rw- 12 МБ (з 0x7702e68000)»
  String describe() {
    final size = end - begin;
    final mb = size >= 1 << 20 ? '${(size / (1 << 20)).toStringAsFixed(size >= 10 << 20 ? 0 : 1)} МБ' : '${(size / 1024).ceil()} КБ';
    if (name.isEmpty) return 'анонімній памʼяті $perms $mb (з 0x${begin.toRadixString(16)})';
    return '«${name.split('/').last}» $perms $mb';
  }
}

/// A minimal protobuf reader (wire format): varints, length-delimited fields; the rest is skipped
class _Proto {
  final Uint8List b;
  int i;
  final int end;

  _Proto(this.b, [(int, int)? range])
      : i = range?.$1 ?? 0,
        end = range?.$2 ?? b.length;

  bool get more => i < end;

  int varint() {
    var r = 0, s = 0;
    while (true) {
      if (i >= end) throw const FormatException('protobuf: varint');
      final x = b[i++];
      r |= (x & 0x7f) << s;
      if (x < 0x80) return r;
      s += 7;
      if (s > 63) throw const FormatException('protobuf: varint');
    }
  }

  (int, int) tag() {
    final t = varint();
    return (t >> 3, t & 7);
  }

  /// The range of a length-delimited field
  (int, int) lengthDelimited() {
    final n = varint();
    if (n < 0 || i + n > end) throw const FormatException('protobuf: length');
    final r = (i, i + n);
    i += n;
    return r;
  }

  String string() {
    final (a, z) = lengthDelimited();
    return utf8.decode(Uint8List.sublistView(b, a, z), allowMalformed: true);
  }

  void skip(int wire) {
    switch (wire) {
      case 0:
        varint();
      case 1:
        i += 8;
      case 2:
        lengthDelimited();
      case 5:
        i += 4;
      default:
        throw const FormatException('protobuf: wire type');
    }
    if (i > end) throw const FormatException('protobuf: past the end');
  }
}
