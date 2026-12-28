import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';
import 'package:path/path.dart' as p;
import 'package:pdfium_dart/pdfium_dart.dart';
import 'package:pdfrx/pdfrx.dart';

import 'look.dart';
import 'phone.dart';
import 'shelf.dart';

/// Something that becomes one or more pages of a new PDF.
sealed class Part {
  String get name;
}

class PhotoPart extends Part {
  PhotoPart(this.photo, this.picture);

  final ScanPhoto photo;

  /// What becomes the page.
  Picture picture;
  bool clean = true;

  @override
  String get name => clean ? 'Photo, cleaned' : 'Photo as taken';
}

class FilePart extends Part {
  FilePart(this.file, this.pages, {String? pdf}) : pdf = pdf ?? file.path;

  final DocFile file;
  final int pages;

  /// Where its pages are: the file itself, or what was made from a Word file.
  final String pdf;

  @override
  String get name => file.title;
}

/// A page name that every phone and PC accepts.
String safeName(String typed, {String ending = 'pdf'}) {
  final clean = typed
      .replaceAll(RegExp(r'[\\/:*?"<>|\u0000-\u001F\u200E\u200F\u202A-\u202E\u2066-\u2069]'), ' ')
      .replaceAll(RegExp(r'\s+'), ' ')
      .replaceAll(RegExp(r'^[ .]+|[ .]+$'), '');
  final short = clean.length > 120 ? clean.substring(0, 120).trim() : clean;
  return '${short.isEmpty ? 'New PDF' : short}.$ending';
}

Future<File> _write(PdfDocument document, String folder) async {
  final bytes = await document.encodePdf();
  final file = File(p.join(folder, 'made-${DateTime.now().microsecondsSinceEpoch}.pdf'));
  await file.parent.create(recursive: true);
  return file.writeAsBytes(bytes, flush: true);
}

/// The width of an A4 page in points, upright or lying.
double _sheetWidth(Picture picture) => picture.width > picture.height ? 841.9 : 595.3;

/// Puts photos and whole PDFs together, in the given order.
Future<File> putTogether(List<Part> parts, String folder) async {
  final sources = <PdfDocument>[];
  final result = await PdfDocument.createNew(sourceName: 'new');
  try {
    final pages = <PdfPage>[];
    for (final part in parts) {
      final source = switch (part) {
        PhotoPart(:final picture) => await PdfDocument.createFromJpegData(
            await File(picture.path).readAsBytes(),
            width: _sheetWidth(picture),
            height: _sheetWidth(picture) * picture.height / picture.width,
            sourceName: picture.path,
          ),
        FilePart(:final pdf) => await PdfDocument.openFile(pdf),
      };
      sources.add(source);
      pages.addAll(source.pages);
    }
    result.pages = pages;
    return await _write(result, folder);
  } finally {
    await result.dispose();
    for (final source in sources) {
      await source.dispose();
    }
  }
}

/// Front and back of a card on one A4 page, in the size they really have.
///
/// The pictures go into the file as they are. Drawn onto a page first, a card would shrink to a thousand dots.
Future<File> cardSheet(List<Picture> sides, String folder) async {
  const wide = 595.28, high = 841.89, mm = 72 / 25.4;
  String n(double value) => value.toStringAsFixed(3);
  final draw = StringBuffer();
  for (final (i, side) in sides.indexed) {
    final lying = side.width >= side.height;
    final w = (lying ? 85.6 : 53.98) * mm, h = w * side.height / side.width, r = 3.18 * mm, c = r * 0.5523;
    final x = (wide - w) / 2, middle = high * (sides.length == 1 ? 0.68 : (i == 0 ? 0.72 : 0.36)), y = middle - h / 2;
    // The round corners of the card. What lies behind them on the table is left out.
    final shape = '${n(x + r)} ${n(y)} m ${n(x + w - r)} ${n(y)} l '
        '${n(x + w - r + c)} ${n(y)} ${n(x + w)} ${n(y + r - c)} ${n(x + w)} ${n(y + r)} c ${n(x + w)} ${n(y + h - r)} l '
        '${n(x + w)} ${n(y + h - r + c)} ${n(x + w - r + c)} ${n(y + h)} ${n(x + w - r)} ${n(y + h)} c ${n(x + r)} ${n(y + h)} l '
        '${n(x + r - c)} ${n(y + h)} ${n(x)} ${n(y + h - r + c)} ${n(x)} ${n(y + h - r)} c ${n(x)} ${n(y + r)} l '
        '${n(x)} ${n(y + r - c)} ${n(x + r - c)} ${n(y)} ${n(x + r)} ${n(y)} c h';
    draw
      ..write('q $shape W n ${n(w)} 0 0 ${n(h)} ${n(x)} ${n(y)} cm /Side$i Do Q\n')
      ..write('q 0.5 w 0.75 G $shape S Q\n');
  }
  final names = [for (var i = 0; i < sides.length; i++) '/Side$i ${5 + i} 0 R'].join(' ');
  final pictures = <(String, List<int>)>[];
  for (final side in sides) {
    final bytes = await File(side.path).readAsBytes();
    pictures.add((
      '<< /Type /XObject /Subtype /Image /Width ${side.width} /Height ${side.height} /ColorSpace /DeviceRGB '
          '/BitsPerComponent 8 /Filter /DCTDecode /Length ${bytes.length} >>',
      bytes,
    ));
  }
  final file = File(p.join(folder, 'cards-${DateTime.now().microsecondsSinceEpoch}.pdf'));
  return file.writeAsBytes(_onePage('/XObject << $names >>', '$draw', pictures), flush: true);
}

/// A page with a heading and a line in plain letters.
Uint8List textPage(String title, String line) => _onePage(
      '/Font << /F << /Type /Font /Subtype /Type1 /BaseFont /Helvetica-Bold >> /G << /Type /Font /Subtype /Type1 /BaseFont /Helvetica >> >>',
      'BT /F 26 Tf 60 740 Td ($title) Tj /G 13 Tf 0 -30 Td ($line) Tj ET',
    );

/// The smallest PDF: one A4 page, what is drawn on it, and the pictures it uses as objects 5, 6 and so on.
Uint8List _onePage(String resources, String drawing, [List<(String, List<int>)> more = const []]) {
  final out = BytesBuilder();
  final starts = <int>[];
  void text(String words) => out.add(latin1.encode(words));
  void object(String head, [List<int>? stream]) {
    starts.add(out.length);
    text('${starts.length} 0 obj\n$head');
    if (stream != null) {
      text('\nstream\n');
      out.add(stream);
      text('\nendstream');
    }
    text('\nendobj\n');
  }

  text('%PDF-1.4\n%\xE2\xE3\xCF\xD3\n');
  object('<< /Type /Catalog /Pages 2 0 R >>');
  object('<< /Type /Pages /Kids [3 0 R] /Count 1 >>');
  object('<< /Type /Page /Parent 2 0 R /MediaBox [0 0 595.28 841.89] /Contents 4 0 R /Resources << $resources >> >>');
  final drawn = latin1.encode(drawing);
  object('<< /Length ${drawn.length} >>', drawn);
  for (final (head, stream) in more) {
    object(head, stream);
  }
  final table = out.length;
  text('xref\n0 ${starts.length + 1}\n0000000000 65535 f \n');
  for (final start in starts) {
    text('${'$start'.padLeft(10, '0')} 00000 n \n');
  }
  text('trailer\n<< /Size ${starts.length + 1} /Root 1 0 R >>\nstartxref\n$table\n%%EOF\n');
  return out.toBytes();
}

/// A new PDF with only [numbers] of the document, in that order.
Future<File> takeOut(PdfDocument source, List<int> numbers, String folder) async {
  final result = await PdfDocument.createNew(sourceName: 'pages');
  try {
    result.pages = [for (final number in numbers) source.pages[number - 1]];
    return await _write(result, folder);
  } finally {
    await result.dispose();
  }
}

/// Reads "1-3, 7" into page numbers. Null when it cannot be understood.
List<int>? readPages(String typed, int count) {
  final result = <int>[];
  for (final part in typed.split(RegExp(r'[,\s]+(?![\s-])'))) {
    if (part.trim().isEmpty) continue;
    final match = RegExp(r'^\s*(\d+)\s*(?:[-\u2013]\s*(\d+))?\s*$').firstMatch(part);
    if (match == null) return null;
    final a = int.parse(match[1]!), b = int.parse(match[2] ?? match[1]!);
    if (a < 1 || b > count || a > b) return null;
    result.addAll([for (var i = a; i <= b; i++) i]);
  }
  return result.isEmpty ? null : result;
}

/// A copy of the document with the marks as real PDF highlights, which other
/// apps can show. The original file is only read.
Future<File> copyWithMarks(Book book, String folder, {String? password}) async {
  final document = await PdfDocument.openFile(book.pagesPath, passwordProvider: password == null ? null : () => password);
  try {
    await document.useNativeDocumentHandle((handle) {
      final pdfium = getPdfium(modulePath: Pdfrx.pdfiumModulePath);
      final byPage = <int, List<Mark>>{};
      for (final mark in book.marks) {
        (byPage[mark.page] ??= []).add(mark);
      }
      using((arena) {
        for (final MapEntry(key: number, value: marks) in byPage.entries) {
          final page = pdfium.FPDF_LoadPage(FPDF_DOCUMENT.fromAddress(handle), number - 1);
          if (page == nullptr) throw StateError('page $number cannot be opened');
          try {
            for (final mark in marks) {
              _writeMark(pdfium, page, mark, arena);
            }
          } finally {
            pdfium.FPDF_ClosePage(page);
          }
        }
      });
    });
    return await _write(document, folder);
  } finally {
    await document.dispose();
  }
}

void _writeMark(PDFium pdfium, FPDF_PAGE page, Mark mark, Arena arena) {
  final note = pdfium.FPDFPage_CreateAnnot(page, FPDF_ANNOT_HIGHLIGHT);
  if (note == nullptr) throw StateError('the highlight cannot be written');
  try {
    final color = mark.color.on(PageTone.white);
    int part(double value) => (value * 255).round();
    pdfium.FPDFAnnot_SetColor(
        note, FPDFANNOT_COLORTYPE.FPDFANNOT_COLORTYPE_Color, part(color.r), part(color.g), part(color.b), 255);
    final quad = arena<FS_QUADPOINTSF>();
    var around = mark.boxes.first;
    for (final box in mark.boxes) {
      around = around.merge(box);
      quad.ref
        ..x1 = box.left
        ..y1 = box.top
        ..x2 = box.right
        ..y2 = box.top
        ..x3 = box.left
        ..y3 = box.bottom
        ..x4 = box.right
        ..y4 = box.bottom;
      pdfium.FPDFAnnot_AppendAttachmentPoints(note, quad);
    }
    final rect = arena<FS_RECTF>();
    rect.ref
      ..left = around.left
      ..top = around.top
      ..right = around.right
      ..bottom = around.bottom;
    pdfium.FPDFAnnot_SetRect(note, rect);
    if (mark.note.isNotEmpty) {
      pdfium.FPDFAnnot_SetStringValue(
          note, 'Contents'.toNativeUtf8(allocator: arena).cast(), _wide(mark.note, arena).cast());
    }
  } finally {
    pdfium.FPDFPage_CloseAnnot(note);
  }
}

Pointer<Uint16> _wide(String text, Arena arena) {
  final units = Uint16List.fromList([...text.codeUnits, 0]);
  final memory = arena<Uint16>(units.length);
  memory.asTypedList(units.length).setAll(0, units);
  return memory;
}
