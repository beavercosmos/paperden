import 'dart:ffi' hide Size;
import 'dart:math';
import 'dart:typed_data';
import 'dart:ui' show Rect, Size;

import 'package:ffi/ffi.dart';
import 'package:image/image.dart' as img;
import 'package:pdfium_dart/pdfium_dart.dart';
import 'package:pdfrx/pdfrx.dart';

import 'docx.dart';
import 'reflow.dart';
import 'right_to_left.dart';

/// What came out: the file, and the pages that are pictures and so cannot be edited.
class WordResult {
  const WordResult(this.bytes, this.picturePages);

  final Uint8List bytes;
  final int picturePages;
}

/// Rebuilds a PDF as a Word file that can be edited: paragraphs, letters, lists, tables, pictures and page numbers.
Future<WordResult> pdfToWord(PdfDocument document, {void Function(int page)? onPage}) async {
  final pages = <_Page>[];
  for (final page in document.pages) {
    onPage?.call(page.pageNumber);
    final read = await document.useNativeDocumentHandle((handle) => _readPage(handle, page));
    if (read.chars.where((c) => c.text.trim().isNotEmpty).length < 3) {
      read.scan = await _cut(page, Rect.fromLTWH(0, 0, page.width, page.height));
    } else {
      await _addPictures(page, read);
    }
    pages.add(read);
  }
  return WordResult(_Builder(pages).build(), pages.where((p) => p.scan != null).length);
}

class _Look {
  const _Look(this.size, this.font, this.bold, this.italic, this.color);

  final double size;
  final String font;
  final bool bold;
  final bool italic;
  final String? color;
}

class _Char {
  const _Char(this.text, this.box, this.base, this.look);

  final String text;

  /// As high as the font, not as the letter. PDF coordinates, y grows upwards.
  final PdfRect box;
  final double base;
  final _Look look;
}

class _Line {
  const _Line(this.at, this.from, this.to);

  final double at;
  final double from;
  final double to;
}

class _Fill {
  const _Fill(this.box, this.color);

  final Rect box;
  final String color;
}

class _Picture {
  const _Picture(this.box, this.jpeg);

  final Rect box;
  final Uint8List jpeg;
}

class _Page {
  _Page(this.size);

  final Size size;
  final chars = <_Char>[];
  final across = <_Line>[];
  final down = <_Line>[];
  final fills = <_Fill>[];
  final pictures = <_Picture>[];
  Uint8List? scan;
}

// Reading the page

_Page _readPage(int handle, PdfPage of) {
  final pdfium = getPdfium(modulePath: Pdfrx.pdfiumModulePath);
  final result = _Page(Size(of.width, of.height));
  final page = pdfium.FPDF_LoadPage(FPDF_DOCUMENT.fromAddress(handle), of.pageNumber - 1);
  if (page == nullptr) return result;
  try {
    using((arena) {
      _readChars(pdfium, page, result, arena);
      _readLines(pdfium, page, result, arena);
    });
  } finally {
    pdfium.FPDF_ClosePage(page);
  }
  return result;
}

final _bold = RegExp('bold|black|heavy|semibold|demi', caseSensitive: false);
final _italic = RegExp('italic|oblique', caseSensitive: false);

/// "ABCDEF+TimesNewRomanPS-BoldMT" is "Times New Roman" in Word.
String _familyOf(String raw) {
  var name = raw.replaceFirst(RegExp(r'^[A-Z]{6}\+'), '');
  name = name.split(RegExp('[-,]')).first.replaceAll(RegExp(r'(PS)?MT$|PS$'), '');
  final plain = name.replaceAll(RegExp(r'[\s_]+'), '').toLowerCase();
  const known = {
    'timesnewroman': 'Times New Roman', 'times': 'Times New Roman', 'liberationserif': 'Times New Roman',
    'arial': 'Arial', 'helvetica': 'Arial', 'liberationsans': 'Arial', 'carlito': 'Calibri', 'calibri': 'Calibri',
    'couriernew': 'Courier New', 'courier': 'Courier New', 'symbol': 'Calibri', 'symbolmt': 'Calibri', 'wingdings': 'Calibri',
  };
  if (known[plain] case final family?) return family;
  if (name.isEmpty) return 'Calibri';
  return name.replaceAllMapped(RegExp('([a-z])([A-Z])'), (m) => '${m[1]} ${m[2]}').replaceAll('_', ' ').trim();
}

void _readChars(PDFium pdfium, FPDF_PAGE page, _Page result, Arena arena) {
  final text = pdfium.FPDFText_LoadPage(page);
  if (text == nullptr) return;
  try {
    final box = arena<FS_RECTF>(), matrix = arena<FS_MATRIX>(), flags = arena<Int>();
    final x = arena<Double>(), y = arena<Double>(), buffer = arena<Uint8>(256);
    final red = arena<UnsignedInt>(), green = arena<UnsignedInt>(), blue = arena<UnsignedInt>(), alpha = arena<UnsignedInt>();
    final looks = <String, _Look>{};
    final count = pdfium.FPDFText_CountChars(text);
    for (var i = 0; i < count; i++) {
      final code = pdfium.FPDFText_GetUnicode(text, i);
      if (code == 0 || code == 10 || code == 13 || code == 0xFFFE || code == 0xFFFF) continue;
      if (pdfium.FPDFText_GetLooseCharBox(text, i, box) == 0) continue;
      pdfium.FPDFText_GetCharOrigin(text, i, x, y);
      if (pdfium.FPDFText_IsGenerated(text, i) == 1) {
        // The space between two words that the PDF does not hold as a letter.
        if (result.chars.isNotEmpty) {
          final last = result.chars.last;
          result.chars.add(_Char(' ', PdfRect(last.box.right, last.box.top, last.box.right, last.box.bottom), last.base, last.look));
        }
        continue;
      }
      pdfium.FPDFText_GetMatrix(text, i, matrix);
      final m = matrix.ref;
      final size = pdfium.FPDFText_GetFontSize(text, i) * sqrt(m.c * m.c + m.d * m.d);
      final length = pdfium.FPDFText_GetFontInfo(text, i, buffer.cast(), 256, flags);
      final name = length > 1 && length <= 256 ? String.fromCharCodes(buffer.asTypedList(length - 1)) : '';
      final weight = pdfium.FPDFText_GetFontWeight(text, i);
      pdfium.FPDFText_GetFillColor(text, i, red, green, blue, alpha);
      final color = [red.value, green.value, blue.value].map((c) => c.toRadixString(16).padLeft(2, '0')).join().toUpperCase();
      final half = (size * 2).round() / 2;
      final look = looks['$name|$half|$weight|${flags.value}|$color'] ??= _Look(
        half.clamp(1, 400),
        _familyOf(name),
        weight >= 600 || _bold.hasMatch(name),
        flags.value & 64 != 0 || _italic.hasMatch(name),
        color == '000000' ? null : color,
      );
      final sign = code >= 0xF000 && code <= 0xF0FF ? _symbol(code) : String.fromCharCode(code);
      final r = box.ref;
      result.chars.add(_Char(sign, PdfRect(r.left, r.top, r.right, r.bottom), y.value, look));
    }
  } finally {
    pdfium.FPDFText_ClosePage(text);
  }
}

/// Bullets come from symbol fonts with their own numbers.
String _symbol(int code) => switch (code) {
      0xF0B7 || 0xF06C || 0xF09F => '\u2022',
      0xF0A7 || 0xF06E => '\u25AA',
      0xF0D8 => '\u203A',
      0xF0FC => '\u2713',
      0xF06F || 0xF0A8 => '\u25E6',
      _ => '\u2022',
    };

void _readLines(PDFium pdfium, FPDF_PAGE page, _Page result, Arena arena) {
  final fill = arena<Int>(), stroke = arena<Int>(), x = arena<Float>(), y = arena<Float>(), matrix = arena<FS_MATRIX>();
  final red = arena<UnsignedInt>(), green = arena<UnsignedInt>(), blue = arena<UnsignedInt>(), alpha = arena<UnsignedInt>();
  final height = result.size.height;
  void add(Point<double> a, Point<double> b) {
    if ((a.y - b.y).abs() < 0.8 && (a.x - b.x).abs() > 4) result.across.add(_Line(height - (a.y + b.y) / 2, min(a.x, b.x), max(a.x, b.x)));
    if ((a.x - b.x).abs() < 0.8 && (a.y - b.y).abs() > 4) result.down.add(_Line((a.x + b.x) / 2, height - max(a.y, b.y), height - min(a.y, b.y)));
  }

  final count = pdfium.FPDFPage_CountObjects(page);
  for (var i = 0; i < count; i++) {
    final object = pdfium.FPDFPage_GetObject(page, i);
    if (pdfium.FPDFPageObj_GetType(object) != 2) continue;
    final parts = pdfium.FPDFPath_CountSegments(object);
    if (parts < 2 || parts > 4000) continue;
    pdfium.FPDFPath_GetDrawMode(object, fill, stroke);
    if (fill.value == 0 && stroke.value == 0) continue;
    pdfium.FPDFPageObj_GetMatrix(object, matrix);
    final m = matrix.ref;
    final shapes = <List<Point<double>>>[];
    for (var k = 0; k < parts; k++) {
      final part = pdfium.FPDFPath_GetPathSegment(object, k);
      final kind = pdfium.FPDFPathSegment_GetType(part);
      pdfium.FPDFPathSegment_GetPoint(part, x, y);
      final point = Point(m.a * x.value + m.c * y.value + m.e, m.b * x.value + m.d * y.value + m.f);
      if (kind == 2 || shapes.isEmpty) {
        shapes.add([point]);
      } else {
        shapes.last.add(point);
      }
      if (pdfium.FPDFPathSegment_GetClose(part) == 1) shapes.last.add(shapes.last.first);
    }
    for (final shape in shapes) {
      final left = shape.map((p) => p.x).reduce(min), right = shape.map((p) => p.x).reduce(max);
      final low = shape.map((p) => p.y).reduce(min), high = shape.map((p) => p.y).reduce(max);
      if (stroke.value == 0) {
        if (right - left < 3) {
          add(Point((left + right) / 2, low), Point((left + right) / 2, high));
        } else if (high - low < 3) {
          add(Point(left, (low + high) / 2), Point(right, (low + high) / 2));
        } else {
          pdfium.FPDFPageObj_GetFillColor(object, red, green, blue, alpha);
          if (alpha.value > 200 && red.value + green.value + blue.value < 750) {
            final color = [red.value, green.value, blue.value].map((c) => c.toRadixString(16).padLeft(2, '0')).join().toUpperCase();
            result.fills.add(_Fill(Rect.fromLTRB(left, height - high, right, height - low), color));
          }
        }
        continue;
      }
      for (var k = 1; k < shape.length; k++) {
        add(shape[k - 1], shape[k]);
      }
    }
  }
}

/// A part of the page as a picture, sharp enough to print.
Future<Uint8List?> _cut(PdfPage page, Rect box) async {
  final scale = min(200 / 72, 3000 / max(box.width, box.height));
  final image = await page.render(
    x: (box.left * scale).round(),
    y: (box.top * scale).round(),
    width: max(1, (box.width * scale).round()),
    height: max(1, (box.height * scale).round()),
    fullWidth: page.width * scale,
    fullHeight: page.height * scale,
    backgroundColor: 0xFFFFFFFF,
  );
  if (image == null) return null;
  final picture = img.Image.fromBytes(width: image.width, height: image.height, bytes: image.pixels.buffer, bytesOffset: image.pixels.offsetInBytes, numChannels: 4, order: img.ChannelOrder.bgra);
  final jpeg = img.encodeJpg(picture, quality: 88);
  image.dispose();
  return jpeg;
}

Future<void> _addPictures(PdfPage page, _Page result) async {
  final whole = Rect.fromLTWH(0, 0, page.width, page.height);
  final boxes = <Rect>[];
  for (final image in await page.loadImages()) {
    final b = image.bounds;
    final box = Rect.fromLTRB(b.left, page.height - b.top, b.right, page.height - b.bottom).intersect(whole);
    if (box.width < 14 || box.height < 14) continue;
    if (box.width * box.height > 0.85 * page.width * page.height) continue; // paper colour or a scan behind real letters
    if (boxes.any((other) => other.contains(box.center) && other.width >= box.width)) continue;
    boxes.add(box);
  }
  for (final box in boxes) {
    final jpeg = await _cut(page, box);
    if (jpeg != null) result.pictures.add(_Picture(box, jpeg));
  }
}

// Building the Word file

class _Part {
  _Part(this.part, this.top, this.bottom);

  final WordPart part;
  final double top;
  final double bottom;
}

/// How far apart Word sets the lines of a font, for letters of size 1.
double _naturalLine(String font, double boxes) => switch (font) {
      'Calibri' => 1.2207,
      'Arial' || 'Times New Roman' || 'Courier New' => 1.15,
      _ => boxes.clamp(1.1, 1.8),
    };

double _middle(Iterable<double> values, double none) {
  final sorted = values.toList()..sort();
  return sorted.isEmpty ? none : sorted[sorted.length ~/ 2];
}

class _Builder {
  _Builder(this.pages);

  final List<_Page> pages;
  late final String font;
  late final double size;

  Uint8List build() {
    final fonts = <String, int>{}, sizes = <double, int>{};
    for (final page in pages) {
      for (final c in page.chars) {
        fonts[c.look.font] = (fonts[c.look.font] ?? 0) + 1;
        sizes[c.look.size] = (sizes[c.look.size] ?? 0) + 1;
      }
    }
    T most<T>(Map<T, int> counts, T none) => counts.isEmpty ? none : counts.entries.reduce((a, b) => b.value > a.value ? b : a).key;
    font = most(fonts, 'Calibri');
    size = most(sizes, 11);

    final (header, footer) = (_edge(top: true), _edge(top: false));
    final sections = <WordSection>[];
    for (var i = 0; i < pages.length;) {
      final first = pages[i];
      var end = i + 1;
      while (end < pages.length && (first.scan == null) == (pages[end].scan == null) && _same(first.size, pages[end].size)) {
        end++;
      }
      final group = pages.sublist(i, end);
      sections.add(first.scan != null ? _scans(group) : _section(group, header, footer));
      i = end;
    }
    return DocxWriter(font: font, size: size).write(sections);
  }

  static bool _same(Size a, Size b) => (a.width - b.width).abs() < 2 && (a.height - b.height).abs() < 2;

  WordSection _scans(List<_Page> group) {
    final size = group.first.size;
    const edge = 6.0;
    return WordSection(
      WordSheet(width: size.width, height: size.height, left: edge, right: edge, top: edge, bottom: edge, headerAt: 0, footerAt: 0),
      [
        for (final (i, page) in group.indexed)
          WordPicture(page.scan!, (size.width - 2 * edge) * 0.97, (size.height - 2 * edge) * 0.97, newPage: i > 0),
      ],
    );
  }

  /// Takes the line that repeats at the edge of the pages out of the text and makes a real header or footer of it.
  WordParagraph? _edge({required bool top}) {
    final found = <String, List<(_Page, List<_Char>)>>{};
    for (final page in pages) {
      final zone = page.size.height * 0.085;
      bool inside(_Char c) => top ? page.size.height - c.box.bottom < zone + 6 : c.box.top < zone + 6;
      final chars = page.chars.where(inside).toList();
      final words = chars.map((c) => c.text).join().trim();
      if (words.isEmpty || words.length > 160) continue;
      (found[words.replaceAll(RegExp(r'\d+'), '#')] ??= []).add((page, chars));
    }
    if (found.isEmpty) return null;
    final most = found.values.reduce((a, b) => b.length > a.length ? b : a);
    final number = isPageNumber(most.first.$2.map((c) => c.text).join());
    if (most.length < 2 || most.length < pages.length * (number ? 0.3 : 0.5)) return null;
    for (final (page, chars) in most) {
      final gone = chars.toSet();
      page.chars.removeWhere(gone.contains);
    }
    final (page, chars) = most.length > 1 ? most[1] : most.first;
    final index = pages.indexOf(page) + 1;
    final paragraphs = _paragraphs(chars, page.size, 72, page.size.width - 72);
    if (paragraphs.isEmpty) return null;
    final p = paragraphs.first.part as WordParagraph;
    final runs = <WordRun>[];
    for (final run in [for (final part in paragraphs) ...(part.part as WordParagraph).runs]) {
      var rest = run.text;
      for (final match in RegExp(r'\d+').allMatches(run.text)) {
        final value = int.parse(match[0]!);
        final field = value == index || (value - index).abs() < 1 ? 'PAGE' : (value == pages.length && number ? 'NUMPAGES' : null);
        if (field == null) continue;
        final at = rest.indexOf(match[0]!);
        WordRun copy(String text, [String? field]) =>
            WordRun(text, size: run.size, font: run.font, color: run.color, bold: run.bold, italic: run.italic, rtl: run.rtl, field: field);
        if (at > 0) runs.add(copy(rest.substring(0, at)));
        runs.add(copy(match[0]!, field));
        rest = rest.substring(at + match[0]!.length);
      }
      if (rest.isNotEmpty) runs.add(WordRun(rest, size: run.size, font: run.font, color: run.color, bold: run.bold, italic: run.italic, rtl: run.rtl));
    }
    return WordParagraph(runs, align: p.align, rtl: p.rtl);
  }

  WordSection _section(List<_Page> group, WordParagraph? header, WordParagraph? footer) {
    final size = group.first.size;
    var left = size.width, right = 0.0, top = size.height, bottom = 0.0;
    for (final page in group) {
      for (final c in page.chars) {
        if (c.text.trim().isEmpty) continue;
        left = min(left, c.box.left);
        right = max(right, c.box.right);
        top = min(top, size.height - c.box.top);
        bottom = max(bottom, size.height - c.box.bottom);
      }
      for (final p in page.pictures) {
        left = min(left, p.box.left);
        right = max(right, p.box.right);
        top = min(top, p.box.top);
        bottom = max(bottom, p.box.bottom);
      }
    }
    if (left >= right) (left, right, top, bottom) = (72, size.width - 72, 72, size.height - 72);
    left = left.clamp(14, size.width * 0.4);
    right = right.clamp(size.width * 0.6, size.width - 14);
    top = top.clamp(14, size.height * 0.5);
    final sheet = WordSheet(
      width: size.width,
      height: size.height,
      left: left,
      right: size.width - right - 1,
      top: top,
      bottom: max(20, (size.height - bottom) * 0.75),
      headerAt: max(12, top * 0.45),
      footerAt: 24,
    );
    final parts = <WordPart>[];
    for (final (i, page) in group.indexed) {
      final made = _page(page, left, right);
      var before = top;
      for (final (k, part) in made.indexed) {
        final gap = max(0.0, part.top - before);
        parts.add(_placed(part.part, gap, newPage: i > 0 && k == 0));
        before = part.bottom;
      }
      if (made.isEmpty && i > 0) parts.add(WordParagraph([], newPage: true));
    }
    return WordSection(sheet, parts, header: header, footer: footer);
  }

  static WordPart _placed(WordPart part, double gap, {required bool newPage}) => switch (part) {
        WordParagraph p => WordParagraph(p.runs,
            align: p.align, rtl: p.rtl, heading: p.heading, before: gap.clamp(0, 500), line: p.line, indent: p.indent, firstLine: p.firstLine, tabs: p.tabs, newPage: newPage),
        WordPicture p => WordPicture(p.bytes, p.width, p.height, align: p.align, before: gap.clamp(0, 500), newPage: newPage),
        WordTable t => t,
      };

  List<_Part> _page(_Page page, double left, double right) {
    final rest = [...page.chars];
    final floating = <_Part>[];
    for (final grid in _grids(page)) {
      final part = _table(page, grid, rest, left);
      if (part != null) floating.add(part);
    }
    for (final p in page.pictures) {
      final width = min(p.box.width, right - left), height = p.box.height * width / p.box.width;
      final center = (p.box.center.dx - (left + right) / 2).abs() < 14 && p.box.left - left > 20;
      floating.add(_Part(WordPicture(p.jpeg, width, height, align: center ? WordAlign.center : (p.box.left - left > (right - left) * 0.5 ? WordAlign.end : WordAlign.start)), p.box.top, p.box.bottom));
    }
    floating.sort((a, b) => a.top.compareTo(b.top));

    // Text above, between and below the tables is grouped apart, so no paragraph runs across one.
    final result = <_Part>[];
    var from = double.negativeInfinity;
    for (final part in [...floating, null]) {
      final to = part?.top ?? double.infinity;
      final here = rest.where((c) {
        final y = page.size.height - (c.box.top + c.box.bottom) / 2;
        return y >= from && y < to;
      }).toList();
      result.addAll(_paragraphs(here, page.size, left, right));
      if (part != null) {
        if (part.part is WordTable && result.isNotEmpty && result.last.part is WordTable) {
          result.add(_Part(WordParagraph([]), result.last.bottom, part.top));
        }
        result.add(part);
        from = part.part is WordTable ? part.bottom : part.top;
      }
    }
    return result;
  }

  /// Letters become paragraphs. [left] and [right] are the edges of the column or of the table cell.
  List<_Part> _paragraphs(List<_Char> chars, Size page, double left, double right, {bool inCell = false}) {
    if (chars.every((c) => c.text.trim().isEmpty)) return const [];
    final text = StringBuffer();
    final boxes = <PdfRect>[];
    final looks = <_Look>[];
    _Char? last;
    for (final c in chars) {
      if (last != null && (c.base - last.base).abs() > max(c.look.size, last.look.size) * 0.45) {
        text.write('\n');
        boxes.add(PdfRect(last.box.right, last.box.top, last.box.right, last.box.bottom));
        looks.add(last.look);
      }
      for (final unit in c.text.codeUnits) {
        text.writeCharCode(unit);
        boxes.add(c.box);
        looks.add(c.look);
      }
      last = c;
    }
    final ordered = OrderedText.of(PdfPageText(pageNumber: 1, fullText: '$text', charRects: boxes, fragments: const []));
    final lines = linesOf(ordered.text, page.height);

    // A line with a wide hole in it was set with tabs. It stays one line.
    List<(int, double)> holes(TextLine line) {
      final result = <(int, double)>[];
      if (isRtl(line.text)) return result;
      int? before;
      for (var i = line.start; i < line.start + line.text.length; i++) {
        if (ordered.text.fullText[i].trim().isEmpty) continue;
        final box = ordered.text.charRects[i];
        if (before != null && box.left - ordered.text.charRects[before].right > box.height * 1.6) result.add((i, box.left));
        before = i;
      }
      return result;
    }

    final groups = <(List<TextLine>, List<(int, double)>)>[];
    var plain = <TextLine>[];
    void flush() {
      if (plain.isEmpty) return;
      final (found, _, _) = groupLines(plain, page, keepPageNumbers: true);
      groups.addAll(found.map((g) => (g, const <(int, double)>[])));
      plain = [];
    }

    for (final line in lines) {
      final gaps = holes(line);
      if (gaps.isEmpty || (gaps.length == 1 && isListItem(line.text) && gaps.first.$1 - line.start < 6)) {
        plain.add(line);
      } else {
        flush();
        groups.add(([line], gaps));
      }
    }
    flush();
    return [for (final (group, gaps) in groups) _paragraph(group, gaps, ordered, looks, left, right, inCell)];
  }

  _Part _paragraph(List<TextLine> group, List<(int, double)> gaps, OrderedText ordered, List<_Look> looks, double left, double right, bool inCell) {
    final (whole, from) = joinLines(group);
    final rtl = isRtl(whole);
    final lefts = group.map((l) => l.box.left), rights = group.map((l) => l.box.right);
    final x0 = lefts.reduce(min), x1 = rights.reduce(max);
    final item = isListItem(whole) && gaps.isEmpty && !rtl;

    var align = WordAlign.start;
    final width = right - left;
    final roomLeft = x0 - left, roomRight = right - x1;
    if (gaps.isEmpty && !item) {
      final centers = group.map((l) => l.box.center.dx);
      final middle = (left + right) / 2;
      final even = centers.every((c) => (c - middle).abs() < max(4, width * 0.012));
      if (even && roomLeft > width * 0.04 && roomRight > width * 0.04) {
        align = WordAlign.center;
      } else if (group.length > 1) {
        final straight = group.take(group.length - 1).every((l) => rtl ? (l.box.left - x0).abs() < 2.5 : (l.box.right - x1).abs() < 2.5);
        if (straight && group.length > 2) align = WordAlign.justify;
        if (!rtl && rights.every((r) => (r - right).abs() < 2.5) && lefts.any((l) => (l - x0).abs() > 8) && roomLeft > width * 0.1) align = WordAlign.end;
      } else if (!rtl && roomRight.abs() < 3 && roomLeft > width * 0.35) {
        align = WordAlign.end;
      }
    }

    final start = rtl ? right - group.first.box.right : group.first.box.left - left;
    final hang = group.length > 1 ? (rtl ? right - rights.skip(1).reduce(max) : lefts.skip(1).reduce(min) - left) : start;
    var indent = max(0.0, hang), first = start - hang;
    final tabs = <double>[];

    // The words after the bullet begin where the PDF has them.
    int? afterSign;
    if (item) {
      final sign = RegExp(r'^\S+\s+').firstMatch(whole);
      if (sign != null && sign.end < from.length) {
        afterSign = sign.end;
        final at = ordered.text.charRects[from[sign.end]].left - left;
        indent = max(at, 0);
        first = start - indent;
      }
    }
    if (align == WordAlign.center || align == WordAlign.end) (indent, first) = (0, 0);
    if (indent < 2) indent = 0;
    if (first.abs() < 2) first = 0;

    final breaks = {for (final (index, x) in gaps) index: x};
    final runs = <WordRun>[];
    void add(String sign, _Look look) {
      final letterRtl = rtlLetter.hasMatch(sign) || (rtl && sign.trim().isEmpty);
      final run = WordRun(sign,
          size: look.size == size ? null : look.size, font: look.font == font ? null : look.font, color: look.color, bold: look.bold, italic: look.italic, rtl: letterRtl);
      if (runs.isNotEmpty && runs.last.looksLike(run)) {
        runs.last.text += sign;
      } else {
        runs.add(run);
      }
    }

    for (var i = 0; i < whole.length; i++) {
      final look = looks[ordered.source[from[i]]];
      if (i == afterSign && runs.isNotEmpty) runs.last.text = '${runs.last.text.trimRight()}\t';
      if (breaks[from[i]] case final x?) {
        if (runs.isNotEmpty) runs.last.text = '${runs.last.text.trimRight()}\t';
        tabs.add(x - left);
      }
      add(whole[i], look);
    }

    final heights = _middle(group.map((l) => l.box.height), 12);
    final steps = [for (var i = 1; i < group.length; i++) group[i].box.top - group[i - 1].box.top];
    final biggest = [for (final i in from) looks[ordered.source[i]].size].reduce(max);
    final natural = biggest * _naturalLine(looks[ordered.source[from.first]].font, heights / biggest);
    final line = steps.isEmpty ? 1.0 : (_middle(steps, natural) / natural).clamp(0.85, 3.0);
    final bold = [for (final i in from) looks[ordered.source[i]].bold].every((b) => b);
    final heading = inCell || whole.length > 140 || group.length > 3 || item && biggest <= size * 1.1
        ? 0
        : biggest >= size * 1.5
            ? 1
            : biggest >= size * 1.18
                ? 2
                : (bold && biggest >= size * 1.05 ? 3 : 0);
    return _Part(
      WordParagraph(runs, align: align, rtl: rtl, heading: heading, line: line, indent: indent, firstLine: first, tabs: tabs),
      group.first.box.top - (natural - heights) * 0.5,
      group.last.box.bottom + (natural - heights) * 0.5 + max(0, (line - 1) * natural),
    );
  }

  // Tables

  static List<double> _merge(Iterable<double> values, double near) {
    final sorted = values.toList()..sort();
    final result = <List<double>>[];
    for (final v in sorted) {
      if (result.isNotEmpty && v - result.last.last <= near) {
        result.last.add(v);
      } else {
        result.add([v]);
      }
    }
    return [for (final g in result) g.reduce((a, b) => a + b) / g.length];
  }

  /// Lines that touch each other form a grid.
  static List<(List<double>, List<double>, List<_Line>, List<_Line>)> _grids(_Page page) {
    final big = page.size;
    final across = page.across.where((l) => l.to - l.from > 8).toList(), down = page.down.where((l) => l.to - l.from > 5).toList();
    if (across.length < 2 || down.length < 2 || across.length * down.length > 4000000) return const [];
    final parent = List.generate(across.length + down.length, (i) => i);
    int root(int i) {
      while (parent[i] != i) {
        i = parent[i] = parent[parent[i]];
      }
      return i;
    }

    const near = 3.0;
    for (final (i, h) in across.indexed) {
      for (final (k, v) in down.indexed) {
        if (v.at >= h.from - near && v.at <= h.to + near && h.at >= v.from - near && h.at <= v.to + near) parent[root(i)] = root(across.length + k);
      }
    }
    final groups = <int, (List<_Line>, List<_Line>)>{};
    for (var i = 0; i < parent.length; i++) {
      final group = groups[root(i)] ??= ([], []);
      i < across.length ? group.$1.add(across[i]) : group.$2.add(down[i - across.length]);
    }
    final result = <(List<double>, List<double>, List<_Line>, List<_Line>)>[];
    for (final (hs, vs) in groups.values) {
      final xs = _merge(vs.map((v) => v.at), 3), ys = _merge(hs.map((h) => h.at), 3);
      if (xs.length < 2 || ys.length < 2 || (xs.length - 1) * (ys.length - 1) < 2) continue;
      if (xs.length == 2 && ys.length == 2) continue;
      if (xs.last - xs.first > big.width * 0.97 && ys.last - ys.first > big.height * 0.97) continue;
      if (xs.length > 60 || ys.length > 400) continue;
      result.add((xs, ys, hs, vs));
    }
    return result;
  }

  _Part? _table(_Page page, (List<double>, List<double>, List<_Line>, List<_Line>) grid, List<_Char> rest, double left) {
    final (xs, ys, hs, vs) = grid;
    final columns = xs.length - 1, rows = ys.length - 1;
    bool wall(int r, int c) {
      final y = (ys[r] + ys[r + 1]) / 2;
      return vs.any((v) => (v.at - xs[c]).abs() < 4 && v.from <= y && v.to >= y);
    }

    bool floor(int r, int c) {
      final x = (xs[c] + xs[c + 1]) / 2;
      return hs.any((h) => (h.at - ys[r]).abs() < 4 && h.from <= x && h.to >= x);
    }

    final cells = <int, List<_Char>>{};
    for (final c in rest) {
      final x = (c.box.left + c.box.right) / 2, y = page.size.height - (c.box.top + c.box.bottom) / 2;
      if (x < xs.first || x > xs.last || y < ys.first || y > ys.last) continue;
      final column = min(columns - 1, max(0, xs.lastIndexWhere((v) => v <= x))), row = min(rows - 1, max(0, ys.lastIndexWhere((v) => v <= y)));
      (cells[row * columns + column] ??= []).add(c);
    }
    if (cells.values.every((c) => c.every((x) => x.text.trim().isEmpty))) return null;
    final used = {for (final list in cells.values) ...list};
    rest.removeWhere(used.contains);

    final made = <List<WordCell>>[];
    for (var r = 0; r < rows; r++) {
      final row = <WordCell>[];
      for (var c = 0; c < columns;) {
        var across = 1;
        while (c + across < columns && !wall(r, c + across)) {
          across++;
        }
        final chars = [for (var k = c; k < c + across; k++) ...?cells[r * columns + k]];
        final box = Rect.fromLTRB(xs[c], ys[r], xs[c + across], ys[r + 1]);
        final fill = page.fills.where((f) => f.box.inflate(2).contains(box.center) && f.box.width < page.size.width * 0.98).lastOrNull;
        row.add(WordCell(
          [for (final p in _paragraphs(chars, page.size, box.left + 4, box.right - 4, inCell: true)) p.part as WordParagraph],
          across: across,
          joinsAbove: r > 0 && !floor(r, c) && chars.every((x) => x.text.trim().isEmpty),
          joinsBelow: r + 1 < rows && !floor(r + 1, c),
          fill: fill?.color,
        ));
        c += across;
      }
      made.add(row);
    }
    return _Part(
      WordTable([for (var c = 0; c < columns; c++) xs[c + 1] - xs[c]], made, heights: [for (var r = 0; r < rows; r++) ys[r + 1] - ys[r]], indent: max(0, xs.first - left)),
      ys.first,
      ys.last,
    );
  }
}
