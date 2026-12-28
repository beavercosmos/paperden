import 'dart:math';
import 'dart:ui';

import 'package:pdfrx/pdfrx.dart';

import 'right_to_left.dart';

/// One printed line: its words, where they start in the text of the page, and its box (y grows downwards).
class TextLine {
  const TextLine(this.text, this.start, this.box);

  final String text;
  final int start;
  final Rect box;

  double get letterWidth => box.width / text.trim().length;

  /// Bigger print than usual. The height alone misleads: "Beams" has no letter
  /// that goes below the line, so its box is lower than the same print with a "g".
  bool isBig(double height, double width) =>
      box.height > height * 1.18 || (box.height > height * 1.05 && letterWidth > width * 1.25 && !isRtl(text));
}

/// One sentence. [from] and [to] point into the text of the page.
class TextPiece {
  const TextPiece(this.text, this.from, this.to, this.language);

  final String text;
  final int from;
  final int to;
  final String language;
}

enum BlockKind { heading, body, item }

class TextBlock {
  const TextBlock(this.kind, this.rtl, this.sentences);

  final BlockKind kind;
  final bool rtl;
  final List<TextPiece> sentences;

  String get text => sentences.map((s) => s.text).join(' ');
}

final _item = RegExp(r'^\s*([\u2022\u25AA\u25E6\u2023\u25CF\u25CB\u2043*]|[-\u2013]\s|\(?\d{1,3}[.)]\s|\(?[a-zA-Z][.)]\s)');
final _pageNumber = RegExp(r'^\W*(page\s*)?\d{1,4}(\s*(of|/)\s*\d{1,4})?\W*$', caseSensitive: false);
final _ends = RegExp('[.!?:;\u061F\u06D4\u061B\u2026]["\'\u201D\u2019)\\]]*\$');

/// Which voice should read it. Urdu has letters that Arabic and Persian do not use.
String languageOf(String text) {
  if (!isRtl(text)) return 'en';
  return RegExp(r'[\u0679\u0688\u0691\u06BA\u06BE\u06C1\u06C3\u06D2\u06D4]').hasMatch(text) ? 'ur' : 'ar';
}

List<TextLine> linesOf(PdfPageText page, double height) {
  final lines = <TextLine>[];
  final text = page.fullText;
  var start = 0;
  for (var i = 0; i <= text.length; i++) {
    if (i < text.length && text[i] != '\n' && text[i] != '\r') continue;
    Rect? box;
    for (var k = start; k < i && k < page.charRects.length; k++) {
      final r = page.charRects[k];
      if (r.isEmpty || text[k].trim().isEmpty) continue;
      final here = Rect.fromLTRB(r.left, height - r.top, r.right, height - r.bottom);
      box = box == null ? here : box.expandToInclude(here);
    }
    final words = text.substring(start, i);
    if (box != null && words.trim().isNotEmpty) lines.add(TextLine(words, start, box));
    start = i + 1;
  }
  return lines;
}

double _middle(Iterable<double> values, double none) {
  final sorted = values.toList()..sort();
  return sorted.isEmpty ? none : sorted[sorted.length ~/ 2];
}

/// Printed lines become paragraphs again, so they can flow in any letter size.
List<TextBlock> blocksOf(List<TextLine> lines, Size page) {
  final (groups, height, width) = groupLines(lines, page);
  return [for (final group in groups) _block(group, height, width)];
}

/// The lines of each paragraph, and the usual height and letter width on this page.
(List<List<TextLine>>, double, double) groupLines(List<TextLine> lines, Size page, {bool keepPageNumbers = false}) {
  final kept = [
    for (final line in lines)
      if (keepPageNumbers ||
          !(_pageNumber.hasMatch(line.text.trim()) &&
          (line.box.bottom < page.height * 0.09 || line.box.top > page.height * 0.91)))
        line,
  ];
  if (kept.isEmpty) return (const [], 12, 6);

  final height = _middle([for (final l in kept) for (var i = 0; i < l.text.length; i += 10) l.box.height], 12);
  final width = _middle([for (final l in kept) for (var i = 0; i < l.text.length; i += 10) l.letterWidth], 6);
  final gaps = [
    for (var i = 1; i < kept.length; i++)
      if (kept[i].box.top > kept[i - 1].box.top && _sameColumn(kept[i - 1], kept[i])) kept[i].box.top - kept[i - 1].box.bottom,
  ].where((g) => g < height * 1.5);
  final gap = _middle(gaps, height * 0.3);

  final groups = <List<TextLine>>[];
  var group = <TextLine>[kept.first];
  for (var i = 1; i < kept.length; i++) {
    if (_startsNew(group, kept[i], height, width, gap)) {
      groups.add(group);
      group = [];
    }
    group.add(kept[i]);
  }
  groups.add(group);
  return (groups, height, width);
}

bool _sameColumn(TextLine a, TextLine b) {
  final shared = min(a.box.right, b.box.right) - max(a.box.left, b.box.left);
  return shared > 0.4 * min(a.box.width, b.box.width);
}

bool _startsNew(List<TextLine> group, TextLine line, double height, double width, double gap) {
  final before = group.last;
  if (_item.hasMatch(line.text)) return true;
  if (line.isBig(height, width) != before.isBig(height, width)) return true;

  final sameRow = (line.box.center.dy - before.box.center.dy).abs() < height * 0.5;
  if (sameRow) return false;
  final wentUp = line.box.top < before.box.top;
  if (wentUp || !_sameColumn(before, line)) return _ends.hasMatch(before.text.trim());

  if (line.box.top - before.box.bottom > gap + height * 0.45) return true;

  final left = group.map((l) => l.box.left).reduce(min);
  final right = group.map((l) => l.box.right).reduce(max);
  final rtl = isRtl(before.text);
  final missing = rtl ? before.box.left - left : right - before.box.right;
  final ended = _ends.hasMatch(before.text.trim());
  if (group.length > 1 && ended && missing > (right - left) * 0.18) return true;

  final indent = rtl ? right - line.box.right : line.box.left - left;
  return ended && indent > height * 0.8 && indent < height * 5 && !_item.hasMatch(group.first.text);
}

TextBlock _block(List<TextLine> lines, double height, double width) {
  final (whole, from) = joinLines(lines);
  final kind = lines.every((l) => l.isBig(height, width)) && whole.length < 160
      ? BlockKind.heading
      : _item.hasMatch(whole)
          ? BlockKind.item
          : BlockKind.body;
  return TextBlock(kind, isRtl(whole), _sentences(whole, from));
}

bool isListItem(String text) => _item.hasMatch(text);

bool isPageNumber(String text) => _pageNumber.hasMatch(text.trim());

/// The words of a paragraph without the line ends, and for every letter its place in the text of the page.
(String, List<int>) joinLines(List<TextLine> lines) {
  final text = StringBuffer();
  final from = <int>[];
  void add(String char, int index) {
    text.write(char);
    from.add(index);
  }

  for (final (n, line) in lines.indexed) {
    final words = line.text;
    final first = words.length - words.trimLeft().length;
    final last = words.trimRight().length;
    if (n > 0) {
      final before = text.toString();
      final broken = before.length > 1 &&
          (before.endsWith('-') || before.endsWith('\u00AD')) &&
          ltrLetter.hasMatch(before[before.length - 2]) &&
          RegExp(r'^[a-z]').hasMatch(words.trimLeft());
      if (broken) {
        text.clear();
        text.write(before.substring(0, before.length - 1));
        from.removeLast();
      } else {
        add(' ', line.start + first);
      }
    }
    for (var i = first; i < last; i++) {
      if (words[i] == '\u00AD') continue;
      final space = words[i].trim().isEmpty;
      if (space && from.isNotEmpty && text.toString().endsWith(' ')) continue;
      add(space ? ' ' : words[i], line.start + i);
    }
  }

  return (text.toString(), from);
}

final _stop = RegExp('[.!?\u061F\u06D4\u2026]+["\'\u201D\u2019)\\]]*\\s+');
final _short = RegExp(r'(\b(Mr|Mrs|Ms|Dr|Prof|St|No|Nos|Fig|Eq|vs|etc|e\.g|i\.e|al|pp?|Vol|Ch|Sec|Art|Rs|approx)|\b[A-Z]|^\W*\d{1,3})\.$');

/// Splits at the end of sentences. Very long ones are split at a comma, because a voice needs to breathe.
List<TextPiece> _sentences(String text, List<int> from) {
  final pieces = <TextPiece>[];
  void add(int a, int b) {
    while (a < b && text[a] == ' ') {
      a++;
    }
    while (b > a && text[b - 1] == ' ') {
      b--;
    }
    if (a == b) return;
    final words = text.substring(a, b);
    pieces.add(TextPiece(words, from[a], from[b - 1] + 1, languageOf(words)));
  }

  var start = 0;
  void cut(int end) {
    while (end - start > 420) {
      var comma = text.lastIndexOf(RegExp('[,;:\u060C\u061B]\\s'), start + 400);
      if (comma <= start + 80) comma = text.lastIndexOf(' ', start + 400);
      if (comma <= start) break;
      add(start, comma + 1);
      start = comma + 1;
    }
    add(start, end);
    start = end;
  }

  for (final stop in _stop.allMatches(text)) {
    if (_short.hasMatch(text.substring(start, stop.start + 1))) continue;
    cut(stop.end);
  }
  cut(text.length);
  return pieces;
}

/// The words of one page in every form the screens need.
class PageWords {
  PageWords(this.ordered, this.blocks);

  final OrderedText ordered;
  final List<TextBlock> blocks;

  late final List<TextPiece> sentences = [for (final block in blocks) ...block.sentences];

  PdfPageText get page => ordered.text;

  bool get isEmpty => blocks.isEmpty;

  List<PdfRect> boxesOf(TextPiece piece) => joinBoxes([
        for (var i = piece.from; i < min(piece.to, page.charRects.length); i++)
          if (page.charRects[i].isNotEmpty) page.charRects[i],
      ]);
}

/// Boxes of letters or words on one line become one box.
List<PdfRect> joinBoxes(Iterable<PdfRect> boxes) {
  final lines = <PdfRect>[];
  for (final box in boxes) {
    if (lines.isNotEmpty) {
      final line = lines.last;
      final shared = min(line.top, box.top) - max(line.bottom, box.bottom);
      final near = box.left - line.right < box.height * 3 && line.left - box.right < box.height * 3;
      if (shared > 0.5 * min(line.height, box.height) && near) {
        lines.last = line.merge(box);
        continue;
      }
    }
    lines.add(box);
  }
  return lines;
}

/// Reads the words of a document page by page and keeps the last ones.
class Words {
  Words(this.document);

  final PdfDocument document;
  final _pages = <int, Future<PageWords>>{};

  int get count => document.pages.length;

  Future<PageWords> page(int number) {
    final known = _pages.remove(number);
    if (known != null) return _pages[number] = known;
    if (_pages.length > 40) _pages.remove(_pages.keys.first);
    return _pages[number] = _load(number);
  }

  Future<PageWords> _load(int number) async {
    final page = document.pages[number - 1];
    final ordered = OrderedText.of(await page.loadStructuredText());
    return PageWords(ordered, blocksOf(linesOf(ordered.text, page.height), Size(page.width, page.height)));
  }
}
