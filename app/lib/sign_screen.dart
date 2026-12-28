import 'dart:async';
import 'dart:math';

import 'package:daily_kit/daily_kit.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pdfrx/pdfrx.dart';

import 'look.dart';
import 'make.dart';
import 'parts.dart';
import 'phone.dart';
import 'run.dart';
import 'sign.dart';

/// The blue of a real pen, so a signature does not look like print.
const _pen = Color(0xFF10206B);

/// Puts your signature and the date on a page and saves a copy.
class SignScreen extends StatefulWidget {
  const SignScreen(this.file, {this.page, this.password, super.key});

  final DocFile file;

  /// Where to begin. Papers are signed at the end, so without it the last page is shown.
  final int? page;
  final String? password;

  @override
  State<SignScreen> createState() => _SignScreenState();
}

class _SignScreenState extends State<SignScreen> {
  late final _app = App.of(context);
  PdfDocument? _document;
  String? _problem;
  int _page = 1;
  final _placed = <Placed>[];
  Placed? _chosen;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _open());
  }

  @override
  void dispose() {
    _document?.dispose();
    super.dispose();
  }

  Future<void> _open() async {
    try {
      final document = await PdfDocument.openFile(widget.file.path, passwordProvider: widget.password == null ? null : () => widget.password);
      if (!mounted) return await document.dispose();
      setState(() {
        _document = document;
        _page = (widget.page ?? document.pages.length).clamp(1, document.pages.length);
      });
    } on Exception {
      if (mounted) setState(() => _problem = 'This PDF is locked or damaged, so it cannot be signed.');
      return;
    }
    if (_app.shelf.settings.signature != null) await _sign();
  }

  Future<void> _sign({bool redraw = false}) async {
    var mine = _app.shelf.settings.signature;
    if (mine == null || redraw) {
      final drawn = await goTo<Signature>(context, const DrawScreen());
      if (drawn == null || !mounted) return;
      mine = _app.shelf.settings.signature = drawn;
      await _app.shelf.save();
      _placed.removeWhere((p) => p.page == _page && p == _chosen);
    }
    _put(mine, 0.36);
  }

  void _date() {
    final now = DateTime.now();
    String two(int n) => '$n'.padLeft(2, '0');
    _put(Signature.numbers('${two(now.day)}/${two(now.month)}/${now.year}'), 0.2);
  }

  double get _shape {
    final page = _document!.pages[_page - 1];
    return page.width / page.height;
  }

  void _put(Signature what, double width) {
    final height = width * what.height * _shape;
    final others = _placed.where((p) => p.page == _page).length;
    final x = others.isOdd ? 0.12 : 0.55, y = 0.78.clamp(0.0, 1 - height).toDouble();
    final thing = Placed(_page, Rect.fromLTWH(x.clamp(0, 1 - width), y, width, height), what);
    setState(() {
      _placed.add(thing);
      _chosen = thing;
    });
  }

  void _moveTo(Placed thing, Offset topLeft) {
    final box = thing.box;
    setState(() => thing.box = Rect.fromLTWH(
        topLeft.dx.clamp(0.0, max(0.0, 1 - box.width)), topLeft.dy.clamp(0.0, max(0.0, 1 - box.height)), box.width, box.height));
  }

  void _size(Placed thing, double factor) {
    final width = (thing.box.width * factor).clamp(0.06, 0.95);
    final height = width * thing.signature.height * _shape;
    final centre = thing.box.center;
    thing.box = Rect.fromLTWH(0, 0, width, height);
    _moveTo(thing, centre - Offset(width / 2, height / 2));
  }

  Future<void> _save() async {
    setState(() => _saving = true);
    final made = await runTool(context, 'Signing ${widget.file.title}', (_) async {
      final out = await writeOnto(widget.file.path, _placed, _app.cache, password: widget.password);
      return _app.phone.publish(out.path, safeName('${widget.file.title} signed'));
    });
    if (!mounted) return;
    setState(() => _saving = false);
    if (made != null) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final document = _document;
    final here = _placed.where((p) => p.page == _page).toList();
    final chosen = here.contains(_chosen) ? _chosen : null;
    return Scaffold(
      appBar: AppBar(
        leading: IconAction(icon: Icons.arrow_back, name: 'Back', onPressed: () => Navigator.of(context).pop()),
        title: const Text('Sign'),
        actions: [
          if (_app.shelf.settings.signature != null) TextButton(onPressed: () => _sign(redraw: true), child: const Text('Draw a new one')),
          const SizedBox(width: 4),
        ],
      ),
      body: _problem != null
          ? Padding(padding: const EdgeInsets.all(16), child: Notice(_problem!, isProblem: true))
          : document == null
              ? const SizedBox()
              : Column(children: [
                  Expanded(child: Padding(padding: const EdgeInsets.fromLTRB(16, 8, 16, 8), child: Center(child: _sheet(document, here, chosen)))),
                  if (document.pages.length > 1)
                    Row(children: [
                      IconAction(icon: Icons.chevron_left, name: 'Page before', onPressed: _page > 1 ? () => setState(() => _page--) : null),
                      Expanded(child: Text(pageOf(_page, document.pages.length), textAlign: TextAlign.center)),
                      IconAction(icon: Icons.chevron_right, name: 'Next page', onPressed: _page < document.pages.length ? () => setState(() => _page++) : null),
                    ]),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 20),
                    child: Text(chosen == null ? 'Add your signature or the date to this page.' : 'Drag the ${chosen.signature == _app.shelf.settings.signature ? 'signature' : 'date'}, or tap where it should go.', textAlign: TextAlign.center, style: Theme.of(context).textTheme.bodySmall),
                  ),
                  ToolRow([
                    Tool(Icons.draw_outlined, 'Signature', _sign),
                    Tool(Icons.event_outlined, 'Date', _date),
                    Tool(Icons.remove_circle_outline, 'Smaller', chosen == null ? null : () => _size(chosen, 1 / 1.15)),
                    Tool(Icons.add_circle_outline, 'Bigger', chosen == null ? null : () => _size(chosen, 1.15)),
                    Tool(
                        Icons.delete_outline,
                        'Remove',
                        chosen == null
                            ? null
                            : () => setState(() {
                                  _placed.remove(chosen);
                                  _chosen = _placed.where((p) => p.page == _page).lastOrNull;
                                })),
                  ]),
                ]),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
          child: MainButton('Save a signed copy', onPressed: _placed.isEmpty || _saving ? null : _save),
        ),
      ),
    );
  }

  Widget _sheet(PdfDocument document, List<Placed> here, Placed? chosen) => AspectRatio(
        aspectRatio: _shape,
        child: LayoutBuilder(builder: (context, box) {
          final size = box.biggest;
          Offset part(Offset place) => Offset(place.dx / size.width, place.dy / size.height);
          return GestureDetector(
            behavior: HitTestBehavior.opaque,
            excludeFromSemantics: true,
            onPanDown: (d) {
              final at = part(d.localPosition);
              final hit = here.where((p) => p.box.inflate(0.03).contains(at)).lastOrNull;
              if (hit != null) setState(() => _chosen = hit);
            },
            onPanUpdate: (d) {
              if (chosen != null) _moveTo(chosen, chosen.box.topLeft + part(d.delta));
            },
            onTapUp: (d) {
              final at = part(d.localPosition);
              if (chosen == null || here.any((p) => p.box.inflate(0.03).contains(at))) return;
              _moveTo(chosen, at - Offset(chosen.box.width / 2, chosen.box.height / 2));
            },
            child: Stack(fit: StackFit.expand, children: [
              DecoratedBox(
                decoration: const BoxDecoration(color: Colors.white, boxShadow: [BoxShadow(color: Color(0x33000000), blurRadius: 12, offset: Offset(0, 3))]),
                child: PdfPageView(document: document, pageNumber: _page, decoration: const BoxDecoration(color: Colors.white)),
              ),
              CustomPaint(painter: _Things([for (final p in here) (p.box, p.signature, p == chosen)])),
            ]),
          );
        }),
      );
}

class _Things extends CustomPainter {
  _Things(this.things);

  final List<(Rect, Signature, bool)> things;

  @override
  void paint(Canvas canvas, Size size) {
    for (final (part, what, chosen) in things) {
      final box = Rect.fromLTRB(part.left * size.width, part.top * size.height, part.right * size.width, part.bottom * size.height);
      if (chosen) {
        final frame = RRect.fromRectAndRadius(box.inflate(6), const Radius.circular(6));
        canvas
          ..drawRRect(frame, Paint()..color = const Color(0x40FFDD33))
          ..drawRRect(frame, Paint()..style = PaintingStyle.stroke..strokeWidth = 1.5..color = const Color(0xFF6E767B));
      }
      what.paint(canvas, box, _pen);
    }
  }

  @override
  bool shouldRepaint(_Things old) => true;
}

/// White paper to write your name on. It is kept, so it is drawn only once.
class DrawScreen extends StatefulWidget {
  const DrawScreen({super.key});

  @override
  State<DrawScreen> createState() => _DrawScreenState();
}

class _DrawScreenState extends State<DrawScreen> {
  final _strokes = <List<Offset>>[];

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(
          leading: IconAction(icon: Icons.arrow_back, name: 'Back', onPressed: () => Navigator.of(context).pop()),
          title: const Text('Your signature'),
        ),
        body: Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
          child: Column(children: [
            Text('Write your name with your finger. Paperden keeps it on this phone for the next time.', style: Theme.of(context).textTheme.bodyMedium),
            const SizedBox(height: 14),
            Expanded(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 340),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(18),
                  child: ColoredBox(
                    color: Colors.white,
                    child: Semantics(
                      label: 'Field for your signature',
                      child: Listener(
                        behavior: HitTestBehavior.opaque,
                        onPointerDown: (d) => setState(() => _strokes.add([d.localPosition])),
                        onPointerMove: (d) {
                          if ((_strokes.last.last - d.localPosition).distance > 2) setState(() => _strokes.last.add(d.localPosition));
                        },
                        child: CustomPaint(painter: _Ink(_strokes), size: Size.infinite),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ]),
        ),
        bottomNavigationBar: SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 12),
            child: Row(children: [
              Expanded(child: SideButton('Start again', onPressed: _strokes.isEmpty ? null : () => setState(_strokes.clear))),
              const SizedBox(width: 12),
              Expanded(
                child: MainButton('Use this', onPressed: Signature.fromDrawing(_strokes) == null ? null : () => Navigator.of(context).pop(Signature.fromDrawing(_strokes))),
              ),
            ]),
          ),
        ),
      );
}

class _Ink extends CustomPainter {
  _Ink(this.strokes);

  final List<List<Offset>> strokes;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawLine(Offset(24, size.height * 0.72), Offset(size.width - 24, size.height * 0.72), Paint()..color = const Color(0xFFC9CDC6)..strokeWidth = 1.5);
    final pen = Paint()
      ..color = _pen
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..strokeWidth = 3.6;
    for (final stroke in strokes) {
      final path = Path()..moveTo(stroke.first.dx, stroke.first.dy);
      if (stroke.length == 1) path.lineTo(stroke.first.dx + 0.1, stroke.first.dy);
      for (final (a, b, c) in Signature.curves(stroke)) {
        path.cubicTo(a.dx, a.dy, b.dx, b.dy, c.dx, c.dy);
      }
      canvas.drawPath(path, pen);
    }
  }

  @override
  bool shouldRepaint(_Ink old) => true;
}
