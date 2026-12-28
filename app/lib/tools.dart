import 'dart:io';

import 'package:daily_kit/daily_kit.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:pdfrx/pdfrx.dart';

import 'look.dart';
import 'make.dart';
import 'make_screen.dart';
import 'parts.dart';
import 'pdf_to_word.dart';
import 'phone.dart';
import 'pictures.dart';
import 'run.dart';
import 'scan_screen.dart';
import 'shelf.dart';
import 'sign_screen.dart';
import 'smaller.dart';

/// Everything Paperden can do with a document, each as one call.
abstract final class Tools {
  static Future<void> wordToPdf(BuildContext context, [DocFile? file]) async {
    final app = App.of(context);
    final source = file ?? await chooseFile(context, title: 'Which Word file?', only: Only.word);
    if (source == null || !context.mounted) return;
    await runTool(context, 'Making a PDF from ${source.title}', (_) async {
      final pages = await app.shelf.words!.of(source, await fingerprint(File(source.path)));
      final copy = await File(pages).copy(p.join(app.cache, 'word-${DateTime.now().microsecondsSinceEpoch}.pdf'));
      return app.phone.publish(copy.path, safeName(source.title));
    });
  }

  static Future<void> pdfToWordFile(BuildContext context, [DocFile? file]) async {
    final app = App.of(context);
    final source = file ?? await chooseFile(context, title: 'Which PDF?', only: Only.pdf);
    if (source == null || !context.mounted) return;
    var pictures = 0, pages = 0;
    final made = await _quiet(context, 'Making a Word file from ${source.title}', (say) async {
      final document = await PdfDocument.openFile(source.path);
      try {
        pages = document.pages.length;
        final result = await pdfToWord(document, onPage: (page) => say(page / pages));
        pictures = result.picturePages;
        final out = File(p.join(app.cache, 'word-${DateTime.now().microsecondsSinceEpoch}.docx'));
        await out.writeAsBytes(result.bytes, flush: true);
        return await app.phone.publish(out.path, safeName(source.title, ending: 'docx'));
      } finally {
        await document.dispose();
      }
    });
    if (made == null || !context.mounted) return;
    await showResult(context, made,
        note: pictures == 0
            ? null
            : pictures == pages
                ? 'These pages are photos, so they are pictures in Word. The words cannot be edited.'
                : '$pictures of $pages pages are photos. They are pictures in Word.');
  }

  static Future<DocFile?> _quiet(BuildContext context, String words, Future<DocFile> Function(void Function(double?)) job) =>
      runTool(context, words, job, showIt: false);

  static Future<void> smaller(BuildContext context, [DocFile? file]) async {
    final app = App.of(context);
    final source = file ?? await chooseFile(context, title: 'Which PDF?', only: Only.pdf);
    if (source == null || !context.mounted) return;
    const kb = 1024;
    final choices = {
      0: 'Small and still clear',
      for (final limit in [5 * kb, 2 * kb, kb, 500, 200, 100])
        if (limit * kb < source.size) limit: limit >= kb ? 'Under ${limit ~/ kb} MB' : 'Under $limit KB',
    };
    var limit = choices.keys.last == 0 ? 0 : choices.keys.elementAt(1);
    final go = await showPanel<bool>(
      context,
      title: 'Make it smaller',
      builder: (panel) => StatefulBuilder(
        builder: (panel, refresh) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text('${source.title} has ${sizeWords(source.size)} now. Its pictures get smaller, the letters stay sharp.'),
          const SizedBox(height: 16),
          ChoiceRow(options: choices, picked: limit, onPicked: (value) => refresh(() => limit = value)),
          const SizedBox(height: 20),
          MainButton('Make it smaller', onPressed: () => Navigator.pop(panel, true)),
        ]),
      ),
    );
    if (go != true || !context.mounted) return;
    final made = await _quiet(context, 'Making ${source.title} smaller', (say) async {
      final out = await makeSmaller(source.path, app.cache, limit: limit == 0 ? null : limit * kb, toJpeg: app.phone.jpeg, onProgress: say);
      return app.phone.publish(out.path, safeName('${source.title} smaller'));
    });
    if (made == null || !context.mounted) return;
    final less = (100 - 100 * made.size / source.size).round();
    final words = less < 2
        ? 'It was as small as it can be already.'
        : 'It was ${sizeWords(source.size)}. That is $less\u00A0% less.${limit != 0 && made.size > limit * kb ? ' Smaller is not possible without making it unreadable.' : ''}';
    await showResult(context, made, note: words);
  }

  static Future<void> sign(BuildContext context, [DocFile? file]) async {
    final app = App.of(context);
    var source = file ?? await chooseFile(context, title: 'What do you want to sign?');
    if (source == null || !context.mounted) return;
    if (source.isWord) {
      final pdf = await app.shelf.words!.of(source, await fingerprint(File(source.path)));
      source = DocFile(path: pdf, name: '${source.title}.pdf', size: 0, modified: source.modified, place: source.place);
    }
    if (context.mounted) await goTo<void>(context, SignScreen(source));
  }

  static Future<void> join(BuildContext context, [List<DocFile> files = const []]) async {
    final made = await goTo<DocFile>(context, MakeScreen(files: files));
    if (made != null && context.mounted) {
      App.of(context).shelf.add(made);
      await showResult(context, made);
    }
  }

  static Future<void> takeOutPages(BuildContext context, [DocFile? file]) async {
    final source = file ?? await chooseFile(context, title: 'Which PDF?', only: Only.pdf);
    if (source == null || !context.mounted) return;
    final PdfDocument document;
    try {
      document = await PdfDocument.openFile(source.path);
    } on Exception {
      if (context.mounted) showUndo(context, 'This PDF is locked or damaged, so its pages cannot be taken out.');
      return;
    }
    if (!context.mounted) return;
    final made = await goTo<DocFile>(context, TakeOutScreen(document: document, title: source.title, start: 1));
    await document.dispose();
    if (made != null && context.mounted) {
      App.of(context).shelf.add(made);
      await showResult(context, made);
    }
  }

  static Future<void> scan(BuildContext context, {bool? card}) async {
    final made = await goTo<DocFile>(context, ScanScreen(card: card));
    if (made != null && context.mounted) {
      App.of(context).shelf.add(made);
      await showResult(context, made);
    }
  }
}

class ToolsScreen extends StatelessWidget {
  const ToolsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final large = MediaQuery.textScalerOf(context).scale(10) > 13;
    final camera = [
      _CameraTile(Act.scan, 'Scan paper', 'To a clean PDF', () => Tools.scan(context, card: false), bright: true),
      _CameraTile(Act.card, 'ID card', 'Front and back', () => Tools.scan(context, card: true)),
    ];
    return SafeArea(
      bottom: false,
      child: ListView(padding: const EdgeInsets.fromLTRB(16, 10, 16, 16), children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 0, 4, 8),
          child: Semantics(header: true, child: Text('Tools', style: text.headlineMedium)),
        ),
        if (large)
          Column(spacing: 10, crossAxisAlignment: CrossAxisAlignment.stretch, children: camera)
        else
          IntrinsicHeight(child: Row(spacing: 10, crossAxisAlignment: CrossAxisAlignment.stretch, children: [for (final tile in camera) Expanded(child: tile)])),
        _Group('Word and PDF', [
          (Act.toPdf, 'Word to PDF', 'Looks the same on every phone', () => Tools.wordToPdf(context)),
          (Act.toWord, 'PDF to Word', 'Write in it again', () => Tools.pdfToWordFile(context)),
        ]),
        _Group('Finish and send', [
          (Act.sign, 'Sign', 'Your name and the date', () => Tools.sign(context)),
          (Act.smaller, 'Make it smaller', 'Fits upload limits', () => Tools.smaller(context)),
        ]),
        _Group('Pages', [
          (Act.join, 'Join', 'Files and photos into one PDF', () => Tools.join(context)),
          (Act.takeOut, 'Take out pages', 'Keep only what you need', () => Tools.takeOutPages(context)),
        ]),
      ]),
    );
  }
}

/// The two tools that start with the camera.
class _CameraTile extends StatelessWidget {
  const _CameraTile(this.act, this.name, this.what, this.onTap, {this.bright = false});

  final Act act;
  final String name;
  final String what;
  final VoidCallback onTap;

  /// In the yellow of the highlighter: the tool that is used most.
  final bool bright;

  @override
  Widget build(BuildContext context) {
    final c = DailyLook.of(context);
    final text = Theme.of(context).textTheme;
    final ink = bright ? c.onMark : c.ink;
    return MergeSemantics(
      child: Semantics(
        button: true,
        child: Soft(
          color: bright ? c.mark : c.sheet,
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(14, 10, 12, 10),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              ActPicture(act, size: 42),
              const SizedBox(height: 6),
              Text(name, style: text.titleMedium!.copyWith(color: ink)),
              Text(what, style: text.bodySmall!.copyWith(color: bright ? c.onMark : c.inkSoft)),
            ]),
          ),
        ),
      ),
    );
  }
}

/// A few tools that belong together, on one sheet.
class _Group extends StatelessWidget {
  const _Group(this.name, this.tools);

  final String name;
  final List<(Act, String, String, VoidCallback)> tools;

  @override
  Widget build(BuildContext context) {
    final c = DailyLook.of(context);
    final text = Theme.of(context).textTheme;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(4, 12, 4, 5),
        child: Semantics(header: true, child: Text(name, style: text.bodySmall!.copyWith(fontWeight: FontWeight.w600))),
      ),
      Material(
        color: c.sheet,
        borderRadius: BorderRadius.circular(20),
        clipBehavior: Clip.antiAlias,
        child: Column(children: [
          for (final (i, (act, name, what, run)) in tools.indexed) ...[
            if (i > 0) Divider(height: 1, thickness: 1, indent: 66, color: c.rule),
            MergeSemantics(
              child: Semantics(
                button: true,
                child: Soft(
                  radius: 0,
                  onTap: run,
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(14, 7, 14, 7),
                    child: Row(children: [
                      ActPicture(act, size: 38),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                          Text(name, style: text.titleMedium),
                          Text(what, style: text.bodySmall),
                        ]),
                      ),
                    ]),
                  ),
                ),
              ),
            ),
          ],
        ]),
      ),
    ]);
  }
}
