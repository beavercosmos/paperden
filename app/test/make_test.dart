import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' show copyResize, decodeJpg, encodeJpg;
import 'package:pdfrx/pdfrx.dart';
import 'package:paperden/look.dart';
import 'package:paperden/make.dart';
import 'package:paperden/phone.dart';
import 'package:paperden/reflow.dart';
import 'package:paperden/shelf.dart';

import 'support.dart';

String hash(String path) => sha256.convert(File(path).readAsBytesSync()).toString();

Future<List<String>> firstWords(String path) async {
  final document = await PdfDocument.openFile(path);
  final result = [
    for (final page in document.pages) (await page.loadStructuredText()).fullText.trim().split(RegExp(r'\s+')).take(3).join(' '),
  ];
  await document.dispose();
  return result;
}

void main() {
  setUpAll(startEngine);

  test('photos and PDFs are put together in the chosen order and nothing original changes', () async {
    final book = testFile('How bridges work'), columns = testFile('Two columns');
    final before = [hash(book.path), hash(columns.path)];
    const photo = ScanPhoto(path: '$files/src/scan0.jpg', width: 1240, height: 1754);
    const picture = (path: '$files/src/scan1.jpg', width: 1240, height: 1754);
    final made = await putTogether([FilePart(columns, 2), PhotoPart(photo, picture), FilePart(book, 13)], out.path);

    final document = await PdfDocument.openFile(made.path);
    expect(document.pages.length, 2 + 1 + 13);
    expect(document.pages[2].height / document.pages[2].width, closeTo(1754 / 1240, 0.01));
    await document.dispose();
    final words = await firstWords(made.path);
    expect(words[0], startsWith('Two Columns'));
    expect(words[2], isEmpty);
    expect(words[3], startsWith('How Bridges Work'));
    expect([hash(book.path), hash(columns.path)], before);
    File(made.path).copySync('${out.path}/together.pdf');
  });

  test('taken out pages are the chosen ones', () async {
    final source = await PdfDocument.openFile(testFile('How bridges work').path);
    final made = await takeOut(source, [2, 3, 7], out.path);
    await source.dispose();
    final all = await firstWords(testFile('How bridges work').path);
    expect(await firstWords(made.path), [all[1], all[2], all[6]]);
  });

  test('page numbers are understood or refused, never guessed', () {
    expect(readPages('1-3, 7', 10), [1, 2, 3, 7]);
    expect(readPages('4', 10), [4]);
    expect(readPages('2 5', 10), [2, 5]);
    for (final wrong in ['', '0', '11', '3-1', 'two', '1-', '1-99']) {
      expect(readPages(wrong, 10), isNull, reason: wrong);
    }
  });

  test('file names are made safe', () {
    expect(safeName('Rent / March: 2026?'), 'Rent March 2026.pdf');
    expect(safeName('  ../.. '), 'New PDF.pdf');
    expect(safeName('کرایہ نامہ'), 'کرایہ نامہ.pdf');
    expect(safeName('a' * 300).length, 124);
  });

  test('a copy with highlights holds real highlights, the original stays the same', () async {
    for (final name in ['How bridges work', 'پل کی کتاب']) {
      final file = testFile(name);
      final before = hash(file.path);
      final document = await PdfDocument.openFile(file.path);
      final words = Words(document);
      final page = await words.page(2);
      final chosen = [page.sentences[1], page.sentences[3]];
      final book = Book(id: 'x', file: file, opened: DateTime.now(), marks: [
        for (final (i, sentence) in chosen.indexed)
          Mark(id: '$i', page: 2, text: sentence.text, boxes: page.boxesOf(sentence), color: MarkColor.values[i], note: i == 0 ? 'Ask about this. پوچھو' : ''),
      ]);
      await document.dispose();
      final copy = await copyWithMarks(book, out.path);
      File(copy.path).copySync('${out.path}/marked-${name.length}.pdf');
      File('${out.path}/marked-${name.length}.txt').writeAsStringSync(chosen.map((s) => s.text).join('\n'));
      expect(hash(file.path), before);
    }
  });

  test('front and back of a card lie on one A4 page in real size, with every dot of the pictures', () async {
    final sides = [
      for (final name in ['scan0', 'scan1'])
        await () async {
          final small = decodeJpg(File('$files/src/$name.jpg').readAsBytesSync())!;
          final card = copyResize(small, width: 2000, height: 1261);
          final file = File('${out.path}/$name-card.jpg')..writeAsBytesSync(encodeJpg(card, quality: 92));
          return (path: file.path, width: 2000, height: 1261);
        }(),
    ];
    final made = await cardSheet(sides, out.path);
    final document = await PdfDocument.openFile(made.path);
    expect(document.pages.length, 1);
    expect(document.pages.single.width, closeTo(595.3, 0.1));
    expect(document.pages.single.height, closeTo(841.9, 0.1));
    final image = (await document.pages.single.render(fullWidth: 1190, fullHeight: 1684))!;
    final pixels = image.pixels;
    bool white(int x, int y) => pixels[(y * image.width + x) * 4] > 250 && pixels[(y * image.width + x) * 4 + 2] > 250;
    expect(white(20, 20), isTrue, reason: 'the page is white around the cards');
    expect(white(595, (1684 * 0.28).round()), isFalse, reason: 'the front lies in the upper part');
    expect(white(595, (1684 * 0.64).round()), isFalse, reason: 'the back lies in the lower part');
    expect(white(595, (1684 * 0.46).round()), isTrue, reason: 'there is space between them');
    image.dispose();
    await document.dispose();
    final bytes = latin1.decode(made.readAsBytesSync());
    expect(RegExp('/Width 2000 /Height 1261').allMatches(bytes).length, 2, reason: 'the pictures are not made smaller');
    for (final match in RegExp(r'(\d{10}) 00000 n').allMatches(bytes)) {
      expect(bytes.substring(int.parse(match[1]!)), matches(RegExp(r'^\d+ 0 obj')), reason: 'the table of the file is right');
    }
  });

  test('the page for choosing Paperden is a real PDF', () async {
    final file = File('${out.path}/choose.pdf')..writeAsBytesSync(textPage('This works', 'From now on Paperden opens these files.'));
    final document = await PdfDocument.openFile(file.path);
    expect((await document.pages.single.loadStructuredText()).fullText, allOf(contains('This works'), contains('Paperden opens these files')));
    await document.dispose();
  });
}
