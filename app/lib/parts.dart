import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:crypto/crypto.dart';
import 'package:daily_kit/daily_kit.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:pdfrx/pdfrx.dart';

import 'look.dart';
import 'phone.dart';
import 'shelf.dart';
import 'voice.dart';

/// What every screen can reach.
class App extends InheritedWidget {
  const App({
    required this.phone,
    required this.shelf,
    required this.voice,
    required this.pictures,
    required this.cache,
    required this.data,
    required super.child,
    super.key,
  });

  final Phone phone;
  final Shelf shelf;
  final Voice voice;
  final PagePictures pictures;
  final String cache;

  /// The folder of the app that stays.
  final String data;

  static App of(BuildContext context) => context.getInheritedWidgetOfExactType<App>()!;

  @override
  bool updateShouldNotify(App oldWidget) => false;
}

/// The colour of the page: what the reader chose, or dark when the phone is dark.
PageTone toneOf(BuildContext context, Settings settings) =>
    settings.tone ?? (MediaQuery.platformBrightnessOf(context) == Brightness.dark ? PageTone.dark : PageTone.white);

/// Pages in the library never glare on a dark phone.
PageTone libraryTone(BuildContext context, Settings settings) =>
    DailyLook.of(context).isDark ? PageTone.dark : toneOf(context, settings);

/// A name that is highlighted as far as the document has been read.
class ReadName extends StatelessWidget {
  const ReadName(this.name, {required this.read, required this.style, this.maxLines = 2, super.key});

  final String name;
  final double read;
  final TextStyle style;
  final int maxLines;

  @override
  Widget build(BuildContext context) {
    final name = breakable(this.name);
    final c = DailyLook.of(context);
    final scaler = MediaQuery.textScalerOf(context);
    final direction = _startsRtl(name) ? TextDirection.rtl : TextDirection.ltr;
    TextPainter painter(TextStyle style) => TextPainter(
          text: TextSpan(text: name, style: style),
          textDirection: direction,
          textScaler: scaler,
          maxLines: maxLines,
          ellipsis: '\u2026',
        );
    return LayoutBuilder(builder: (context, box) {
      final size = (painter(style)..layout(maxWidth: box.maxWidth)).size;
      return Semantics(
        label: name,
        child: CustomPaint(
          size: Size(box.maxWidth, size.height),
          painter: _ReadNamePainter(painter(style), painter(style.copyWith(color: c.onMark)), read, c.mark),
        ),
      );
    });
  }

  static bool _startsRtl(String text) =>
      RegExp(r'^[^A-Za-z\u0590-\u08FF]*[\u0590-\u08FF]').hasMatch(text);
}

class _ReadNamePainter extends CustomPainter {
  _ReadNamePainter(this.plain, this.marked, this.read, this.mark);

  final TextPainter plain;
  final TextPainter marked;
  final double read;
  final Color mark;

  @override
  void paint(Canvas canvas, Size size) {
    plain
      ..layout(minWidth: size.width, maxWidth: size.width)
      ..paint(canvas, Offset.zero);
    if (read <= 0) return;
    final lines = plain.computeLineMetrics();
    var left = lines.fold(0.0, (sum, line) => sum + line.width) * read;
    final stroke = Path();
    for (final line in lines) {
      final part = min(left, line.width);
      if (part <= 0) break;
      left -= part;
      final top = line.baseline - line.ascent * 0.92;
      final bottom = line.baseline + line.descent * 0.85;
      final from = plain.textDirection == TextDirection.rtl ? line.left + line.width - part : line.left;
      stroke.addRect(Rect.fromLTRB(from - 2, top, from + part + 2, bottom));
    }
    marked.layout(minWidth: size.width, maxWidth: size.width);
    canvas
      ..save()
      ..clipPath(stroke)
      ..drawColor(mark, BlendMode.src);
    marked.paint(canvas, Offset.zero);
    canvas.restore();
  }

  @override
  bool shouldRepaint(_ReadNamePainter old) =>
      old.read != read || old.mark != mark || old.plain.text != plain.text || old.plain.textScaler != plain.textScaler;
}

Future<void>? _engine;

/// The PDF engine starts behind the first picture of the app, so nobody waits for it.
Future<void> startEngine() => _engine ??= pdfrxFlutterInitialize();

enum NoPicture { locked, broken, word }

/// Small pictures of pages, drawn one after the other and kept in the cache.
class PagePictures {
  PagePictures(this.folder);

  final String folder;
  Future<void> _line = Future.value();
  final _known = <String, Future<Object>>{};

  /// What is ready now, so a list that is drawn again does not blink.
  final ready = <String, Object>{};

  static String keyOf(DocFile file, int page, int width, PageTone tone) =>
      sha1.convert(utf8.encode('${file.path}|${file.size}|${file.modified}|$page|$width|${tone.name}')).toString();

  /// A [File] with the picture, or the reason why there is none.
  Future<Object> of(DocFile file, {String? pdf, int page = 1, int width = 220, PageTone tone = PageTone.white}) {
    if (file.isWord && pdf == null) return Future.value(NoPicture.word);
    final key = keyOf(file, page, width, tone);
    return _known[key] ??= () async {
      final target = File(p.join(folder, '$key.png'));
      final Object made = await target.exists() ? target : await _inLine(() => _draw(target, pdf ?? file.path, page, width, tone));
      return ready[key] = made;
    }();
  }

  /// The size of the small picture beside a name, and how sharp it is made.
  static const signSize = Size(50, 44);
  static const _signDots = 3;

  static String _signKey(DocFile file) => sha1.convert(utf8.encode('sign5|${file.path}|${file.size}|${file.modified}')).toString();

  Object? signNow(DocFile file) => ready[_signKey(file)];

  /// What is inside a file, small: the upper part of its first page without the empty border.
  /// Whoever has scrolled past before its turn came is left out. Null then.
  Future<Object?> sign(DocFile file, {String? pdf, required bool Function() wanted}) async {
    if (file.isWord && pdf == null) return NoPicture.word;
    final key = _signKey(file);
    if (ready[key] case final there?) return there;
    final target = File(p.join(folder, '$key.png'));
    if (await target.exists()) return ready[key] = target;
    final made = await _inLine(() async => wanted() ? await _drawSign(target, pdf ?? file.path) : _tooLate);
    return identical(made, _tooLate) ? null : ready[key] = made;
  }

  static const _tooLate = Object();

  static Future<Object> _drawSign(File target, String path) async {
    await startEngine();
    final PdfDocument document;
    try {
      document = await PdfDocument.openFile(path, useProgressiveLoading: true);
    } on PdfPasswordException {
      return NoPicture.locked;
    } catch (_) {
      return NoPicture.broken;
    }
    try {
      const width = 360;
      final page = document.pages.first;
      final whole = width * page.height / page.width, height = whole.clamp(80, width * 2).ceil();
      final image = await page.renderForDisplay(width: width, height: height, fullWidth: width.toDouble(), fullHeight: whole);
      if (image == null) return NoPicture.broken;
      final pixels = (await image.toByteData())!.buffer.asUint8List();
      final part = contentOf(pixels, image.width, image.height, signSize.width / signSize.height);
      final recorder = ui.PictureRecorder();
      final out = Offset.zero & (signSize * _signDots.toDouble());
      Canvas(recorder)
        ..drawColor(const Color(0xFFFFFFFF), BlendMode.src)
        ..drawImageRect(image, part, Alignment.center.inscribe(applyBoxFit(BoxFit.contain, part.size, out.size).destination, out),
            Paint()..filterQuality = FilterQuality.medium);
      final small = await recorder.endRecording().toImage(out.width.round(), out.height.round());
      image.dispose();
      final bytes = await small.toByteData(format: ui.ImageByteFormat.png);
      small.dispose();
      await target.parent.create(recursive: true);
      return await target.writeAsBytes(bytes!.buffer.asUint8List());
    } catch (_) {
      return NoPicture.broken;
    } finally {
      await document.dispose();
    }
  }

  /// The upper part of a page that has something on it, in the wanted shape.
  static Rect contentOf(Uint8List rgba, int width, int height, double shape) {
    // A lying page is a photo or a scanned card. It is shown whole.
    if (width > height) return Rect.fromLTWH(0, 0, width.toDouble(), height.toDouble());
    // The ground is what the corner shows. A few dots of dirt do not count.
    final ground = [rgba[0], rgba[1], rgba[2]];
    bool filled(int x, int y) {
      final i = (y * width + x) * 4;
      return (rgba[i] - ground[0]).abs() + (rgba[i + 1] - ground[1]).abs() + (rgba[i + 2] - ground[2]).abs() > 60;
    }

    var left = width, right = 0, top = -1, bottom = 0;
    // The first lines: a heading or a logo.
    var headLeft = width, headRight = 0;
    for (var y = 0; y < height; y++) {
      var dots = 0, first = width, last = 0;
      for (var x = 0; x < width; x++) {
        if (!filled(x, y)) continue;
        dots++;
        if (x < first) first = x;
        last = x;
      }
      if (dots < 2) continue;
      if (top < 0) top = y;
      bottom = y;
      // Only what will be seen decides how wide the picture is.
      if (y - top > width / shape) break;
      left = min(left, first);
      right = max(right, last);
      if (y - top < width * 0.06) {
        headLeft = min(headLeft, first);
        headRight = max(headRight, last);
      }
    }
    if (top < 0) return Rect.fromLTWH(0, 0, width.toDouble(), min(height.toDouble(), width / shape));
    // A page full of text is only grey at this size. Its heading, seen closer, can be recognised.
    final full = max((right - left) * 1.06, width * 0.36), wide = min(full, width * 0.62), high = wide / shape;
    final middle = full > wide ? ((headLeft + headRight) / 2).clamp(left + wide * 0.47, max(left + wide * 0.47, right - wide * 0.47)) : (left + right) / 2;
    final x = (middle - wide / 2).clamp(0.0, width - wide).toDouble();
    final tall = bottom - top + 1;
    final y = tall < high ? (top - (high - tall) / 2) : top - wide * 0.03;
    return Rect.fromLTWH(x, y.clamp(0.0, max(0.0, height - high)).toDouble(), wide, min(high, height.toDouble()));
  }

  Future<Object> _inLine(Future<Object> Function() job) {
    final done = _line.then((_) => job());
    _line = done.then((_) {}, onError: (_) {});
    return done;
  }

  static Future<Object> _draw(File target, String path, int number, int width, PageTone tone) async {
    await startEngine();
    final PdfDocument document;
    try {
      document = await PdfDocument.openFile(path, useProgressiveLoading: number == 1);
    } on PdfPasswordException {
      return NoPicture.locked;
    } catch (_) {
      return NoPicture.broken;
    }
    try {
      final page = document.pages[number.clamp(1, document.pages.length) - 1];
      final height = (width * page.height / page.width).clamp(width * 0.4, width * 1.6).ceil();
      final image = await page.renderForDisplay(
        width: width,
        height: height,
        fullWidth: width.toDouble(),
        fullHeight: width * page.height / page.width,
        darkMode: tone.darkMode,
      );
      if (image == null) return NoPicture.broken;
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      image.dispose();
      await target.parent.create(recursive: true);
      return await target.writeAsBytes(bytes!.buffer.asUint8List());
    } catch (_) {
      return NoPicture.broken;
    } finally {
      await document.dispose();
    }
  }
}

/// The page of a document as a small sheet of paper, with the colour of its kind.
class PagePicture extends StatelessWidget {
  const PagePicture(this.file, {this.pdf, this.page = 1, this.shape = 1.32, this.pixels = 220, this.tag = true, super.key});

  final DocFile file;
  final String? pdf;
  final int page;
  final double shape;
  final int pixels;
  final bool tag;

  @override
  Widget build(BuildContext context) {
    final c = DailyLook.of(context);
    final tone = c.isDark ? PageTone.dark : PageTone.white;
    final kind = file.isWord ? Kind.word : Kind.pdf;
    final pictures = App.of(context).pictures;
    final now = pictures.ready[PagePictures.keyOf(file, page, pixels, tone)];
    return ExcludeSemantics(
      child: AspectRatio(
        aspectRatio: 1 / shape,
        child: LayoutBuilder(builder: (context, box) {
          final small = box.maxWidth < 80;
          return DecoratedBox(
            decoration: BoxDecoration(
              color: tone.paper,
              borderRadius: BorderRadius.circular(small ? 5 : 8),
              boxShadow: [BoxShadow(color: Color(c.isDark ? 0x66000000 : 0x24202010), blurRadius: small ? 5 : 10, offset: Offset(0, small ? 1.5 : 3))],
            ),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(small ? 5 : 8),
              child: Stack(fit: StackFit.expand, children: [
                FutureBuilder(
                  // Without its own key it would show the picture of the file that stood here before.
                  key: ValueKey(PagePictures.keyOf(file, page, pixels, tone)),
                  initialData: now,
                  future: now == null ? pictures.of(file, pdf: pdf, page: page, width: pixels, tone: tone) : null,
                  builder: (context, picture) => switch (picture.data) {
                    final File file => Image.file(file, fit: BoxFit.cover, alignment: Alignment.topCenter, gaplessPlayback: true),
                    NoPicture.locked => Icon(Icons.lock_outline, color: tone.soft, size: small ? 22 : 34),
                    NoPicture.broken => Icon(Icons.broken_image_outlined, color: tone.soft, size: small ? 22 : 34),
                    NoPicture.word => _Lines(tone, small),
                    _ => const SizedBox(),
                  },
                ),
                // A white page on a white field needs an edge.
                DecoratedBox(decoration: BoxDecoration(border: Border.all(color: c.rule), borderRadius: BorderRadius.circular(small ? 5 : 8))),
                if (tag)
                  Align(
                    alignment: Alignment.bottomLeft,
                    child: Container(
                      margin: EdgeInsets.all(small ? 4 : 7),
                      padding: EdgeInsets.symmetric(horizontal: small ? 4 : 6, vertical: small ? 1 : 2),
                      decoration: BoxDecoration(color: kind.onLight, borderRadius: BorderRadius.circular(small ? 3 : 5)),
                      child: Text(kind.label,
                          textScaler: TextScaler.noScaling,
                          style: TextStyle(fontFamily: dailyFont, fontSize: small ? 9.5 : 12, height: 1.25, fontWeight: FontWeight.w700, color: Colors.white)),
                    ),
                  ),
              ]),
            ),
          );
        }),
      ),
    );
  }
}

/// A Word file that has no pages yet: lines of writing.
class _Lines extends StatelessWidget {
  const _Lines(this.tone, this.small);

  final PageTone tone;
  final bool small;

  @override
  Widget build(BuildContext context) => Padding(
        padding: EdgeInsets.all(small ? 7 : 14),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          for (final part in const [0.6, 1.0, 0.92, 1.0, 0.7])
            Padding(
              padding: EdgeInsets.only(bottom: small ? 4 : 8),
              child: FractionallySizedBox(widthFactor: part, child: Container(height: small ? 2.5 : 4, color: tone.soft.withValues(alpha: 0.3))),
            ),
        ]),
      );
}

/// A sign on a field of its colour.
class KindTile extends StatelessWidget {
  const KindTile(this.icon, this.kind, {this.size = 48, super.key});

  final IconData icon;
  final Kind kind;
  final double size;

  @override
  Widget build(BuildContext context) {
    final c = DailyLook.of(context);
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(color: kind.wash(c), borderRadius: BorderRadius.circular(size * 0.3)),
      child: Icon(icon, color: kind.on(c), size: size * 0.54),
    );
  }
}

/// File names are often one long word. This lets a line end after _ and -, not in the middle of a name.
String breakable(String name) => name.replaceAllMapped(RegExp(r'[_\-.]+'), (sign) => '${sign[0]}\u200B');

/// A white field that holds one thing.
class Sheet extends StatelessWidget {
  const Sheet({required this.child, this.onTap, this.padding = const EdgeInsets.all(16), super.key});

  final Widget child;
  final VoidCallback? onTap;
  final EdgeInsets padding;

  @override
  Widget build(BuildContext context) => Material(
        color: DailyLook.of(context).sheet,
        borderRadius: BorderRadius.circular(20),
        clipBehavior: Clip.antiAlias,
        child: InkWell(onTap: onTap, child: Padding(padding: padding, child: child)),
      );
}

class SectionTitle extends StatelessWidget {
  const SectionTitle(this.words, {this.action, this.onAction, super.key});

  final String words;
  final String? action;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(20, 20, 8, 6),
        child: Row(children: [
          Expanded(child: Semantics(header: true, child: Text(words, style: Theme.of(context).textTheme.titleLarge))),
          if (action != null) TextButton(onPressed: onAction, child: Text(action!)),
        ]),
      );
}

/// One line in a panel: a sign, words, and what it does.
class PanelRow extends StatelessWidget {
  const PanelRow(this.icon, this.label, {required this.onTap, this.detail, this.leading, super.key});

  final IconData? icon;
  final String label;
  final String? detail;
  final Widget? leading;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final c = DailyLook.of(context);
    final text = Theme.of(context).textTheme;
    return MergeSemantics(
      child: Semantics(
        button: true,
        child: InkWell(
          onTap: onTap,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 50),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: Row(children: [
                if (leading != null) leading! else if (icon != null) Icon(icon, size: 25, color: c.ink),
                const SizedBox(width: 16),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(label, style: text.titleMedium),
                    if (detail != null) Text(detail!, style: text.bodySmall),
                  ]),
                ),
              ]),
            ),
          ),
        ),
      ),
    );
  }
}

/// The buttons for reading aloud. They stay until the reader closes them.
class VoiceBar extends StatelessWidget {
  const VoiceBar({super.key});

  @override
  Widget build(BuildContext context) {
    final app = App.of(context);
    final voice = app.voice;
    return ListenableBuilder(
      listenable: voice,
      builder: (context, _) {
        if (voice.problem != null) {
          return Padding(
            padding: const EdgeInsets.all(8),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              Notice(
                voice.problem!,
                isProblem: true,
                action: voice.needsVoice ? 'Open the voice settings' : null,
                onAction: app.phone.voiceSettings,
              ),
              TextButton(onPressed: voice.dismissProblem, child: const Text('Close this message')),
            ]),
          );
        }
        if (!voice.on) return const SizedBox();
        final reading = voice.state != Speaking.paused;
        return Semantics(
          container: true,
          label: 'Reading aloud, page ${voice.page}',
          child: ToolRow([
            Tool(Icons.skip_previous, 'Back', () => voice.skip(-1)),
            Tool(reading ? Icons.pause : Icons.play_arrow, reading ? 'Pause' : 'Read on', voice.toggle),
            Tool(Icons.skip_next, 'Next', () => voice.skip(1)),
            Tool(Icons.speed, '${voice.rate.toStringAsFixed(1)} times', () => _speed(context, app)),
            Tool(Icons.stop, 'Stop', voice.stop),
          ]),
        );
      },
    );
  }

  Future<void> _speed(BuildContext context, App app) => showPanel(
        context,
        title: 'Reading speed',
        builder: (context) => ListenableBuilder(
          listenable: app.voice,
          builder: (context, _) {
            final rate = app.voice.rate;
            void set(double value) {
              app.voice.setRate(value);
              app.shelf
                ..settings.rate = value
                ..saveSoon();
            }

            return StepField(
              label: 'Speed',
              value: '${rate.toStringAsFixed(1)} times',
              lessName: 'Slower',
              moreName: 'Faster',
              onLess: rate <= 0.55 ? null : () => set((rate * 10 - 1).round() / 10),
              onMore: rate >= 2.45 ? null : () => set((rate * 10 + 1).round() / 10),
            );
          },
        ),
      );
}
