import 'package:pdfrx/pdfrx.dart';

final rtlLetter = RegExp(r'[\u0590-\u05FF\u0600-\u0605\u0608\u060B\u060D\u0610-\u061A\u061C-\u065F\u066E-\u06D3\u06D5-\u06EF\u06FA-\u08FF\uFB1D-\uFDFF\uFE70-\uFEFC]');
final ltrLetter = RegExp(r'[A-Za-z\u00C0-\u024F\u0370-\u052F]');
final _ltrPart = RegExp(r'[0-9A-Za-z\u00C0-\u024F\u0370-\u052F\u0660-\u0669\u06F0-\u06F9]');

bool isRtl(String text) => rtlLetter.allMatches(text).length > ltrLetter.allMatches(text).length;

/// The text of a page in the order in which people read it.
///
/// Many PDFs give the letters of Urdu and Arabic words, or the words of a line,
/// from left to right. The boxes of the letters show it: a word that is read
/// from right to left must have its first letter on the right.
class OrderedText {
  OrderedText._(this.text, this.source);

  /// The same page with text and letter boxes in reading order.
  final PdfPageText text;

  /// For every letter its place in the text that the PDF gave.
  final List<int> source;

  factory OrderedText.of(PdfPageText page) {
    final text = page.fullText;
    final joinedTurned = _turnsWords(page);
    final order = <int>[];
    var changed = false;
    var start = 0;
    for (var i = 0; i <= text.length; i++) {
      if (i < text.length && text[i] != '\n') continue;
      final line = text.substring(start, i);
      if (rtlLetter.hasMatch(line)) {
        final fixed = _line(page, start, i, joinedTurned);
        for (var k = 0; k < fixed.length && !changed; k++) {
          changed = fixed[k] != start + k;
        }
        order.addAll(fixed);
      } else {
        order.addAll([for (var k = start; k < i; k++) k]);
      }
      if (i < text.length) order.add(i);
      start = i + 1;
    }
    if (!changed) return OrderedText._(page, order);

    final letters = [for (final i in order) text[i]].join();
    final boxes = [for (final i in order) page.charRects[i]];
    final parts = <PdfPageTextFragment>[];
    final result = PdfPageText(pageNumber: page.pageNumber, fullText: letters, charRects: boxes, fragments: parts);
    for (final part in RegExp(r'\S+|\s').allMatches(letters)) {
      parts.add(PdfPageTextFragment(
        pageText: result,
        index: part.start,
        length: part.end - part.start,
        bounds: boxes.boundingRect(start: part.start, end: part.end),
        charRects: boxes.sublist(part.start, part.end),
        direction: isRtl(part[0]!) ? PdfTextDirection.rtl : PdfTextDirection.ltr,
      ));
    }
    return OrderedText._(result, order);
  }

  /// The words between two places of the text that the PDF gave, in reading order.
  String between(int from, int to) =>
      [for (final (i, place) in source.indexed) if (place >= from && place < to) text.fullText[i]].join();

  /// True when at least a tenth of the words of this page came the wrong way round.
  /// Two letters printed as one joined sign share one box, so only the rest of
  /// the page can tell how they were given.
  static bool _turnsWords(PdfPageText page) {
    var turned = 0, right = 0;
    for (final word in RegExp(r'\S+').allMatches(page.fullText)) {
      final letters = [for (var i = word.start; i < word.end; i++) if (rtlLetter.hasMatch(page.fullText[i])) [i]];
      if (letters.length < 2 || _isOneSign(page, letters)) continue;
      _runsLeftToRight(page, letters) ? turned++ : right++;
    }
    return turned * 9 > right;
  }

  static bool _isOneSign(PdfPageText page, List<List<int>> letters) {
    final first = page.charRects[letters.first.first];
    return letters.every((unit) {
      final box = page.charRects[unit.first];
      return (box.left - first.left).abs() < 0.05 && (box.right - first.right).abs() < 0.05;
    });
  }

  static List<int> _line(PdfPageText page, int start, int end, bool joinedTurned) {
    final text = page.fullText;
    final words = <List<int>>[];
    var word = <int>[];
    for (var i = start; i < end; i++) {
      if (text[i].trim().isEmpty) {
        if (word.isNotEmpty) words.add(word);
        words.add([i]);
        word = [];
      } else {
        word.add(i);
      }
    }
    if (word.isNotEmpty) words.add(word);
    final fixed = [for (final word in words) _word(page, word, joinedTurned)];
    return _runsLeftToRight(page, [for (final word in fixed) if (_isRtlWord(page, word)) word])
        ? _reverse(fixed, (word) => _isLtrWord(page, word))
        : fixed.expand((word) => word).toList();
  }

  static bool _isRtlWord(PdfPageText page, List<int> word) => word.any((i) => rtlLetter.hasMatch(page.fullText[i]));

  static bool _isLtrWord(PdfPageText page, List<int> word) =>
      !_isRtlWord(page, word) && word.any((i) => _ltrPart.hasMatch(page.fullText[i]));

  static List<int> _word(PdfPageText page, List<int> word, bool joinedTurned) {
    final text = page.fullText;
    if (word.length < 2 || !_isRtlWord(page, word)) return word;
    final units = <List<int>>[];
    for (final i in word) {
      final ltr = _ltrPart.hasMatch(text[i]);
      if (ltr && units.isNotEmpty && _ltrPart.hasMatch(text[units.last.last])) {
        units.last.add(i);
      } else {
        units.add([i]);
      }
    }
    bool isLetter(List<int> unit) => rtlLetter.hasMatch(text[unit.first]);
    final letters = units.where(isLetter).toList();
    final turned = letters.length > 1 && _isOneSign(page, letters) ? joinedTurned : _runsLeftToRight(page, letters);
    if (!turned) return word;

    final first = units.indexWhere(isLetter), last = units.lastIndexWhere(isLetter);
    final core = units.sublist(first, last + 1).reversed.toList();
    final middle = _center(page, core.expand((unit) => unit).toList());
    final outside = [...units.sublist(0, first), ...units.sublist(last + 1)];
    final before = outside.where((unit) => _center(page, unit) > middle).toList()
      ..sort((a, b) => _center(page, b).compareTo(_center(page, a)));
    final after = outside.where((unit) => _center(page, unit) <= middle).toList()
      ..sort((a, b) => _center(page, b).compareTo(_center(page, a)));
    return [...before, ...core, ...after].expand((unit) => unit).toList();
  }

  static double _center(PdfPageText page, List<int> letters) {
    var sum = 0.0;
    for (final i in letters) {
      sum += (page.charRects[i].left + page.charRects[i].right) / 2;
    }
    return sum / letters.length;
  }

  static bool _runsLeftToRight(PdfPageText page, List<List<int>> units) {
    var right = 0, left = 0;
    for (var i = 1; i < units.length; i++) {
      final step = _center(page, units[i]) - _center(page, units[i - 1]);
      if (step > 0.3) right++;
      if (step < -0.3) left++;
    }
    return right > left;
  }

  /// Turns the words around, but keeps neighbouring English words and numbers in their own order.
  static List<int> _reverse(List<List<int>> words, bool Function(List<int>) isLtr) {
    final result = <int>[];
    for (var i = words.length - 1; i >= 0; i--) {
      if (!isLtr(words[i])) {
        result.addAll(words[i]);
        continue;
      }
      var first = i;
      while (first >= 2 && isLtr(words[first - 2]) && words[first - 1].length == 1) {
        first -= 2;
      }
      for (var k = first; k <= i; k++) {
        result.addAll(words[k]);
      }
      i = first;
    }
    return result;
  }
}

/// Finds words without caring about capital letters, line ends, or the Arabic
/// twins of Urdu letters. Every sign stays one sign, so the places still fit.
class LooseWords implements Pattern {
  LooseWords(String words) : _wanted = _plain(words.trim().replaceAll(RegExp(r'\s+'), ' '));

  final String _wanted;

  static const _twins = {
    '\n': ' ', '\r': ' ', '\u00A0': ' ', //
    '\u064A': '\u06CC', '\u0649': '\u06CC', '\u0643': '\u06A9', '\u0647': '\u06C1', '\u06D5': '\u06C1', '\u0629': '\u06C3',
    '\u2019': "'", '\u2018': "'", '\u201C': '"', '\u201D': '"', '\u2013': '-',
  };

  static String _plain(String text) => text.split('').map((sign) {
        final low = sign.toLowerCase();
        return _twins[sign] ?? (low.length == 1 ? low : sign);
      }).join();

  @override
  Iterable<Match> allMatches(String string, [int start = 0]) => _wanted.allMatches(_plain(string), start);

  @override
  Match? matchAsPrefix(String string, [int start = 0]) => _wanted.matchAsPrefix(_plain(string), start);

  @override
  bool operator ==(Object other) => other is LooseWords && other._wanted == _wanted;

  @override
  int get hashCode => _wanted.hashCode;
}

/// The search of the engine, on the text in reading order.
class OrderedSearch extends PdfTextSearcher {
  OrderedSearch(super.controller);

  @override
  Future<PdfPageText?> loadText({required int pageNumber}) async {
    final text = await super.loadText(pageNumber: pageNumber);
    return text == null ? null : OrderedText.of(text).text;
  }
}
