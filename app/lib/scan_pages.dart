import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:daily_kit/daily_kit.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'look.dart';
import 'make.dart';
import 'parts.dart';
import 'phone.dart';
import 'run.dart';

/// One scanned page: the photo stays, so everything can be changed again.
class ScanPage {
  ScanPage(this.photo, {this.look = 1, bool card = false})
      : corners = photo.corners,
        card = card || photo.card;

  final ScanPhoto photo;

  /// A card gets its own shape and its own cleaning.
  bool card;
  List<double>? corners;
  int look;
  int turns = 0;
  Picture? picture;
  bool failed = false;
  int _order = 0;

  /// The edges were found, but not for certain.
  bool get unsure => corners == photo.corners && photo.sure <= (photo.card ? 0.7 : 0.8);

  Future<void> finish(Phone phone) async {
    final order = ++_order;
    failed = false;
    try {
      final made = await phone.finishPage(photo.path, corners: corners, look: look, turns: turns, card: card);
      if (order == _order) picture = made;
    } on PlatformException {
      if (order == _order) failed = true;
    }
  }
}

const _looks = {1: 'Clean', 0: 'As it is', 2: 'Grey', 3: 'Black and white'};

/// The scanned pages. Gives back the saved file, the number of a page to take again, or null for more pages.
class PagesScreen extends StatefulWidget {
  const PagesScreen({required this.pages, required this.card, this.at = 0, super.key});

  final List<ScanPage> pages;
  final bool card;
  final int at;

  @override
  State<PagesScreen> createState() => _PagesScreenState();
}

class _PagesScreenState extends State<PagesScreen> {
  late final _app = App.of(context);
  late final _turn = PageController(initialPage: widget.at, viewportFraction: 0.86);
  late int _at = widget.at;
  late String _name = _firstName();
  bool _saving = false;
  String? _problem;

  List<ScanPage> get pages => widget.pages;
  ScanPage get page => pages[_at];

  String _firstName() {
    const months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
    final now = DateTime.now();
    String two(int n) => '$n'.padLeft(2, '0');
    return '${widget.card ? 'ID card' : 'Scan'} ${now.day} ${months[now.month - 1]} ${now.year}, ${two(now.hour)}.${two(now.minute)}';
  }

  @override
  void initState() {
    super.initState();
    // Pages that came from the camera are still being made. Shows them when they are ready.
    _wait = Timer.periodic(const Duration(milliseconds: 120), (_) {
      if (_open != pages.where((p) => p.picture == null).length) setState(() => _open = pages.where((p) => p.picture == null).length);
    });
  }

  late final Timer _wait;
  int _open = -1;

  @override
  void dispose() {
    _wait.cancel();
    _turn.dispose();
    super.dispose();
  }

  Future<void> _again(ScanPage page) async {
    setState(() => page.picture = null);
    await page.finish(_app.phone);
    if (mounted) setState(() {});
  }

  Future<void> _edges() async {
    final page = this.page;
    final corners = await goTo<List<double>>(context, EdgesScreen(page.photo, page.corners));
    if (corners == null) return;
    page.corners = corners;
    await _again(page);
  }

  void _delete() {
    final at = _at, gone = page;
    if (pages.length == 1) return Navigator.of(context).pop(0);
    setState(() {
      pages.removeAt(at);
      _at = min(at, pages.length - 1);
    });
    showUndo(context, 'Page ${at + 1} deleted', above: 80, onUndo: () {
      if (!mounted) return;
      setState(() {
        pages.insert(min(at, pages.length), gone);
        _at = at;
      });
      _turn.jumpToPage(_at);
    });
  }

  Future<void> _reorder() => showPanel(
        context,
        title: 'Order of the pages',
        builder: (panel) => StatefulBuilder(builder: (panel, refresh) {
          void swap(int a, int b) {
            final page = pages.removeAt(a);
            pages.insert(b, page);
            refresh(() {});
            setState(() {});
          }

          return Column(children: [
            for (final (i, page) in pages.indexed)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: Row(children: [
                  SizedBox(width: 46, height: 60, child: page.picture == null ? const SizedBox() : Image.file(File(page.picture!.path), fit: BoxFit.cover, cacheWidth: 140)),
                  const SizedBox(width: 16),
                  Expanded(child: Text('Page ${i + 1}', style: Theme.of(panel).textTheme.titleMedium)),
                  IconAction(icon: Icons.arrow_upward, name: 'Move page ${i + 1} up', onPressed: i == 0 ? null : () => swap(i, i - 1)),
                  IconAction(icon: Icons.arrow_downward, name: 'Move page ${i + 1} down', onPressed: i == pages.length - 1 ? null : () => swap(i, i + 1)),
                ]),
              ),
          ]);
        }),
      );

  Future<void> _rename() async {
    final typed = TextEditingController(text: _name);
    typed.selection = TextSelection(baseOffset: 0, extentOffset: _name.length);
    final name = await showPanel<String>(
      context,
      title: 'Name of the scan',
      builder: (panel) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        TextField(controller: typed, autofocus: true, onSubmitted: (text) => Navigator.pop(panel, text), decoration: const InputDecoration(labelText: 'Name')),
        const SizedBox(height: 16),
        MainButton('Use this name', onPressed: () => Navigator.pop(panel, typed.text)),
      ]),
    );
    if (name != null && name.trim().isNotEmpty && mounted) setState(() => _name = name.trim());
  }

  Future<void> _save() async {
    setState(() {
      _saving = true;
      _problem = null;
    });
    try {
      final made = widget.card
          ? await cardSheet([for (final page in pages) page.picture!], _app.cache)
          : await putTogether([for (final page in pages) PhotoPart(page.photo, page.picture!)], _app.cache);
      final file = await _app.phone.publish(made.path, safeName(_name), folder: 'Scans');
      unawaited(_app.phone.tick('done'));
      if (mounted) Navigator.of(context).pop(file);
    } on Exception {
      if (mounted) {
        setState(() {
          _saving = false;
          _problem = 'The scan could not be saved. Check if the phone has space left, then save again.';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final c = DailyLook.of(context);
    final ready = pages.every((p) => p.picture != null);
    final many = pages.length > 1;
    return Scaffold(
      appBar: AppBar(
        leading: IconAction(icon: Icons.arrow_back, name: 'Back to the camera', onPressed: () => Navigator.of(context).pop()),
        titleSpacing: 0,
        title: Semantics(
          button: true,
          child: InkWell(
            borderRadius: BorderRadius.circular(12),
            onTap: _rename,
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 48),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                Flexible(child: Text(_name, style: text.titleMedium, maxLines: 1, overflow: TextOverflow.ellipsis)),
                const SizedBox(width: 8),
                Icon(Icons.edit_outlined, size: 20, color: c.inkSoft, semanticLabel: 'Change the name'),
              ]),
            ),
          ),
        ),
      ),
      body: Column(children: [
        if (_problem != null) Padding(padding: const EdgeInsets.fromLTRB(16, 4, 16, 8), child: Notice(_problem!, isProblem: true)),
        Expanded(
          child: PageView.builder(
            controller: _turn,
            itemCount: pages.length,
            onPageChanged: (at) => setState(() => _at = at),
            itemBuilder: (context, i) => _PageView(pages[i], i + 1, onTry: () => _again(pages[i])),
          ),
        ),
        const SizedBox(height: 8),
        Text(
          widget.card
              ? (_at == 0 ? 'Front. Both sides come on one A4 page' : 'Back. Both sides come on one A4 page')
              : pageOf(_at + 1, pages.length),
          style: text.bodySmall,
        ),
        if (page.unsure)
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 2, 20, 0),
            child: Text(page.corners == null ? 'No paper edge was found, so this is the whole photo.' : 'Look at the edges of this page, they were hard to see.',
                textAlign: TextAlign.center, style: text.bodyMedium!.copyWith(fontWeight: FontWeight.w600)),
          ),
        const SizedBox(height: 10),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Row(children: [
            for (final MapEntry(:key, :value) in _looks.entries)
              Padding(
                padding: const EdgeInsets.only(right: 8),
                child: ChoiceRow(options: {key: value}, picked: page.look, onPicked: (look) {
                  if (look == page.look) return;
                  page.look = look;
                  _again(page);
                }),
              ),
            if (many && pages.any((p) => p.look != page.look))
              TextButton(
                onPressed: () {
                  for (final other in pages.where((p) => p.look != page.look)) {
                    other.look = page.look;
                    _again(other);
                  }
                },
                child: const Text('All pages like this'),
              ),
          ]),
        ),
        const SizedBox(height: 6),
        ToolRow([
          Tool(Icons.crop, 'Edges', _edges),
          Tool(Icons.rotate_right, 'Turn', () {
            page.turns = (page.turns + 1) % 4;
            _again(page);
          }),
          Tool(Icons.replay, 'Retake', () => Navigator.of(context).pop(_at)),
          if (!widget.card)
            Tool(Icons.badge_outlined, 'Card', () {
              page.card = !page.card;
              _again(page);
            }, on: page.card),
          if (many && !widget.card) Tool(Icons.swap_vert, 'Order', _reorder),
          if (many) Tool(Icons.delete_outline, 'Delete', _delete),
        ]),
      ]),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
          child: Row(children: [
            if (!widget.card || !many) ...[
              Expanded(
                child: SideButton(widget.card ? 'Scan the back' : 'Add page', icon: Icons.add_a_photo_outlined, onPressed: _saving ? null : () => Navigator.of(context).pop()),
              ),
              const SizedBox(width: 12),
            ],
            Expanded(
              child: MainButton(
                _saving ? 'Saving' : (widget.card ? 'Save the card as PDF' : (many ? 'Save ${pages.length} pages' : 'Save as PDF')),
                onPressed: ready && !_saving ? _save : null,
              ),
            ),
          ]),
        ),
      ),
    );
  }
}

class _PageView extends StatelessWidget {
  const _PageView(this.page, this.number, {required this.onTry});

  final ScanPage page;
  final int number;
  final VoidCallback onTry;

  @override
  Widget build(BuildContext context) {
    final picture = page.picture;
    final Widget child;
    if (page.failed) {
      child = Notice('This page could not be made.', isProblem: true, action: 'Try again', onAction: onTry);
    } else if (picture == null) {
      child = Semantics(liveRegion: true, label: 'Making page $number', child: const SizedBox.square(dimension: 40, child: CircularProgressIndicator()));
    } else {
      child = AspectRatio(
        aspectRatio: picture.width / picture.height,
        child: DecoratedBox(
          decoration: const BoxDecoration(boxShadow: [BoxShadow(color: Color(0x33000000), blurRadius: 14, offset: Offset(0, 4))]),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(4),
            child: InteractiveViewer(
              maxScale: 6,
              child: Image.file(File(picture.path), fit: BoxFit.fill, cacheWidth: 1400, gaplessPlayback: true, semanticLabel: 'Page $number'),
            ),
          ),
        ),
      );
    }
    return Padding(padding: const EdgeInsets.fromLTRB(8, 10, 8, 6), child: Center(child: child));
  }
}

/// Moves the four corners of the paper, with the finger or with the buttons.
class EdgesScreen extends StatefulWidget {
  const EdgesScreen(this.photo, this.corners, {super.key});

  final ScanPhoto photo;
  final List<double>? corners;

  @override
  State<EdgesScreen> createState() => _EdgesScreenState();
}

const _whole = [0.0, 0.0, 1.0, 0.0, 1.0, 1.0, 0.0, 1.0];
const _cornerNames = ['Top left', 'Top right', 'Bottom right', 'Bottom left'];

class _EdgesScreenState extends State<EdgesScreen> {
  late final _at = [...widget.corners ?? const [0.06, 0.06, 0.94, 0.06, 0.94, 0.94, 0.06, 0.94]];
  int _corner = 0;
  bool _dragging = false;

  void _move(double dx, double dy) => setState(() {
        _at[2 * _corner] = (_at[2 * _corner] + dx).clamp(0.0, 1.0);
        _at[2 * _corner + 1] = (_at[2 * _corner + 1] + dy).clamp(0.0, 1.0);
      });

  void _grab(Offset place, Size size) {
    var best = double.infinity;
    for (var i = 0; i < 4; i++) {
      final far = (Offset(_at[2 * i] * size.width, _at[2 * i + 1] * size.height) - place).distance;
      if (far < best) {
        best = far;
        _corner = i;
      }
    }
    setState(() => _dragging = true);
  }

  @override
  Widget build(BuildContext context) {
    const step = 0.004;
    final photo = widget.photo;
    return Scaffold(
      appBar: AppBar(
        leading: IconAction(icon: Icons.close, name: 'Leave the edges as they were', onPressed: () => Navigator.of(context).pop()),
        title: const Text('Edges of the paper'),
      ),
      body: Column(children: [
        Expanded(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(28, 16, 28, 12),
            child: Center(
              child: AspectRatio(
                aspectRatio: photo.width / photo.height,
                child: LayoutBuilder(builder: (context, box) {
                  final size = box.biggest;
                  final place = Offset(_at[2 * _corner] * size.width, _at[2 * _corner + 1] * size.height);
                  final right = place.dx < size.width / 2;
                  return GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    excludeFromSemantics: true,
                    onPanDown: (d) => _grab(d.localPosition, size),
                    onPanUpdate: (d) => _move(d.delta.dx / size.width, d.delta.dy / size.height),
                    onPanEnd: (_) => setState(() => _dragging = false),
                    onPanCancel: () => setState(() => _dragging = false),
                    child: Stack(clipBehavior: Clip.none, fit: StackFit.expand, children: [
                      Image.file(File(photo.path), fit: BoxFit.fill, cacheWidth: 1200, semanticLabel: 'The photo'),
                      CustomPaint(painter: _EdgePainter(_at, _corner)),
                      if (_dragging)
                        Positioned(
                          left: right ? null : 8,
                          right: right ? 8 : null,
                          top: 8,
                          child: _Magnifier(File(photo.path), size, place),
                        ),
                    ]),
                  );
                }),
              ),
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Column(children: [
            Text('Drag a corner, or choose one and move it with the arrows.', textAlign: TextAlign.center, style: Theme.of(context).textTheme.bodySmall),
            const SizedBox(height: 8),
            Row(mainAxisAlignment: MainAxisAlignment.center, children: [
              Flexible(
                child: TextButton(
                  onPressed: () => setState(() => _corner = (_corner + 1) % 4),
                  child: Text(_cornerNames[_corner], semanticsLabel: '${_cornerNames[_corner]} corner is chosen. Next corner'),
                ),
              ),
              IconAction(icon: Icons.arrow_back, name: 'Move left', onPressed: () => _move(-step, 0)),
              IconAction(icon: Icons.arrow_upward, name: 'Move up', onPressed: () => _move(0, -step)),
              IconAction(icon: Icons.arrow_downward, name: 'Move down', onPressed: () => _move(0, step)),
              IconAction(icon: Icons.arrow_forward, name: 'Move right', onPressed: () => _move(step, 0)),
            ]),
          ]),
        ),
      ]),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
          child: Row(children: [
            Expanded(child: SideButton('Whole photo', onPressed: () => setState(() => _at.setAll(0, _whole)))),
            const SizedBox(width: 12),
            Expanded(child: MainButton('Use edges', onPressed: () => Navigator.of(context).pop(_at))),
          ]),
        ),
      ),
    );
  }
}

class _EdgePainter extends CustomPainter {
  _EdgePainter(List<double> at, this.corner) : at = [...at];

  final List<double> at;
  final int corner;

  @override
  void paint(Canvas canvas, Size size) {
    final points = [for (var i = 0; i < 4; i++) Offset(at[2 * i] * size.width, at[2 * i + 1] * size.height)];
    final paper = Path()..addPolygon(points, true);
    canvas.drawPath(Path.combine(PathOperation.difference, Path()..addRect(Offset.zero & size), paper), Paint()..color = const Color(0x8C000000));
    final line = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3
      ..color = const Color(0xFFFFDD33);
    canvas
      ..drawPath(paper, Paint()..style = PaintingStyle.stroke..strokeWidth = 5..color = const Color(0x99000000))
      ..drawPath(paper, line);
    for (final (i, point) in points.indexed) {
      canvas
        ..drawCircle(point, 14, _ring(6, const Color(0xFF16181A)))
        ..drawCircle(point, 14, _ring(3, i == corner ? const Color(0xFFFFDD33) : const Color(0xFFFFFFFF)));
    }
  }

  /// Open in the middle, so the corner of the paper can be seen.
  static Paint _ring(double width, Color color) => Paint()
    ..style = PaintingStyle.stroke
    ..strokeWidth = width
    ..color = color;

  @override
  bool shouldRepaint(_EdgePainter old) => true;
}

/// Shows what is under the finger, three times as large.
class _Magnifier extends StatelessWidget {
  const _Magnifier(this.file, this.size, this.place);

  final File file;
  final Size size;
  final Offset place;

  @override
  Widget build(BuildContext context) {
    const side = 118.0, zoom = 3.0;
    return Container(
      width: side,
      height: side,
      decoration: BoxDecoration(shape: BoxShape.circle, color: const Color(0xFF16181A), border: Border.all(color: const Color(0xFFFFFFFF), width: 3)),
      clipBehavior: Clip.antiAlias,
      child: Stack(clipBehavior: Clip.hardEdge, children: [
        Positioned(
          left: side / 2 - 3 - place.dx * zoom,
          top: side / 2 - 3 - place.dy * zoom,
          width: size.width * zoom,
          height: size.height * zoom,
          child: Image.file(file, fit: BoxFit.fill, cacheWidth: 1200),
        ),
        const Center(child: Icon(Icons.add, color: Color(0xFFFFDD33), size: 30)),
      ]),
    );
  }
}
