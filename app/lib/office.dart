import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;
import 'package:pdfrx/pdfrx.dart';

import 'docx.dart';
import 'phone.dart';
import 'right_to_left.dart';

/// Why a Word file cannot be shown.
class WordProblem implements Exception {
  const WordProblem(this.words);

  final String words;

  @override
  String toString() => words;
}

/// Turns Word files into pages. The result is kept, so the second time is at once.
class WordPages {
  WordPages(this.phone, this.folder, this.cache);

  final Phone phone;

  /// Where finished pages stay.
  final String folder;
  final String cache;
  final _running = <String, Future<String>>{};

  String _place(String id) => p.join(folder, '$id.pdf');

  bool has(String id) => File(_place(id)).existsSync();

  /// The path of a PDF with the pages of [file]. [id] comes from its content.
  Future<String> of(DocFile file, String id, {bool urgent = true}) {
    final done = _place(id);
    if (File(done).existsSync()) return Future.value(done);
    return _running[id] ??= _make(file, done, urgent).whenComplete(() {
      // No arrow here: remove() gives this same future back, and it would wait for itself for ever.
      _running.remove(id);
    });
  }

  Future<String> _make(DocFile file, String done, bool urgent) async {
    var source = file.path;
    final head = await File(source).openRead(0, 8).fold(<int>[], (all, part) => all..addAll(part));
    final zip = head.length > 3 && head[0] == 0x50 && head[1] == 0x4B;
    final old = head.length > 7 && head[0] == 0xD0 && head[1] == 0xCF;
    if (!zip && !old) throw const WordProblem('This file is damaged, or it is not a real Word file.');
    if (old) {
      // Either a file from Word 2003 or older, or a new one with a password.
      final text = OldWord.read(await File(source).readAsBytes());
      if (text == null) throw const WordProblem('This Word file is locked with a password. Open it in Word once and save it without the password.');
      source = p.join(cache, 'old-${DateTime.now().microsecondsSinceEpoch}.docx');
      await File(source).writeAsBytes(DocxWriter(font: 'Times New Roman', size: 12).write([
        WordSection(const WordSheet(width: 595.3, height: 841.9), [
          for (final line in text) WordParagraph([WordRun(line, rtl: isRtl(line))], rtl: isRtl(line), after: 4),
        ]),
      ]));
    }
    final List<String> parts;
    try {
      parts = await phone.wordToPdf(source, urgent: urgent);
    } on Exception {
      throw const WordProblem('This Word file cannot be laid out. It may be damaged.');
    } finally {
      if (source != file.path) await File(source).delete();
    }
    await Directory(folder).create(recursive: true);
    if (parts.length == 1) {
      await File(parts.first).copy('$done.part');
    } else {
      final sources = [for (final part in parts) await PdfDocument.openFile(part)];
      final whole = await PdfDocument.createNew(sourceName: 'word');
      whole.pages = [for (final source in sources) ...source.pages];
      await File('$done.part').writeAsBytes(await whole.encodePdf(), flush: true);
      await whole.dispose();
      for (final source in sources) {
        await source.dispose();
      }
    }
    for (final part in parts) {
      await File(part).delete();
    }
    await File('$done.part').rename(done);
    return done;
  }
}

/// The words of a .doc file from Word 97 to 2003. Its layout is not kept.
abstract final class OldWord {
  static const _free = 0xFFFFFFFA;

  /// Null when it is no such file or when it is locked.
  static List<String>? read(Uint8List bytes) {
    try {
      return _read(bytes);
    } on RangeError {
      return null;
    }
  }

  static List<String>? _read(Uint8List bytes) {
    final data = ByteData.sublistView(bytes);
    int u16(int at) => data.getUint16(at, Endian.little);
    int u32(int at) => data.getUint32(at, Endian.little);

    // The file is a small file system of its own: sectors, a table of chains, and a list of names.
    final sector = 1 << u16(30), mini = 1 << u16(32), least = u32(56);
    int place(int number) => (number + 1) * sector;
    final tables = <int>[for (var i = 0; i < 109; i++) if (u32(76 + i * 4) < _free) u32(76 + i * 4)];
    for (var next = u32(68), guard = 0; next < _free && guard < 10000; guard++) {
      for (var i = 0; i < sector ~/ 4 - 1; i++) {
        final number = u32(place(next) + i * 4);
        if (number < _free) tables.add(number);
      }
      next = u32(place(next) + sector - 4);
    }
    int follow(int number) => u32(place(tables[number ~/ (sector ~/ 4)]) + number % (sector ~/ 4) * 4);
    Uint8List chain(int first, [int? size]) {
      final out = BytesBuilder();
      for (var at = first, guard = 0; at < _free && guard < 1000000; guard++) {
        out.add(Uint8List.sublistView(bytes, place(at), (place(at) + sector).clamp(0, bytes.length)));
        at = follow(at);
      }
      final all = out.toBytes();
      return size == null || size > all.length ? all : Uint8List.sublistView(all, 0, size);
    }

    final names = chain(u32(48)), names_ = ByteData.sublistView(names);
    final streams = <String, (int, int)>{};
    (int, int)? root;
    for (var at = 0; at + 128 <= names.length; at += 128) {
      final length = names_.getUint16(at + 64, Endian.little);
      if (length < 2 || length > 64) continue;
      final name = String.fromCharCodes([for (var i = 0; i < length - 2; i += 2) names_.getUint16(at + i, Endian.little)]);
      final entry = (names_.getUint32(at + 116, Endian.little), names_.getUint32(at + 120, Endian.little));
      names[at + 66] == 5 ? root = entry : streams[name] = entry;
    }
    Uint8List? stream(String name) {
      final entry = streams[name];
      if (entry == null) return null;
      if (entry.$2 >= least) return chain(entry.$1, entry.$2);
      final small = chain(root!.$1), links = ByteData.sublistView(chain(u32(60))), out = BytesBuilder();
      for (var at = entry.$1, guard = 0; at < _free && guard < 100000; guard++) {
        out.add(Uint8List.sublistView(small, at * mini, (at + 1) * mini));
        at = links.getUint32(at * 4, Endian.little);
      }
      return Uint8List.sublistView(out.toBytes(), 0, entry.$2);
    }

    final word = stream('WordDocument');
    if (word == null) return null;
    final fib = ByteData.sublistView(word);
    if (fib.getUint16(0, Endian.little) != 0xA5EC) return null;
    final flags = fib.getUint16(10, Endian.little);
    if (flags & 0x0100 != 0) return null; // locked
    final table = stream(flags & 0x0200 != 0 ? '1Table' : '0Table');
    if (table == null) return null;
    final t = ByteData.sublistView(table);

    // The text lies in pieces, some with one byte for a letter and some with two.
    var at = fib.getUint32(0x1A2, Endian.little);
    final end = at + fib.getUint32(0x1A6, Endian.little);
    final text = StringBuffer();
    while (at < end) {
      if (table[at] == 1) {
        at += 3 + t.getUint16(at + 1, Endian.little);
        continue;
      }
      if (table[at] != 2) return null;
      final size = t.getUint32(at + 1, Endian.little), count = (size - 4) ~/ 12;
      final first = at + 5;
      for (var i = 0; i < count; i++) {
        final from = t.getUint32(first + i * 4, Endian.little), to = t.getUint32(first + i * 4 + 4, Endian.little);
        final where = t.getUint32(first + (count + 1) * 4 + i * 8 + 2, Endian.little);
        if (where & 0x40000000 != 0) {
          final start = (where & 0x3FFFFFFF) ~/ 2;
          text.write(String.fromCharCodes(word.sublist(start, start + to - from).map(_western)));
        } else {
          text.write(String.fromCharCodes([for (var k = 0; k < to - from; k++) fib.getUint16(where + k * 2, Endian.little)]));
        }
      }
      break;
    }
    final length = fib.getUint32(0x4C, Endian.little);
    var main = text.toString();
    if (length > 0 && length < main.length) main = main.substring(0, length);
    // Fields keep their code between two signs. Only what they show is wanted.
    main = main.replaceAll(RegExp('\u0013[^\u0014\u0015]*\u0014'), '').replaceAll(RegExp('\u0013[^\u0015]*\u0015'), '');
    return main.replaceAll('\u0007', '\t').replaceAll('\u000B', '\n').split(RegExp('[\r\u000C]')).map((l) => l.replaceAll(RegExp('[\u0000-\u0008\u000E-\u001F]'), '').trimRight()).toList();
  }

  static int _western(int byte) => const {
        0x82: 0x201A, 0x84: 0x201E, 0x85: 0x2026, 0x91: 0x2018, 0x92: 0x2019, 0x93: 0x201C, 0x94: 0x201D, 0x95: 0x2022, 0x96: 0x2013, 0x97: 0x2014, 0x80: 0x20AC, 0x99: 0x2122,
      }[byte] ?? byte;
}
