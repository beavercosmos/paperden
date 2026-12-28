import 'package:paperden/phone.dart';
import 'package:paperden/office.dart';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:pdfrx/pdfrx.dart';
import 'package:paperden/pdf_to_word.dart';

import 'support.dart';

/// Writes the Word files to build/word.
void main() {
  setUpAll(startEngine);

  final sources = [
    ...Directory(files).listSync().whereType<File>().where((f) => RegExp('How bridges|Two columns|Scanned|کتاب').hasMatch(f.path)),
  ];
  for (final file in sources) {
    final name = file.uri.pathSegments.last.replaceAll('.pdf', '');
    test('PDF to Word: $name', () async {
      final document = await PdfDocument.openFile(file.path);
      final watch = Stopwatch()..start();
      final made = await pdfToWord(document);
      // ignore: avoid_print
      print('measured: $name, ${document.pages.length} pages in ${watch.elapsedMilliseconds} ms, ${made.bytes.length ~/ 1024} KB, picture pages ${made.picturePages}');
      await document.dispose();
      File('build/word/$name.docx')
        ..parent.createSync(recursive: true)
        ..writeAsBytesSync(made.bytes);
      expect(made.bytes.length, greaterThan(1000));
    });
  }

  test('a Word file that was never seen opens, also when two ask for it at once, and is made only once', () async {
    final folder = Directory.systemTemp.createTempSync('word');
    final phone = PretendPhone();
    final words = WordPages(phone, '${folder.path}/word', folder.path);
    final path = '${folder.path}/new.docx';
    File(path).writeAsBytesSync([0x50, 0x4B, 3, 4, 0, 0, 0, 0, 0, 0]);
    final file = DocFile(path: path, name: 'new.docx', size: 10, modified: DateTime.now(), place: 'WhatsApp');
    const soon = Duration(seconds: 10);
    final both = await Future.wait([words.of(file, 'x', urgent: false), words.of(file, 'x')]).timeout(soon);
    expect(File(both.first).existsSync(), isTrue);
    expect(both.first, both.last);
    expect(await words.of(file, 'x').timeout(soon), both.first);
    expect(phone.asked, ['wordToPdf false']);
    folder.deleteSync(recursive: true);
  });
}
