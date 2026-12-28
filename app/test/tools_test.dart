import 'dart:io';
import 'dart:typed_data';
import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:pdfrx/pdfrx.dart';
import 'package:paperden/parts.dart' show NoPicture, PagePictures;
import 'package:paperden/office.dart';
import 'package:paperden/sign.dart';
import 'package:paperden/smaller.dart';

import 'support.dart';

Future<Uint8List> toJpeg(Uint8List bgra, int width, int height, int quality) async => img.encodeJpg(
    img.Image.fromBytes(width: width, height: height, bytes: Uint8List.fromList(bgra).buffer, numChannels: 4, order: img.ChannelOrder.bgra), quality: quality);

void main() {
  setUpAll(startEngine);

  test('something else is refused as an old Word file', () {
    expect(OldWord.read(Uint8List.fromList(List.filled(4000, 7))), isNull);
    expect(OldWord.read(File('${files}/Two columns.pdf').readAsBytesSync()), isNull);
  });

  test('a signature and a date are written onto the page, the original stays', () async {
    final file = testFile('Two columns');
    final before = File(file.path).readAsBytesSync();
    final drawn = [
      [for (var i = 0; i < 40; i++) Offset(i * 6.0, 60 + 40 * (i % 8 < 4 ? 1 : -1) * (i % 4) / 4)],
      [const Offset(20, 90), const Offset(230, 84)],
    ];
    final signature = Signature.fromDrawing(drawn)!;
    expect(Signature.fromJson(signature.toJson()).toJson(), signature.toJson());
    final date = Signature.numbers('28/12/2026');
    const left = 0.55, top = 0.85, width = 0.3;
    final page = 595 / 842;
    final out = await writeOnto(file.path, [
      Placed(2, Rect.fromLTWH(left, top, width, width * signature.height * page), signature),
      Placed(2, Rect.fromLTWH(0.1, 0.9, 0.2, 0.2 * date.height * page), date),
    ], out_);
    File(out.path).copySync('$out_/signed.pdf');
    expect(File(file.path).readAsBytesSync(), before);
  });

  test('a scan gets smaller until it fits, letters stay letters', () async {
    final file = testFile('Scanned receipt');
    for (final limit in [200, 100]) {
      final made = await makeSmaller(file.path, out_, limit: limit * 1024, toJpeg: toJpeg);
      // ignore: avoid_print
      print('measured: ${file.size ~/ 1024} KB, wanted under $limit KB, got ${made.lengthSync() ~/ 1024} KB');
      expect(made.lengthSync(), lessThanOrEqualTo(limit * 1024));
      final document = await PdfDocument.openFile(made.path);
      expect(document.pages.length, 3);
      await document.dispose();
      made.copySync('$out_/smaller-$limit.pdf');
    }
    final text = testFile('How bridges work');
    final same = await makeSmaller(text.path, out_, limit: 10 * 1024, toJpeg: toJpeg);
    expect(same.lengthSync(), lessThanOrEqualTo(text.size));
    final document = await PdfDocument.openFile(same.path);
    expect((await document.pages[1].loadStructuredText()).fullText, contains('Engineers check'));
    await document.dispose();
  });

  test('the small picture shows the content, not the empty border', () {
    const w = 200, h = 283;
    final page = Uint8List(w * h * 4)..fillRange(0, w * h * 4, 255);
    void block(int l, int t, int r, int b) {
      for (var y = t; y < b; y++) {
        for (var x = l; x < r; x++) {
          page.fillRange((y * w + x) * 4, (y * w + x) * 4 + 3, 40);
        }
      }
    }

    block(58, 62, 142, 115); // the front of a card
    block(58, 160, 142, 213); // the back
    final part = PagePictures.contentOf(page, w, h, 50 / 44);
    expect(part.left, inInclusiveRange(50, 58));
    expect(part.right, inInclusiveRange(142, 150));
    expect(part.top, inInclusiveRange(55, 62));
    expect(part.bottom, inInclusiveRange(115, 160), reason: 'the whole front, nothing of the back');
    expect(PagePictures.contentOf(Uint8List(w * h * 4)..fillRange(0, w * h * 4, 255), w, h, 50 / 44).width, closeTo(w, 1), reason: 'an empty page');
    expect(PagePictures.contentOf(Uint8List(300 * 190 * 4), 300, 190, 50 / 44), const Rect.fromLTWH(0, 0, 300, 190), reason: 'a scanned card is shown whole');
  });

  test('every file gets a small picture of its content, a locked one says so', () async {
    final folder = Directory('$out_/signs');
    if (folder.existsSync()) folder.deleteSync(recursive: true);
    final pictures = PagePictures(folder.path);
    for (final name in ['How bridges work', 'Two columns', 'Scanned receipt', 'پل کی کتاب']) {
      final watch = Stopwatch()..start();
      final made = await pictures.sign(testFile(name), wanted: () => true);
      // ignore: avoid_print
      print('measured: $name, small picture in ${watch.elapsedMilliseconds} ms');
      expect(made, isA<File>(), reason: name);
      expect(pictures.signNow(testFile(name)), isNull, reason: 'another time of change is another file');
      (made! as File).copySync('$out_/sign-${name.length}.png');
    }
    expect(await pictures.sign(testFile('Locked agreement'), wanted: () => true), NoPicture.locked);
    expect(await pictures.sign(testFile('Not a pdf'), wanted: () => true), NoPicture.broken);
    expect(await pictures.sign(testFile('Large manual with a very long file name that needs two lines on the phone'), wanted: () => false), isNull);
  });
}

final out_ = out.path;
