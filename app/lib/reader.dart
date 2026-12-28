import 'dart:async';
import 'dart:math';

import 'package:daily_kit/daily_kit.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pdfrx/pdfrx.dart';

import 'big_text.dart';
import 'clock.dart';
import 'look.dart';
import 'make.dart';
import 'make_screen.dart';
import 'parts.dart';
import 'phone.dart';
import 'run.dart';
import 'sign_screen.dart';
import 'tools.dart';
import 'reflow.dart';
import 'right_to_left.dart';
import 'shelf.dart';

class ReaderScreen extends StatefulWidget {
  const ReaderScreen(this.book, {this.fromOutside = false, super.key});

  final Book book;

  /// Opened from WhatsApp or another app: going back leads there.
  final bool fromOutside;

  @override
  State<ReaderScreen> createState() => ReaderScreenState();
}

class ReaderScreenState extends State<ReaderScreen> {
  final _pdf = PdfViewerController();
  late final _search = OrderedSearch(_pdf)..addListener(_refresh);
  final _typed = TextEditingController();
  final _field = FocusNode();
  final _topBar = GlobalKey();
  final _bottomBar = GlobalKey();
  late final _app = App.of(context);
  late final _source = PdfDocumentRefFile(book.pagesPath, passwordProvider: _askPassword);

  Words? _words;
  double _top = 100;
  double _bottom = 160;
  bool _ready = false;
  bool _bars = true;
  bool _searching = false;
  bool _selected = false;
  bool _gaveUp = false;
  int _tries = 0;
  String? _password;
  (int, List<PdfRect>)? _spoken;

  Book get book => widget.book;
  PageTone get tone => toneOf(context, _app.shelf.settings);

  @override
  void initState() {
    super.initState();
    _pdf.addListener(_moved);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _app.voice.addListener(_voiceMoved);
      _app.phone.keepAwake(true);
    });
  }

  @override
  void dispose() {
    _app.voice.removeListener(_voiceMoved);
    if (_app.voice.on) unawaited(_app.voice.stop());
    _app.phone.keepAwake(false);
    _search
      ..removeListener(_refresh)
      ..dispose();
    _typed.dispose();
    _field.dispose();
    super.dispose();
  }

  void _refresh() {
    if (mounted) setState(() {});
  }

  /// How far a message has to stay above the tools.
  double get _clear => max(0, _bottom - MediaQuery.viewPaddingOf(context).bottom);

  void _say(String message, {VoidCallback? onUndo}) => showUndo(context, message, onUndo: onUndo, above: _clear);

  // Where the reader is

  double get _widthZoom => _pdf.viewSize.width / _pdf.documentSize.width;

  void _opened(PdfDocument document, PdfViewerController _) {
    _words = Words(document);
    book
      ..pages = document.pages.length
      ..page = book.page.clamp(1, document.pages.length);
    _measureBars();
    _show(book.at.clamp(0, document.pages.length - 0.001), zoom: book.zoom, animate: false);
    setState(() => _ready = true);
    WidgetsBinding.instance.addPostFrameCallback((_) => clockEnd(book.file.isWord ? 'word' : 'pdf'));
    _app.shelf.saveSoon();
  }

  void _measureBars() {
    double height(GlobalKey key, double none) => (key.currentContext?.findRenderObject() as RenderBox?)?.size.height ?? none;
    final top = height(_topBar, _top), bottom = height(_bottomBar, _bottom);
    if (top == _top && bottom == _bottom) return;
    setState(() {
      _top = top;
      _bottom = bottom;
    });
  }

  /// Puts a place of the document right under the top bar. 40.37 is 37 % down page 41.
  Future<void> _show(double at, {double? zoom, bool animate = true}) {
    final page = _pdf.layout.pageLayouts[at.floor()];
    final scale = zoom == null ? _pdf.currentZoom : _widthZoom * zoom;
    final y = page.top + page.height * (at - at.floor()) - _top / scale;
    return _pdf.goTo(
      _pdf.calcMatrixFor(Offset(page.center.dx, y + _pdf.viewSize.height / 2 / scale), zoom: scale),
      duration: animate ? motion(context, 200) : Duration.zero,
    );
  }

  /// The page on the reading line, a third below the top bar. At the very end it is the last page.
  int _pageNow(Rect view, List<Rect> pages) {
    final zoom = _pdf.currentZoom;
    final top = view.top + _top / zoom, bottom = view.bottom - _bottom / zoom;
    if (bottom >= pages.last.bottom - 2) return pages.length;
    final line = top + (bottom - top) * 0.3;
    final i = pages.indexWhere((page) => page.bottom > line);
    return i < 0 ? pages.length : i + 1;
  }

  void _moved() {
    if (!_ready || !_pdf.isReady) return;
    final layouts = _pdf.layout.pageLayouts;
    final top = _pdf.visibleRect.top + _top / _pdf.currentZoom + 1;
    var i = layouts.indexWhere((page) => page.bottom > top);
    if (i < 0) i = layouts.length - 1;
    final page = _pageNow(_pdf.visibleRect, layouts);
    final turned = page != book.page;
    book
      ..at = i + ((top - layouts[i].top) / layouts[i].height).clamp(0, 0.999)
      ..zoom = _pdf.currentZoom / _widthZoom
      ..page = page;
    _app.shelf.saveSoon();
    if (turned) _refresh();
  }

  Future<void> _jump(double at) async {
    final before = book.at;
    final from = book.page;
    await _show(at);
    if (!mounted || (before - at).abs() < 1) return;
    showUndoTo(context, 'You were on page $from', 'Back to page $from', () => _show(before), above: _clear);
  }

  Future<void> _turn(int step) => _show((book.page - 1 + step).clamp(0, book.pages - 1).toDouble());

  double _atOf(PdfDest dest) {
    final page = _pdf.pages[dest.pageNumber - 1];
    final top = dest.command == PdfDestCommand.xyz && (dest.params?.length ?? 0) > 1 ? dest.params![1] : null;
    final down = top == null ? 0.0 : (1 - top / page.height).clamp(0.0, 0.98);
    return dest.pageNumber - 1 + down;
  }

  // Opening

  Future<String?> _askPassword() async {
    if (_gaveUp) return null;
    final wrong = _tries++ > 0;
    final typed = await showDialog<String>(
      context: context,
      barrierDismissible: false,
      builder: (context) => _PasswordDialog(name: book.file.title, wrong: wrong),
    );
    if (typed == null) {
      _gaveUp = true;
      if (mounted) unawaited(Navigator.of(context).maybePop());
      return null;
    }
    return _password = typed;
  }

  void _leave() {
    Navigator.of(context).pop();
    if (widget.fromOutside) _app.phone.leave();
  }

  // Marks

  Future<List<Mark>> _marksOfSelection() async {
    final ranges = await _pdf.textSelectionDelegate.getSelectedTextRanges();
    final stamp = DateTime.now().microsecondsSinceEpoch;
    return [
      for (final (i, range) in ranges.indexed)
        if (range.text.trim().isNotEmpty)
          Mark(
            id: '$stamp-$i',
            page: range.pageNumber,
            text: await _read(range),
            boxes: joinBoxes(range.enumerateFragmentBoundingRects().map((part) => part.bounds)),
          ),
    ];
  }

  Future<String> _read(PdfPageTextRange range) async =>
      (await _words!.page(range.pageNumber)).ordered.between(range.start, range.end).replaceAll(RegExp(r'\s+'), ' ').trim();

  Future<void> _copy() async {
    final ranges = await _pdf.textSelectionDelegate.getSelectedTextRanges();
    final parts = [for (final range in ranges) await _read(range)];
    await Clipboard.setData(ClipboardData(text: parts.join('\n')));
    await _pdf.textSelectionDelegate.clearTextSelection();
    if (mounted) _say('Copied');
  }

  Future<void> _highlight({bool withNote = false}) async {
    final marks = await _marksOfSelection();
    if (marks.isEmpty) return;
    book.marks.addAll(marks);
    await _app.shelf.save();
    await _pdf.textSelectionDelegate.clearTextSelection();
    if (!mounted) return;
    setState(() => _selected = false);
    if (withNote) return _editMark(marks.first);
    _say('Highlighted', onUndo: () {
      book.marks.removeWhere(marks.contains);
      _app.shelf.save();
      _refresh();
    });
  }

  Future<void> _editMark(Mark mark) async {
    final remove = await showPanel<bool>(
      context,
      title: 'Your highlight',
      builder: (context) => _MarkEditor(mark, onChanged: () {
        _app.shelf.saveSoon();
        _refresh();
      }),
    );
    if (remove ?? false) {
      final place = book.marks.indexOf(mark);
      book.marks.removeAt(place);
      if (mounted) {
        _say('Highlight removed', onUndo: () {
          book.marks.insert(min(place, book.marks.length), mark);
          _app.shelf.save();
          _refresh();
        });
      }
    }
    await _app.shelf.save();
    _refresh();
  }

  Mark? _markAt(Offset position) {
    final hit = _pdf.getPdfPageHitTestResult(position, useDocumentLayoutCoordinates: true);
    if (hit == null) return null;
    return book.marks
        .where((m) => m.page == hit.page.pageNumber && m.boxes.any((b) => b.containsPoint(hit.offset, margin: 4)))
        .lastOrNull;
  }

  void _toggleBookmark() {
    final page = book.page;
    setState(() => book.bookmarks.contains(page) ? book.bookmarks.remove(page) : book.bookmarks.add(page));
    _app.shelf.save();
  }

  void _paintMine(Canvas canvas, Rect rect, PdfPage page) {
    for (final mark in book.marks.where((m) => m.page == page.pageNumber)) {
      for (final box in mark.boxes) {
        drawMark(canvas, box.toRectInDocument(page: page, pageRect: rect), mark.color.on(tone), tone);
      }
      if (mark.note.isNotEmpty) _noteSign(canvas, mark.boxes.last.toRectInDocument(page: page, pageRect: rect));
    }
    if (_spoken case (final number, final boxes) when number == page.pageNumber) {
      for (final box in boxes) {
        drawMark(canvas, box.toRectInDocument(page: page, pageRect: rect).inflate(1), MarkColor.yellow.on(tone), tone);
      }
    }
    final found = _search.getMatchesRangeForPage(page.pageNumber);
    for (var i = found?.start ?? 0; i < (found?.end ?? 0); i++) {
      final match = _search.matches[i];
      final now = i == _search.currentIndex;
      for (final part in match.enumerateFragmentBoundingRects()) {
        final box = part.bounds.toRectInDocument(page: page, pageRect: rect).inflate(1);
        drawMark(canvas, box, (now ? MarkColor.yellow : MarkColor.blue).on(tone), tone);
        if (now) {
          canvas.drawRect(
              box,
              Paint()
                ..color = tone.ink
                ..style = PaintingStyle.stroke
                ..strokeWidth = 1.2);
        }
      }
    }
    if (book.bookmarks.contains(page.pageNumber)) _foldCorner(canvas, rect);
  }

  /// A small written sheet behind the marked words: there is a note.
  void _noteSign(Canvas canvas, Rect end) {
    final sheet = Rect.fromLTWH(end.right + 2, end.top, end.height * 0.85, end.height);
    canvas.drawRect(sheet, Paint()..color = tone.ink);
    final line = Paint()..color = tone.paper;
    for (final at in [0.28, 0.5, 0.72]) {
      canvas.drawRect(Rect.fromLTWH(sheet.left + sheet.width * 0.2, sheet.top + sheet.height * at, sheet.width * 0.6, sheet.height * 0.09), line);
    }
  }

  /// A bookmarked page has its corner folded, like paper.
  void _foldCorner(Canvas canvas, Rect rect) {
    final size = rect.width * 0.09;
    final a = Offset(rect.right - size, rect.top), b = Offset(rect.right, rect.top + size);
    canvas
      ..drawPath(Path()..addPolygon([a, rect.topRight, b], true), Paint()..color = tone.desk)
      ..drawPath(Path()..addPolygon([a, Offset(a.dx, b.dy), b], true), Paint()..color = MarkColor.yellow.on(tone))
      ..drawPath(
          Path()..addPolygon([a, Offset(a.dx, b.dy), b], true),
          Paint()
            ..color = tone.soft
            ..style = PaintingStyle.stroke
            ..strokeWidth = rect.width * 0.0015);
  }

  // Reading aloud

  Future<void> _listen() async {
    final words = _words!;
    final page = book.at.floor() + 1;
    final down = book.at - book.at.floor();
    final here = await words.page(page);
    final height = _pdf.pages[page - 1].height;
    var first = here.sentences.indexWhere((s) {
      final boxes = here.boxesOf(s);
      return boxes.isNotEmpty && 1 - boxes.first.top / height >= down - 0.005;
    });
    if (first < 0) first = 0;
    await _app.voice.start(book.file.title, words, page, sentence: first);
  }

  Future<void> _voiceMoved() async {
    final voice = _app.voice;
    if (!voice.on || _words == null) {
      if (_spoken != null) setState(() => _spoken = null);
      return;
    }
    final page = voice.page, sentence = voice.sentence;
    final words = await _words!.page(page);
    if (!mounted || sentence >= words.sentences.length || page != voice.page || sentence != voice.sentence) return;
    final boxes = words.boxesOf(words.sentences[sentence]);
    setState(() => _spoken = (page, boxes));
    if (boxes.isEmpty || !(ModalRoute.of(context)?.isCurrent ?? false)) return;
    final area = _pdf.calcRectForRectInsidePage(pageNumber: page, rect: boxes.reduce((a, b) => a.merge(b)));
    final zoom = _pdf.currentZoom;
    final seen = _pdf.visibleRect;
    if (area.top < seen.top + _top / zoom || area.bottom > seen.bottom - _bottom / zoom) {
      await _show(page - 1 + (1 - boxes.first.top / _pdf.pages[page - 1].height - 0.02).clamp(0, 0.98));
    }
  }

  // Panels

  Future<void> _contents() async {
    final outline = <(int, PdfOutlineNode)>[];
    void add(List<PdfOutlineNode> nodes, int depth) {
      for (final node in nodes) {
        outline.add((depth, node));
        add(node.children, depth + 1);
      }
    }

    add(await _pdf.document.loadOutline(), 0);
    if (!mounted) return;
    final at = await showPanel<double>(
      context,
      title: 'Contents and bookmarks',
      builder: (context) => _Contents(book: book, outline: outline, atOf: _atOf, onChanged: () {
        _app.shelf.save();
        _refresh();
      }),
    );
    if (at != null) await _jump(at);
  }

  Future<void> _goTo() async {
    final page = await showPanel<int>(context, title: 'Go to a page', builder: (_) => _GoTo(book.page, book.pages));
    if (page != null) await _jump(page - 1);
  }

  Future<void> _pageLook() => showPanel(
        context,
        title: 'Page appearance',
        builder: (context) => StatefulBuilder(builder: (context, refresh) {
          Future<void> zoomTo(double value) async {
            await _show(book.at, zoom: value);
            refresh(() {});
          }

          return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            ChoiceRow(
              label: 'Paper',
              options: {for (final tone in PageTone.values) tone: tone.label},
              picked: tone,
              onPicked: (picked) {
                _app.shelf.settings.tone = picked;
                _app.shelf.save();
                refresh(() {});
                _refresh();
              },
            ),
            const SizedBox(height: 20),
            StepField(
              label: 'Zoom',
              value: '${(book.zoom * 100).round()} %',
              lessName: 'Zoom out',
              moreName: 'Zoom in',
              onLess: book.zoom <= 0.55 ? null : () => zoomTo(max(0.5, book.zoom / 1.25)),
              onMore: book.zoom >= 5 ? null : () => zoomTo(min(6, book.zoom * 1.25)),
            ),
            const SizedBox(height: 14),
            SideButton('Fit to width', onPressed: () => zoomTo(1)),
          ]);
        }),
      );

  Future<void> _more() => showPanel(
        context,
        title: book.file.title,
        builder: (panel) {
          void then(void Function() job) {
            Navigator.pop(panel);
            job();
          }

          return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            PanelRow(Icons.share_outlined, book.file.isWord ? 'Share this Word file' : 'Share this PDF',
                onTap: () => then(() => _app.phone.share(book.file.path, book.file.name))),
            if (book.marks.isNotEmpty)
              PanelRow(Icons.border_color_outlined, 'Share a copy with your highlights',
                  detail: 'Other apps will show them too', onTap: () => then(_shareMarked)),
            PanelRow(Icons.draw_outlined, 'Sign', detail: 'Your name and the date, in a new copy', onTap: () => then(_sign)),
            if (book.file.isWord)
              PanelRow(Icons.picture_as_pdf_outlined, 'Save as PDF', onTap: () => then(() => Tools.wordToPdf(context, book.file)))
            else ...[
              PanelRow(Icons.edit_document, 'Save as Word', onTap: () => then(() => Tools.pdfToWordFile(context, book.file))),
              PanelRow(Icons.compress, 'Make it smaller', onTap: () => then(() => Tools.smaller(context, book.file))),
            ],
            PanelRow(Icons.content_cut, 'Take out pages', detail: 'They become a new PDF', onTap: () => then(_takeOut)),
            PanelRow(book.starred ? Icons.star : Icons.star_outline, book.starred ? 'Take the star away' : 'Give it a star',
                onTap: () => then(() {
                      setState(() => book.starred = !book.starred);
                      _app.shelf.save();
                    })),
          ]);
        },
      );

  Future<void> _shareMarked() async {
    try {
      final copy = await copyWithMarks(book, _app.cache, password: _password);
      final saved = await _app.phone.publish(copy.path, safeName('${book.file.title} with highlights'));
      await _app.phone.share(saved.path, saved.name);
    } on Exception {
      if (mounted) _say('The copy could not be saved. Check if the phone has space left.');
    }
  }

  Future<void> _sign() => goTo<void>(context, SignScreen(book.pagesFile, page: book.page, password: _password));

  Future<void> _takeOut() async {
    final made = await Navigator.of(context).push(MaterialPageRoute<DocFile>(
        builder: (_) => TakeOutScreen(document: _pdf.document, title: book.file.title, start: book.page)));
    if (made != null && mounted) {
      _app.shelf.add(made);
      await showResult(context, made);
    }
  }

  Future<void> _bigText() async {
    final page = await Navigator.of(context).push(MaterialPageRoute<int>(
        builder: (_) => BigTextScreen(words: _words!, start: book.at.floor() + 1, title: book.file.title)));
    if (page != null && page != book.at.floor() + 1) await _show(page - 1);
  }

  void _openLink(PdfLink link) async {
    if (link.dest case final dest?) return _jump(_atOf(dest));
    final address = link.url;
    if (address == null) return;
    final yes = await askFirst(context,
        title: 'Open this address?', body: '$address\n\nYour browser opens it. Paperden itself stays offline.', action: 'Open in the browser');
    if (yes) await _app.phone.openLink('$address');
  }

  // The screen

  @override
  Widget build(BuildContext context) {
    final readable = MediaQuery.accessibleNavigationOf(context);
    final bars = _bars || readable || _searching || _selected;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _measureBars();
    });
    return Theme(
      data: dailyTheme(tone.isDark ? paperdenDark : paperdenLight),
      child: Builder(builder: (context) {
        final c = DailyLook.of(context);
        return AnnotatedRegion<SystemUiOverlayStyle>(
          value: SystemUiOverlayStyle(
            statusBarColor: Colors.transparent,
            systemNavigationBarColor: Colors.transparent,
            statusBarIconBrightness: tone.isDark ? Brightness.light : Brightness.dark,
            systemNavigationBarIconBrightness: tone.isDark ? Brightness.light : Brightness.dark,
          ),
          child: PopScope(
            canPop: !_searching && !widget.fromOutside,
            onPopInvokedWithResult: (gone, _) {
              if (gone) return;
              _searching ? _closeSearch() : _leave();
            },
            child: Scaffold(
              backgroundColor: tone.desk,
              resizeToAvoidBottomInset: false,
              body: Stack(children: [
                Positioned.fill(child: _viewer(c)),
                _bar(top: true, shown: bars, key: _topBar, color: c, child: _searching ? _searchBar() : _titleBar()),
                _bar(top: false, shown: bars, key: _bottomBar, color: c, child: _tools()),
              ]),
            ),
          ),
        );
      }),
    );
  }

  Widget _bar({required bool top, required bool shown, required Key key, required DailyLook color, required Widget child}) {
    final line = BorderSide(color: color.rule);
    return Align(
      alignment: top ? Alignment.topCenter : Alignment.bottomCenter,
      child: AnimatedSlide(
        offset: shown ? Offset.zero : Offset(0, top ? -1 : 1),
        duration: motion(context, 180),
        curve: Curves.easeOut,
        child: ExcludeSemantics(
          excluding: !shown,
          child: Material(
            key: key,
            color: color.ground,
            shape: Border(top: top ? BorderSide.none : line, bottom: top ? line : BorderSide.none),
            child: SafeArea(top: top, bottom: !top, child: child),
          ),
        ),
      ),
    );
  }

  /// Search and bookmark lie at the bottom, where the thumb is. Very large text needs that room, so they move up.
  bool get _handyBelow => MediaQuery.textScalerOf(context).scale(10) < 13;

  List<Widget> _handy() {
    final marked = book.bookmarks.contains(book.page);
    return [
        IconAction(icon: Icons.search, name: 'Search in this PDF', onPressed: _ready ? _openSearch : null),
        Semantics(
          toggled: marked,
          child: IconAction(
            icon: marked ? Icons.bookmark : Icons.bookmark_border,
            name: marked ? 'Remove the bookmark on page ${book.page}' : 'Bookmark page ${book.page}',
            onPressed: _ready ? _toggleBookmark : null,
          ),
        ),
      ];
  }

  Widget _titleBar() {
    return ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 56),
      child: Row(children: [
        IconAction(icon: Icons.arrow_back, name: 'Back', onPressed: _leave),
        Expanded(
          child: Semantics(
            header: true,
            child: Text(book.file.title,
                style: Theme.of(context).textTheme.titleMedium!.copyWith(color: tone.isDark ? paperdenDark.ink : paperdenLight.ink),
                maxLines: 1,
                overflow: TextOverflow.ellipsis),
          ),
        ),
        if (!_handyBelow) ..._handy(),
        IconAction(icon: Icons.more_vert, name: 'More', onPressed: _ready ? _more : null),
      ]),
    );
  }

  /// The page can hold the keyboard focus, so the field has to ask for it.
  void _openSearch() {
    setState(() => _searching = true);
    WidgetsBinding.instance.addPostFrameCallback((_) => _field.requestFocus());
  }

  void _closeSearch() {
    _search.resetTextSearch();
    _typed.clear();
    setState(() => _searching = false);
  }

  Widget _searchBar() {
    final found = _search.matches.length;
    final now = (_search.currentIndex ?? -1) + 1;
    final typed = _typed.text.trim().isNotEmpty;
    final words = !typed
        ? 'Type a word from this PDF'
        : found > 0
            ? '$now of $found${_search.isSearching ? ', still looking' : ''}'
            : _search.isSearching
                ? 'Looking'
                : 'Not in this PDF';
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 8, 8, 4),
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        Row(children: [
          IconAction(icon: Icons.arrow_back, name: 'Close the search', onPressed: _closeSearch),
          Expanded(
            child: TextField(
              controller: _typed,
              focusNode: _field,
              textInputAction: TextInputAction.search,
              decoration: const InputDecoration(hintText: 'Search in this PDF'),
              onChanged: (text) {
                text.trim().isEmpty ? _search.resetTextSearch() : _search.startTextSearch(LooseWords(text), startPageNumber: book.page);
                setState(() {});
              },
            ),
          ),
        ]),
        Row(children: [
          const SizedBox(width: 12),
          Expanded(child: Semantics(liveRegion: true, child: Text(words))),
          IconAction(icon: Icons.keyboard_arrow_up, name: 'Result before', onPressed: found > 0 ? _search.goToPrevMatch : null),
          IconAction(icon: Icons.keyboard_arrow_down, name: 'Next result', onPressed: found > 0 ? _search.goToNextMatch : null),
        ]),
      ]),
    );
  }

  Widget _tools() {
    if (_selected) {
      return ToolRow([
        Tool(Icons.border_color_outlined, 'Highlight', _highlight),
        Tool(Icons.edit_note, 'Note', () => _highlight(withNote: true)),
        Tool(Icons.copy, 'Copy', _copy),
        Tool(Icons.close, 'Cancel', _pdf.textSelectionDelegate.clearTextSelection),
      ]);
    }
    final pages = Row(children: [
        IconAction(icon: Icons.chevron_left, name: 'Page before', onPressed: _ready && book.page > 1 ? () => _turn(-1) : null),
        Expanded(
          child: TextButton(onPressed: _ready ? _goTo : null, child: Text(book.pages == 0 ? '' : pageOf(book.page, book.pages))),
        ),
        IconAction(icon: Icons.chevron_right, name: 'Next page', onPressed: _ready && book.page < book.pages ? () => _turn(1) : null),
        if (_handyBelow) ..._handy(),
      ]);
    final tools = ToolRow([
        Tool(Icons.toc, 'Contents', _ready ? _contents : null),
        Tool(Icons.format_size, 'Big text', _ready ? _bigText : null),
        Tool(Icons.volume_up_outlined, 'Listen', _ready ? _listen : null),
        Tool(Icons.contrast, 'Appearance', _ready ? _pageLook : null),
      ]);
    final screen = MediaQuery.sizeOf(context);
    final low = screen.height < 500 && screen.width > 600;
    return Column(mainAxisSize: MainAxisSize.min, children: [
      const VoiceBar(),
      if (low) Row(children: [Expanded(flex: 2, child: pages), Expanded(flex: 3, child: tools)]) else ...[pages, tools],
    ]);
  }

  /// A small blue drop whose corner points at the first or last letter.
  Widget _handle(PdfTextSelectionAnchor anchor) {
    const round = Radius.circular(10);
    final first = anchor.type == PdfTextSelectionAnchorType.a;
    return Container(
      width: 20,
      height: 20,
      decoration: BoxDecoration(
        color: (tone.isDark ? paperdenDark : paperdenLight).selectionEdge,
        borderRadius: BorderRadius.only(
            topLeft: first ? round : Radius.zero, topRight: round, bottomLeft: round, bottomRight: first ? Radius.zero : round),
      ),
    );
  }

  Widget _viewer(DailyLook c) => PdfViewer(
        _source,
        controller: _pdf,
        initialPageNumber: book.page,
        params: PdfViewerParams(
          backgroundColor: tone.desk,
          boundaryMargin: EdgeInsets.only(top: _top, bottom: _bottom),
          pageDropShadow: null,
          maxImageBytesCachedOnMemory: 120 * 1024 * 1024,
          darkMode: tone.darkMode,
          pageImageColorFilter: tone.filter,
          textSelectionParams: PdfTextSelectionParams(
            showContextMenuAutomatically: false,
            buildSelectionHandle: (_, anchor, _) => _handle(anchor),
            onTextSelectionChange: (selection) {
              if (selection.hasSelectedText != _selected) setState(() => _selected = selection.hasSelectedText);
            },
          ),
          buildContextMenu: (_, _) => null,
          pagePaintCallbacks: [_paintMine],
          linkHandlerParams: PdfLinkHandlerParams(onLinkTap: _openLink, linkColor: Colors.transparent),
          calculateCurrentPageNumber: (view, pages, _) => _pageNow(view, pages),
          onViewerReady: _opened,
          onGeneralTap: (_, _, tap) {
            if (tap.type != PdfViewerGeneralTapType.tap || _selected) return false;
            final mark = _markAt(tap.documentPosition);
            if (mark != null) {
              _editMark(mark);
            } else {
              setState(() => _bars = !_bars);
            }
            return true;
          },
          viewerOverlayBuilder: (_, _, _) => [
            if (_bars) PdfViewerScrollThumb(
              controller: _pdf,
              thumbSize: const Size(44, 56),
              margin: 0,
              thumbBuilder: (_, _, _, _) => ExcludeSemantics(
                child: Align(
                  alignment: Alignment.centerRight,
                  child: Container(
                    width: 9,
                    decoration: BoxDecoration(color: c.ink, borderRadius: const BorderRadius.horizontal(left: Radius.circular(4))),
                  ),
                ),
              ),
            ),
          ],
          loadingBannerBuilder: (_, _, _) => Center(
            child: Semantics(liveRegion: true, child: Text('Opening ${book.file.title}', style: TextStyle(color: tone.ink, fontSize: 17))),
          ),
          errorBannerBuilder: (context, error, _, _) => _gaveUp || error is PdfPasswordException
              ? const SizedBox()
              : Center(
                  child: Padding(
                    padding: const EdgeInsets.all(20),
                    child: Notice(
                      'This file cannot be opened. It is damaged, or it is not a real PDF.',
                      isProblem: true,
                      action: 'Go back',
                      onAction: _leave,
                    ),
                  ),
                ),
        ),
      );
}

/// Like undo, but the button says where it leads.
void showUndoTo(BuildContext context, String message, String action, VoidCallback onAction, {double above = 0}) {
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(
      content: Text(message),
      margin: EdgeInsets.fromLTRB(16, 0, 16, above + 12),
      duration: Duration(seconds: MediaQuery.accessibleNavigationOf(context) ? 60 : 8),
      persist: false,
      action: SnackBarAction(label: action, onPressed: onAction),
    ));
}

class _PasswordDialog extends StatefulWidget {
  const _PasswordDialog({required this.name, required this.wrong});

  final String name;
  final bool wrong;

  @override
  State<_PasswordDialog> createState() => _PasswordDialogState();
}

class _PasswordDialogState extends State<_PasswordDialog> {
  final _typed = TextEditingController();
  bool _hidden = true;

  @override
  void dispose() {
    _typed.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: const Text('This PDF is locked'),
        content: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('Type the password of ${widget.name}.'),
            const SizedBox(height: 14),
            TextField(
              controller: _typed,
              autofocus: true,
              obscureText: _hidden,
              autocorrect: false,
              enableSuggestions: false,
              onSubmitted: (text) => Navigator.pop(context, text),
              decoration: InputDecoration(
                labelText: 'Password',
                errorText: widget.wrong ? 'That password did not open it. Check capital letters and numbers.' : null,
                suffixIcon: IconAction(
                  icon: _hidden ? Icons.visibility_outlined : Icons.visibility_off_outlined,
                  name: _hidden ? 'Show the password' : 'Hide the password',
                  onPressed: () => setState(() => _hidden = !_hidden),
                ),
              ),
            ),
          ]),
        ),
        actions: [
          SideButton('Cancel', onPressed: () => Navigator.pop(context)),
          MainButton('Open the PDF', onPressed: () => Navigator.pop(context, _typed.text)),
        ],
        actionsOverflowButtonSpacing: 8,
      );
}

class _MarkEditor extends StatefulWidget {
  const _MarkEditor(this.mark, {required this.onChanged});

  final Mark mark;
  final VoidCallback onChanged;

  @override
  State<_MarkEditor> createState() => _MarkEditorState();
}

class _MarkEditorState extends State<_MarkEditor> {
  late final _note = TextEditingController(text: widget.mark.note);

  @override
  void dispose() {
    _note.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(widget.mark.text, maxLines: 4, overflow: TextOverflow.ellipsis, style: Theme.of(context).textTheme.bodyLarge),
        const SizedBox(height: 16),
        TextField(
          controller: _note,
          minLines: 2,
          maxLines: 6,
          textCapitalization: TextCapitalization.sentences,
          decoration: const InputDecoration(labelText: 'Your note'),
          onChanged: (text) {
            widget.mark.note = text;
            widget.onChanged();
          },
        ),
        const SizedBox(height: 16),
        ChoiceRow(
          label: 'Colour',
          options: {for (final color in MarkColor.values) color: color.label},
          picked: widget.mark.color,
          onPicked: (color) {
            setState(() => widget.mark.color = color);
            widget.onChanged();
          },
        ),
        const SizedBox(height: 20),
        SideButton('Remove this highlight', icon: Icons.delete_outline, onPressed: () => Navigator.pop(context, true)),
      ]);
}

class _GoTo extends StatefulWidget {
  const _GoTo(this.page, this.pages);

  final int page;
  final int pages;

  @override
  State<_GoTo> createState() => _GoToState();
}

class _GoToState extends State<_GoTo> {
  late final _typed = TextEditingController(text: '${widget.page}');
  late int? _page = widget.page;

  @override
  void dispose() {
    _typed.dispose();
    super.dispose();
  }

  void _read(String text) {
    final page = int.tryParse(text.trim());
    setState(() => _page = page != null && page >= 1 && page <= widget.pages ? page : null);
  }

  @override
  Widget build(BuildContext context) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        TextField(
          controller: _typed,
          keyboardType: TextInputType.number,
          decoration: InputDecoration(
            labelText: 'Page number',
            errorText: _page == null ? 'This PDF has the pages 1 to ${widget.pages}.' : null,
          ),
          onTap: () => _typed.selection = TextSelection(baseOffset: 0, extentOffset: _typed.text.length),
          onChanged: _read,
          onSubmitted: (_) => _page == null ? null : Navigator.pop(context, _page),
        ),
        if (widget.pages > 1)
          Slider(
            min: 1,
            max: widget.pages.toDouble(),
            value: (_page ?? widget.page).toDouble(),
            semanticFormatterCallback: (value) => 'Page ${value.round()}',
            onChanged: (value) => setState(() {
              _page = value.round();
              _typed.text = '$_page';
            }),
          ),
        const SizedBox(height: 8),
        MainButton(_page == null ? 'Go to page' : 'Go to page $_page', onPressed: _page == null ? null : () => Navigator.pop(context, _page)),
      ]);
}

enum _Find { contents, marks, bookmarks }

class _Contents extends StatefulWidget {
  const _Contents({required this.book, required this.outline, required this.atOf, required this.onChanged});

  final Book book;
  final List<(int, PdfOutlineNode)> outline;
  final double Function(PdfDest) atOf;
  final VoidCallback onChanged;

  @override
  State<_Contents> createState() => _ContentsState();
}

class _ContentsState extends State<_Contents> {
  late _Find _find = widget.outline.isNotEmpty || widget.book.marks.isEmpty ? _Find.contents : _Find.marks;
  final _here = GlobalKey();

  /// The chapter in which the reader is now.
  late final int _now = widget.outline.lastIndexWhere(
      (entry) => entry.$2.dest != null && widget.atOf(entry.$2.dest!) <= widget.book.at + 0.05);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_here.currentContext case final here?) Scrollable.ensureVisible(here, alignment: 0.4);
    });
  }

  @override
  Widget build(BuildContext context) {
    final book = widget.book;
    final marks = [...book.marks]..sort((a, b) => a.page != b.page ? a.page - b.page : b.boxes.first.top.compareTo(a.boxes.first.top));
    final bookmarks = book.bookmarks.toList()..sort();
    final rows = switch (_find) {
      _Find.contents => [
          for (final (i, (depth, node)) in widget.outline.indexed)
            Padding(
              key: i == _now ? _here : null,
              padding: EdgeInsetsDirectional.only(start: min(depth, 4) * 16),
              child: PanelRow(null, node.title.trim(),
                  leading: i == _now ? Container(width: 8, height: 44, color: DailyLook.of(context).mark) : const SizedBox(width: 8),
                  detail: node.dest == null ? null : 'Page ${node.dest!.pageNumber}${i == _now ? ', you are here' : ''}',
                  onTap: node.dest == null ? null : () => Navigator.pop(context, widget.atOf(node.dest!))),
            ),
        ],
      _Find.marks => [
          for (final mark in marks)
            PanelRow(null, mark.text.length > 160 ? '${mark.text.substring(0, 160)}\u2026' : mark.text,
                leading: Container(width: 8, height: 44, color: mark.color.on(DailyLook.of(context).isDark ? PageTone.dark : PageTone.white)),
                detail: ['Page ${mark.page}, ${mark.color.label.toLowerCase()}', if (mark.note.isNotEmpty) mark.note].join('\n'),
                onTap: () => Navigator.pop(context, mark.page - 1.0)),
        ],
      _Find.bookmarks => [
          for (final page in bookmarks)
            Row(children: [
              Expanded(child: PanelRow(Icons.bookmark, 'Page $page', onTap: () => Navigator.pop(context, page - 1.0))),
              IconAction(
                icon: Icons.close,
                name: 'Remove the bookmark on page $page',
                onPressed: () => setState(() {
                  book.bookmarks.remove(page);
                  widget.onChanged();
                }),
              ),
            ]),
        ],
    };
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      ChoiceRow(
        options: {
          _Find.contents: 'Contents',
          _Find.marks: 'Highlights (${marks.length})',
          _Find.bookmarks: 'Bookmarks (${bookmarks.length})',
        },
        picked: _find,
        onPicked: (find) => setState(() => _find = find),
      ),
      const SizedBox(height: 12),
      if (rows.isEmpty)
        Text(
          switch (_find) {
            _Find.contents => 'This PDF was made without a contents list.',
            _Find.marks => 'Nothing highlighted yet. Hold a word on the page, then choose Highlight.',
            _Find.bookmarks => 'No bookmarks yet. The bookmark sign at the top folds the corner of the page.',
          },
          style: Theme.of(context).textTheme.bodyLarge,
        ),
      ...rows,
    ]);
  }
}
