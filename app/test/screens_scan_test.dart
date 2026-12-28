import 'package:daily_kit_testing/daily_kit_testing.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:paperden/phone.dart';
import 'package:paperden/scan_pages.dart';
import 'package:paperden/scan_screen.dart';
import 'package:paperden/sign.dart';
import 'package:paperden/sign_screen.dart';

import 'screens.dart';
import 'support.dart';

final _photo = p.absolute(files, 'src/scan0.jpg');
const _corners = [0.1, 0.12, 0.9, 0.1, 0.92, 0.88, 0.08, 0.9];

ScanPage page(double sure) {
  final photo = ScanPhoto(path: _photo, width: 1240, height: 1754, corners: _corners, sure: sure);
  return ScanPage(photo)..picture = (path: p.absolute(files, 'src/scan1.jpg'), width: 1240, height: 1754);
}

/// The camera of the phone, played by the test.
class PretendCamera {
  PretendCamera(this.tester) {
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemChannels.platform_views, (call) async {
      if (call.method == 'create') {
        id = (call.arguments as Map)['id'] as int;
        messenger.setMockMethodCallHandler(MethodChannel('paperden/camera$id'), (call) async {
          if (call.method != 'take') return null;
          taken++;
          return {'path': _photo, 'width': 1240, 'height': 1754, 'corners': _corners, 'sure': 0.95};
        });
        return 1;
      }
      if (call.method == 'resize') return {'width': 100.0, 'height': 100.0};
      return null;
    });
  }

  final WidgetTester tester;
  int id = 0;
  int taken = 0;

  Future<void> starts() => _say(const MethodCall('ready', {'torch': true}));

  Future<void> _say(MethodCall call) => tester.binding.defaultBinaryMessenger
      .handlePlatformMessage('paperden/camera$id', const StandardMethodCodec().encodeMethodCall(call), (_) {});

  Future<void> sees(List<double>? corners, {double sure = 0.95, double bright = 140, int times = 1}) async {
    for (var i = 0; i < times; i++) {
      await _say(MethodCall('paper', corners == null ? [bright] : [...corners, sure, 0.0, bright]));
      await settle(tester, rounds: 1);
    }
  }
}

void main() {
  setUpAll(() async {
    await startEngine();
    await loadRealFonts();
  });

  testWidgets('camera', (tester) async {
    final stage = (await tester.runAsync(Stage.make))!;
    final camera = PretendCamera(tester);
    await checkScreen(tester, 'scan', light: looks.light, dark: looks.dark, around: stage.around, screen: ScanScreen.new,
        views: const [PhoneView('light', Size(412, 915)), PhoneView('big-text', Size(412, 915), scale: 2), PhoneView('small-phone', Size(320, 640))],
        prepare: (t) async {
      await settle(t, rounds: 3);
      await camera.starts();
      await camera.sees(_corners, times: 3);
    });
  });

  testWidgets('no photo is ever taken by itself, only by the button', (tester) async {
    final stage = (await tester.runAsync(Stage.make))!;
    final camera = PretendCamera(tester);
    await checkScreen(tester, 'scan-flow', light: looks.light, dark: looks.dark, around: stage.around, screen: ScanScreen.new,
        views: const [PhoneView('light', Size(412, 915))], prepare: (t) async {
      await settle(t, rounds: 3);
      await camera.starts();
      await camera.sees(_corners, times: 20);
      expect(camera.taken, 0);
      expect(find.text('Paper seen. Take the photo'), findsOneWidget);
      await t.tap(find.bySemanticsLabel('Take the photo'));
      await settle(t, rounds: 4);
      expect(camera.taken, 1);
      await camera.sees(null, times: 3);
      await camera.sees(_corners, times: 12);
      expect(camera.taken, 1);
      expect(find.text('1 page'), findsOneWidget);
    });
  });

  testWidgets('a card has a frame to fit it in, and a dark room is said', (tester) async {
    final stage = (await tester.runAsync(Stage.make))!;
    final camera = PretendCamera(tester);
    await checkScreen(tester, 'scan-frame', light: looks.light, dark: looks.dark, around: stage.around, screen: () => const ScanScreen(card: true),
        views: const [PhoneView('narrow-phone', Size(360, 788), scale: 1.15, dark: true)], prepare: (t) async {
      await settle(t, rounds: 3);
      await camera.starts();
      await camera.sees(null, bright: 30, times: 6);
      expect(find.text('It is dark. Use the light above'), findsOneWidget);
      await camera.sees(null, times: 6);
      expect(find.text('Fit the front into the frame'), findsOneWidget);
    });
  });

  testWidgets('a card is done after front and back, and the scanner remembers cards', (tester) async {
    final stage = (await tester.runAsync(Stage.make))!;
    final camera = PretendCamera(tester);
    await checkScreen(tester, 'scan-card', light: looks.light, dark: looks.dark, around: stage.around, screen: ScanScreen.new,
        views: const [PhoneView('light', Size(412, 915))], prepare: (t) async {
      await settle(t, rounds: 3);
      await camera.starts();
      await t.tap(find.text('ID card'));
      await camera.sees(_corners, times: 8);
      expect(find.text('Card seen. Take the photo'), findsOneWidget);
      for (var i = 0; i < 2; i++) {
        await t.tap(find.bySemanticsLabel('Take the photo'));
        await settle(t, rounds: 6);
      }
      expect(camera.taken, 2);
      expect(find.text('Save the card as PDF'), findsOneWidget);
      expect(stage.shelf.settings.lastWasCard, isTrue);
    });
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 2));
  });

  testWidgets('scanned pages', (tester) async {
    final stage = (await tester.runAsync(Stage.make))!;
    await checkScreen(tester, 'scan-pages', light: looks.light, dark: looks.dark, around: stage.around,
        screen: () => PagesScreen(pages: [page(0.95), page(0.6), page(0.95)], card: false), prepare: (t) => settle(t, rounds: 5));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('edges', (tester) async {
    final stage = (await tester.runAsync(Stage.make))!;
    await checkScreen(tester, 'scan-edges', light: looks.light, dark: looks.dark, around: stage.around,
        screen: () => EdgesScreen(page(0.6).photo, _corners), prepare: (t) => settle(t, rounds: 5));
  });

  testWidgets('sign a page', (tester) async {
    final stage = (await tester.runAsync(Stage.make))!;
    await checkScreen(tester, 'sign-draw', light: looks.light, dark: looks.dark, around: stage.around, screen: DrawScreen.new,
        views: const [PhoneView('light', Size(412, 915)), PhoneView('big-text', Size(412, 915), scale: 2), PhoneView('sideways', Size(915, 412))]);
    stage.shelf.settings.signature = Signature.fromDrawing([
      [for (var i = 0; i < 40; i++) Offset(i * 5.0, 40 + 30 * (i.isEven ? 1 : -1) * (1 - i / 50))],
    ]);
    await checkScreen(tester, 'sign', light: looks.light, dark: looks.dark, around: stage.around,
        screen: () => SignScreen(fileOf(stage, 'Two')), prepare: (t) async {
      await settle(t, rounds: 6);
      await t.tap(find.text('Date'));
      await settle(t, rounds: 3);
    });
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 2));
  });
}
