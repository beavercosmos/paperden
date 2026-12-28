import 'dart:io';
import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:pdfrx/pdfrx.dart';
import 'package:paperden/reflow.dart';
import 'package:paperden/right_to_left.dart';

import 'support.dart';

String squash(String text) => text.replaceAll(RegExp(r'[\s\u00AD-]+'), '');

void main() {
  setUpAll(startEngine);

  for (final name in ['How bridges work', 'Two columns', 'پل کی کتاب']) {
    test('$name: every word once, in order, and each sentence points to its place', () async {
      final document = await PdfDocument.openFile(testFile(name).path);
      final words = Words(document);
      var letters = 0, sentences = 0;
      for (var number = 1; number <= words.count; number++) {
        final page = await words.page(number);
        expect(squash(page.blocks.map((b) => b.text).join(' ')), squash(page.page.fullText), reason: 'page $number');
        for (final sentence in page.sentences) {
          expect(squash(page.page.fullText.substring(sentence.from, sentence.to)), squash(sentence.text));
          expect(page.boxesOf(sentence), isNotEmpty);
          expect(sentence.text.length, lessThanOrEqualTo(420));
          sentences++;
        }
        letters += squash(page.page.fullText).length;
      }
      await document.dispose();
      printOnFailure('$name: $letters letters');
      // ignore: avoid_print
      print('measured: $name, $letters letters, $sentences sentences, ${words.count} pages');
      expect(letters, greaterThan(500));
    });
  }

  test('paragraphs begin only where the author began one', () async {
    final document = await PdfDocument.openFile(testFile('How bridges work').path);
    final html = File('$files/src/How bridges work.html').readAsStringSync();
    var written = 0, found = 0;
    final words = Words(document);
    for (final (i, section) in html.split('<section>').skip(1).indexed) {
      final parts = [for (final m in RegExp(r'<(h2|p|li)>(.*?)</').allMatches(section)) squash(m[2]!)];
      final page = await words.page(i + 2);
      expect(page.blocks.first.kind, BlockKind.heading, reason: 'page ${i + 2}: ${page.blocks.first.text}');
      for (final block in page.blocks) {
        expect(parts.any((part) => squash(block.text).startsWith(part)), isTrue, reason: 'page ${i + 2}: ${block.text}');
      }
      written += parts.length;
      found += page.blocks.length;
    }
    await document.dispose();
    // ignore: avoid_print
    print('measured: $found of $written paragraphs kept apart, the rest run on where the page shows no gap');
    expect(found / written, greaterThan(0.85));
    final page = await Words(await PdfDocument.openFile(testFile('How bridges work').path)).page(4);
    expect(page.sentences.where((s) => s.text.startsWith('Khan')), isEmpty, reason: '"Dr." does not end a sentence');
  });

  test('every Urdu word comes out as it was written, in the same order', () async {
    final html = File('$files/src/پل کی کتاب.html').readAsStringSync();
    final written = html.substring(html.indexOf('<body>') + 6).replaceAll(RegExp('<[^>]+>'), ' ').trim().split(RegExp(r'\s+'));
    final document = await PdfDocument.openFile(testFile('پل کی کتاب').path);
    final words = Words(document);
    final read = <String>[];
    for (var number = 1; number <= words.count; number++) {
      final page = await words.page(number);
      expect(page.blocks.every((b) => b.rtl), isTrue);
      expect(page.sentences.every((s) => s.language == 'ur'), isTrue);
      read.addAll(page.blocks.expand((b) => b.text.split(' ')));
    }
    await document.dispose();
    var same = 0;
    for (var i = 0; i < written.length; i++) {
      if (i < read.length && read[i] == written[i]) same++;
    }
    // ignore: avoid_print
    print('measured: $same of ${written.length} Urdu words identical and in place, ${read.length} read');
    expect(read, written);
  });

  test('a line whose words lie the wrong way round is turned, numbers stay', () {
    PdfPageText page(List<(String, double)> words) {
      final text = StringBuffer();
      final boxes = <PdfRect>[];
      for (final (word, left) in words) {
        if (text.isNotEmpty) {
          text.write(' ');
          boxes.add(PdfRect(left - 4, 20, left, 10));
        }
        for (var i = 0; i < word.length; i++) {
          text.write(word[i]);
          boxes.add(PdfRect(left + i * 5, 20, left + i * 5 + 5, 10));
        }
      }
      return PdfPageText(pageNumber: 1, fullText: text.toString(), charRects: boxes, fragments: const []);
    }

    final turned = OrderedText.of(page([('ہیارک', 10), ('25', 50), ('خیرات', 80), ('وک', 120)]));
    expect(turned.text.fullText, 'کو تاریخ 25 کرایہ');
    expect(OrderedText.of(page([('The', 10), ('rent', 40)])).text.fullText, 'The rent');
  });

  test('search finds words over a line end, in any case and with Arabic letter twins', () {
    expect(LooseWords('beams pass').allMatches('the Beams\npass it').length, 1);
    expect(LooseWords('کی کتاب').allMatches('پل كي كتاب').length, 1);
    expect(LooseWords('nothing').allMatches('some words'), isEmpty);
  });

  test('a scan has no words and says so', () async {
    final document = await PdfDocument.openFile(testFile('Scanned receipt').path);
    expect((await Words(document).page(1)).isEmpty, isTrue);
    await document.dispose();
  });

  test('page numbers in the margin are left out, numbers in the text stay', () {
    TextLine line(String text, double top) => TextLine(text, 0, Rect.fromLTWH(60, top, 300, 12));
    final blocks = blocksOf([line('12', 20), line('The rent is', 200), line('25000', 216), line('Page 12 of 40', 820)], const Size(595, 842));
    expect(blocks.map((b) => b.text).join('|'), 'The rent is 25000');
  });
}
