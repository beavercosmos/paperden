import 'package:daily_kit_testing/daily_kit_testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:paperden/home.dart';
import 'package:paperden/make_screen.dart';

import 'screens.dart';
import 'support.dart';

void main() {
  setUpAll(() async {
    await startEngine();
    await loadRealFonts();
  });
  checkLook('light', looks.light);
  checkLook('dark', looks.dark);

  testWidgets('library', (tester) async {
    final stage = (await tester.runAsync(Stage.make))!;
    await checkScreen(tester, 'library', light: looks.light, dark: looks.dark, around: stage.around, screen: HomeScreen.new, prepare: (t) => settle(t, rounds: 26));
  });

  testWidgets('library before anything is allowed', (tester) async {
    final stage = (await tester.runAsync(() => Stage.make(sees: false)))!;
    await checkScreen(tester, 'library-first', light: looks.light, dark: looks.dark, around: stage.around, screen: HomeScreen.new,
        prepare: (t) => settle(t, rounds: 2));
  });

  testWidgets('files', (tester) async {
    final stage = (await tester.runAsync(Stage.make))!;
    await checkScreen(tester, 'files', light: looks.light, dark: looks.dark, around: stage.around, screen: () => const HomeScreen(start: 1), prepare: (t) => settle(t, rounds: 26));
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 2));
  });

  testWidgets('tools', (tester) async {
    final stage = (await tester.runAsync(Stage.make))!;
    await checkScreen(tester, 'tools', light: looks.light, dark: looks.dark, around: stage.around, screen: () => const HomeScreen(start: 2),
        // Tall enough that no line of words lies half under the bar at the bottom.
        views: const [PhoneView('light', Size(412, 915)), PhoneView('dark', Size(412, 915), dark: true), PhoneView('big-text', Size(412, 1500), scale: 2), PhoneView('sideways', Size(915, 700)), PhoneView('small-phone', Size(320, 900)), PhoneView('narrow-phone', Size(360, 788), scale: 1.15, dark: true)], prepare: (t) => settle(t, rounds: 2));
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 2));
  });

  testWidgets('more about a file', (tester) async {
    final stage = (await tester.runAsync(Stage.make))!;
    await checkScreen(tester, 'file-menu', light: looks.light, dark: looks.dark, around: stage.around, screen: () => const HomeScreen(start: 1),
        views: const [PhoneView('light', Size(412, 915)), PhoneView('big-text', Size(412, 915), scale: 2), PhoneView('sideways', Size(915, 412))],
        prepare: (t) async {
      await settle(t, rounds: 3);
      final more = find.byTooltip('More for Two columns');
      await t.scrollUntilVisible(more, 120, scrollable: find.descendant(of: find.byType(CustomScrollView), matching: find.byType(Scrollable)).first);
      await t.ensureVisible(more);
      await settle(t, rounds: 2);
      await t.tap(more);
      await settle(t, rounds: 4);
    });
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 2));
  });

  testWidgets('choosing several files, a new folder and undo', (tester) async {
    final stage = (await tester.runAsync(Stage.make))!;
    await checkScreen(tester, 'files-chosen', light: looks.light, dark: looks.dark, around: stage.around, screen: () => const HomeScreen(start: 1),
        views: const [PhoneView('light', Size(412, 950))], prepare: (t) async {
      await settle(t, rounds: 3);
      await t.longPress(find.bySemanticsLabel(RegExp('Two columns')).first);
      await settle(t, rounds: 2);
      await t.tap(find.bySemanticsLabel(RegExp('Scanned receipt')).first);
      await settle(t, rounds: 2);
      expect(find.text('2 chosen'), findsOneWidget);
    });
    await tester.tap(find.text('Folder'));
    await settle(tester, rounds: 4);
    await tester.enterText(find.widgetWithText(TextField, 'New folder'), 'Rent');
    await settle(tester, rounds: 2);
    await tester.tap(find.text('Make the folder'));
    await settle(tester, rounds: 14);
    expect(stage.shelf.folders['Rent'], hasLength(2));
    expect(find.text('Now in Rent'), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tap(find.text('Undo'));
    await settle(tester, rounds: 3);
    expect(stage.shelf.folders, isEmpty);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 2));
  });

  testWidgets('new PDF', (tester) async {
    final stage = (await tester.runAsync(Stage.make))!;
    await checkScreen(tester, 'new-pdf', light: looks.light, dark: looks.dark, around: stage.around,
        screen: () => MakeScreen(files: [fileOf(stage, 'Two')]), prepare: (t) => settle(t, rounds: 6));
  });

  testWidgets('asks once by itself to become the app for PDF and Word', (tester) async {
    final stage = (await tester.runAsync(Stage.make))!;
    stage.shelf.settings.openerAsked = false;
    await checkScreen(tester, 'opener', light: looks.light, dark: looks.dark, around: stage.around, screen: HomeScreen.new,
        views: const [PhoneView('narrow-phone', Size(360, 788), scale: 1.15, dark: true)], prepare: (t) => settle(t, rounds: 8));
    expect(find.text('Open files with Paperden'), findsOneWidget);
    expect(stage.shelf.settings.openerAsked, isTrue);
    for (final (kind, file) in [('PDF files', 'Paperden.pdf'), ('Word files', 'Paperden.docx')]) {
      await tester.tap(find.text('Choose for $kind'));
      await settle(tester, rounds: 5);
      expect(stage.phone.asked, contains('tryOpen $file true'));
    }
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 2));
  });
}
