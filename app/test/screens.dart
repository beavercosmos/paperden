import 'dart:io';

import 'package:daily_kit/daily_kit.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:pdfrx/pdfrx.dart';
import 'package:paperden/look.dart';
import 'package:paperden/parts.dart';
import 'package:paperden/phone.dart';
import 'package:paperden/shelf.dart';
import 'package:paperden/voice.dart';

import 'support.dart';

/// Lets real work (files, drawing pages) finish between frames.
Future<void> settle(WidgetTester tester, {int rounds = 10}) async {
  for (var i = 0; i < rounds; i++) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 90)));
    await tester.pump(const Duration(milliseconds: 60));
  }
}

class Stage {
  Stage(this.phone, this.shelf) : voice = Voice(phone);

  final PretendPhone phone;
  final Shelf shelf;
  final Voice voice;
  final pictures = PagePictures(p.join(out.path, 'pages'));

  Widget around(Widget app) =>
      App(phone: phone, shelf: shelf, voice: voice, pictures: pictures, cache: out.path, data: out.path, child: app);

  static Future<Stage> make({bool sees = true, bool filled = true}) async {
    final book = testFile('How bridges work', place: 'Downloads');
    final files = [
      book,
      testFile('پل کی کتاب'),
      testFile('Two columns', daysOld: 1),
      testFile('Scanned receipt', daysOld: 3),
      testFile('Locked agreement', daysOld: 9),
      testFile('Large manual with a very long file name that needs two lines on the phone', place: 'Downloads', daysOld: 40),
      testFile('Not a pdf', daysOld: 60),
    ];
    final phone = PretendPhone(found: filled && sees ? files : const [], sees: sees);
    final store = File(p.join(out.path, 'shelf-${DateTime.now().microsecondsSinceEpoch}.json'));
    final shelf = Shelf(phone, SafeStore(store));
    shelf.settings.openerAsked = true;
    if (filled && sees) {
      (await shelf.open(files[2]))
        ..pages = 2
        ..page = 2
        ..at = 1.4;
      (await shelf.open(files[1]))
        ..pages = 3
        ..page = 1
        ..at = 0.6
        ..starred = true;
      final main = await shelf.open(book)
        ..pages = 13
        ..page = 4
        ..at = 3.2;
      main.bookmarks.add(4);
      final document = await PdfDocument.openFile(book.path);
      final text = await document.pages[3].loadStructuredText();
      final from = text.fullText.indexOf('Engineers check');
      main.marks.add(Mark(
        id: '1',
        page: 4,
        text: 'Engineers check the bolts by hand, one after the other',
        note: 'Ask how often',
        boxes: [text.charRects.boundingRect(start: from, end: from + 54)],
      ));
      await document.dispose();
    }
    await shelf.look();
    return Stage(phone, shelf);
  }
}

const looks = (light: paperdenLight, dark: paperdenDark);

DocFile fileOf(Stage stage, String name) => stage.phone.found.firstWhere((f) => f.name.startsWith(name));
