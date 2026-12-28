import 'dart:io';
import 'dart:ui';

import 'package:daily_kit_testing/daily_kit_testing.dart';
import 'package:flutter/widgets.dart' show Placeholder, Text;
import 'package:flutter_test/flutter_test.dart';
import 'package:pdfrx/pdfrx.dart';
import 'package:paperden/big_text.dart';
import 'package:paperden/make_screen.dart';
import 'package:paperden/reader.dart';
import 'package:paperden/reflow.dart';
import 'package:paperden/shelf.dart';

import 'screens.dart';
import 'support.dart';

/// How much of a picture has the colour of the yellow pen.
Future<double> markedPart(String path) async {
  final codec = await instantiateImageCodec(File(path).readAsBytesSync());
  final image = (await codec.getNextFrame()).image;
  final pixels = (await image.toByteData())!.buffer.asUint8List();
  var yellow = 0;
  for (var i = 0; i < pixels.length; i += 4) {
    if (pixels[i] > 240 && pixels[i + 1] > 200 && pixels[i + 1] < 235 && pixels[i + 2] < 90) yellow++;
  }
  return yellow * 4 / pixels.length;
}

void main() {
  setUpAll(() async {
    await startEngine();
    await loadRealFonts();
  });

  Future<(Stage, Book)> stage(WidgetTester tester, String name) async => (await tester.runAsync(() async {
        final stage = await Stage.make();
        return (stage, await stage.shelf.open(fileOf(stage, name)));
      }))!;

  testWidgets('reader', (tester) async {
    final (s, book) = await stage(tester, 'How');
    await checkScreen(tester, 'reader', light: looks.light, dark: looks.dark, around: s.around, screen: () => ReaderScreen(book), prepare: settle);
    for (final view in ['light', 'sideways', 'small-phone']) {
      final seen = (await tester.runAsync(() => markedPart('shots/reader-$view.png')))!;
      // ignore: avoid_print
      print('measured: reader-$view, ${(seen * 100).toStringAsFixed(2)} % of the screen is highlighter yellow');
      expect(seen, greaterThan(0.001), reason: 'the highlight on page 4 must be visible, $view');
    }
  });

  testWidgets('the page buttons go one page at a time', (tester) async {
    final (s, book) = await stage(tester, 'How');
    book.at = 0;
    book.page = 1;
    final seen = <String>[];
    await checkScreen(tester, 'paging', light: looks.light, dark: looks.dark, around: s.around, screen: () => ReaderScreen(book),
        views: const [PhoneView('light', Size(412, 915))], prepare: (t) async {
      await settle(t);
      for (final name in ['Next page', 'Next page', 'Next page', 'Page before']) {
        await t.tap(find.byTooltip(name));
        await settle(t, rounds: 4);
        seen.add('${book.page}');
      }
    });
    expect(seen, ['2', '3', '4', '3']);
    await tester.pumpWidget(const Placeholder());
    await tester.pump(const Duration(seconds: 2));
  });

  testWidgets('the message after highlighting is there for the screen reader', (tester) async {
    final (s, book) = await stage(tester, 'How');
    await checkScreen(tester, 'reader-highlighted', light: looks.light, dark: looks.dark, around: s.around, screen: () => ReaderScreen(book),
        views: const [PhoneView('light', Size(412, 915))], prepare: (t) async {
      await settle(t);
      for (final at in const [Offset(200, 330), Offset(150, 300), Offset(255, 345), Offset(120, 380), Offset(300, 420), Offset(170, 460)]) {
        if (find.text('Highlight').evaluate().isNotEmpty) break; // a press between two words chooses nothing
        final finger = await t.startGesture(at);
        await t.pump(const Duration(milliseconds: 700));
        await settle(t, rounds: 6);
        await finger.up();
        await settle(t, rounds: 4);
      }
      await t.tap(find.text('Highlight'));
      for (var i = 0; i < 20 && find.text('Highlighted').evaluate().isEmpty; i++) {
        await settle(t, rounds: 1); // it is saved first
      }
      await settle(t, rounds: 4);
      expect(book.marks.length, 2);
      expect(find.text('Highlighted'), findsOneWidget);
      expect(find.bySemanticsLabel('Highlighted'), findsOneWidget);
      expect(find.bySemanticsLabel('Undo'), findsOneWidget);
      await t.tap(find.text('Undo'));
      await settle(t, rounds: 3);
      expect(book.marks.length, 1);
    });
    await tester.pumpWidget(const Placeholder());
    await tester.pump(const Duration(seconds: 2));
  });

  testWidgets('search takes the keyboard, counts and marks the words', (tester) async {
    final (s, book) = await stage(tester, 'How');
    await checkScreen(tester, 'reader-search', light: looks.light, dark: looks.dark, around: s.around, screen: () => ReaderScreen(book),
        views: const [PhoneView('light', Size(412, 915)), PhoneView('dark', Size(412, 915), dark: true)], prepare: (t) async {
      await settle(t);
      await t.tap(find.byTooltip('Search in this PDF'));
      await settle(t, rounds: 3);
      expect(t.testTextInput.isVisible, isTrue, reason: 'the keyboard opens by itself');
      t.testTextInput.enterText('Bolts BY hand');
      await settle(t, rounds: 45);
      final count = find.textContaining(RegExp(r'^\d+ of \d+$'));
      expect(count, findsOneWidget);
      expect(t.widget<Text>(count).data, endsWith(' of 44'), reason: 'another PDF program finds 44');
      // ignore: avoid_print
      print('measured: search says ${t.widget<Text>(count).data}');
    });
    await tester.pumpWidget(const Placeholder());
    await tester.pump(const Duration(seconds: 2));
  });

  testWidgets('reader panels', (tester) async {
    final (s, book) = await stage(tester, 'How');
    for (final (tool, name) in [('Contents', 'contents'), ('Appearance', 'page-look')]) {
      await checkScreen(tester, 'reader-$name', light: looks.light, dark: looks.dark, around: s.around, screen: () => ReaderScreen(book),
          views: const [PhoneView('light', Size(412, 915)), PhoneView('big-text', Size(412, 915), scale: 2)], prepare: (t) async {
        await settle(t);
        await t.tap(find.text(tool));
        await settle(t, rounds: 5);
      });
    }
  });

  testWidgets('big text, English and Urdu', (tester) async {
    for (final (name, label) in [('How', 'english'), ('\u067E\u0644', 'urdu')]) {
      final (s, book) = await stage(tester, name);
      final document = (await tester.runAsync(() => PdfDocument.openFile(book.file.path)))!;
      await checkScreen(tester, 'big-text-$label', light: looks.light, dark: looks.dark, around: s.around,
          screen: () => BigTextScreen(words: Words(document), start: 2, title: book.file.title), prepare: (t) => settle(t, rounds: 5));
      await tester.pumpWidget(const Placeholder());
      await tester.runAsync(document.dispose);
    }
  });

  testWidgets('take out pages', (tester) async {
    final (s, book) = await stage(tester, 'How');
    final document = (await tester.runAsync(() => PdfDocument.openFile(book.file.path)))!;
    await checkScreen(tester, 'take-out', light: looks.light, dark: looks.dark, around: s.around,
        screen: () => TakeOutScreen(document: document, title: book.file.title, start: 4), prepare: (t) => settle(t, rounds: 6));
    await tester.pumpWidget(const Placeholder());
    await tester.runAsync(document.dispose);
  });
}
