import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:daily_kit/daily_kit.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'clock.dart';
import 'look.dart';
import 'parts.dart';
import 'phone.dart';
import 'run.dart';
import 'scan_pages.dart';

/// The camera. It shows which paper or card it sees. The person takes the photo, and the pages go to [PagesScreen].
class ScanScreen extends StatefulWidget {
  const ScanScreen({this.card, super.key});

  /// An ID card: front and back come on one sheet. Null begins with what was scanned last.
  final bool? card;

  @override
  State<ScanScreen> createState() => _ScanScreenState();
}

enum _Eye { asking, open, closed, missing }

class _ScanScreenState extends State<ScanScreen> with SingleTickerProviderStateMixin {
  late final _app = App.of(context);
  late final _move = AnimationController(vsync: this, duration: const Duration(milliseconds: 110));
  MethodChannel? _camera;
  _Eye _eye = _Eye.asking;
  late bool _card = widget.card ?? _app.shelf.settings.lastWasCard;
  bool _light = false;
  bool _taking = false;
  bool _away = false;
  bool _started = false;

  final _pages = <ScanPage>[];

  /// The page that is taken again.
  int? _again;

  List<double>? _seen, _from, _to;
  double _sure = 0;

  /// How sure the finder has to be. On test photos a card was right every time above 0.7, paper above 0.8.
  double _need = 0.8;
  bool _isCard = false;
  bool _dark = false;

  /// The frame for a card: nearly as wide as the picture, in the middle. The picture is three wide and four high.
  static const _frame = [0.05, _top0, 0.95, _top0, 0.95, 1 - _top0, 0.05, 1 - _top0];
  static const _top0 = 0.5 - 0.9 * 0.75 / 1.5858 / 2;
  String _hint = '', _next = '';
  DateTime _nextSince = DateTime(0);


  @override
  void initState() {
    super.initState();
    unawaited(SystemChrome.setPreferredOrientations([DeviceOrientation.portraitUp]));
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _hint = _words;
      _app.shelf.settings.lastWasCard = _card;
      _allow();
    });
  }

  @override
  void dispose() {
    unawaited(SystemChrome.setPreferredOrientations([]));
    _camera?.setMethodCallHandler(null);
    _move.dispose();
    super.dispose();
  }

  Future<void> _allow() async {
    final yes = await _app.phone.cameraAllowed();
    if (mounted) setState(() => _eye = yes ? _Eye.open : _Eye.closed);
  }

  // What the camera sees

  void _made(int id) {
    clockStart('camera');
    _started = false;
    _camera = MethodChannel('paperden/camera$id')
      ..setMethodCallHandler((call) async {
        if (!mounted) return;
        if (call.method == 'ready') {
          clockEnd('camera');
          unawaited(_camera?.invokeMethod<void>('card', _card ? _frame : null));
          setState(() {
            _started = true;
            _hint = _words;
          });
        }
        if (call.method == 'noCamera') setState(() => _eye = _Eye.missing);
        if (call.method == 'paper') _paper((call.arguments as List?)?.cast<double>());
      });
  }

  static double _area(List<double> c) {
    var twice = 0.0;
    for (var i = 0; i < 4; i++) {
      final j = (i + 1) % 4;
      twice += c[2 * i] * c[2 * j + 1] - c[2 * j] * c[2 * i + 1];
    }
    return twice.abs() / 2;
  }

  void _paper(List<double>? found) {
    if (_taking || _away) return;
    final now = DateTime.now();
    // Eight coordinates, how sure, 1 for a card, and last how bright the picture is. Without paper only the brightness.
    final seen = found != null && found.length > 9;
    final corners = seen ? found.sublist(0, 8) : null;
    _sure = seen ? found[8] : 0;
    _isCard = seen && found[9] > 0;
    _need = _isCard ? 0.7 : 0.8;
    _dark = found != null && found.last < 55;
    if (corners == null) {
      _seen = _from = _to = null;
    } else {
      _from = _shown ?? corners;
      _to = corners;
      _seen = corners;
      _move.forward(from: 0);
    }
    if (_words != _next) {
      _next = _words;
      _nextSince = now;
    }
    if (_next != _hint && now.difference(_nextSince) > const Duration(milliseconds: 250)) _hint = _next;
    setState(() {});
  }

  bool get _big => _seen != null && _area(_seen!) > (_card ? 0.2 : (_isCard ? 0.16 : 0.14));

  List<double>? get _shown {
    if (_from == null || _to == null) return _to;
    final t = Curves.easeOut.transform(_move.value);
    return [for (var i = 0; i < 8; i++) _from![i] + (_to![i] - _from![i]) * t];
  }

  String get _words {
    if (!_started) return 'The camera starts';
    if (_dark && !_light) return 'It is dark. Use the light above';
    final paper = _card ? 'card' : 'paper';
    if (_seen == null || _sure < 0.35) {
      if (_card) return _pages.isEmpty ? 'Fit the front into the frame' : 'Fit the back into the frame';
      return 'Point at the paper';
    }
    if (!_big) return 'Go closer';
    if (_sure <= _need) return 'Show the whole $paper';
    return _card || _isCard ? 'Card seen. Take the photo' : 'Paper seen. Take the photo';
  }

  // Taking

  Future<void> _take() async {
    if (_taking || _camera == null) return;
    setState(() => _taking = true);
    clockStart('photo');
    try {
      final map = await _camera!.invokeMapMethod<Object?, Object?>('take', _sure > _need ? _seen : null);
      clockEnd('photo');
      unawaited(_app.phone.tick('photo'));
      if (!mounted) return;
      _add(ScanPhoto.from(map!));
    } on PlatformException {
      if (mounted) showUndo(context, 'The photo did not work. Try once more.', above: 150);
    }
    if (!mounted) return;
    setState(() => _taking = false);
    if (_again != null || _card && _pages.length >= 2) {
      _again = null;
      await _review(at: _last);
    }
  }

  int _last = 0;

  void _add(ScanPhoto photo) {
    final page = ScanPage(photo, look: _pages.lastOrNull?.look ?? 1, card: _card);
    setState(() {
      if (_again case final at? when at < _pages.length) {
        _pages[at] = page;
        _last = at;
      } else {
        _pages.add(page);
        _last = _pages.length - 1;
      }
    });
    clockStart('page');
    unawaited(page.finish(_app.phone).then((_) {
      clockEnd('page');
      if (mounted) setState(() {});
    }));
  }

  Future<void> _photos() async {
    final List<ScanPhoto> photos;
    try {
      photos = await _app.phone.pickPhotos(card: _card);
    } on PlatformException {
      if (mounted) showUndo(context, 'That photo could not be read.', above: 150);
      return;
    }
    if (photos.isEmpty || !mounted) return;
    for (final photo in _card ? photos.take(2 - min(2, _pages.length)) : photos) {
      _add(photo);
    }
    await _review(at: _last);
  }

  Future<void> _review({int at = 0}) async {
    setState(() => _away = true);
    final end = await goTo<Object>(context, PagesScreen(pages: _pages, card: _card, at: at));
    if (!mounted) return;
    if (end is DocFile) return Navigator.of(context).pop(end);
    setState(() {
      _away = false;
      _again = end is int ? end : null;
      _seen = _from = _to = null;
      _light = false;
    });
  }

  Future<void> _close() async {
    if (_pages.isNotEmpty) {
      final yes = await askFirst(context,
          title: _pages.length == 1 ? 'Throw this page away?' : 'Throw ${_pages.length} pages away?', body: 'They are not saved yet.', action: 'Throw away', keep: 'Keep');
      if (!yes) return;
    }
    if (mounted) Navigator.of(context).pop();
  }

  // The screen

  @override
  Widget build(BuildContext context) => Theme(
        data: dailyTheme(paperdenDark),
        child: AnnotatedRegion<SystemUiOverlayStyle>(
          value: SystemUiOverlayStyle.light,
          child: PopScope(
            canPop: _pages.isEmpty,
            onPopInvokedWithResult: (gone, _) {
              if (!gone) _close();
            },
            child: Scaffold(
              backgroundColor: const Color(0xFF0C0E10),
              body: Builder(
                builder: (context) => SafeArea(
                  child: Column(children: [
                    _top(context),
                    Expanded(
                      child: switch (_eye) {
                        _Eye.asking => const SizedBox(),
                        _Eye.open => _view(context),
                        _Eye.closed => _problem('Paperden needs the camera to scan paper. The photos stay on this phone.', 'Allow the camera', () async {
                            await _allow();
                            if (_eye == _Eye.closed) await _app.phone.appSettings();
                          }),
                        _Eye.missing => _problem('The camera cannot be used now. Another app may be using it.', 'Try again', () {
                            setState(() => _eye = _Eye.asking);
                            _allow();
                          }),
                      },
                    ),
                    _buttons(context),
                  ]),
                ),
              ),
            ),
          ),
        ),
      );

  Widget _problem(String words, String action, VoidCallback run) =>
      Center(child: Padding(padding: const EdgeInsets.all(20), child: Notice(words, action: action, onAction: run)));

  Widget _top(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(4, 6, 4, 8),
        child: Row(children: [
          IconAction(icon: Icons.close, name: 'Close the camera', onPressed: _close),
          Expanded(
            child: Center(
              child: _pages.isEmpty
                  ? ChoiceRow(
                      options: const {false: 'Paper', true: 'ID card'},
                      picked: _card,
                      onPicked: (card) {
                        setState(() => _card = card);
                        _app.shelf
                          ..settings.lastWasCard = card
                          ..saveSoon();
                        _camera?.invokeMethod<void>('card', card ? _frame : null);
                      },
                    )
                  : Text(_card ? 'ID card' : (_pages.length == 1 ? '1 page' : '${_pages.length} pages'), style: Theme.of(context).textTheme.titleMedium),
            ),
          ),
          Semantics(
            toggled: _light,
            child: IconAction(
              icon: _light ? Icons.flashlight_on : Icons.flashlight_off_outlined,
              name: 'Light',
              onPressed: _eye != _Eye.open
                  ? null
                  : () {
                      setState(() => _light = !_light);
                      _camera?.invokeMethod<void>('torch', _light);
                    },
            ),
          ),
        ]),
      );

  Widget _view(BuildContext context) => Center(
        child: AspectRatio(
          aspectRatio: 3 / 4,
          child: ClipRRect(
            borderRadius: BorderRadius.circular(18),
            child: Stack(fit: StackFit.expand, children: [
              const ColoredBox(color: Color(0xFF1A1D20)),
              if (!_away)
                AndroidView(viewType: 'paperden/camera', creationParamsCodec: const StandardMessageCodec(), onPlatformViewCreated: _made),
              GestureDetector(
                behavior: HitTestBehavior.opaque,
                excludeFromSemantics: true,
                onTapUp: (tap) {
                  final box = context.findRenderObject()! as RenderBox;
                  final width = box.size.width;
                  _camera?.invokeMethod<void>('focus', {
                    'x': (tap.localPosition.dx / width).clamp(0.0, 1.0),
                    'y': (tap.localPosition.dy / (width * 4 / 3)).clamp(0.0, 1.0),
                  });
                },
                child: AnimatedBuilder(animation: _move, builder: (_, _) => CustomPaint(painter: _Outline(_shown, sure: _sure > _need && _big, frame: _card ? _frame : null))),
              ),
              if (_taking) const ColoredBox(color: Color(0x66FFFFFF)),
              Align(
                alignment: const Alignment(0, 0.94),
                child: Container(
                  margin: const EdgeInsets.symmetric(horizontal: 16),
                  padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
                  decoration: BoxDecoration(color: const Color(0xD9101214), borderRadius: BorderRadius.circular(22)),
                  child: Semantics(
                    liveRegion: true,
                    child: Text(_taking ? 'Taking the photo' : _hint,
                        textAlign: TextAlign.center, style: Theme.of(context).textTheme.titleMedium!.copyWith(color: Colors.white)),
                  ),
                ),
              ),
            ]),
          ),
        ),
      );

  Widget _buttons(BuildContext context) {
    final c = DailyLook.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 12),
      child: Row(crossAxisAlignment: CrossAxisAlignment.center, children: [
        Expanded(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            _Side(Icons.photo_library_outlined, 'Photos', _photos),
          ]),
        ),
        Semantics(
          button: true,
          enabled: _eye == _Eye.open && !_taking,
          label: 'Take the photo',
          onTap: _take,
          child: ExcludeSemantics(
            child: GestureDetector(
              onTap: _eye == _Eye.open ? _take : null,
              child: SizedBox.square(
                dimension: 80,
                child: DecoratedBox(
                  decoration: BoxDecoration(shape: BoxShape.circle, border: Border.all(color: Colors.white, width: 4)),
                  child: Padding(
                    padding: const EdgeInsets.all(6),
                    child: AnimatedScale(
                      duration: motion(context, 100),
                      scale: _taking ? 0.85 : 1,
                      child: DecoratedBox(decoration: BoxDecoration(shape: BoxShape.circle, color: _sure > _need && _big ? c.mark : Colors.white)),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
        Expanded(
          child: _pages.isEmpty
              ? const SizedBox()
              : _Stack(_pages, onTap: () => _review(at: _pages.length - 1)),
        ),
      ]),
    );
  }
}

class _Side extends StatelessWidget {
  const _Side(this.icon, this.name, this.onTap);

  final IconData icon;
  final String name;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => ToolRow([Tool(icon, name, onTap)]);
}

/// The last page with the way on.
class _Stack extends StatelessWidget {
  const _Stack(this.pages, {required this.onTap});

  final List<ScanPage> pages;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = DailyLook.of(context);
    final picture = pages.last.picture;
    return Semantics(
      button: true,
      label: pages.length == 1 ? 'Done, look at 1 page' : 'Done, look at ${pages.length} pages',
      onTap: onTap,
      child: ExcludeSemantics(
        child: InkWell(
          borderRadius: BorderRadius.circular(14),
          onTap: onTap,
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Container(
              width: 46,
              height: 58,
              decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(6), border: Border.all(color: Colors.white, width: 2)),
              clipBehavior: Clip.antiAlias,
              child: picture == null
                  ? const Center(child: SizedBox.square(dimension: 20, child: CircularProgressIndicator(strokeWidth: 3, color: Color(0xFF16181A))))
                  : Image.file(File(picture.path), fit: BoxFit.cover, cacheWidth: 140, gaplessPlayback: true),
            ),
            const SizedBox(height: 4),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 5),
              decoration: BoxDecoration(color: c.mark, borderRadius: BorderRadius.circular(12)),
              child: Text('Done', style: Theme.of(context).textTheme.labelLarge!.copyWith(color: c.onMark)),
            ),
          ]),
        ),
      ),
    );
  }
}

class _Outline extends CustomPainter {
  const _Outline(this.corners, {required this.sure, this.frame});

  final List<double>? corners;
  final bool sure;

  /// Where a card should lie.
  final List<double>? frame;

  @override
  void paint(Canvas canvas, Size size) {
    if (frame case final f?) {
      final hole = RRect.fromLTRBR(f[0] * size.width, f[1] * size.height, f[4] * size.width, f[5] * size.height, Radius.circular(size.width * 0.9 * 0.037));
      canvas
        ..drawPath(Path()..fillType = PathFillType.evenOdd..addRect(Offset.zero & size)..addRRect(hole), Paint()..color = const Color(0x8C000000))
        ..drawRRect(hole, Paint()..style = PaintingStyle.stroke..strokeWidth = 3..color = sure ? const Color(0xFFFFDD33) : const Color(0xFFFFFFFF));
    }
    final c = corners;
    if (c == null) return;
    final path = Path()..addPolygon([for (var i = 0; i < 4; i++) Offset(c[2 * i] * size.width, c[2 * i + 1] * size.height)], true);
    if (sure) canvas.drawPath(path, Paint()..color = const Color(0x33FFDD33));
    canvas
      ..drawPath(
          path,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeJoin = StrokeJoin.round
            ..strokeWidth = sure ? 7 : 4
            ..color = const Color(0x99000000))
      ..drawPath(
          path,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeJoin = StrokeJoin.round
            ..strokeWidth = sure ? 4 : 2
            ..color = sure ? const Color(0xFFFFDD33) : const Color(0xFFFFFFFF));
  }

  @override
  bool shouldRepaint(_Outline old) => true;
}
