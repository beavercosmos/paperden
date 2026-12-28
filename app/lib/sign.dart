import 'dart:ffi' hide Size;
import 'dart:io';
import 'dart:ui';

import 'package:path/path.dart' as p;
import 'package:pdfium_dart/pdfium_dart.dart';
import 'package:pdfrx/pdfrx.dart';

/// A signature as lines, so it stays sharp at every size. All numbers are parts of its width.
class Signature {
  const Signature(this.strokes, this.height);

  factory Signature.fromJson(Map<String, dynamic> map) => Signature([
        for (final stroke in map['strokes'] as List)
          [for (var i = 0; i + 1 < (stroke as List).length; i += 2) Offset((stroke[i] as num).toDouble(), (stroke[i + 1] as num).toDouble())],
      ], (map['height'] as num).toDouble());

  /// Cuts away the empty space around what was drawn.
  static Signature? fromDrawing(List<List<Offset>> drawn) {
    final points = [for (final stroke in drawn) ...stroke];
    if (points.length < 4) return null;
    var box = Rect.fromPoints(points.first, points.first);
    for (final point in points) {
      box = box.expandToInclude(Rect.fromPoints(point, point));
    }
    if (box.width < 12) return null;
    box = box.inflate(box.width * 0.02);
    return Signature([for (final stroke in drawn) if (stroke.isNotEmpty) [for (final point in stroke) (point - box.topLeft) / box.width]], box.height / box.width);
  }

  final List<List<Offset>> strokes;
  final double height;

  /// Numbers written by hand, for a date like 28/12/2026. No font is needed.
  factory Signature.numbers(String text) {
    const signs = <String, List<List<double>>>{
      '0': [[.3, 0, .08, .18, .02, .5, .08, .82, .3, 1, .52, .82, .58, .5, .52, .18, .3, 0]],
      '1': [[.12, .24, .24, .14, .34, 0, .34, .5, .34, 1]],
      '2': [[.05, .22, .14, .05, .32, 0, .52, .1, .54, .3, .4, .55, .2, .78, .03, 1], [.03, 1, .3, .99, .58, 1]],
      '3': [[.06, .12, .28, 0, .52, .12, .5, .34, .24, .46], [.24, .46, .54, .56, .56, .82, .3, 1, .04, .88]],
      '4': [[.42, 0, .24, .34, .03, .68], [.03, .68, .3, .67, .6, .68], [.43, .4, .43, .7, .43, 1]],
      '5': [[.52, .01, .3, .01, .12, .02], [.12, .02, .1, .2, .07, .42], [.07, .42, .3, .34, .55, .52, .54, .82, .3, 1, .04, .88]],
      '6': [[.46, .02, .22, .22, .06, .55, .08, .84, .3, 1, .54, .86, .54, .6, .32, .47, .08, .64]],
      '7': [[.03, .02, .3, .01, .57, .02], [.57, .02, .38, .45, .22, 1]],
      '8': [[.3, .46, .1, .32, .1, .1, .3, 0, .5, .1, .5, .32, .3, .46, .06, .64, .06, .88, .3, 1, .54, .88, .54, .64, .3, .46]],
      '9': [[.52, .36, .28, .53, .06, .4, .06, .14, .3, 0, .52, .14, .53, .4, .42, .75, .22, 1]],
      '/': [[.46, -.06, .24, .5, .04, 1.08]],
      '.': [[.12, .98]],
      '-': [[.06, .55, .3, .54, .5, .55]],
    };
    final strokes = <List<Offset>>[];
    var x = 0.0;
    for (final sign in text.split('')) {
      for (final line in signs[sign] ?? const <List<double>>[]) {
        strokes.add([for (var i = 0; i < line.length; i += 2) Offset(x + line[i], line[i + 1])]);
      }
      x += sign == '.' ? 0.36 : (sign == '/' ? 0.62 : 0.78);
    }
    final width = x - 0.1;
    return Signature([for (final stroke in strokes) [for (final point in stroke) (point + const Offset(0, 0.08)) / width]], 1.2 / width);
  }

  Map<String, dynamic> toJson() => {
        'height': height,
        'strokes': [for (final stroke in strokes) [for (final point in stroke) ...[point.dx, point.dy]]],
      };

  /// The smooth line through the points of one stroke, inside [box].
  static List<(Offset, Offset, Offset)> curves(List<Offset> stroke) => [
        for (var i = 1; i < stroke.length; i++)
          () {
            final a = stroke[i - 1], b = stroke[i];
            final before = i > 1 ? stroke[i - 2] : a, after = i + 1 < stroke.length ? stroke[i + 1] : b;
            return (a + (b - before) / 6, b - (after - a) / 6, b);
          }(),
      ];

  void paint(Canvas canvas, Rect box, Color color) {
    Offset at(Offset point) => box.topLeft + point * box.width;
    final pen = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
        ..strokeWidth = box.width * thickness;
    for (final stroke in strokes) {
      final path = Path()..moveTo(at(stroke.first).dx, at(stroke.first).dy);
      if (stroke.length == 1) path.lineTo(at(stroke.first).dx + 0.1, at(stroke.first).dy);
      for (final (a, b, c) in curves(stroke)) {
        path.cubicTo(at(a).dx, at(a).dy, at(b).dx, at(b).dy, at(c).dx, at(c).dy);
      }
      canvas.drawPath(path, pen);
    }
  }

  static const thickness = 0.014;
}

/// Something put on a page. [box] is a part of the page as it is seen: 0 to 1 from the top left.
class Placed {
  Placed(this.page, this.box, this.signature);

  final int page;
  Rect box;
  final Signature signature;
}

/// A copy of the PDF with everything written into it. The original is only read.
Future<File> writeOnto(String path, List<Placed> things, String folder, {Color ink = const Color(0xFF10206B), String? password}) async {
  final document = await PdfDocument.openFile(path, passwordProvider: password == null ? null : () => password);
  try {
    final pages = document.pages;
    await document.useNativeDocumentHandle((handle) {
      final pdfium = getPdfium(modulePath: Pdfrx.pdfiumModulePath);
      final file = FPDF_DOCUMENT.fromAddress(handle);
        for (final number in {for (final thing in things) thing.page}) {
          final page = pdfium.FPDF_LoadPage(file, number - 1);
          if (page == nullptr) throw StateError('page $number cannot be opened');
          for (final thing in things.where((t) => t.page == number)) {
            _write(pdfium, page, pages[number - 1], thing, ink);
          }
          pdfium.FPDFPage_GenerateContent(page);
          pdfium.FPDF_ClosePage(page);
        }
    });
    final out = File(p.join(folder, 'signed-${DateTime.now().microsecondsSinceEpoch}.pdf'));
    await out.writeAsBytes(await document.encodePdf(), flush: true);
    return out;
  } finally {
    await document.dispose();
  }
}

void _write(PDFium pdfium, FPDF_PAGE page, PdfPage of, Placed thing, Color ink) {
  final size = Size(of.width, of.height);
  final box = Rect.fromLTRB(thing.box.left * size.width, thing.box.top * size.height, thing.box.right * size.width, thing.box.bottom * size.height);
  PdfPoint at(Offset point) => point.toPdfPoint(page: of);
  int part(double value) => (value * 255).round();

  final signature = thing.signature;
  final path = pdfium.FPDFPageObj_CreateNewPath(0, 0);
  PdfPoint on(Offset point) => at(box.topLeft + point * box.width);
  for (final stroke in signature.strokes) {
    final start = on(stroke.first);
    pdfium.FPDFPath_MoveTo(path, start.x, start.y);
    if (stroke.length == 1) pdfium.FPDFPath_LineTo(path, start.x + 0.1, start.y);
    for (final (a, b, c) in Signature.curves(stroke)) {
      final (pa, pb, pc) = (on(a), on(b), on(c));
      pdfium.FPDFPath_BezierTo(path, pa.x, pa.y, pb.x, pb.y, pc.x, pc.y);
    }
  }
  pdfium.FPDFPageObj_SetStrokeColor(path, part(ink.r), part(ink.g), part(ink.b), 255);
  pdfium.FPDFPageObj_SetStrokeWidth(path, box.width * Signature.thickness);
  pdfium.FPDFPageObj_SetLineCap(path, 1);
  pdfium.FPDFPageObj_SetLineJoin(path, 1);
  pdfium.FPDFPath_SetDrawMode(path, 0, 1);
  pdfium.FPDFPage_InsertObject(page, path);
}
