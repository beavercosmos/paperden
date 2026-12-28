import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:daily_kit/daily_kit.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:pdfrx/pdfrx.dart';
import 'package:paperden/office.dart';
import 'package:paperden/phone.dart';
import 'package:paperden/shelf.dart';
import 'package:paperden/sign.dart';

import 'support.dart';

void main() {
  late Directory folder;
  setUp(() => folder = Directory.systemTemp.createTempSync('shelf'));
  final made = <Shelf>[];
  tearDown(() async {
    // Opening a file saves behind the scenes. Another save waits for that one.
    for (final shelf in made) {
      await shelf.save();
    }
    made.clear();
    folder.deleteSync(recursive: true);
  });

  Shelf shelf({List<DocFile> found = const []}) {
    final shelf = Shelf(PretendPhone(found: found), SafeStore(File(p.join(folder.path, 'shelf.json'))));
    made.add(shelf);
    return shelf;
  }

  DocFile copy(String to, {String place = 'Downloads', String from = 'Two columns'}) {
    final file = File(testFile(from).path).copySync(p.join(folder.path, to));
    return DocFile(path: file.path, name: to, size: file.lengthSync(), modified: DateTime(2026, 12, 1), place: place);
  }

  test('page, star, bookmarks, highlights and notes come back after a restart', () async {
    final first = shelf();
    final book = await first.open(copy('a.pdf'));
    book
      ..pages = 230
      ..page = 41
      ..at = 40.37
      ..zoom = 1.6
      ..starred = true;
    book.bookmarks.addAll([7, 3]);
    book.marks.add(Mark(id: '1', page: 41, text: 'کرایہ', boxes: const [PdfRect(10, 90, 50, 80)], note: 'ask about this'));
    first.settings.rate = 1.4;
    await first.save();

    final again = shelf();
    await again.load();
    final back = again.books[book.id]!;
    expect((back.page, back.at, back.zoom, back.starred), (41, 40.37, 1.6, true));
    expect(back.bookmarks, {3, 7});
    expect(back.marks.single.toJson(), book.marks.single.toJson());
    expect(again.settings.rate, 1.4);
  });

  test('what version 1 saved is still there in version 2', () async {
    final file = copy('Rent.pdf');
    File(p.join(folder.path, 'shelf.json')).writeAsStringSync(jsonEncode({
      'settings': {'tone': 'sepia', 'textSize': 24, 'lineSpace': 1.5, 'rate': 1.2, 'order': 'name'},
      'books': {
        'abc': {
          'file': file.toJson(),
          'pages': 9, 'page': 4, 'at': 3.2, 'zoom': 1, 'opened': 1798000000000, 'starred': true, 'bookmarks': [4],
          'marks': [
            {'id': '1', 'page': 4, 'text': 'rent', 'color': 'pink', 'note': 'ask', 'boxes': [[1, 9, 5, 8]]},
          ],
        },
      },
    }));
    final s = shelf();
    await s.load();
    await s.look();
    final book = s.books['abc']!;
    expect((book.page, book.starred, book.bookmarks.single, book.marks.single.note), (4, true, 4, 'ask'));
    expect((s.settings.tone!.name, s.settings.rate, s.settings.order), ('sepia', 1.2, Order.name));
    expect(s.current, book);
  });

  test('a renamed file keeps its page, a changed one is a new document', () async {
    final s = shelf();
    final old = copy('old name.pdf');
    (await s.open(old)).page = 9;
    File(old.path).renameSync(p.join(folder.path, 'new name.pdf'));
    final moved = DocFile(path: p.join(folder.path, 'new name.pdf'), name: 'new name.pdf', size: old.size, modified: old.modified, place: 'Downloads');
    final book = await s.open(moved);
    expect(book.page, 9);
    expect(book.file.name, 'new name.pdf');

    final file = File(moved.path)..writeAsStringSync('x', mode: FileMode.append);
    final changed = DocFile(path: file.path, name: 'new name.pdf', size: file.lengthSync(), modified: DateTime.now(), place: 'Downloads');
    expect((await s.open(changed)).id, isNot(book.id));
  });

  test('the same PDF opened again from WhatsApp uses the known file and leaves no second copy', () async {
    final s = shelf();
    final known = copy('known.pdf');
    (await s.open(known)).page = 5;
    final borrowed = copy('borrowed.pdf', place: 'Opened from another app');
    final book = await s.open(borrowed);
    expect(book.page, 5);
    expect(book.file.path, known.path);
    expect(File(borrowed.path).existsSync(), isFalse);
    expect(File(known.path).existsSync(), isTrue);
  });

  test('a PDF from WhatsApp that is also on the phone stands on the shelf once, with its page', () async {
    final original = copy('original.pdf'), lent = copy('lent.pdf', place: 'Opened from another app');
    final s = shelf(found: [original]);
    final book = await s.open(lent);
    book.page = 2;
    s.inUse = book;
    await s.look();
    expect(File(lent.path).existsSync(), isTrue, reason: 'it is open on the screen');
    s.inUse = null;
    await s.look();
    expect(s.entries().length, 1);
    expect(s.entries().single.book!.page, 2);
    expect(s.entries().single.file.path, original.path);
    expect(File(lent.path).existsSync(), isFalse);
    expect(File(original.path).existsSync(), isTrue);
  });

  test('the list shows every file once, finds words in any order and sorts', () async {
    final a = copy('Rent agreement 2026.pdf'), b = copy('Manual.pdf', from: 'Scanned receipt');
    final s = shelf(found: [a, b]);
    await s.open(a);
    await s.look();
    expect(s.entries().length, 2);
    expect(s.entries(search: '2026 rent').single.file.name, 'Rent agreement 2026.pdf');
    s.settings.order = Order.size;
    expect(s.entries().first.file.name, 'Manual.pdf');
    s.settings.order = Order.name;
    expect(s.entries().first.file.name, 'Manual.pdf');
  });

  test('a deleted file comes back with its folder, its star and its page', () async {
    final a = copy('Rent.pdf');
    final s = shelf(found: [a]);
    (await s.open(a))
      ..pages = 3
      ..page = 2
      ..starred = true;
    await s.look();
    s.folders['House'] = {a.path};
    Directory(p.join(folder.path, 'bin')).createSync();
    final undo = await s.remove(a, p.join(folder.path, 'bin'));
    expect(File(a.path).existsSync(), isFalse);
    expect(s.all, isEmpty);
    expect(s.recent, isEmpty);
    await undo();
    expect(File(a.path).existsSync(), isTrue);
    expect(s.all.single.book!.page, 2);
    expect(s.all.single.book!.starred, isTrue);
    expect(s.folders['House'], {a.path});
  });

  test('a renamed file keeps its folder and its page', () async {
    final a = copy('IMG-WA0012.pdf');
    final s = shelf(found: [a]);
    (await s.open(a)).page = 2;
    await s.look();
    s.folders['House'] = {a.path};
    final now = await s.rename(a, 'Rent December');
    expect(now.name, 'Rent December.pdf');
    expect(s.all.single.file.name, 'Rent December.pdf');
    expect(s.all.single.book!.page, 2);
    expect(s.folders['House'], {now.path});
  });

  test('the list of the last time is there at once after a restart, with folders and the signature', () async {
    final a = copy('a.pdf');
    final first = shelf(found: [a]);
    await first.look();
    first.folders['House'] = {a.path};
    first.settings.signature = Signature.numbers('28/12/2026');
    await first.save();
    final again = shelf();
    await again.load();
    expect(again.all.single.file.path, a.path);
    expect(again.folders['House'], {a.path});
    expect(again.settings.signature!.strokes.length, first.settings.signature!.strokes.length);
  });

  test('a Word file from WhatsApp keeps its lent copy while its pages are being made', () async {
    DocFile word(String name, String place) {
      final file = File(p.join(folder.path, name))..writeAsBytesSync([0x50, 0x4B, 3, 4, 0, 0, 0, 0, 0, 0]);
      return DocFile(path: file.path, name: name, size: 10, modified: DateTime(2026, 12, 1), place: place);
    }

    final original = word('Rent.docx', 'WhatsApp'), lent = word('lent.docx', 'Opened from another app');
    final phone = SlowPhone(found: [original]);
    final s = Shelf(phone, SafeStore(File(p.join(folder.path, 'shelf.json'))), words: WordPages(phone, p.join(folder.path, 'word'), folder.path));
    made.add(s);
    final opening = s.open(lent);
    await phone.asks.future;
    await s.look();
    expect(File(lent.path).existsSync(), isTrue, reason: 'the engine is reading it');
    phone.go.complete();
    final book = await opening;
    expect(File(book.pagesPath).existsSync(), isTrue);
    s.inUse = null;
    await s.look();
    expect(s.all.single.file.path, original.path);
    expect(File(lent.path).existsSync(), isFalse);
  });

  test('new Word files are prepared only in a quiet moment, and nothing starts when all are ready', () async {
    final file = File(p.join(folder.path, 'New.docx'))..writeAsBytesSync([0x50, 0x4B, 3, 4, 0, 0, 0, 0, 0, 0]);
    final word = DocFile(path: file.path, name: 'New.docx', size: 10, modified: DateTime.now(), place: 'WhatsApp');
    final phone = PretendPhone(found: [word]);
    final s = Shelf(phone, SafeStore(File(p.join(folder.path, 'shelf.json'))), words: WordPages(phone, p.join(folder.path, 'word'), folder.path));
    made.add(s);
    await s.look();
    var quiet = false;
    final work = s.prepareWord(quiet: () => quiet, pause: const Duration(milliseconds: 5));
    await Future<void>.delayed(const Duration(milliseconds: 60));
    expect(phone.asked, isEmpty, reason: 'somebody is using the app');
    quiet = true;
    await work;
    expect(phone.asked, ['wordToPdf false']);
    await s.prepareWord(quiet: () => fail('nothing is left to do'));
    expect(phone.asked, ['wordToPdf false']);
  });
}

/// Takes its time with a Word file.
class SlowPhone extends PretendPhone {
  SlowPhone({super.found});

  final asks = Completer<void>(), go = Completer<void>();

  @override
  Future<List<String>> wordToPdf(String path, {bool urgent = true}) async {
    asks.complete();
    await go.future;
    return super.wordToPdf(path, urgent: urgent);
  }
}
