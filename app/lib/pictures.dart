import 'dart:io';
import 'dart:math';

import 'package:daily_kit/daily_kit.dart';
import 'package:material_ui/material_ui.dart';

import 'look.dart';
import 'parts.dart';
import 'phone.dart';

/// What happens to the paper in a tool.
enum Act { scan, card, toPdf, toWord, sign, smaller, join, takeOut }

const _paper = Color(0xFFF7F2E4), _fold = Color(0xFFD9D0BA), _line = Color(0xFFB8AF9A), _ink = Color(0xFF1B1916);
const _yellow = Color(0xFFFFD93B), _red = Color(0xFFDB4A35), _blue = Color(0xFF3B74D1), _green = Color(0xFF2B8A66);

/// A small drawing of paper for every tool. All of them are drawn with the same sheet.
class ActPicture extends StatelessWidget {
  const ActPicture(this.act, {this.size = 40, super.key});

  final Act act;
  final double size;

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
        child: CustomPaint(size: Size.square(size), painter: _ActPainter(act, DailyLook.of(context).isDark)),
      );
}

/// A sheet with its corner folded. The shadow gives it an edge on a light ground.
void _sheet(Canvas canvas, Rect r, {Color color = _paper, Color fold = _fold, bool shadow = true}) {
  final f = r.width * 0.28;
  const round = Radius.circular(2.4);
  final body = Path()
    ..moveTo(r.left + 2.4, r.top)
    ..lineTo(r.right - f, r.top)
    ..lineTo(r.right, r.top + f)
    ..lineTo(r.right, r.bottom - 2.4)
    ..arcToPoint(Offset(r.right - 2.4, r.bottom), radius: round)
    ..lineTo(r.left + 2.4, r.bottom)
    ..arcToPoint(Offset(r.left, r.bottom - 2.4), radius: round)
    ..lineTo(r.left, r.top + 2.4)
    ..arcToPoint(Offset(r.left + 2.4, r.top), radius: round)
    ..close();
  if (shadow) canvas.drawPath(body.shift(const Offset(0, 1.2)), Paint()..color = const Color(0x40000000)..maskFilter = const MaskFilter.blur(BlurStyle.normal, 1.4));
  canvas
    ..drawPath(body, Paint()..color = color)
    ..drawPath(
        Path()
          ..moveTo(r.right - f, r.top)
          ..lineTo(r.right - f, r.top + f - 1.2)
          ..arcToPoint(Offset(r.right - f + 1.2, r.top + f), radius: const Radius.circular(1.2), clockwise: false)
          ..lineTo(r.right, r.top + f)
          ..close(),
        Paint()..color = fold);
}

Paint _pen(Color color, double width) => Paint()
  ..color = color
  ..style = PaintingStyle.stroke
  ..strokeWidth = width
  ..strokeCap = StrokeCap.round
  ..strokeJoin = StrokeJoin.round;

void _lines(Canvas canvas, Rect r, List<double> parts, {Color color = _line, double from = 0.42, double step = 5.2}) {
  for (final (i, part) in parts.indexed) {
    final y = r.top + r.height * from + i * step;
    canvas.drawLine(Offset(r.left + 4, y), Offset(r.left + 4 + (r.width - 8) * part, y), _pen(color, 1.9));
  }
}

void _turned(Canvas canvas, Offset around, double degrees, VoidCallback draw) {
  canvas
    ..save()
    ..translate(around.dx, around.dy)
    ..rotate(degrees * pi / 180)
    ..translate(-around.dx, -around.dy);
  draw();
  canvas.restore();
}

class _ActPainter extends CustomPainter {
  const _ActPainter(this.act, this.dark);

  final Act act;
  final bool dark;

  @override
  void paint(Canvas canvas, Size size) {
    canvas
      ..save()
      ..scale(size.width / 48);
    switch (act) {
      case Act.scan:
        const r = Rect.fromLTRB(14, 10, 34, 38);
        _sheet(canvas, r);
        _lines(canvas, r, const [1, 0.8, 1]);
        final pen = _pen(_green, 3);
        for (final (x, y, dx, dy) in const [(7.0, 4.0, 1, 1), (41.0, 4.0, -1, 1), (41.0, 44.0, -1, -1), (7.0, 44.0, 1, -1)]) {
          canvas.drawPath(
              Path()
                ..moveTo(x, y + 8.0 * dy)
                ..lineTo(x, y + 2.5 * dy)
                ..quadraticBezierTo(x, y, x + 2.5 * dx, y)
                ..lineTo(x + 8.0 * dx, y),
              pen);
        }
      case Act.card:
        _turned(canvas, const Offset(24, 24), -6, () {
          final card = RRect.fromLTRBR(4, 11, 44, 37, const Radius.circular(4.5));
          canvas
            ..drawRRect(card.shift(const Offset(0, 1.4)), Paint()..color = const Color(0x40000000)..maskFilter = const MaskFilter.blur(BlurStyle.normal, 1.4))
            ..drawRRect(card, Paint()..color = _paper)
            ..save()
            ..clipRRect(RRect.fromLTRBR(8.5, 16, 20.5, 32, const Radius.circular(2.2)))
            ..drawColor(const Color(0xFFCFE6DA), BlendMode.srcOver)
            ..drawCircle(const Offset(14.5, 22), 3.3, Paint()..color = _green)
            ..drawCircle(const Offset(14.5, 32.6), 6, Paint()..color = _green)
            ..restore()
            ..drawLine(const Offset(25, 18.5), const Offset(39, 18.5), _pen(_ink, 2))
            ..drawLine(const Offset(25, 24), const Offset(37, 24), _pen(_line, 1.9))
            ..drawLine(const Offset(25, 29.5), const Offset(33, 29.5), _pen(_line, 1.9));
        });
      case Act.toPdf || Act.toWord:
        final toPdf = act == Act.toPdf;
        final from = toPdf ? _blue : _red, to = toPdf ? _red : _blue;
        _turned(canvas, const Offset(17, 20), -8, () {
          const r = Rect.fromLTRB(7, 6, 25, 31);
          _sheet(canvas, r, color: Color.lerp(from, _paper, 0.25)!, fold: Color.lerp(from, _ink, 0.25)!);
        });
        const r = Rect.fromLTRB(20, 15, 41, 44);
        _sheet(canvas, r);
        canvas.drawRRect(RRect.fromLTRBR(23.5, 24, 37.5, 31, const Radius.circular(1.8)), Paint()..color = to);
        _lines(canvas, r, const [1, 0.65], from: 0.69, step: 4.6);
      case Act.sign:
        const r = Rect.fromLTRB(9, 5, 34, 41);
        _sheet(canvas, r);
        _lines(canvas, r, const [0.55, 1], from: 0.32);
        canvas.drawPath(
            Path()
              ..moveTo(13, 33)
              ..cubicTo(15, 24, 18.5, 24, 17, 32)
              ..cubicTo(18.5, 28, 21, 27, 21.5, 31.5)
              ..cubicTo(23, 29, 25, 30, 26.5, 31),
            _pen(_blue, 2.2));
        _turned(canvas, const Offset(28, 31), 38, () {
          canvas
            ..drawRRect(RRect.fromLTRBR(25.6, 5, 30.4, 25, const Radius.circular(1.6)), Paint()..color = _yellow)
            ..drawRRect(RRect.fromLTRBR(25.6, 5, 30.4, 9, const Radius.circular(1.6)), Paint()..color = _red)
            ..drawPath(Path()..addPolygon(const [Offset(25.6, 25), Offset(30.4, 25), Offset(28, 31)], true), Paint()..color = const Color(0xFFE9D9B4))
            ..drawPath(Path()..addPolygon(const [Offset(27, 28.6), Offset(29, 28.6), Offset(28, 31)], true), Paint()..color = _ink);
        });
      case Act.smaller:
        canvas.drawRRect(RRect.fromLTRBR(7, 4, 37, 44, const Radius.circular(3)), Paint()..color = _paper.withValues(alpha: dark ? 0.16 : 0.9));
        if (!dark) canvas.drawRRect(RRect.fromLTRBR(7, 4, 37, 44, const Radius.circular(3)), _pen(_fold, 1.4));
        const r = Rect.fromLTRB(7, 21, 25, 44);
        _sheet(canvas, r);
        _lines(canvas, r, const [1, 0.6], from: 0.5, step: 4.6);
        canvas
          ..drawLine(const Offset(41, 8), const Offset(31, 18), _pen(_red, 2.8))
          ..drawPath(Path()..moveTo(31, 11)..lineTo(31, 18)..lineTo(38, 18), _pen(_red, 2.8));
      case Act.join:
        _turned(canvas, const Offset(17, 26), -9, () => _sheet(canvas, const Rect.fromLTRB(6, 9, 27, 39), color: const Color(0xFFE4DBC5), fold: const Color(0xFFC4B99F)));
        _turned(canvas, const Offset(30, 26), 7, () {
          const r = Rect.fromLTRB(19, 9, 41, 40);
          _sheet(canvas, r);
          _lines(canvas, r, const [1, 0.8, 1]);
        });
        canvas.drawPath(
            Path()
              ..moveTo(20, 13)
              ..lineTo(20, 6.5)
              ..arcToPoint(const Offset(27, 6.5), radius: const Radius.circular(3.5))
              ..lineTo(27, 17)
              ..arcToPoint(const Offset(22.4, 17), radius: const Radius.circular(2.3))
              ..lineTo(22.4, 9.5),
            _pen(_red, 2.1));
      case Act.takeOut:
        _sheet(canvas, const Rect.fromLTRB(6, 15, 27, 44), color: const Color(0xFFD3C9B1), fold: const Color(0xFFB9AE94));
        _sheet(canvas, const Rect.fromLTRB(9, 12, 30, 41), color: const Color(0xFFE4DBC5), fold: const Color(0xFFC4B99F), shadow: false);
        _turned(canvas, const Offset(32, 20), 10, () {
          const r = Rect.fromLTRB(21, 4, 42, 33);
          _sheet(canvas, r, color: _yellow, fold: const Color(0xFFD9B21C));
          _lines(canvas, r, const [1, 0.7, 1], color: const Color(0xFF8A6D00));
        });
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_ActPainter old) => old.act != act || old.dark != dark;
}

/// What is inside a file, as small as a sign. Until the picture is there, and for locked files, a drawn sheet.
class FileSign extends StatefulWidget {
  const FileSign(this.file, {this.pdf, super.key});

  final DocFile file;

  /// The pages of a Word file, when they are made.
  final String? pdf;

  @override
  State<FileSign> createState() => _FileSignState();
}

class _FileSignState extends State<FileSign> {
  Object? _picture;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _look());
  }

  @override
  void didUpdateWidget(FileSign old) {
    super.didUpdateWidget(old);
    if (old.file.path == widget.file.path && old.file.modified == widget.file.modified && old.pdf == widget.pdf) return;
    _picture = null;
    _look();
  }

  Future<void> _look() async {
    if (!mounted) return;
    final file = widget.file;
    bool still() => mounted && widget.file.path == file.path;
    final made = await App.of(context).pictures.sign(file, pdf: widget.pdf, wanted: still);
    if (made != null && still()) setState(() => _picture = made);
  }

  @override
  Widget build(BuildContext context) {
    final picture = _picture ?? App.of(context).pictures.signNow(widget.file);
    final kind = widget.file.isWord ? Kind.word : Kind.pdf;
    return ExcludeSemantics(
      child: SizedBox.fromSize(
        size: PagePictures.signSize,
        child: picture is! File
            ? Center(child: CustomPaint(size: const Size(32, 39), painter: _FilePainter(widget.file.isWord)))
            : DecoratedBox(
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(7),
                  border: Border.all(color: DailyLook.of(context).rule),
                  image: DecorationImage(image: FileImage(picture), fit: BoxFit.cover),
                ),
                // Red for PDF, blue for Word, as everywhere in Paperden.
                child: Align(
                  alignment: Alignment.bottomCenter,
                  child: Container(
                    height: 4,
                    margin: const EdgeInsets.symmetric(horizontal: 6),
                    decoration: BoxDecoration(color: kind.onLight, borderRadius: const BorderRadius.vertical(top: Radius.circular(3))),
                  ),
                ),
              ),
      ),
    );
  }
}

class _FilePainter extends CustomPainter {
  const _FilePainter(this.word);

  final bool word;

  @override
  void paint(Canvas canvas, Size size) {
    final r = Rect.fromLTWH(3, 1, size.width - 6, size.height - 3);
    _sheet(canvas, r);
    _lines(canvas, r, const [0.5, 1], from: 0.2, step: 5);
    final band = Rect.fromLTRB(0, r.bottom - 17, r.right - 3, r.bottom - 4);
    canvas.drawRRect(RRect.fromRectAndRadius(band, const Radius.circular(2.6)), Paint()..color = word ? Kind.word.onLight : Kind.pdf.onLight);
    final letters = TextPainter(
      text: TextSpan(text: word ? 'DOC' : 'PDF', style: const TextStyle(fontFamily: dailyFont, fontSize: 9.5, height: 1, fontWeight: FontWeight.w700, color: Colors.white)),
      textDirection: TextDirection.ltr,
    )..layout();
    letters.paint(canvas, band.center - Offset(letters.width / 2, letters.height / 2));
    letters.dispose();
  }

  @override
  bool shouldRepaint(_FilePainter old) => old.word != word;
}

/// Something to press that gives a little under the finger.
class Soft extends StatefulWidget {
  const Soft({required this.onTap, required this.child, this.color, this.radius = 20, super.key});

  final VoidCallback onTap;
  final Widget child;
  final Color? color;
  final double radius;

  @override
  State<Soft> createState() => _SoftState();
}

class _SoftState extends State<Soft> {
  bool _down = false;

  @override
  Widget build(BuildContext context) => AnimatedScale(
        scale: _down ? 0.965 : 1,
        duration: motion(context, _down ? 90 : 220),
        curve: _down ? Curves.easeOut : Curves.easeOutBack,
        child: Material(
          color: widget.color ?? Colors.transparent,
          borderRadius: BorderRadius.circular(widget.radius),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: widget.onTap,
            onHighlightChanged: (down) => setState(() => _down = down),
            child: widget.child,
          ),
        ),
      );
}
