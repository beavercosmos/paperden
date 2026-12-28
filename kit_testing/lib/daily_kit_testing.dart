/// Screenshot and accessibility checks shared by the app tests.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:daily_kit/daily_kit.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

/// Loads the real fonts, so pictures and text widths are the ones on the phone.
Future<void> loadRealFonts() async {
  TestWidgetsFlutterBinding.ensureInitialized();
  final manifest = jsonDecode(await rootBundle.loadString('FontManifest.json')) as List;
  for (final font in manifest.cast<Map>()) {
    final loader = FontLoader(font['family'] as String);
    for (final file in (font['fonts'] as List).cast<Map>()) {
      loader.addFont(rootBundle.load(file['asset'] as String));
    }
    await loader.load();
  }
}

/// One way a person may hold or set the phone.
class PhoneView {
  const PhoneView(this.name, this.size, {this.scale = 1, this.dark = false});

  final String name;
  final Size size;
  final double scale;
  final bool dark;

  static const all = [
    PhoneView('light', Size(412, 915)),
    PhoneView('dark', Size(412, 915), dark: true),
    PhoneView('big-text', Size(412, 915), scale: 2),
    PhoneView('sideways', Size(915, 412)),
    PhoneView('small-phone', Size(320, 640)),
    // A phone 360 wide, letters a little larger.
    PhoneView('narrow-phone', Size(360, 788), scale: 1.15, dark: true),
  ];
}

/// Shows [screen] in every [PhoneView], saves a picture of each, and checks
/// overflow, touch target size, names for the screen reader and text contrast.
Future<void> checkScreen(
  WidgetTester tester,
  String name, {
  required DailyLook light,
  required DailyLook dark,
  required Widget Function() screen,
  Widget Function(Widget app)? around,
  Future<void> Function(WidgetTester tester)? prepare,
  List<PhoneView> views = PhoneView.all,
}) async {
  final handle = tester.ensureSemantics();
  for (final view in views) {
    const density = 2.0;
    tester.view.devicePixelRatio = density;
    tester.view.physicalSize = view.size * density;
    tester.platformDispatcher
      ..textScaleFactorTestValue = view.scale
      ..platformBrightnessTestValue = view.dark ? Brightness.dark : Brightness.light;
    final boundary = GlobalKey();
    await tester.pumpWidget(const SizedBox());
    final app = MaterialApp(
      key: ValueKey(view.name),
      debugShowCheckedModeBanner: false,
      theme: dailyTheme(view.dark ? dark : light),
      home: screen(),
    );
    await tester.pumpWidget(RepaintBoundary(key: boundary, child: around == null ? app : around(app)));
    await tester.pump(const Duration(milliseconds: 400));
    if (prepare != null) await prepare(tester);
    await tester.pump(const Duration(milliseconds: 400));

    final why = '$name, ${view.name}';
    expect(tester.takeException(), isNull, reason: why);
    await tester.runAsync(() async {
      final render = boundary.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      final image = await render.toImage(pixelRatio: density);
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      final file = File('shots/$name-${view.name}.png')..parent.createSync(recursive: true);
      file.writeAsBytesSync(bytes!.buffer.asUint8List());
      image.dispose();
    });
    await expectLater(tester, meetsGuideline(androidTapTargetGuideline), reason: why);
    await expectLater(tester, meetsGuideline(labeledTapTargetGuideline), reason: why);
    await expectLater(tester, meetsGuideline(textContrastGuideline), reason: why);
  }
  tester.view.reset();
  tester.platformDispatcher.clearAllTestValues();
  handle.dispose();
}

/// Contrast between two colours, as WCAG measures it.
double contrast(Color a, Color b) {
  final x = a.computeLuminance() + 0.05, y = b.computeLuminance() + 0.05;
  return x > y ? x / y : y / x;
}

/// The colour pairs every look must pass.
void checkLook(String name, DailyLook c) {
  test('$name colours can be read', () {
    final pairs = <String, (Color, Color, double)>{
      'ink on ground': (c.ink, c.ground, 7),
      'ink on sheet': (c.ink, c.sheet, 7),
      'soft ink on ground': (c.inkSoft, c.ground, 4.5),
      'soft ink on sheet': (c.inkSoft, c.sheet, 4.5),
      'danger on sheet': (c.danger, c.sheet, 4.5),
      'good on sheet': (c.good, c.sheet, 4.5),
      'text on mark': (c.onMark, c.mark, 4.5),
      'edge on ground': (c.edge, c.ground, 3),
      'edge on sheet': (c.edge, c.sheet, 3),
    };
    // Selected words: easy to see that they are selected, and still easy to read.
    for (final (paper, ink) in [(c.sheet, c.ink), if (c.isDark) (const Color(0xFF1D2124), const Color(0xFFD9D7D0)) else (const Color(0xFFFFFFFF), const Color(0xFF000000))]) {
      final under = Color.alphaBlend(c.selection, paper);
      expect(contrast(under, paper), greaterThanOrEqualTo(1.45), reason: '$name: selection against the page is ${contrast(under, paper).toStringAsFixed(2)}');
      expect(contrast(Color.alphaBlend(c.selection, ink), under), greaterThanOrEqualTo(4.5), reason: '$name: selected words are ${contrast(Color.alphaBlend(c.selection, ink), under).toStringAsFixed(2)}');
    }
    for (final MapEntry(:key, :value) in pairs.entries) {
      final (a, b, least) = value;
      expect(contrast(a, b), greaterThanOrEqualTo(least), reason: '$name: $key is ${contrast(a, b).toStringAsFixed(2)}');
    }
  });
}
